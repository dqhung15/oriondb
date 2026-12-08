---
_type: Concept
_label: 'Snapshot Isolation'
_icon: icon.star
status: 'learning'
tags:
  - 'concurrency'
---

REPEATABLE READ isolation level: one snapshot per transaction, first-updater-wins on conflicts. Prevents non-repeatable reads and phantoms but allows write skew.
