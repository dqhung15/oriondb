---
_label: "Concurrency Control Subsystem"
_icon: icon.layers
---

This page explains how PostgreSQL lets multiple transactions run at the same time without corrupting each other's view of the data. It covers **MVCC**, the data structures that support it, how tuple visibility is determined, and why this design creates specific challenges for vector index maintenance.

The previous section showed how a single transaction executes. The next question is what happens when multiple transactions run at the same time.

Concurrency control guarantees **Atomicity** and **Isolation** under concurrent reads and writes.

## Core idea of MVCC

::: warning Problem
In classic **strict 2PL** (two-phase locking), writers block readers and readers block writers. Under high concurrency, this creates severe contention: a long-running read can block all writes to a table, and vice versa.
:::

Postgres solves this with **MVCC (Multi-Version Concurrency Control)**:

- Every write creates a **new tuple version** while retaining the old one.
- **Readers never block writers, and writers never block readers.** Each transaction sees a consistent snapshot of the database.
- **Inline storage** (unlike Oracle/InnoDB rollback segments): all versions live directly inside heap pages.
  - Pro: **O(1) rollback** and **REDO-only** crash recovery (no UNDO log needed).
  - Con: **dead tuples accumulate** on disk, requiring background `VACUUM` to reclaim space.

## Data structures MVCC relies on

![How PostgreSQL MVCC works: core data structures](./_assets/mvcc-components.svg)

### 1. Tuple headers & hint bits

The first piece of MVCC metadata lives directly on each tuple. This is where Postgres records who created and deleted a row.

Every heap tuple has a 23-byte header (`HeapTupleHeaderData`):

- **Creator ID** (`t_xmin`): the txid that inserted this tuple.
- **Deleter ID** (`t_xmax`): the txid that deleted or updated this tuple (`0` if still alive).
- **Command ID** (`t_cid`): ordering within a single transaction.
- **Chain pointer** (`t_ctid`): points to the next version of this tuple (self-referencing if this is the latest version).
- **Status flags** (`t_infomask`): includes **hint bits** for caching commit/abort status.

::: warning Problem
To determine if a tuple is visible, Postgres needs to know whether the Creator ID (`t_xmin`) and Deleter ID (`t_xmax`) have committed or aborted. Checking the Commit Log (`pg_xact`) on every tuple scan would bottleneck shared memory.
:::

The solution is **hint bits** in the Status flags (`t_infomask`). The first reader to verify a tuple's commit/abort status caches it directly in the tuple header. Future reads skip the Commit Log (`pg_xact`) entirely.

A subtle side effect: a `SELECT` can dirty a page just by setting hint bits.

### 2. Commit Log (`pg_xact` / CLOG)

Tuple headers tell us *which* transaction created or deleted a row, but not *whether* that transaction committed. That information lives in the Commit Log:

- Maintained as an in-memory array, flushed to 256 KB files on checkpoint.
- **2 bits per transaction**: `IN_PROGRESS`, `COMMITTED`, `ABORTED`, or `SUB_COMMITTED`.
- Flipping 2 bits to `COMMITTED` makes all writes of that transaction **visible atomically**. This is the actual moment a transaction "takes effect" for all other transactions.

### 3. Transaction Snapshot

Knowing whether a transaction committed is not enough. We also need to know whether it committed *before or after* we started looking. The snapshot captures this:

- Each transaction (or statement, depending on isolation level) records which transactions are active at that moment.
- Represented as `xmin:xmax:xip_list`:

![Transaction snapshot: xmin, xmax, and xip_list regions](../_assets/snapshot-xid-space.svg)

- **`xmin`**: oldest still-active `txid`. Every `txid` below this has finished.
- **`xmax`**: first unassigned `txid`. Every `txid` at or above this has not started yet.
- **`xip_list`**: active `txid`s in the range between `xmin` and `xmax`.

Any `txid` active in the snapshot is treated as `IN_PROGRESS` even if it commits right after the snapshot was taken. This is what gives transactions a consistent view of the database.

### 4. Free Space Map (`_fsm`) & Visibility Map (`_vm`)

MVCC creates new tuple versions on every write. Two auxiliary structures help manage the resulting space and visibility:

- **FSM** (`_fsm`): locates pages with enough free space for new tuple versions. Without this, Postgres would have to scan pages sequentially to find room.
- **VM** (`_vm`): stores 2 bits per heap page:
  - **All-visible**: lets **index-only scans** skip heap fetches and lets `VACUUM` skip clean pages.
  - **All-frozen**: lets freeze scans skip pages whose tuples are already frozen.

### 5. VACUUM, Freezing & HOT

The data structures above let Postgres decide what's visible, but they don't clean up after themselves. Every update or delete leaves a dead tuple version behind on the heap page.

::: warning Problem
Dead tuples accumulate on disk over time, causing **table bloat** (wasted space that never shrinks). On top of that, old tuples need their Creator ID (`t_xmin`) frozen before the 32-bit txid wraps around (see [Transaction Execution](./03-transaction-execution#circular-txid--the-wraparound-problem)).
:::

Postgres provides three mechanisms to manage this:

| Mechanism | Lock | What it does |
| --- | --- | --- |
| **Concurrent VACUUM** | Non-blocking | Removes dead tuples, updates FSM/VM, freezes old `t_xmin`. Does not shrink file size. |
| **VACUUM FULL** | Exclusive (blocks everything) | Rewrites whole table + rebuilds indexes. Needs ~2x disk space temporarily. |
| **HOT** | None (inline) | If no indexed column changed and new tuple fits on same page -> skips index writes. |

::: details autovacuum tuning
`autovacuum` triggers when dead tuples exceed `50 + 0.2 * reltuples`. On a 100M-row table, that means **20M dead tuples** before it runs. Large tables need per-table tuning of `autovacuum_vacuum_scale_factor`.
:::

## Visibility intuition

With all the data structures in place, the visibility check boils down to two questions:

```mermaid
flowchart TD
  start["Is this tuple visible?"] --> q1{"Was it created\nbefore my snapshot?"}
  q1 -->|"t_xmin = my txid"| yes1["Yes"]
  q1 -->|"t_xmin committed\n& not in xip_list"| yes1
  q1 -->|"t_xmin = Frozen (2)"| yes1
  q1 -->|otherwise| no["Not visible"]

  yes1 --> q2{"Is it still alive?"}
  q2 -->|"t_xmax = 0\n(never deleted)"| visible["Visible"]
  q2 -->|"t_xmax aborted"| visible
  q2 -->|"t_xmax in-progress\n(another tx)"| visible
  q2 -->|"t_xmax committed\nafter my snapshot"| visible
  q2 -->|"t_xmax committed\nbefore my snapshot"| no2["Not visible\n(deleted)"]
```

1. **Was this tuple created before my snapshot?**
   - `t_xmin` is my own txid (I created it).
   - `t_xmin` is committed and not in my snapshot's active list.
   - `t_xmin` is Frozen (always visible).
2. **Is this tuple still alive (not deleted before my snapshot)?**
   - `t_xmax` is `0` (never deleted).
   - `t_xmax` is aborted (delete was rolled back).
   - `t_xmax` is in-progress by another transaction.
   - `t_xmax` committed after my snapshot was taken.

## Isolation levels

Different applications need different guarantees about what concurrent transactions can see. Postgres offers three levels, each controlling when snapshots are taken and how conflicts are resolved.

(`READ UNCOMMITTED` behaves like `READ COMMITTED` in Postgres because MVCC never allows dirty reads.)

| Level | Non-Repeatable Read | Phantom | Write Skew | Conflict rule |
| --- | --- | --- | --- | --- |
| **READ COMMITTED** (default) | Possible | Possible | Possible | Fresh snapshot per statement; waits on concurrent writer, re-evaluates WHERE |
| **REPEATABLE READ** (SI) | No | No | Possible | One snapshot for the whole transaction; **first-updater-wins** (aborts if another transaction updated the same row) |
| **SERIALIZABLE** (SSI) | No | No | No | One snapshot for the whole transaction; **first-committer-wins** via SIREAD predicate locks |

::: details How SSI detects write skew
**Write skew** happens when two transactions each read data the other will modify, and both commit. For example: T1 reads row A and writes row B, while T2 reads row B and writes row A. Neither transaction sees the other's write, so both commit based on stale data.

SSI uses non-blocking **SIREAD predicate locks** to track which tuples each transaction has read. When Postgres detects an **rw-conflict cycle** (T1 reads what T2 wrote, and T2 reads what T1 wrote), it aborts one of the transactions (SQLSTATE `40001`). This prevents write skew without the performance cost of strict 2PL, at the cost of occasional false-positive aborts.
:::

Deadlocks (where two transactions wait on each other's locks) are detected automatically and resolved by aborting one transaction.

## Takeaways for VDBMS design

::: note
These are initial design hypotheses. See [03-vdbms-overview](../../../03-vdbms/index) for validation against existing systems.
:::

- **Inline MVCC + VACUUM fights vector indexes:**
  - Index tuples have no `t_xmin`/`t_xmax` -> ANN candidates still need VM/heap visibility checks.
  - Updating an embedding touches the indexed column -> HOT cannot apply -> full index churn.
  - Deleting nodes in-place inside an HNSW graph risks severing neighbor paths and degrading recall.
- **VDBMS approach: immutable segments + tombstone bitsets.**
  - Replace per-tuple MVCC + VACUUM with O(1) soft deletes filtered during search.
  - Reclaim space via background segment compaction + atomic swap.
  - Similar to VACUUM FULL but with zero exclusive lock downtime.
