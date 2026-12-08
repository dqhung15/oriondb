---
_type: Concept
_label: 'SIMD'
_icon: icon.star
status: 'learning'
tags:
  - 'vectorization'
---

SIMD (Single Instruction, Multiple Data) is a CPU feature that applies one instruction to multiple data elements simultaneously using wide registers (e.g., AVX-512 processes 16 floats in one cycle). Distance functions like L2 and inner product are inner loops that run billions of times during vector search, so pgvector uses SIMD intrinsics to compute them far faster than scalar code — often achieving 4-16x throughput improvement on supported hardware.
