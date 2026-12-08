---
_type: Flashcard
_label: "What happens when a pgvector vector is too large for inline storage?"
_icon: icon.zap
tags:
  - 'storage'
---

::: flashcard{deck="RDBMS"}
What happens when a pgvector vector is too large for inline storage?
=== key
Postgres moves the vector out-of-line to the TOAST table. Every distance computation then requires a separate heap fetch from that table on top of the main-row read, turning what should be a contiguous memory access into two I/O operations. For high-dimensional vectors (e.g., 1536-dim floats = ~6 KB) this is unavoidable with the default storage setting, which is why pgvector sets STORAGE PLAIN to force inline storage and avoid the TOAST penalty at the cost of larger main-table pages.
:::
