# TinyShakespeare TensorLib inference

Reconstruct the trained 112,577-parameter, two-block, four-head Transformer
from its original 38 Float32 .npy files. This is a separate experiment from
training. The exact training run is pinned by directory and SHA-256 hashes
from its assessment report. Training code and weights are read-only.

Run on the existing Linux thesis checkout:

    fish experiments/12-13_Sun/tinyshakespeare_tensorlib_inference/run.fish

Optional prompt and generated character count per mode:

    fish experiments/12-13_Sun/tinyshakespeare_tensorlib_inference/run.fish 'KING:' 32

Default: KING:, 16 new characters each for greedy and seeded sampling.
No packages, model downloads, training, or upstream TensorLib edits. Uses
`experiments/.venv` and the existing `external/TensorLib` build. Lean runs via
`lake env lean --run`, not a new native executable or CUDA compiler pipeline.
All compiled experiment modules are stored in the timestamped run directory.

## Validation

* Verify 38 parameter SHA-256 checksums and byte agreement with model.pt.
* Test transpose, rank-three permutation, gather, column split/join,
  matmul, ReLU, stable softmax, causal mask and LayerNorm in Lean.
* Load original NPY files with TensorLib and compare each raw payload exactly.
* Compute two full-context sequences, one short sequence, one single token.
* Compare 53 intermediate tensors per sequence with the exact training model
  and compare the combined logits against the original saved reference.
* Only after numerical validation, generate text independently in Lean.
* Validate each generation step's logits using PyTorch on the actual prefix.
  Greedy tokens must match; sampled tokens are separately reported, since
  small numerical differences can cross a sampling boundary.

Tolerance: rtol=1e-4, atol=1e-5, no NaNs/infinities. An empirical criterion,
not a proof. Weight-loading exactness and numerical inference are distinct.
The runner stops on failed gates and opens assessment.txt in Neovim.

## Scope

Architecture fixed to the trained manifest, one sequence at a time, no KV
cache, rank-two TensorLib matmul for each head. Learned weights keep their
original PyTorch layout. The model uses the reusable TensorLibExtensions
modules at the thesis root. Only Float32 supported by numerical extensions.
Outputs are raw little-endian Float32 bytes with logical shape metadata;
Python is reference/checking code only, never called by the Lean forward
pass or its generation loop. Token IDs and vocabulary are prepared from
existing files; Lean performs prompt tokenization and generation itself.
No random directory suffixes. Timestamp collisions cause a failure.

Actual Lean compilation/execution must be verified on the Linux checkout;
the package creation environment has no Lean or Fish executable.
