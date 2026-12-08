---
_type: Concept
_label: 'Slotted Page'
_icon: icon.star
status: 'learning'
tags:
  - 'storage'
---

8 KB page layout using a line pointer array to decouple the logical TID (block, offset) from physical byte positions, allowing tuples to be compacted without invalidating index entries.
