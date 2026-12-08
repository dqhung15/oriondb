---
_type: Concept
_label: 'Checkpoint'
_icon: icon.star
status: 'learning'
tags:
  - 'recovery'
---

Periodic operation that flushes all dirty pages to disk and saves the current WAL position as the REDO point. Bounds crash recovery replay time and allows old WAL segments to be recycled.
