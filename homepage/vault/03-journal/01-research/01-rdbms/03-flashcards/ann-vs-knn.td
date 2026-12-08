---
_type: Flashcard
_label: "What is the fundamental tradeoff between exact kNN and ANN search?"
_icon: icon.zap
tags:
  - 'algorithm'
---

::: flashcard{deck="RDBMS"}
What is the fundamental tradeoff between exact kNN and ANN search?
=== key
Exact kNN guarantees every returned neighbor is truly the closest (100% recall) but must examine every vector in the dataset — O(n·d) per query. ANN sacrifices the guarantee of perfection to skip most of the dataset, achieving sub-linear query time, but some true neighbors may be absent from the result. The right choice depends on whether your application can tolerate missing a small fraction of relevant results in exchange for orders-of-magnitude lower latency.
:::
