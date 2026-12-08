---
_type: Concept
_label: 'HOT'
_icon: icon.star
status: 'learning'
tags:
  - 'concurrency'
---

Heap-Only Tuples optimization: if no indexed column changed and the new tuple fits on the same page, the update skips index writes entirely. Disabled when the page is full or an indexed column changes.
