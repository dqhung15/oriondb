---
_label: "Transaction Execution"
_icon: icon.rotate
---

This page explains how PostgreSQL executes a transaction from start to finish: how it assigns transaction IDs, how it handles the finite 32-bit ID space without running out, and what actually happens at commit and abort. These mechanics determine the overhead a general-purpose transaction system imposes and what a vector database can safely skip.

With the query pipeline in place, the next question is how Postgres ensures that a group of reads and writes either all succeed or all fail.

A **transaction** groups reads and writes into a single atomic unit. Either explicit (`BEGIN; ... COMMIT;`) or implicit (autocommit: each statement is its own transaction).

The transaction manager executes every transaction in 3 stages:

![PostgreSQL transaction execution lifecycle](./_assets/mvcc-tx-lifecycle.svg)

## 1. Lazy XID allocation

Every transaction needs an identifier so Postgres can track which tuples it created or deleted. The simplest approach would be to assign a unique `txid` at `BEGIN`. But that creates two problems:

- **Wraparound pressure.** Postgres uses a 32-bit `txid`, which holds ~4.2B values. Assigning one to every transaction (including read-only ones) burns through that budget quickly.
- **Contention.** The `txid` counter is cluster-wide. Incrementing it on every `BEGIN` creates a global lock bottleneck under high concurrency.

Postgres solves this with lazy allocation:

- At `BEGIN`: Postgres assigns a lightweight local **virtual XID (`vxid`)**. This is cheap and local to the backend process.
- On first write: the `vxid` is promoted to a real 32-bit **`txid`** by incrementing the global counter.

Since most transactions are read-only (e.g., SELECT queries), they never consume a real `txid` at all.

### Circular `txid` & the wraparound problem

Lazy allocation reduces how fast txids are consumed, but it doesn't eliminate the fundamental constraint: a 32-bit integer eventually runs out. Postgres addresses this by making the txid space circular.

A 32-bit `txid` holds ~4.2B values. Rather than treating this as a linear range that eventually runs out, Postgres treats it as a **circle**. From any given `txid`, the previous ~2.1B IDs are considered "past" (visible), and the next ~2.1B are considered "future" (invisible).

![32-bit circular transaction ID space and wraparound](./_assets/txid-circle.svg)

Three `txid` values are reserved and never assigned to real transactions:

| `txid` | Name | Role |
| --- | --- | --- |
| `0` | Invalid | Default `t_xmax` for live tuples (meaning "not deleted") |
| `1` | Bootstrap | Used only during cluster initialization (`initdb`) |
| `2` | **Frozen** | Permanently in the past, older than every `txid` |

**The problem.** The circular design means that "past" and "future" are relative to the current `txid`. If a tuple was inserted at `txid = 4` and then ~2.1B transactions elapse, `txid = 4` crosses into the "future" half of the circle. From that point on, every transaction sees it as invisible, and the tuple silently vanishes from query results, even though it was never deleted.

**Postgres's solution: freezing.** `VACUUM` periodically scans for old live tuples and rewrites their `t_xmin` to `2` (the Frozen ID). Since Frozen is defined as permanently older than every `txid`, these tuples remain visible forever regardless of where the current `txid` is on the circle. This prevents the wraparound hazard, but at the cost of regular `VACUUM` freeze scans across the entire database.

## 2. Statement execution

Each statement goes through: **lock -> snapshot -> execute**.

- **Lock**: read locks do not block writers. Write locks are held until transaction end. Page-level pins are released immediately.
- **Snapshot**: captures active transactions as `xmin:xmax:xip_list`.
  - `READ COMMITTED`: fresh snapshot per statement.
  - `REPEATABLE READ` / `SERIALIZABLE`: one snapshot for the whole transaction.
- **Execute**:
  - Reads: load 8 KB pages, filter tuples via **MVCC** visibility rules.
  - `INSERT`: writes a new tuple with `t_xmin = current_txid` and `t_xmax = 0`.
  - `DELETE`: logical only - sets `t_xmax = current_txid` on the existing tuple.
  - `UPDATE`: logical delete of old version plus insert of a new version.
  - All writes append an **XLOG record** to the WAL buffer and mark the page dirty.

![Inline MVCC update](./_assets/mvcc-inline-update.svg)

## 3. Commit & Abort

After all statements have executed, the transaction needs to be finalized. The key insight is that commit is expensive (requires an `fsync` to guarantee durability), while abort is essentially free (dead tuples are just left behind for `VACUUM` to clean up later).

```mermaid
flowchart LR
  subgraph commit ["Commit"]
    C1["Append COMMIT\nXLOG record"] --> C2["fsync WAL\nto disk"]
    C2 --> C3["Flip 2 bits in\nCommit Log"]
    C3 --> C4["Release locks"]
  end

  subgraph abort ["Abort"]
    A1["Flip 2 bits in\nCommit Log"] --> A2["Release locks"]
  end
```

| Outcome | Steps | Cost |
| --- | --- | --- |
| **Commit** | Append COMMIT XLOG -> `fsync` WAL -> flip 2 bits in Commit Log (`pg_xact`) to COMMITTED -> release locks | Sequential WAL `fsync` (the most expensive step, but sequential I/O is fast compared to random page writes) |
| **Abort** | Write abort XLOG -> flip 2 bits to ABORTED -> release locks | O(1): no need to undo any changes. Old tuple versions are simply left in place, invisible to other transactions via MVCC. `VACUUM` reclaims the space later. |

The reason commit is cheap despite the `fsync` is that WAL writes are sequential appends to a single file, not random writes scattered across data pages. This is the core benefit of WAL: trading random I/O at commit time for sequential I/O.

Abort is O(1) because:

- Postgres never modifies data in place. Old tuple versions written during the transaction are already on disk.
- Those tuples carry a Creator ID (`t_xmin`) equal to the aborted txid.
- Once the Commit Log (`pg_xact`) marks that txid as `ABORTED`, no future transaction will ever see those tuples.
- No rollback work is needed. `VACUUM` cleans up the dead tuples later.

## Takeaways for VDBMS design

::: note
These are initial design hypotheses. See [03-vdbms-overview](../../../03-vdbms/index) for validation against existing systems.
:::

- **Use 64-bit IDs from day one.** Eliminates wraparound hazards and freeze scans entirely.
- **Skip multi-statement SQL transaction machinery.** Vector workloads (upserts, deletes, top-k queries) fit single-operation or batch atomic mutations logged directly to WAL, closer to HBase than multi-table SQL transactions.

::: warning Open question
What minimal transaction guarantees does a dedicated VDBMS actually need? Inserting a vector and its metadata atomically, or updating an embedding and deleting the old one, are inherently multi-step. This needs more thought. See [03-vdbms-overview](../../../03-vdbms/index).
:::
