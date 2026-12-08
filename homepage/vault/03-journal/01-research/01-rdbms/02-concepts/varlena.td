---
_type: Concept
_label: 'Varlena'
_icon: icon.star
status: 'learning'
tags:
  - 'storage'
---

Varlena is Postgres's variable-length data interface: every variable-size type (text, bytea, arrays, and pgvector's `vector`) is stored as a 4-byte length header followed by raw bytes, and Postgres may transparently compress or TOAST (store out-of-line) the value when it exceeds roughly 2 KB. For pgvector this means large vectors can be automatically moved to a TOAST table, introducing an extra heap fetch on every distance computation and degrading query performance significantly.
