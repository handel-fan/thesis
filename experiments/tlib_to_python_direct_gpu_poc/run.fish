#!/usr/bin/env fish

set -l root /home/handel/handel_house/uml_handel/thesis
set -l poc "$root/experiments/tlib_to_python_direct_gpu_poc"
set -l venv "$root/experiments/python_ast_to_stablehlo_gpu_poc/.venv"

mkdir -p "$poc/artifacts"; or exit 1

for file in generated_model.py metadata.json tensors.json Main.c model.mlir model.vmfb
    rm -f "$poc/artifacts/$file"; or exit 1
end

rm -rf "$poc/artifacts/__pycache__"; or exit 1

set -lx PYTHONDONTWRITEBYTECODE 1

cd "$root/external/TensorLib"; or exit 1

set -l lake_path (lake env printenv LEAN_PATH)
or exit 1

set -l lean_path "$poc:$PWD/.lake/build/lib/lean:$lake_path"

echo "=== COMPILE PROBE ==="
lake env env "LEAN_PATH=$lean_path" lean --root="$poc" -o "$poc/Probe.olean" "$poc/Probe.lean"
or exit 1

echo "=== COMPILE MAIN ==="
lake env env "LEAN_PATH=$lean_path" lean --root="$poc" -c "$poc/artifacts/Main.c" "$poc/Main.lean"
or exit 1

echo "=== EXECUTE TENSORLIB ==="
lake env env "LEAN_PATH=$lean_path" lean --root="$poc" --run "$poc/Main.lean"
or exit 1

echo "=== EXECUTE GPU BACKEND ==="
set -lx PATH "$venv/bin" $PATH

"$venv/bin/python" -u "$poc/backend.py"
or exit 1
