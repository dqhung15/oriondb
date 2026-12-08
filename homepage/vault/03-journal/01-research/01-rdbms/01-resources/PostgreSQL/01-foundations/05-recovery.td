---
_label: "Recovery Subsystem"
_icon: icon.shield
---

This page explains how PostgreSQL survives crashes and power loss using **Write-Ahead Logging (WAL)**, **Full-Page Writes**, and **checkpoints**. Understanding this recovery model clarifies both what a vector database can borrow directly and what overhead it can drop.

Recovery protects **Atomicity** and **Durability** against crashes and power loss.

The previous sections covered how Postgres stores data, processes queries, executes transactions, and manages concurrent access. This section addresses what happens when things go wrong: crashes and power loss.

The recovery strategy starts from a fundamental design choice about when dirty pages reach disk.

## Buffer policy: steal / no-force

Postgres uses a **steal / no-force** buffer policy:

- **Steal**: dirty pages from uncommitted transactions *can* be flushed to disk before commit. This frees buffer pool slots under memory pressure.
- **No-force**: data pages are *not* forced to disk on commit. Fsyncing random 8 KB pages on every commit would destroy write throughput.

::: warning Problem
With steal, uncommitted data can reach disk (crash -> partial writes visible). With no-force, committed data may not be on disk yet (crash -> committed writes lost).
:::

The solution: **Write-Ahead Logging (WAL)** turns commit durability into fast sequential appends, solving both problems at once.

![Steal / No-Force buffer policy and how WAL addresses both](../_assets/buffer-policy.svg)

## WAL structure

**WAL** is the mechanism that makes steal/no-force work. Two rules govern it: (1) log every page modification before the dirty page can be written to disk, and (2) fsync the WAL buffer before COMMIT returns.

![PostgreSQL WAL hierarchy](./_assets/wal-structure.svg)

| Layer | Size | Role |
| --- | --- | --- |
| Logical log | 16 EB virtual | Each record gets a unique 64-bit **LSN** |
| WAL segment | 16 MB files | Stored in `pg_wal/` |
| XLOG record | Variable | Contains txid, resource manager info, and either a backup block or delta |

## Full-Page Writes

WAL alone is not enough.

::: warning Problem
Postgres writes **8 KB pages**, but OS/disks write **512 B or 4 KB sectors**. A power cut mid-flush can leave a **torn page** (half old data, half new). Delta WAL records assume a consistent base page, so they cannot be safely replayed on a torn page.
:::

The fix: on the **first modification** to any page after a checkpoint, Postgres logs the **entire 8 KB page** (a "full-page image" or "backup block") into WAL. Later changes to the same page (before the next checkpoint) log only small deltas.

## Checkpoints

WAL grows unboundedly, and replaying from the beginning would be too slow. Checkpoints bound the replay window.

- Triggered by timeout (default 300s), WAL size limit (default 1 GB), shutdown, or manual `CHECKPOINT` command.
- The checkpointer saves the current WAL position as the **REDO point**, flushes all dirty pages to disk, and records the latest checkpoint **LSN** (Log Sequence Number) in `pg_control`.

## REDO-only crash recovery

With WAL, Full-Page Writes, and checkpoints in place, recovery becomes straightforward: replay from the last checkpoint.

![WAL write path](./_assets/wal-write-path.svg)

![Crash recovery](./_assets/wal-recovery.svg)

- **No UNDO log needed**: MVCC combined with the Commit Log (`pg_xact`) already hides uncommitted tuples after REDO. Any tuple whose `t_xmin` is not marked `COMMITTED` in `pg_xact` is simply invisible to all readers.

## Takeaways for VDBMS design

::: note
These are initial design hypotheses. See [03-vdbms-overview](../../../03-vdbms/index) for validation against existing systems.
:::

- **Borrow WAL + checkpoints.**
  - HNSW graphs live in RAM and are expensive to rebuild from scratch.
  - Sequential WAL gives fast durability; periodic checkpoints bound restart replay time and allow WAL truncation.
- **Drop Full-Page Writes.**
  - Logging 8 KB page images causes massive post-checkpoint WAL spikes.
  - A dedicated VDBMS can log logical operations (`UPSERT(id, vector, payload)`, `DELETE(id)`) paired with immutable segment writes + atomic rename on checkpoint.
  - No torn pages, no FPI overhead.

::: warning Open question
Postgres's "no UNDO" property relies on MVCC hiding uncommitted tuples via the Commit Log (`pg_xact`). A VDBMS design using immutable segments + tombstone bitsets is fundamentally different.

- What happens to in-flight writes during a crash?
- Without `pg_xact` and MVCC visibility, how do we distinguish committed from uncommitted data after recovery?

This needs to be resolved alongside the transaction guarantees question. See [03-vdbms-overview](../../../03-vdbms/index).
:::
