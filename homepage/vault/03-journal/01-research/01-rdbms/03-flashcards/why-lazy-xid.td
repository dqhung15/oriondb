---
_type: Flashcard
_label: 'Why does Postgres use lazy XID allocation?'
_icon: icon.zap
tags:
  - 'transactions'
---

::: flashcard{deck="RDBMS"}
Why does Postgres use lazy XID allocation?
=== key
Most transactions are read-only. Assigning a 32-bit txid at BEGIN would burn the wraparound budget and create a global lock bottleneck. A lightweight virtual XID is assigned first, promoted to a real txid only on first write.
:::