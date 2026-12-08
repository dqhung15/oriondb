---
_type: Concept
_label: 'Approximate Nearest Neighbor Search'
_icon: icon.star
status: 'learning'
tags:
  - 'algorithm'
---

Approximate Nearest Neighbor (ANN) search finds vectors that are very close to a query vector without guaranteeing they are the absolute closest, allowing algorithms to skip large portions of the vector space and return results in sub-linear time. The tradeoff is recall: a well-tuned ANN index can achieve >99% recall at a fraction of the cost of an exhaustive scan, making it the practical choice for high-dimensional vector search at scale.
