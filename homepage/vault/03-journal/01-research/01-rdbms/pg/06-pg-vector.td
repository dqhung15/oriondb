---
_label: "pgvector"
---

With all the Postgres internals covered, we can now see how they affect vector workloads in practice.

**pgvector** is a PostgreSQL extension that adds vector storage and similarity search directly inside Postgres, reusing its existing storage engine (heap/TOAST, 8 KB pages, `shared_buffers`, WAL, MVCC, `VACUUM`).

### Why teams start with pgvector

- **Zero extra infrastructure**: no separate vector database to deploy, secure, or sync.
- **ACID + SQL joins**: update embeddings and documents in one transaction; join with relational tables.
- **Mature operations**: replication, PITR backups, RBAC out of the box.

## How pgvector stores & searches vectors

**Storage:**

- Vectors are stored as a custom `varlena` C struct (contiguous float array).
- Vectors under ~2 KB fit inline in the heap tuple.
- Standard embeddings (e.g. 1536-dim float32 = 6,144 bytes) exceed the ~2 KB `TOAST_TUPLE_THRESHOLD` (applied to the whole tuple, not per column) -> offloaded to a TOAST table with an 18-byte pointer left in the heap.

**Distance kernels:** contiguous memory lets C kernels use SIMD and FMA for L2, cosine, and inner-product distance.

**Search modes:**

- **Exact (kNN)**: sequential scan, 100% recall, O(N).
- **ANN (IVFFlat / HNSW)**: built via Postgres's Index Access Method API, stored in 8 KB index pages, cached in `shared_buffers`, logged to WAL.

## Limitations at scale

Every RDBMS tradeoff from sections 01-05 compounds once datasets grow:

**1. Random I/O cliff.** Semantic neighbors are scattered across 8 KB index pages. Once the HNSW index outgrows RAM, every graph hop = a random 8 KB disk read -> p99 latency spikes. Fetching full vectors from TOAST adds more random I/O on top.

**2. Double storage + WAL amplification + VACUUM tax.**

- Vectors are stored twice (heap/TOAST + index).
- Updates touch the indexed column -> HOT cannot help.
- High churn triggers Full-Page Writes to WAL, heavy `VACUUM` sweeps, and VM/heap visibility checks during search.

**3. Hybrid query impedance mismatch.** The planner was built for B-tree selectivity, not ANN recall.

- Post-filtering (HNSW -> WHERE): selective filters can return fewer than k results.
- Pre-filtering (B-tree -> exact scan): degrades to brute-force on medium-large subsets.

**4. Single-node ceiling.** Single host for writes and index memory -> scaling requires expensive vertical hardware.

## pgvector vs dedicated VDBMS

![PostgreSQL with pgvector vs Dedicated VDBMS architecture](./_assets/pgvector-vs-vdbms.svg)

::: tip
**Decision guide** (thresholds are rough estimates, not benchmarked):
- **Under ~1M-5M vectors, already on Postgres, strong ACID joins needed** -> stick with pgvector.
- **Tens of millions+ vectors, heavy filtered hybrid queries, high churn, or horizontal scaling needed** -> dedicated VDBMS.
:::

### What OrionDB borrows vs redesigns

::: note
These are initial design hypotheses. See [03-vdbms-overview](../../03-vdbms-overview/index) for validation against existing systems.
:::

| Subsystem | PostgreSQL / pgvector | OrionDB direction |
| --- | --- | --- |
| **Storage** | 8 KB slotted pages + TOAST | Contiguous fixed-stride vector blocks, SIMD-ready, payloads stored separately |
| **Query** | 5-stage SQL pipeline + B-tree cost planner | Direct ANN + metadata API; filter bitsets inside graph traversal |
| **Transactions** | Multi-process + per-tuple MVCC + 32-bit txid | Single-process multi-threaded + 64-bit LSNs + immutable segments + tombstone bitsets |
| **Recovery** | Physiological 8 KB WAL + Full-Page Writes | Logical append-only WAL + immutable segment checkpoints |
| **Reclamation** | VACUUM / autovacuum / VACUUM FULL | Soft-delete tombstones + background segment compaction with atomic swap |
