---
_label: "PostgreSQL"
_icon: icon.database
---

This section studies **PostgreSQL**, one of the most popular relational DBMSs, alongside its vector extension **pgvector**.

Why PostgreSQL?

- Battle-tested reference for storage, query processing, transactions, concurrency control, and crash recovery.
- `pgvector` adds vector storage and similarity search directly inside Postgres.
- Gives us a first-principles answer to two questions:
  - Which RDBMS internals are worth borrowing for a dedicated vector database?
  - Why and when should you move from an RDBMS extension to a purpose-built VDBMS?

## Roadmap

Sections are ordered bottom-up: from physical storage, through the layers built on top, to pgvector as the bridge to vector search.

| # | Section | Core Focus |
| --- | --- | --- |
| 1 | Physical Organization | `$PGDATA`, OIDs, heap files, 8 KB slotted pages, TOAST, buffer pool |
| 2 | Query Processing | `Parser -> Analyzer -> Rewriter -> Planner -> Executor`, cost model, scans & joins |
| 3 | Transaction Execution | Lazy `vxid -> txid`, 32-bit circular `txid` & Frozen ID, commit/abort flow |
| 4 | Concurrency Control | Inline MVCC data structures, `VACUUM`, HOT, isolation levels (SI/SSI), locks |
| 5 | Recovery | Steal/no-force, WAL segments, Full-Page Writes, checkpoints, REDO-only recovery |
| 6 | pgvector | Vector storage & SIMD/ANN search, scaling bottlenecks, VDBMS design direction |

::: note
This study is not a full PostgreSQL manual. It focuses strictly on the internals and tradeoffs that help us design and implement a vector database.
:::

[[[directory-index]]]

## References

- Hironobu Suzuki, [*The Internals of PostgreSQL*](https://www.interdb.jp/pg/)
- [PostgreSQL Documentation](https://www.postgresql.org/docs/current/)
- [pgvector](https://github.com/pgvector/pgvector)
