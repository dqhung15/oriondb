---
_type: Concept
_label: 'Hint Bits'
_icon: icon.star
status: 'learning'
tags:
  - 'concurrency'
---

Cached commit/abort status stored in the tuple header (t_infomask) so future reads skip the Commit Log lookup. A SELECT can dirty a page by setting hint bits.
