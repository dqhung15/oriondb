---
_type: Concept
_label: 'TOAST'
_icon: icon.star
status: 'learning'
tags:
  - 'storage'
---

Transparent mechanism that slices large column values into chunks in a separate table when the whole tuple exceeds ~2 KB (TOAST_TUPLE_THRESHOLD), leaving an 18-byte pointer in the heap.
