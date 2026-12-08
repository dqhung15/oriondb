---
_label: "Concurrency Control"
---

The previous section showed how a single transaction executes. The next question is what happens when multiple transactions run at the same time.

Concurrency control guarantees **Atomicity** and **Isolation** under concurrent reads and writes.

## Core idea of MVCC

Classic strict 2PL: writers block readers, readers block writers. Postgres takes a different approach:

- Every write creates a **new tuple version** while retaining the old one.
- **Readers never block writers, and writers never block readers.**
- **Inline storage** (unlike Oracle/InnoDB rollback segments): all versions live directly inside heap pages.
  - Pro: O(1) rollback and REDO-only crash recovery (no UNDO log).
  - Con: dead tuples accumulate -> requires background `VACUUM`.

## Data structures MVCC relies on

![How PostgreSQL MVCC works: core data structures](./_assets/mvcc-components.svg)

### 1. Tuple headers & hint bits

Every heap tuple has a 23-byte header: `t_xmin`, `t_xmax`, `t_cid`, `t_ctid`, `t_infomask`.

**Hint bits** are a caching optimization in `t_infomask`. Checking `pg_xact` on every tuple scan would bottleneck shared memory, so the first reader caches commit/abort status directly in the tuple header. A subtle side effect: a `SELECT` can dirty a page just by setting hint bits.

### 2. Commit Log (`pg_xact`)

- In-memory array flushed to 256 KB files on checkpoint.
- 2 bits per transaction: `IN_PROGRESS`, `COMMITTED`, `ABORTED`, `SUB_COMMITTED`.
- Flipping 2 bits to COMMITTED makes all writes of that transaction visible atomically.

### 3. Transaction Snapshot

Represented as `xmin:xmax:xip_list`:

- `xmin`: oldest still-active `txid` (everything below is finished).
- `xmax`: first unassigned `txid` (everything at or above has not started).
- `xip_list`: active `txid`s between the two.

Any `txid` active in the snapshot is treated as IN_PROGRESS even if it commits right after.

### 4. FSM & Visibility Map

- **FSM** (`_fsm`): locates pages with free space for new tuple versions.
- **VM** (`_vm`): 2 bits per heap page (all-visible, all-frozen). Lets index-only scans skip heap fetches and `VACUUM` skip clean pages.

### 5. VACUUM, Freezing & HOT

| Mechanism | Lock | What it does |
| --- | --- | --- |
| **Concurrent VACUUM** | Non-blocking | Removes dead tuples, updates FSM/VM, freezes old `t_xmin`. Does not shrink file size. |
| **VACUUM FULL** | Exclusive (blocks everything) | Rewrites whole table + rebuilds indexes. Needs ~2x disk space temporarily. |
| **HOT** | None (inline) | If no indexed column changed and new tuple fits on same page -> skips index writes. Disabled if page is full or indexed column changes. |

`autovacuum` triggers when dead tuples exceed `50 + 0.2 * reltuples`. On a 100M-row table that means 20M dead tuples before it runs -> large tables need per-table tuning.

## Visibility intuition

A tuple is visible to your transaction iff:

1. **Born before your snapshot**: `t_xmin` is your own txid, or committed and not active in your snapshot (or Frozen).
2. **Not dead before your snapshot**: `t_xmax` is 0, aborted, in-progress by another transaction, or committed after your snapshot.

## Isolation levels

(`READ UNCOMMITTED` behaves like `READ COMMITTED` in Postgres because MVCC never allows dirty reads.)

| Level | Non-Repeatable Read | Phantom | Write Skew | Conflict rule |
| --- | --- | --- | --- | --- |
| **READ COMMITTED** (default) | Possible | Possible | Possible | Per-statement snapshot; waits on concurrent writer, re-evaluates WHERE |
| **REPEATABLE READ** (SI) | No | No | Possible | Per-transaction snapshot; first-updater-wins |
| **SERIALIZABLE** (SSI) | No | No | No | Per-transaction snapshot; first-committer-wins via SIREAD predicate locks |

::: details How SSI detects write skew
SSI uses non-blocking **SIREAD predicate locks** to track which tuples each transaction has read. When Postgres detects an **rw-conflict cycle** (T1 reads data that T2 wrote, and T2 reads data that T1 wrote), it aborts one of the transactions (SQLSTATE `40001`). This prevents write skew without the performance cost of strict 2PL.
:::

Deadlocks are detected automatically and resolved by aborting one transaction.

## Takeaways for OrionDB

::: note
These are initial design hypotheses. See [03-vdbms-overview](../../03-vdbms-overview/index) for validation against existing systems.
:::

- **Inline MVCC + VACUUM fights vector indexes:**
  - Index tuples have no `t_xmin`/`t_xmax` -> ANN candidates still need VM/heap visibility checks.
  - Updating an embedding touches the indexed column -> HOT cannot apply -> full index churn.
  - Deleting nodes in-place inside an HNSW graph risks severing neighbor paths and degrading recall.
- **OrionDB direction: immutable segments + tombstone bitsets.**
  - Replace per-tuple MVCC + VACUUM with O(1) soft deletes filtered during search.
  - Reclaim space via background segment compaction + atomic swap.
  - Similar to VACUUM FULL but with zero exclusive lock downtime.
