---
_type: Flashcard
_label: "What is recall in vector search, and why is it in tension with latency?"
_icon: icon.zap
tags:
  - 'similarity search'
---

::: flashcard{deck="RDBMS"}
What is recall in vector search, and why is it in tension with latency?
=== key
Recall is the fraction of true nearest neighbors that appear in the returned results. It is in tension with latency because the only way to guarantee 100% recall is an exhaustive scan of all vectors — the more you skip to go faster, the more true neighbors you risk missing. Parameters like HNSW's `ef_search` or IVFFlat's `probes` let you slide along that curve: raising them recovers recall at the cost of examining more candidates.
:::
