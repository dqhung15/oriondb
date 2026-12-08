---
_type: Flashcard
_label: "Why can't the Postgres planner handle ANN queries well?"
_icon: icon.zap
tags:
  - 'query'
---

::: flashcard{deck="RDBMS"}
Why can't the Postgres planner handle ANN queries well?
=== key
The cost model estimates B-tree selectivity and sequential/random page I/O, not ANN recall or graph traversal cost. Choosing between "B-tree filter first" vs "HNSW scan first" is brittle when predicates are selective.
:::