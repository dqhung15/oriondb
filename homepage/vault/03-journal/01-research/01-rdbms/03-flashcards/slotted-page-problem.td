---
_type: Flashcard
_label: 'What problem does the slotted page layout solve?'
_icon: icon.zap
tags:
  - 'storage'
---

::: flashcard{deck="RDBMS"}
What problem does the slotted page layout solve?
=== key
Variable-length tuples change size or move during compaction. Line pointers decouple the logical TID from physical byte positions, so index entries remain valid when tuples are rearranged within a page.
:::