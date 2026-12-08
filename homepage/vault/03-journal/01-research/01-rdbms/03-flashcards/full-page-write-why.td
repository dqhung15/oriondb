---
_type: Flashcard
_label: 'What is a Full-Page Write and why is it needed?'
_icon: icon.zap
tags:
  - 'recovery'
---

::: flashcard{deck="RDBMS"}
What is a Full-Page Write and why is it needed?
=== key
On the first modification to a page after a checkpoint, Postgres logs the entire 8 KB page into WAL. This prevents torn pages, which happen when a power cut interrupts a 4 KB sector write in the middle of an 8 KB page flush.
:::