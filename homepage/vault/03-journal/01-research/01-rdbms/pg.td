---
_label: "PostgreSQL"
---

This section is about one of a RDBMS, which is PostgreSQL. The reason for choosing PostgreSQL to research about is that it is one of the most popular relational database management system and its extension, pgvector, adds vector storage and similarity search directly inside a Postgres database. By studying about Postgres and pgvector, we can have a first light about vector database: why and when should we move from using a relational database and its extension to a dedicated-vector database.

Content of this section includes:

1. How Postgres manages data under the hood?
2. The process of transaction execution
3. How Postgres ensures ACID?
4. How pgvector saves vectors, conducts vector search and what are the advantages and disadvantages of using pgvector

**Note:** This study is not a thorough instruction about PostgreSQL, we would just learn about important aspects that will assist us to implement a vector database.

## Data Management

In Postgres, a database corresponds to a folder in physical disk and related data is save as files in the folder. Some of them are:

- Heap files: representing tables of database.
- TOAST tables and indexes: used to store large column values that outgrow standard 8KB pages of heap files.
- Index files
- System catalogs: metadata tables specific to the database.
- Free Space Map: tracking free bytes per 8KB page for tables and indexes.
- Visibility Map
- ...

There is an important type of files, called Write-Ahead Log (WAL) files that sit in higher-level compared to database folder and they record changes for entire Postgres.

For the purpose of this study, we will focus only on heap files.

### Heap files

On disk, every table is represented by a heap file (split into 1GB segments if the table grows large). Postgres divides each heap file into 8KB blocks **(pages)** and uses a **slotted-page architecture** to manage data inside each block:

- Page header: a fixed 24-byte chunk to store metadata of the block.
- Line pointers: an array of offsets pointing to exact byte location of each tuple on the page.
- Free space: unallocated space between the line pointers and tuples.
- Tuples (Rows): the actual row data, each tuple begins with a 23-byte `HeapTupleHeaderData` containing `t_xmin` (Transaction ID that inserted this tuple), `t_xmax` (Transaction ID that deleted or updated this tuple, $0$ if still alive), `t_ctid` (the physical pointer of this row) and `t_infomask`.

## Transaction Execution Process

For a transaction, Postgres executes it through 3 stages:

### Lazy XID Allocation

Each transaction in Postgres is assigned to a `XID` for identification. However, most database transactions are read-only, so assigning a full 32-bit `XID` for each of them will burn the possible number of `XID`. Moreover, an `XID` is cluster-wide, meaning that assigning it requires a backend to have an exclusive lock to increment the counter and register the `XID`, that creates a global bottleneck. Therefore, at the `BEGIN` of the execution, Postgres assigns a lightweight virtual XID (`vxid`) for the transaction and if the transaction performs any operation that writes an `XID` onto a heap page, it is promoted from a `vxid` to a real 32-bit `XID`.

### Statement Execution

Every statement in a transaction goes through 3 steps:

1. **Lock**: There are many types of lock and it bases on the action of the statement. If the statement just read, the lock is acquired and released before and after the statement execution. However, for writing statement, the lock is retained until the whole transaction is done.
2. **Snapshot acquisition**: Postgres takes a snapshot for the current state of the database, it includes: `xmin` (the oldest active `XID`, older one is already finished), `xmax` (the first unassigned `XID`) and `xip_list` (`XID`s currently `IN_PROGRESS` between the min and max `XID`).
3. **Execution**: Postgres finds and loads necessary 8KD pages into shared buffer. While reading statement doesn't change anything in pages, Postgres applies the changes directly to pages for writing statement, writes a WAL record, adds it into WAL Buffer and mark the buffer dirty (at this point, the chagnes are still invisible to other transactions).

::: note
Actually, a new snapshot is taken per statement just for **Read Committed** (which is default) while under **Repeated Read**, one snapshot is held for the entire transaction.
:::

### Ending

There are 2 types of ending for a transaction execution and each will do different things:

- For a successful execution, Postgres writes commit record to WAL Buffer and flush WAL Buffer back to physical disk and after that, the transaction is durable. Finally, Postgres flips the 2-bit status `pg_xact` to `COMMITTED` and releases the transaction's locks and replies.
- In the event of failure, Postgres writes an abort record to WAL, marks the `XID` as `ABORTED`, then releases all locks.

## ACID Compliance

Postgres ensures ACID properties through many mechanisms rather than relying on a single feature:

- **Atomicity**: Postgres achieves atomicity through MVCC Visibility and Commit Log (`pg_xact`). During running, transaction changes are written to heap pages tagged with its `XID`, which is marked `IN_PROGRESS` in `pg_xact` and the changes are invisible to other transactions. After Postgres flushes the `COMMIT` WAL record and flips the 2-bit status to `COMMITTED`, all tuple written by that XID becomes visible simultaneously. In contrast, all tuples created by the XID marked `ABORTED` are ignored and will be cleaned by `VACUUM` later.
- **Consistency**: Postgres enforces consistency at the logical layer before a transaction is allowed to commit.
- **Isolation**: To ensure readers never block writers (and vice versa), Postgres uses snapshot to prevent a transaction from reading a dirty page of another transaction. In addition, to prevent lost updates when two transaction try to modify the same row, the second writer must wait until the first one finishes.
- **Durability**: Postgres forces the WAL Buffer flushing to physical disk before returning `COMMIT` to the client. Also, Postgres logs the changes of a page into WAL to protect against torn pages (writing to a WAL is generally quicker than writing directly to data page on disk).

## pgvector

**pgvector** is a PostgreSQL extension that enables it to store high-dimensional embeddings and execute vector similarity search inside a relational database. Rather than introducing a separate vector storage, pgvector leverage existing Postgres's mechanisms.

With application already using Postgres, pgvector brings a direct vector support for relational ecosystem. It immediately inherit from traditional Postgres: ACID transactions, MVCC, embedding combined with standard SQL queries and any standard Postgres deployment.

### How pgvector manages and searches vectors

1. **Vector storage**: Logically, a vector is stored as an ordinary column value using custom `varlena` C struct. However, with 2KB constraint, Postgres saves small vectors directly inside tuples on the heap pages, while vectors exceeding 2KB are automatically offloaded to a TOAST table, leaving a TOAST pointer inside the heap tuple.
2. **Vector search**: Because vector elements are stored contiguously in memory, pgvector’s C distance functions leverage CPU SIMD and FMA instructions to compute dot products and squared differences. Then, it finds nearest neighbours through Exact Search or Approximately Nearest Neighbor (ANN) Search.

### Limitation of pgvector

While pgvector comfortably handles small-to-medium workloads, its design creates a bottleneck at massive scale:

- Semantic neighbours are scattered on disk. And in ANN search, traversal performs random hops across graph neighbours and requires index to stay in RAM for low latency but once the index outgrows a single server's memory, random 8KB disk reads cause latency to spike sharpyly.
- PostgreSQL is fundamentally single-node for writes and index management. Scaling requires expensive vertical hardware.
- Vectors are stored twice (heap/TOAST and index), making situation with high-throughput updates and deletes generate massive WAL traffic and `VACCUM` must frequently reclaim.