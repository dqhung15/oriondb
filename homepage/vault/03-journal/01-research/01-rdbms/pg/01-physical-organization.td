---
_label: "Physical Organization"
---

Before looking at how Postgres processes queries or manages transactions, we need to understand how data is physically laid out on disk. Everything starts from a directory.

## Database cluster & directory layout

- A **database cluster** is a collection of databases managed by a single Postgres server on a single host (not a distributed cluster).
- Everything lives inside one directory: `$PGDATA`.
- Every database object gets an **OID** (unsigned 4-byte integer), tracked in system catalogs (`pg_database`, `pg_class`).

![Physical layout of a PostgreSQL database cluster](./_assets/pgdata-layout.svg)

| Path | Role |
| --- | --- |
| `base/<db_oid>/` | Per-database heap files, indexes, TOAST tables, system catalogs |
| `global/` | Cluster-wide data (`pg_database`, `pg_control`) |
| `pg_wal/` | 16 MB WAL segment files for the entire cluster |
| `pg_xact/` | Commit Log (CLOG): 256 KB files, 2 bits per transaction status |
| `pg_tblspc/` | Symlinks to tablespace directories outside `$PGDATA` |

### Relation files & forks

- Each table or index is named by its `relfilenode` (initially = OID, changes on `TRUNCATE`, `REINDEX`, etc.).
- Files exceeding 1 GB split into segments (`.1`, `.2`, ...) for filesystem portability.
- Each relation has 3 **forks**:
  - **Fork 0**: main data file (heap or index).
  - **Fork 1 (`_fsm`)**: Free Space Map, tracks free bytes per page.
  - **Fork 2 (`_vm`)**: Visibility Map, marks pages as all-visible / all-frozen (tables only).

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

The key insight: tuples are addressed by **TID** `(block, offset)` where offset indexes the **line pointer array**, not raw bytes. This lets `VACUUM` compact tuples by updating 4-byte pointers without touching any index entry.

## TOAST (Oversized-Attribute Storage)

The 8 KB page size creates an important constraint: a single tuple cannot span multiple pages.
- When the whole tuple exceeds **~2 KB** (`TOAST_TUPLE_THRESHOLD`, roughly 1/4 of a page), Postgres transparently compresses and/or slices large column values into ~2,000-byte chunks in an auxiliary TOAST table, leaving an 18-byte pointer in the heap tuple.
- Limits: up to 1 GB per column value.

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

- **Multi-process**: 1 backend process per client TCP connection. Background processes handle `bgwriter`, `checkpointer`, `walwriter`, `autovacuum`.
- **Buffer Manager** (`shared_buffers`) mediates all disk I/O in 3 layers:

```mermaid
flowchart LR
  Req["Backend requests BufferTag"] --> BT["Buffer Table (128 partitions)"]
  BT -->|buffer_id| BD["BufferDesc (32-bit atomic state)"]
  BD -->|1-to-1| BP["Buffer Pool (8 KB slots)"]
```

Key design choices:

- **Atomic descriptor headers (PG 9.6+)**: packs refcount, usage_count, and flags into one 32-bit atomic word (no spinlocks).
- **Clock Sweep eviction**: avoids global LRU lock contention on cache hits.
- **256 KB ring buffers**: large sequential scans and `VACUUM` use small ring buffers to avoid evicting the hot working set.

## Takeaways for OrionDB

::: note
These are initial design hypotheses. See [03-vdbms-overview](../../03-vdbms-overview/index) for validation against existing systems.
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
  - A single-process, multi-threaded engine that manages its own buffer pool avoids this.
  - The choice between `mmap`, `O_DIRECT`, or a hybrid approach is deferred to [03-vdbms-overview](../../03-vdbms-overview/index).
