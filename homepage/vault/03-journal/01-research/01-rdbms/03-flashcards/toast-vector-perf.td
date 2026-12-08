---
_type: Flashcard
_label: 'Why does TOAST hurt vector performance?'
_icon: icon.zap
tags:
  - 'storage'
---

::: flashcard{deck="RDBMS"}
Why does TOAST hurt vector performance?
=== key
A 1536-dim float32 vector = 6 KB, exceeding the ~2 KB TOAST threshold. The vector is sliced into chunks in a separate table, adding an extra random I/O hop per read. High-entropy floats barely compress.
:::