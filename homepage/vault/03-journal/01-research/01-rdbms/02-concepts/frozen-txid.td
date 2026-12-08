---
_type: Concept
_label: 'Frozen txid'
_icon: icon.star
status: 'learning'
tags:
  - 'transactions'
---

Special txid value 2, defined as permanently older than every other txid. VACUUM rewrites old tuples' Creator ID to Frozen to prevent them from vanishing due to wraparound.
