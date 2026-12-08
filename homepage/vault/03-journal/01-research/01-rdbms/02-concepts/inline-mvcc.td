---
_type: Concept
_label: 'Inline MVCC'
_icon: icon.star
status: 'learning'
tags:
  - 'concurrency'
---

Postgres stores all tuple versions directly in heap pages (unlike Oracle/InnoDB rollback segments). Gives O(1) rollback and REDO-only recovery, but dead tuples accumulate and require VACUUM.
