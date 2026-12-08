---
_type: Flashcard
_label: 'Why does inline MVCC fight vector indexes?'
tags:
  - 'concurrency'
deck: 'RDBMS'
---

::: flashcard
Why does inline MVCC fight vector indexes?
=== key
Index tuples have no Creator/Deleter IDs (t_xmin/t_xmax), so ANN candidates still need heap visibility checks. Updating an embedding touches the indexed column, disabling HOT. Deleting HNSW graph nodes in-place risks severing neighbor paths and degrading recall.
:::