---
_type: Flashcard
_label: 'How does MVCC avoid readers blocking writers?'
_icon: icon.zap
tags:
  - 'concurrency'
---

::: flashcard{deck="RDBMS"}
How does MVCC avoid readers blocking writers?
=== key
Each write creates a new tuple version while keeping the old one. Readers see a consistent snapshot and never wait on writers. Writers never wait on readers either.
:::