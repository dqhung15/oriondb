---
_type: Concept
_label: 'Full-Page Write'
_icon: icon.star
status: 'learning'
tags:
  - 'recovery'
---

On the first modification to a page after a checkpoint, Postgres logs the entire 8 KB page into WAL (a "backup block"). This prevents torn pages caused by power cuts during partial sector writes.
