---
_type: Concept
_label: 'VACUUM'
_icon: icon.star
status: 'learning'
tags:
  - 'concurrency'
---

Background process that removes dead tuples, updates the Free Space Map and Visibility Map, and freezes old Creator IDs (t_xmin) to prevent txid wraparound.
