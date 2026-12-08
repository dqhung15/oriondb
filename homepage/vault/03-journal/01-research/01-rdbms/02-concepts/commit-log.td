---
_type: Concept
_label: 'Commit Log'
_icon: icon.star
status: 'learning'
tags:
  - 'concurrency'
---

In-memory array (pg_xact) storing 2 bits per transaction: IN_PROGRESS, COMMITTED, or ABORTED. Flipping 2 bits to COMMITTED makes all writes of that transaction visible atomically.
