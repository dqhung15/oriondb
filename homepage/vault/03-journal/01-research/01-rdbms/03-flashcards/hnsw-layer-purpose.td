---
_type: Flashcard
_label: "Why does HNSW use multiple layers instead of a single flat graph?"
_icon: icon.zap
tags:
  - 'indexing'
---

::: flashcard{deck="RDBMS"}
Why does HNSW use multiple layers instead of a single flat graph?
=== key
A single flat graph would force the search to hop through many short-range edges to reach a distant target, making traversal slow. The sparse upper layers provide long-range shortcuts — analogous to highway vs. local roads — so the search descends quickly to the region of interest at the top, then switches to the dense bottom layer only for final neighbor refinement. This layered structure gives HNSW logarithmic search complexity instead of linear.
:::
