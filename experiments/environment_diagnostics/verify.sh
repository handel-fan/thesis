#!/usr/bin/env bash
root="$(cd "$(dirname "$0")/../.." && pwd)"
venv="${THESIS_GPU_VENV:-$root/experiments/old/python_ast_to_stablehlo_gpu_poc/.venv}"
python="$venv/bin/python"
export PATH="$venv/bin:$PATH"
export PYTHONDONTWRITEBYTECODE=1

echo "=== NVIDIA DRIVER ==="
uptime
uname -r
cat /sys/module/nvidia/version
modinfo -F version nvidia
nvidia-smi

echo "=== PYTORCH GPU EXECUTION ==="
"$python" - <<PY
import torch
print(torch.__version__)
print(torch.cuda.is_available())
assert torch.cuda.is_available()
x = torch.ones((2, 2), device="cuda")
result = torch.matmul(x, x)
torch.testing.assert_close(result.cpu(), torch.full((2, 2), 2.0))
print(result)
print("PASS: GPU computation")
PY

echo "=== IREE CUDA DEVICE ==="
"$python" - <<PY
import iree.runtime as rt
driver = rt.get_driver("cuda")
print(driver.query_available_devices())
print(driver.create_default_device())
PY

echo "=== IREE COMPILER ==="
"$python" "$venv/bin/iree-compile" --version

echo "=== DEPENDENCY CONSISTENCY ==="
"$python" -m pip check

echo "=== AVAILABLE PYTORCH VERSIONS ==="
timeout 60 "$python" -m pip index versions torch --index-url https://pypi.org/simple

echo "=== AVAILABLE TORCH-MLIR VERSIONS ==="
timeout 60 "$python" -m pip index versions torch-mlir --pre --no-index --find-links https://github.com/llvm/torch-mlir-release/releases/expanded_assets/dev-wheels

echo "=== AVAILABLE IREE COMPILER VERSIONS ==="
timeout 60 "$python" -m pip index versions iree-base-compiler

echo "=== AVAILABLE IREE RUNTIME VERSIONS ==="
timeout 60 "$python" -m pip index versions iree-base-runtime

echo "=== PROJECT LEAN TOOLCHAIN ==="
cd "$root"
cat lean-toolchain
elan toolchain list
