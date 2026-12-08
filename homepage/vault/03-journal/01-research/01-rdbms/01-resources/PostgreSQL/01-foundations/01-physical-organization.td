---
_label: "Physical Organization"
_icon: icon.server
---

This page explains how PostgreSQL stores data on disk: from the top-level directory structure down to individual 8 KB pages, tuple headers, and the buffer pool. Understanding this layout is the foundation for reasoning about performance, storage overhead, and why general-purpose designs like TOAST and slotted pages are poor fits for fixed-size vector data.

Before looking at how Postgres processes queries or manages transactions, we need to understand how data is physically laid out on disk. Everything starts from a directory.

## Database cluster & directory layout

- A **database cluster** is a collection of databases managed by a single Postgres server on a single host (not a distributed cluster).
- Everything lives inside one directory: `$PGDATA`.
- Every database object gets an **OID** (Object Identifier, unsigned 4-byte integer), tracked in system catalogs (`pg_database`, `pg_class`).

![Physical layout of a PostgreSQL database cluster](./_assets/pgdata-layout.svg)

| Path | Role |
| --- | --- |
| `base/<db_oid>/` | Per-database heap files, indexes, TOAST tables, system catalogs |
| `global/` | Cluster-wide data (`pg_database`, `pg_control`) |
| `pg_wal/` | 16 MB WAL segment files for the entire cluster |
| `pg_xact/` | Commit Log: 256 KB files, 2 bits per transaction status |
| `pg_tblspc/` | Symlinks to tablespace directories outside `$PGDATA` |

### Relation files & forks

Inside each database directory, every table and index maps to actual files on disk. Understanding this mapping is important because it explains how Postgres locates data and why certain operations (like `TRUNCATE`) cause file renames.

- Each table or index is named by its **`relfilenode`** (initially equal to its OID, changes on `TRUNCATE`, `REINDEX`, etc.).
- Files exceeding 1 GB split into numbered segments (`.1`, `.2`, ...) for filesystem portability.
- Each relation has 3 **forks**:
  - **Fork 0**: main data file (heap or index).
  - **Fork 1 (`_fsm`)**: **Free Space Map**, tracks free bytes per page.
  - **Fork 2 (`_vm`)**: **Visibility Map**, marks pages as all-visible or all-frozen (tables only).

## Heap files & 8 KB slotted pages

Now that we know where files live, the next question is how data is organized inside them.

Every data file is divided into fixed **8 KB pages**, numbered from 0. Each heap page uses a **slotted-page layout**:

![PostgreSQL 8 KB slotted heap page and tuple layout](./_assets/slotted-page.svg)

| Region | Size | Purpose |
| --- | --- | --- |
| `PageHeaderData` | 24 B | LSN, checksum, pointers to free space boundaries |
| Line pointers | 4 B each | Array pointing to tuple byte offsets |
| Free space | Variable | Gap between line pointers and tuples |
| Heap tuples | Variable | 23 B header + NULL bitmap + row data |
| Special space | Variable | Empty on heap pages; index metadata on index pages |

Since tuples are variable-length, Postgres can't have indexes point directly to byte offsets within a page. If a tuple moves or changes size (e.g., during compaction), every index entry would break.

::: warning Problem
Moving or compacting tuples would invalidate all index entries that reference them by physical byte position.
:::

To solve this, tuples are addressed by a **TID** `(block, offset)` where `offset` indexes into the **line pointer array**, not a raw byte position. When `VACUUM` compacts or moves tuples within a page, it only updates the 4-byte line pointers. Index entries still point to the same `(block, offset)` and remain valid.

The tradeoff is per-tuple overhead: 4 bytes for the line pointer and 23 bytes for the tuple header (which also carries MVCC fields like `t_xmin` and `t_xmax`). For variable-length SQL rows, this is a reasonable cost. For fixed-size data like vectors, the overhead adds up without much benefit.

## TOAST (Oversized-Attribute Storage)

A single tuple cannot span multiple 8 KB pages. This simplifies buffer management and crash recovery since each page is a self-contained unit.

::: warning Problem
Real-world data regularly exceeds 8 KB per row (text fields, JSON documents, binary blobs). Without a mechanism for large values, Postgres would reject any row that doesn't fit in a single page.
:::

Postgres solves this with TOAST:

- When the whole tuple exceeds **~2 KB** (`TOAST_TUPLE_THRESHOLD`, roughly 1/4 of a page), large column values are compressed and/or sliced into ~2,000-byte chunks.
- The chunks are stored in an auxiliary **TOAST table**, and an 18-byte pointer is left in the heap tuple.
- This is fully transparent to the application.
- Each column value is limited to 1 GB.

The tradeoff: each TOAST read requires following the pointer to a separate table, adding random I/O. For data that is frequently read in full (like vector embeddings), this indirection becomes a bottleneck.

::: details TOAST strategies
| Strategy | Compression | Out-of-line | Notes |
| --- | --- | --- | --- |
| `EXTENDED` | Yes | Yes | Default for most `varlena` types |
| `EXTERNAL` | No | Yes | Faster substring access on large uncompressed data |
| `MAIN` | Yes | Only if still > 2 KB | Keeps data inline when possible |
| `PLAIN` | No | No | Fixed-size types only |
:::

## Process model & buffer pool

With the on-disk layout in place, the remaining question is how Postgres mediates access to these pages at runtime.

::: warning Problem
Reading 8 KB pages directly from disk on every query would be far too slow. The caching layer must also handle concurrent access from many client connections without becoming a bottleneck.
:::

Postgres uses a **multi-process model** with a **shared buffer pool**:

- **1 backend process per client** TCP connection.
- **Background processes** handle maintenance: `bgwriter`, `checkpointer`, `walwriter`, `autovacuum`.
- The **Buffer Manager** (configured via `shared_buffers`) mediates all disk I/O in 3 layers:

```mermaid
flowchart LR
  Req["Backend requests BufferTag"] --> BT["Buffer Table (128 partitions)"]
  BT -->|buffer_id| BD["BufferDesc (32-bit atomic state)"]
  BD -->|1-to-1| BP["Buffer Pool (8 KB slots)"]
```

::: details How the buffer pool handles concurrency
- **Atomic descriptor headers (PG 9.6+)**: each buffer slot has a descriptor that tracks whether it's in use, how recently it was accessed, and whether it's dirty. Before PG 9.6, checking or updating this required taking a spinlock. Now all these fields are packed into a single 32-bit word that can be updated atomically, so no lock is needed.
- **Clock Sweep eviction**: when the buffer pool is full and a new page needs to be loaded, Postgres scans descriptors in a circle (like a clock hand). Each slot has a "usage count" that decrements on each pass. The first slot with count 0 gets evicted. This avoids the contention of a global LRU list that every cache hit would need to update.
- **256 KB ring buffers**: a large sequential scan (e.g., `SELECT * FROM big_table`) would normally cycle through the entire buffer pool, evicting all cached pages. Instead, Postgres gives large scans and `VACUUM` a small private 256 KB ring buffer (32 pages), so they don't disturb the working set that other queries depend on.
:::

The tradeoff: data cached in `shared_buffers` may also be cached in the **Linux page cache**, wasting RAM (**double buffering**). This matters especially when large HNSW graphs need to fit in memory.

## Takeaways for VDBMS design

::: note
These are initial design hypotheses. See [03-vdbms-overview](../../../03-vdbms/index) for validation against existing systems.
:::

- **TOAST kills vector performance.**
  - A 1536-dim `float32` vector = 6,144 bytes (~6 KB).
  - This exceeds the ~2 KB TOAST threshold (`TOAST_TUPLE_THRESHOLD`, applied to the whole tuple, not per column) -> out-of-line storage.
  - High-entropy floats barely compress, so every vector read becomes an extra random I/O hop.
- **Slotted pages add overhead for fixed-size data.**
  - 23 B tuple headers + 4 B line pointers make sense for variable-length SQL rows with per-row MVCC.
  - Fixed-dimension vectors belong in a contiguous fixed-stride flat array (`offset = id * D * 4`) for direct SIMD access, with payloads stored separately.
- **Process-per-connection wastes RAM.**
  - Caching pages in both `shared_buffers` and the Linux page cache wastes memory needed for large HNSW graphs.
  - A purpose-built VDBMS can use a single-process, multi-threaded engine that manages its own buffer pool to avoid this.
  - The choice between `mmap`, `O_DIRECT`, or a hybrid approach is deferred to [03-vdbms-overview](../../../03-vdbms/index).
