# TensorLib → Python source → StableHLO → NVIDIA GPU POC

The original tagged TensorLib example and early LCNF pass are retained. The pass maps the recognized `matmul2x2` call and its resolved operands to a Python string and writes `artifacts/generated_model.py` directly. Compile-time tensor tags are written to `artifacts/metadata.json`. `Main.lean` writes actual TensorLib input values and its reference result to `artifacts/tensors.json` at runtime. The Python backend imports the generated source, constructs PyTorch tensors using those values and tags, exports to StableHLO, compiles with IREE for `sm_86`, and compares the CUDA result with the TensorLib reference.

Run from the Linux thesis checkout:

```fish
fish experiments/tlib_to_python_direct_gpu_poc/run.fish
```

Uses the existing built `external/TensorLib` and `experiments/python_ast_to_stablehlo_gpu_poc/.venv` at the established Linux paths. No installations or environment discovery.

Only one rank-two float32 matrix multiplication is supported. The pass recognizes `matmul2x2`; it does not lower its implementation. No Python AST construction or serialization. TensorLib still executes independently to provide the reference result. The pass and GPU pipeline passed on Linux according to the reported execution log. The runner uses Linux-specific paths and is not intended to run on macOS. Tensor declarations are not compiled in this POC.
