---
_type: Concept
_label: 'Recall'
_icon: icon.star
status: 'learning'
tags:
  - 'similarity search'
---

Recall measures the fraction of true nearest neighbors that an approximate search actually returns — a recall of 0.95 means 95% of the genuine top-k results appear in the returned set. It matters because approximate indexes (HNSW, IVFFlat) trade some recall for dramatically lower query latency, so recall is the primary knob for controlling that accuracy-speed tradeoff.
