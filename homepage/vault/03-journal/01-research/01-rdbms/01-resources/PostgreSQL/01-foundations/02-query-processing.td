---
_label: "Query Processing"
_icon: icon.search
---

This page traces how PostgreSQL turns a SQL string into result rows, covering the 5-stage pipeline from parsing to execution. Understanding this pipeline explains why adding ANN search to a relational database requires significant workarounds, and informs the case for a focused vector-native query path.

SQL is declarative: users specify *what* they want, not *how* to fetch it. Every query runs inside the client's backend process through a 5-stage pipeline:

![PostgreSQL query processing pipeline](./_assets/query-pipeline.svg)

## The 5 stages

| Stage | Input -> Output | Responsibility |
| --- | --- | --- |
| **Parser** | SQL text -> Parse tree | Syntax check only (does *not* verify table/column existence) |
| **Analyzer** | Parse tree -> Query tree | Semantic checks against system catalogs |
| **Rewriter** | Query tree -> Query tree | Applies rules (e.g. expands views into subqueries) |
| **Planner** | Query tree -> Plan tree | Pure cost-based optimization: picks scans, joins, ordering |
| **Executor** | Plan tree -> Result rows | Walks plan nodes, reads/writes pages via `shared_buffers` |

::: details Query tree structure (Analyzer output)
- **Target list**: output columns (`*` expanded into explicit columns).
- **Range table**: tables resolved to OIDs.
- **Join tree**: `FROM` and `WHERE` clauses.
- **Sort clause**: `ORDER BY` / `GROUP BY`.
:::

## Planner: cost-based optimization

The query tree from the analyzer describes *what* to fetch. The planner decides *how* to fetch it by estimating the cost of different execution strategies and picking the cheapest one.

- **Purely cost-based**: no rule-based optimizer or native planner hints (only via extensions like `pg_hint_plan`).
- Costs are **dimensionless relative estimates** derived from `pg_statistic` (populated by `ANALYZE`), where 1 sequential page read equals `1.0` by default.
- Cost has two components (visible in `EXPLAIN`):
  - **Startup cost**: work done before the first tuple is returned (e.g., descending a B-tree).
  - **Run cost**: work to fetch all matching tuples.

::: details Why is this relevant?
The cost model is built around B-tree selectivity and sequential/random page I/O ratios. It has no concept of **ANN recall** or **graph traversal cost**, which matters when we consider how pgvector's HNSW queries are planned.
:::

## Executor: scans & joins

The executor walks the plan tree and actually reads/writes pages. For each table access, the planner chooses a **scan method**; for multi-table queries, it also chooses a **join algorithm**.

| Scan Type | Mechanism | When chosen |
| --- | --- | --- |
| **Sequential scan** | Reads every heap page in order | Small tables, no index, or high selectivity |
| **Index scan** | Searches index for (key, TID), fetches heap | Selective filter on indexed column |
| **Index-only scan** | Reads from index + checks VM, skips heap | All needed columns in index, page all-visible |

| Join Type | Conditions | Mechanism |
| --- | --- | --- |
| **Nested loop** | Any | Loops outer against inner (plain, materialized, or indexed) |
| **Merge join** | Equi-joins | Sorts both sides, merges with two pointers |
| **Hash join** | Equi-joins | Builds hash table on inner, probes with outer |

## Takeaways for VDBMS design

::: note
These are initial design hypotheses. See [03-vdbms-overview](../../../03-vdbms/index) for validation against existing systems.
:::

- **Skip the SQL compiler tax.**
  - Postgres pays a 5-stage pipeline to support arbitrary relational algebra.
  - A dedicated VDBMS exposes a focused API (top-k ANN + metadata filters), so it can dispatch structured RPC/API requests directly, similar to NoSQL engines.
- **The planner doesn't understand ANN recall.**
  - Postgres's cost model estimates B-tree selectivity, not ANN recall.
  - Choosing between "B-tree filter first" vs "HNSW scan first" is brittle when predicates are selective.
  - A dedicated VDBMS would co-design metadata filter bitsets directly inside ANN graph traversal instead of treating them as separate planner paths.
