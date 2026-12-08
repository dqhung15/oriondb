---
_label: "Transaction Execution"
---

With the query pipeline in place, the next question is how Postgres ensures that a group of reads and writes either all succeed or all fail.

A **transaction** groups reads and writes into a single atomic unit. Either explicit (`BEGIN; ... COMMIT;`) or implicit (autocommit: each statement is its own transaction).

The transaction manager executes every transaction in 3 stages:

![PostgreSQL transaction execution lifecycle](./_assets/mvcc-tx-lifecycle.svg)

## 1. Lazy XID allocation

Most transactions are read-only. Assigning a real 32-bit `txid` at `BEGIN` would burn through the wraparound budget and create a global lock bottleneck.

- At `BEGIN`: Postgres assigns a lightweight local **virtual XID (`vxid`)**.
- On first write: promoted to a real 32-bit **`txid`**.

### Circular `txid` & the wraparound problem

A 32-bit `txid` holds ~4.2B values. Postgres treats it as a **circle**: the previous ~2.1B IDs are "past" (visible), the next ~2.1B are "future" (invisible).

![32-bit circular transaction ID space and wraparound](./_assets/txid-circle.svg)

| `txid` | Name | Role |
| --- | --- | --- |
| `0` | Invalid | Default `t_xmax` for live tuples |
| `1` | Bootstrap | Cluster initialization only |
| `2` | **Frozen** | Permanently in the past, older than every `txid` |

The Frozen ID exists because if a tuple sits untouched for > 2.1B transactions, its `txid` crosses into the "future" half and vanishes. `VACUUM` prevents this by freezing old tuples (`t_xmin -> 2`).

## 2. Statement execution

Each statement goes through: **lock -> snapshot -> execute**.

- **Lock**: read locks don't block writers. Write locks held until transaction ends. Page-level pins released immediately.
- **Snapshot**: captures active transactions as `xmin:xmax:xip_list`.
  - `READ COMMITTED`: fresh snapshot per statement.
  - `REPEATABLE READ` / `SERIALIZABLE`: one snapshot for the whole transaction.
- **Execute**:
  - Reads: load 8 KB pages, filter tuples via MVCC visibility.
  - `INSERT`: new tuple with `t_xmin = current_txid`, `t_xmax = 0`.
  - `DELETE`: logical only, sets `t_xmax = current_txid`.
  - `UPDATE`: logical delete of old + insert of new version.
  - All writes append an XLOG record to the WAL buffer and mark the page dirty.

![Inline MVCC update](./_assets/mvcc-inline-update.svg)

## 3. Commit & Abort

| Outcome | Steps | Cost |
| --- | --- | --- |
| **Commit** | Append COMMIT XLOG -> `fsync` WAL -> flip 2 bits in `pg_xact` to COMMITTED -> release locks | Sequential WAL `fsync` |
| **Abort** | Write abort XLOG -> flip 2 bits to ABORTED -> release locks | O(1), dead tuples cleaned later by `VACUUM` |

## Takeaways for OrionDB

::: note
These are initial design hypotheses. See [03-vdbms-overview](../../03-vdbms-overview/index) for validation against existing systems.
:::

- **Use 64-bit IDs from day one.** Eliminates wraparound hazards and freeze scans entirely.
- **Skip multi-statement SQL transaction machinery.** Vector workloads (upserts, deletes, top-k queries) fit single-operation or batch atomic mutations logged directly to WAL, closer to HBase than multi-table SQL transactions.

::: note Open question
What minimal transaction guarantees does OrionDB actually need? Inserting a vector and its metadata atomically, or updating an embedding and deleting the old one, are inherently multi-step. This needs more thought. See [03-vdbms-overview](../../03-vdbms-overview/index).
:::
