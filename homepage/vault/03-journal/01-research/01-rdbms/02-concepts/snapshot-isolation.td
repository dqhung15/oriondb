---
_type: Concept
_label: 'Snapshot Isolation'
status: 'learning'
tags:
  - 'concurrency'
---

REPEATABLE READ isolation level: one snapshot per transaction, first-updater-wins on conflicts. Prevents non-repeatable reads and phantoms but allows write skew.
