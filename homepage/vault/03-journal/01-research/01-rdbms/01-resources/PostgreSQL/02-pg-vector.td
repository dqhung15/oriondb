---
_label: "PostgreSQL Vector DBMS Extension: pgvector"
_icon: icon.database
---

The previous sections covered how Postgres works under the hood:

- How data is **physically stored** on disk (8 KB pages, heap files, TOAST).
- How **queries** are parsed, planned, and executed.
- How **transactions** provide atomicity and isolation.
- How **concurrency control subsystem** lets multiple readers and writers coexist.
- How **recovery subsystem** uses WAL to guarantee durability.

All of that machinery was designed for rows of scalar data - integers, strings, timestamps. A typical row might be a few hundred bytes.

But what happens when you store a **1536-dimensional float vector** (6 KB) in a system built for **8 KB pages**? A single vector can barely fit on one page. That changes everything about storage, I/O patterns, and indexing.

![Scalar rows vs vector rows on an 8 KB page](./_assets/scalar-vs-vector.svg)

**pgvector** is a PostgreSQL extension that answers this question. It adds a `vector` column type and similarity search operators (`<->` for L2[^l2], `<=>` for cosine[^cosine]) so you can store and query vectors without leaving Postgres.

Under the hood, pgvector does not introduce its own storage engine. It reuses everything Postgres already has:
- **Heap pages** (8 KB) to store vector data.
- **TOAST** to handle vectors too large for a single page.
- **`shared_buffers`** to cache frequently accessed pages in memory.
- **WAL** to ensure durability and crash recovery.
- **MVCC** to allow concurrent reads and writes.
- **VACUUM** to reclaim space from dead tuples.

This means every strength and every limitation of the Postgres internals from the foundations sections applies directly to vector workloads.

### Why teams start with pgvector

- **Zero extra infrastructure** - no separate vector database to deploy, monitor, or keep in sync. Just `CREATE EXTENSION vector` on an existing Postgres instance.
- **ACID transactions** - insert an embedding and update its metadata in one transaction. Join vector search results with relational tables using standard SQL.
- **Mature operations** - replication, point-in-time recovery, role-based access control, and battle-tested tooling all work out of the box because it is just Postgres.

## How pgvector stores & searches vectors

pgvector plugs into two Postgres subsystems:
- **Storage**: vectors are stored as a custom C data type that lives in regular heap tuples.
- **Indexing**: two approximate nearest neighbor (ANN) index types are registered through the Index Access Method API.

The rest of this section walks through each piece.

### Storage: the varlena vector type

In Postgres, any variable-length data type uses the `varlena`[^varlena] interface - a 4-byte length header followed by the actual data. pgvector defines its vector type as:

```c
typedef struct Vector {
    int32   vl_len_;                   // varlena header (total byte size)
    int16   dim;                       // number of dimensions
    int16   unused;                    // padding
    float   x[FLEXIBLE_ARRAY_MEMBER]; // the actual floats
} Vector;
// total = 8 + 4 * dim bytes  (1536-dim = 6,152 B)
```

**Pros of this layout:**
- **Contiguous memory** - all floats sit in a single block, so CPU **SIMD**[^simd] instructions (SSE, AVX) and **FMA**[^fma] can process multiple dimensions per cycle when computing L2, cosine, or inner-product distances.
- **No indirection** - unlike a linked list or array of pointers, every float is at a fixed offset from the struct base, so the **CPU prefetcher** can stream the data without stalling on pointer dereferences.

Whether the vector lives inline or gets TOASTed depends on the total tuple size:

**Inline** (dim <= ~500): the entire varlena struct fits within the heap page alongside other columns. Distance computation reads from a single 8 KB page - no extra I/O.

![varlena inline layout](./_assets/varlena-vector.svg)

**TOASTed** (dim > ~500): the varlena struct (e.g. 6,152 B for 1536-dim) plus the tuple header and other columns pushes the total tuple past `TOAST_TUPLE_THRESHOLD` (~2 KB). When Postgres detects this during an `INSERT` or `UPDATE`, it:

1. Compresses the oversized column (if `EXTENDED` storage is set)
2. If still too large, moves it out of the heap into a separate **TOAST table**
3. Leaves an **18 B TOAST pointer** in the original heap tuple
4. Splits the vector data into **~2 KB chunks** stored as separate rows in the TOAST table

Each distance computation must now reassemble the vector by fetching all chunks - each chunk is a separate random disk read.

![TOASTed vector layout](./_assets/varlena-toast.svg)

### Search: exact kNN

Exact k-nearest neighbors is brute-force search: compute the distance from the query vector to every stored vector, then return the k closest. There is no index involved - Postgres does a sequential scan over the heap (or TOAST).

![Exact kNN sequential scan](./_assets/knn-scan.svg)

The idea is simple: **check every vector**, return the closest k. **Perfect accuracy**, but it does not scale.

**Pros:**
- **100% recall**[^recall] - guaranteed correct results.
- **No index** to build or maintain.

**Cons:**
- **O(N) per query** - latency grows linearly with table size.
- **TOAST reads** amplify I/O for large vectors.

**When to use it:**
- Small tables (under **~10k-50k rows**).
- **Correctness baseline** to validate ANN index results.

::: details How Postgres executes a kNN query
When you run `ORDER BY embedding <-> query LIMIT k` without an index, Postgres treats it like any other unindexed sort:

1. **Sequential scan**: the executor walks through every page in the heap file, one tuple at a time.
2. **Distance computation**: for each tuple, it extracts the `vector` column and calls the distance function (L2, cosine, or inner product). If the vector is TOASTed, Postgres fetches and reassembles the chunks first.
3. **Top-k sort**: results are collected into a bounded heap (priority queue) of size k. Only the k closest are kept in memory at any time.
4. **Return**: the k nearest vectors are returned in order.

There is no special data structure - it is the same scan-and-sort path Postgres uses for `ORDER BY ... LIMIT` on any column.
:::

```sql
-- Exact kNN: sequential scan, no index needed
SELECT id, embedding <-> '[0.1, 0.2, ...]' AS dist
FROM items
ORDER BY dist
LIMIT 10;
```

### Search: IVFFlat (inverted file with flat quantization)

IVFFlat is a partition-based ANN[^ann] index. It divides the vector space into Voronoi cells[^voronoi] using k-means clustering[^kmeans], then at query time only searches the cells closest to the query vector instead of scanning everything.

![IVFFlat index structure](./_assets/ivfflat.svg)

The idea: group similar vectors into clusters, then only search the clusters nearest to the query instead of the whole table.

**Pros:**
- Fast index build (single k-means pass).
- Lower memory footprint than graph-based indexes.

**Cons:**
- Recall drops near cell boundaries - neighbors in adjacent cells are missed if those cells are not probed.
- Requires the full dataset at build time (no incremental inserts without rebuild).

**When to use it:**
- Static or rarely-updated datasets.
- Memory-constrained environments where HNSW is too expensive.

::: details How IVFFlat works step by step
**Building the index** (`CREATE INDEX ... USING ivfflat`):

1. Postgres reads all existing vectors from the table.
2. Runs **k-means clustering** to find `lists` centroid vectors (e.g. 100 centroids for a 100k-row table).
3. Assigns each vector to its **nearest centroid** based on distance.
4. Stores the result as a set of **posting lists** - one per centroid, containing all vectors in that cell.
5. The centroids and posting lists are written to **8 KB index pages** through Postgres's Index Access Method API.

**Searching** (`ORDER BY embedding <-> query LIMIT k` with IVFFlat index):

1. Computes the distance from the **query vector to every centroid** (cheap - only `lists` comparisons).
2. Picks the **`probes` nearest centroids** (the cells most likely to contain true neighbors).
3. Does an **exhaustive scan** of every vector in those cells, computing exact distances.
4. Returns the top-k from the scanned vectors.

**Key tradeoff**: the `probes / lists` ratio controls the recall-speed balance. With `probes = 1`, only 1% of data is scanned (fast, but vectors near cell boundaries may be missed). With `probes = 10`, 10% is scanned (slower, but much better recall).
:::

::: details IVFFlat parameters
| Parameter | Default | Effect |
| --- | --- | --- |
| `lists` | rows / 1000 | Number of Voronoi cells. More cells = smaller scans per probe but more centroid comparisons. |
| `probes` | 1 | Cells searched at query time. Higher = better recall, slower queries. |

Rule of thumb: set `lists` to `sqrt(N)` for tables under 1M rows, `N / 1000` above. Start `probes` at `sqrt(lists)` and tune from there.
:::

```sql
CREATE INDEX ON items USING ivfflat (embedding vector_cosine_ops) WITH (lists = 100);
SET ivfflat.probes = 10;
```

### Search: HNSW (Hierarchical Navigable Small World)

HNSW is a **graph-based ANN index**. It builds a **multi-layer navigable small-world graph** where each node is a stored vector. The idea: build a multi-layer graph where you can quickly zoom from a rough neighborhood down to precise neighbors, like a **skip list but for vector space**.

- **Top layers** are sparse with **long-range edges** - few nodes, big jumps, for fast coarse navigation.
- **Bottom layer** is dense with **short-range edges** - all nodes, small jumps, for precision.
- Search starts at the top, **greedily descends**, widening the beam at each layer.

![HNSW index structure](./_assets/hnsw.svg)

**Pros:**
- Best recall/latency tradeoff of the available index types.
- Supports incremental inserts - no full rebuild needed.
- Tunable at both build time and query time.

**Cons:**
- High memory usage - each node stores edge pointers across multiple layers.
- Slower index build than IVFFlat (each insert walks the graph).
- Deletes degrade the graph structure over time, eventually requiring `REINDEX`.

**When to use it:**
- Workloads with ongoing inserts.
- When you can afford the memory and want the best recall.
- The default choice for most pgvector deployments.

::: details How HNSW works step by step
**Building the index** (`CREATE INDEX ... USING hnsw`):

1. Each vector is inserted one at a time into the graph.
2. For each new vector, a **random layer** is chosen - most vectors only appear in layer 0 (the bottom), a few appear in layer 1, even fewer in layer 2, etc. The probability decays exponentially (like a skip list).
3. Starting from the top layer, the algorithm **navigates to the nearest existing node** using greedy search.
4. At the assigned layer and all layers below, the new vector is connected to its **`M` nearest neighbors** via bidirectional edges.
5. The graph is stored in **8 KB index pages**, cached in `shared_buffers`, and WAL-logged like any Postgres index.

**Searching** (`ORDER BY embedding <-> query LIMIT k` with HNSW index):

1. Enter the graph at the **single entry point** in the top layer.
2. At each layer, perform a **greedy walk**: move to whichever neighbor is closer to the query vector.
3. When no neighbor is closer, **descend to the next layer** and expand the search beam (consider more candidates).
4. At layer 0 (which contains all vectors), the beam produces the **final candidate set**.
5. Return the top-k from the candidates.

**Why it works**: the top layers act like an **express highway** - sparse nodes with long-range connections let you jump across the vector space quickly. The bottom layer is the **local streets** - dense connections for precise final navigation. This two-phase approach gives sub-linear search time.
:::

::: details HNSW parameters
| Parameter | Default | Effect |
| --- | --- | --- |
| `m` | 16 | Max edges per node per layer. Higher = better recall, more memory per node. |
| `ef_construction` | 64 | Beam width during build. Higher = better graph quality, slower inserts. |
| `ef_search` | 40 | Beam width at query time. Higher = better recall, slower queries. |

Memory per node is roughly `M * 2 * sizeof(pointer)` per layer. With `M=16`, a 1M-row index can use several GB of RAM.
:::

```sql
CREATE INDEX ON items USING hnsw (embedding vector_cosine_ops) WITH (m = 16, ef_construction = 64);
SET hnsw.ef_search = 100;
```

Both IVFFlat and HNSW are built through Postgres's Index Access Method API. Index pages are 8 KB, cached in `shared_buffers`, and logged to WAL like any other index.

## Limitations at scale

Every RDBMS tradeoff from the foundations sections compounds once datasets grow. These limitations motivate why dedicated vector databases exist.

![pgvector scaling bottlenecks](./_assets/pgvector-limitations.svg)

**1. Random I/O cliff.**

- HNSW graph neighbors are **semantically close** but **physically scattered** across 8 KB index pages.
- When the index fits in RAM, this is fine - `shared_buffers` absorbs the random access pattern.
- Once the index **outgrows RAM**, every graph hop triggers a **random 8 KB disk read**.
- Each hop also needs the full vector for distance computation, which may require **TOAST reassembly** (3+ additional random reads for a 1536-dim vector).
- Result: **p99 latency spikes** from microseconds to milliseconds as dataset grows past memory.

**2. Double storage + WAL amplification + VACUUM tax.**

- Vectors are stored **twice**: once in the heap (or TOAST) and once in the index.
  - A 1M-row table of 1536-dim vectors takes **~6 GB in heap + ~6 GB in HNSW index**.
- Every `UPDATE` that touches the vector column creates a **new heap tuple AND a new index entry**.
  - **HOT**[^hot] (Heap-Only Tuple) optimization cannot help because the indexed column changed.
- Each new index page triggers a **Full-Page Write**[^fpw] to WAL on first modification after a checkpoint.
  - For large HNSW indexes, WAL volume can be **several times the actual data change**.
- Dead tuples from updates/deletes accumulate, requiring **`VACUUM`** to reclaim space.
  - `VACUUM` must scan the heap, check visibility, and update the **visibility map**.
  - During this process, index searches pay **extra cost for visibility checks**.

**3. Hybrid query impedance mismatch.**

- The Postgres query planner was designed around **B-tree selectivity estimates**, not **ANN recall curves**.
- **Post-filtering** (run HNSW first, then apply `WHERE`):
  - HNSW returns the k nearest vectors, then Postgres filters by metadata.
  - If the filter is selective, many of the k results get discarded, returning **fewer than k final results**.
  - **No way to tell HNSW to "fetch more"** to compensate.
- **Pre-filtering** (apply `WHERE` first via B-tree, then scan the subset):
  - Works for very selective filters (small result set -> cheap exact scan).
  - For medium-large subsets, **degrades to brute-force** sequential scan over the filtered rows.
  - The planner has **no cost model** to choose between these strategies accurately.

**4. Single-node ceiling.**

- **All index pages must fit in one machine's memory** for good performance.
- Write throughput is limited to a **single Postgres backend process** per connection.
- Read replicas can help with read scaling, but the **HNSW index must be fully rebuilt** on each replica.
- **No native way to shard** the index across multiple nodes.

## pgvector vs dedicated VDBMS

The tradeoffs above define a natural crossover point between pgvector and a purpose-built system.

![PostgreSQL with pgvector vs Dedicated VDBMS architecture](./_assets/pgvector-vs-vdbms.svg)

::: tip
**Decision guide** (thresholds are rough estimates, not benchmarked):
- **Under ~1M-5M vectors, already on Postgres, strong ACID joins needed** -> stick with pgvector.
- **Tens of millions+ vectors, heavy filtered hybrid queries, high churn, or horizontal scaling needed** -> dedicated VDBMS.
:::

### What dedicated VDBMS systems redesign

The limitations above explain why systems like Milvus, Qdrant, Weaviate, and Pinecone take a fundamentally different approach. See [VDBMS overview](../../../03-vdbms/index) for a deeper comparison.

| Subsystem | PostgreSQL / pgvector | Dedicated VDBMS approach |
| --- | --- | --- |
| **Storage** | 8 KB slotted pages + TOAST | Contiguous fixed-stride vector blocks, SIMD-aligned, payloads stored separately |
| **Query** | 5-stage SQL pipeline + B-tree cost planner | Direct ANN + metadata API; filter bitsets inside graph traversal |
| **Transactions** | Multi-process + per-tuple MVCC + 32-bit txid | Lightweight versioning via immutable segments + tombstone bitsets |
| **Recovery** | Physiological 8 KB WAL + Full-Page Writes | Logical append-only WAL + immutable segment checkpoints |
| **Reclamation** | VACUUM / autovacuum / VACUUM FULL | Soft-delete tombstones + background segment compaction with atomic swap |
| **Scaling** | Single-node, read replicas only | Horizontal sharding with distributed consensus |

[^recall]: **Recall** is the fraction of true nearest neighbors that the search actually returns. 100% recall means every true neighbor is found. ANN indexes trade recall for speed.
[^l2]: **L2 (Euclidean distance)** measures the straight-line distance between two vectors. Smaller = more similar.
[^cosine]: **Cosine similarity** measures the angle between two vectors, ignoring magnitude. Commonly used for normalized embeddings from ML models.
[^simd]: **SIMD (Single Instruction, Multiple Data)** - CPU instructions that process multiple values in one cycle. SSE handles 4 floats at once, AVX handles 8.
[^fma]: **FMA (Fused Multiply-Add)** - a CPU instruction that computes `a * b + c` in a single step, commonly used in distance computations.
[^varlena]: **varlena** is Postgres's interface for variable-length data types. The first 4 bytes store the total size, letting Postgres handle the data without knowing its internal structure. See [TOAST](../../../01-rdbms/02-concepts/toast).
[^ann]: **ANN (Approximate Nearest Neighbor)** - search algorithms that trade a small amount of accuracy (recall) for dramatically faster query times compared to exact kNN.
[^voronoi]: **Voronoi cells** - a partition of space where each cell contains all points closest to a given centroid. In IVFFlat, centroids are computed by k-means and each cell becomes a posting list.
[^kmeans]: **k-means clustering** - an algorithm that groups N vectors into k clusters by iteratively assigning each vector to the nearest centroid and recomputing centroids. IVFFlat uses it to partition the vector space.
[^hot]: **HOT (Heap-Only Tuple)** - a Postgres optimization where an UPDATE that does not change any indexed column can store the new tuple version in the same heap page without touching the index. See [HOT](../../../01-rdbms/02-concepts/hot).
[^fpw]: **Full-Page Write** - when a page is modified for the first time after a checkpoint, Postgres writes the entire 8 KB page image to WAL (not just the diff). This protects against torn pages but amplifies write volume. See [Full-Page Write](../../../01-rdbms/02-concepts/full-page-write).
