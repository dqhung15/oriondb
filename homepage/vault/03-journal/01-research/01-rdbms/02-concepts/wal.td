---
_type: Concept
_label: 'WAL'
_icon: icon.star
status: 'learning'
tags:
  - 'recovery'
---

Write-Ahead Logging: a sequential append-only log that ensures durability. Every page modification is logged before the dirty page can be written to disk, and the WAL is fsync'd before COMMIT returns.
