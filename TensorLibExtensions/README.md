# TensorLibExtensions

Thesis-local reusable abstractions, separate from the upstream checkout.
`Shape.lean` implements materialized axis permutations, column slicing and
joining, and row gathering. `NN.lean` implements Float32 square root, ReLU,
row reductions, stable softmax, boolean masking, causal softmax, LayerNorm,
and linear projection using the upstream TensorLib arithmetic.

The initial numerical contract is Float32 arithmetic/accumulation, rank-two
neural-network operations, and zero-offset tensors. Shape permutations are
dtype-independent. Transpose materializes the data to avoid inconsistencies in
upstream view-offset semantics. No formal error bound is claimed. Reduced
precision and more general rank/axis support are future work.

Tests and the build runner are in the TinyShakespeare inference experiment.
