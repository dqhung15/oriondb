---
_type: Concept
_label: 'Voronoi Cell'
_icon: icon.star
status: 'learning'
tags:
  - 'data structure'
---

A Voronoi cell is the region of space consisting of all points closer to one particular centroid than to any other; together, the cells tile the entire space into a partition. IVFFlat exploits this geometry by assigning each stored vector to the centroid whose Voronoi cell contains it, so a query only needs to scan the cells whose centroids are nearest to the query vector rather than the whole dataset.
