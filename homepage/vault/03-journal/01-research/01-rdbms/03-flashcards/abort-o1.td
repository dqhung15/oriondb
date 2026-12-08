---
_type: Flashcard
_label: 'What makes abort O(1) in Postgres?'
_icon: icon.zap
tags:
  - 'transactions'
---

::: flashcard{deck="RDBMS"}
What makes abort O(1) in Postgres?
=== key
Postgres never modifies data in place. Dead tuple versions carry Creator ID (t_xmin) = current txid. Flipping 2 bits in the Commit Log to ABORTED makes them invisible. No rollback work is needed; VACUUM cleans up later.
:::