---
_type: Flashcard
_label: "When would you choose IVFFlat over HNSW?"
_icon: icon.zap
tags:
  - 'indexing'
---

::: flashcard{deck="RDBMS"}
When would you choose IVFFlat over HNSW?
=== key
IVFFlat uses far less memory than HNSW because it stores only the flat vector lists, not an in-memory graph. Prefer it when RAM is the binding constraint, the dataset is large and relatively static (so the one-time k-means training cost is amortized), and you can tolerate lower recall or compensate by raising `probes`. Choose HNSW when you need high recall, low query latency, or frequent inserts without a full index rebuild.
:::
