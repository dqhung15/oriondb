---
_type: Concept
_label: 'Exact k-Nearest Neighbor Search'
_icon: icon.star
status: 'learning'
tags:
  - 'algorithm'
---

Exact k-Nearest Neighbor (kNN) search computes the distance from a query vector to every vector in the dataset and returns the k smallest, guaranteeing 100% recall. It is simple and correct but scales as O(n·d) per query — prohibitively slow for large n or high-dimensional d — which is why approximate methods are preferred in production vector search.
