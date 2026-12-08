---
_type: Concept
_label: 'HNSW Index'
_icon: icon.star
status: 'learning'
tags:
  - 'indexing'
---

Hierarchical Navigable Small World (HNSW) builds a multi-layer proximity graph where upper layers are sparse long-range links for fast global navigation and the bottom layer is a dense graph of nearest neighbors; queries greedily traverse from top to bottom to home in on the nearest neighbors. HNSW delivers high recall with low latency and handles incremental inserts without a rebuild, at the cost of significant memory overhead (the graph itself) compared to IVFFlat.
