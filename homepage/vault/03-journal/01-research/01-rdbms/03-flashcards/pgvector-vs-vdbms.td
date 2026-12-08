---
_type: Flashcard
_label: 'When should you use pgvector vs a dedicated VDBMS?'
_icon: icon.zap
tags:
  - 'storage'
---

::: flashcard{deck="RDBMS"}
When should you use pgvector vs a dedicated VDBMS?
=== key
pgvector: under ~1-5M vectors, already on Postgres, need ACID + SQL joins. Dedicated VDBMS: tens of millions+ vectors, heavy filtered hybrid queries, high update/delete churn, or horizontal scaling needed.
:::