---
_type: Flashcard
_label: 'Why can''t the Postgres planner handle ANN queries well?'
tags:
  - 'query'
deck: 'RDBMS'
---

::: flashcard
Why can't the Postgres planner handle ANN queries well?
=== key
The cost model estimates B-tree selectivity and sequential/random page I/O, not ANN recall or graph traversal cost. Choosing between "B-tree filter first" vs "HNSW scan first" is brittle when predicates are selective.
:::