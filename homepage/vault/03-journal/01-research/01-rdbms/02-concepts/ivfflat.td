---
_type: Concept
_label: 'IVFFlat Index'
_icon: icon.star
status: 'learning'
tags:
  - 'indexing'
---

IVFFlat (Inverted File with Flat storage) partitions the vector space into a fixed number of clusters using k-means, then at query time searches only the nearest `probes` clusters rather than the entire dataset. It trades recall for speed via the `probes` parameter — more probes means higher recall but slower queries — and requires a build-time training pass, so it performs poorly when the data distribution shifts significantly after index creation.
