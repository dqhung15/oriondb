---
_type: Flashcard
_label: 'Why does Postgres need hint bits?'
_icon: icon.zap
tags:
  - 'concurrency'
---

::: flashcard{deck="RDBMS"}
Why does Postgres need hint bits?
=== key
Checking the Commit Log (pg_xact) on every tuple scan would bottleneck shared memory. Hint bits cache the commit/abort status directly in the tuple header so future reads skip the Commit Log entirely.
:::