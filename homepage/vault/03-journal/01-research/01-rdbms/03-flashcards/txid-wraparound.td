---
_type: Flashcard
_label: 'What is the circular txid wraparound problem?'
_icon: icon.zap
tags:
  - 'transactions'
---

::: flashcard{deck="RDBMS"}
What is the circular txid wraparound problem?
=== key
32-bit txids are treated as a circle. If a tuple's Creator ID (t_xmin) sits untouched for >2.1B transactions, it crosses into the "future" half and silently vanishes from query results. VACUUM freezes old tuples (t_xmin to 2) to prevent this.
:::