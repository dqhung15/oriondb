---
_type: Concept
_label: 'Steal/No-Force'
_icon: icon.star
status: 'learning'
tags:
  - 'recovery'
---

Buffer policy where dirty pages can be flushed before commit (steal) and data pages are not forced to disk on commit (no-force). WAL provides durability despite both.
