# Thesis experiments

## Active experiments

### Lean to PyTorch

Location:

11-29_Sun/tlib_to_python_direct_gpu_poc/

The Lean compiler pass inspects LCNF and generates Python source
and tensor metadata. TensorLib provides the numerical reference.

The GPU pipeline validates the generated Python program.

Run from the thesis repository root:

    fish experiments/11-29_Sun/tlib_to_python_direct_gpu_poc/run.fish

Generated files are stored in the experiment artifacts directory.

### Python and PyTorch language features

Location:

12-11_Fri/python_static_control_flow_and_tensor_features_to_cuda/

This experiment establishes Python/PyTorch translation targets
for the Lean compiler frontend.

Run from the thesis repository root:

    fish experiments/12-11_Fri/python_static_control_flow_and_tensor_features_to_cuda/run.fish

The runner regenerates reference datasets, checks them against the
committed references, compiles StableHLO and CUDA programs, and
validates numerical results.

Each run uses a fresh temporary workspace whose location is printed.

Within that workspace:

- artifacts/ contains generated compiler artifacts.
- reports/ contains compilation and execution diagnostics.
- tests/references/ contains regenerated reference datasets.

Committed reference datasets and historical reports remain unchanged.

See tests/README.md in the experiment for feature coverage
and research limitations.

## Python environment

Both active experiments use experiments/.venv.

The environment is managed using uv.

Research implementations remain independent.

requirements.snapshot.txt records installed package versions.

This snapshot is not a portable installation lockfile.
Specialized PyTorch and Torch-MLIR wheels may require their
original package sources.

## Other prerequisites

- Linux
- Fish shell
- NVIDIA GPU and compatible CUDA driver
- Lean and Lake
- Built external/TensorLib checkout
- IREE compiler and runtime

The current CUDA compilation target is sm_86.

## Archived experiments

old/out_of_scope/ contains earlier research experiments.

tools/environment_diagnostics/ contains environment inspection tools.
