---
_type: Flashcard
_label: 'What is the steal/no-force buffer policy and why does it need WAL?'
_icon: icon.zap
tags:
  - 'recovery'
---

::: flashcard{deck="RDBMS"}
What is the steal/no-force buffer policy and why does it need WAL?
=== key
Steal means dirty pages can flush before commit (risk: uncommitted data on disk). No-force means data pages are not forced to disk on commit (risk: committed data not on disk). WAL solves both by ensuring committed changes are durably logged before COMMIT returns.
:::