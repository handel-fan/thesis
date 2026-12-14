#!/usr/bin/env fish
# Existing environment only; all outputs are isolated by timestamp.
set -l project (realpath (dirname (status --current-filename)))
set -l experiments (realpath "$project/../..")
set -l root (realpath "$experiments/..")
set -l tlib "$root/external/TensorLib"
set -l python "$experiments/.venv/bin/python"
set -l checkpoint "$project/../tinyshakespeare_training/runs/20261213_133822_tinyshakespeare_training_assessment.Sg1CWh"
set -l prompt 'KING:'
set -l count 16
if test (count $argv) -gt 2
    echo 'Usage: run.fish [prompt] [characters_per_mode]'; exit 1
end
if test (count $argv) -ge 1
    set prompt "$argv[1]"
end
if test (count $argv) -eq 2
    set count "$argv[2]"
end
set -l stamp (date +%Y%m%d_%H%M%S)_tinyshakespeare_tensorlib_inference
mkdir -p "$project/runs" "$project/handback"; or exit 1
set -l run "$project/runs/$stamp"
set -l handback "$project/handback/$stamp"
if test -e "$run"; or test -e "$handback"
    echo "ERROR: timestamp collision: $stamp"; exit 1
end
mkdir "$run"; or exit 1
mkdir "$handback"; or exit 1
set -l report "$handback/assessment.txt"
set -lx PYTHONDONTWRITEBYTECODE 1
set -lx OMP_NUM_THREADS 2
set -lx MKL_NUM_THREADS 2
function execute_experiment --argument-names root project tlib python checkpoint run prompt count
    echo '=== EXPERIMENT ENVIRONMENT ==='
    date --iso-8601=seconds
    uname -a
    echo "Project: $project"
    echo "Run: $run"
    echo "Checkpoint: $checkpoint"
    echo "Python: $python"
    echo "TensorLib: $tlib"
    echo "Prompt: $prompt"
    echo "Characters per mode: $count"
    string match -rq '^[1-9][0-9]*$' -- "$count"; or begin
        echo 'ERROR: expected positive integer generation count'; return 1
    end
    test -x "$python"; or return 1
    test -d "$checkpoint"; or return 1
    test -f "$tlib/.lake/build/lib/lean/TensorLib/Ufunc.olean"; or begin
        echo 'ERROR: existing compiled TensorLib missing; no automatic rebuild'; return 1
    end
    command -q lake; or return 1
    git -C "$root" rev-parse HEAD; or return 1
    git -C "$tlib" rev-parse HEAD; or return 1
    git -C "$tlib" status --short; or return 1
    echo '=== SOURCE CHECKSUMS ==='
    sha256sum "$root"/TensorLibExtensions/*.lean "$project"/*.lean "$project/reference.py" "$project/checkpoint_sha256.json" "$project/run.fish"; or return 1
    for file in Tensor Ufunc Dtype Npy Shape
        sha256sum "$tlib/TensorLib/$file.lean"; or return 1
    end
    "$python" -c 'import sys, torch, numpy; print(sys.version); print("PyTorch", torch.__version__, "NumPy", numpy.__version__)'; or return 1
    echo '=== PREPARE PINNED PYTORCH REFERENCE ==='
    "$python" -u "$project/reference.py" prepare "$checkpoint" "$run"; or return 1
    cd "$tlib"; or return 1
    lake env lean --version; or return 1
    set -l lake_path (lake env printenv LEAN_PATH)
    or return 1
    set -l build "$run/build"
    mkdir -p "$build/TensorLibExtensions"; or return 1
    set -l lean_path "$build:$tlib/.lake/build/lib/lean:$lake_path"
    echo "LEAN_PATH=$lean_path"
    echo '=== COMPILE REUSABLE EXTENSIONS ==='
    for module in Shape NN
        lake env env "LEAN_PATH=$lean_path" lean --root="$root" -o "$build/TensorLibExtensions/$module.olean" "$root/TensorLibExtensions/$module.lean"; or return 1
    end
    echo '=== TEST REUSABLE EXTENSIONS ==='
    lake env env "LEAN_PATH=$lean_path" lean --root="$project" --run "$project/Tests.lean"; or return 1
    echo '=== COMPILE TRANSFORMER ==='
    lake env env "LEAN_PATH=$lean_path" lean --root="$project" -o "$build/Model.olean" "$project/Model.lean"; or return 1
    echo '=== TENSORLIB WEIGHT LOADING AND FORWARD PASS ==='
    lake env env "LEAN_PATH=$lean_path" lean --root="$project" --run "$project/Main.lean" "$checkpoint" "$run" validate "$prompt" "$count"; or return 1
    echo '=== COMPARE ALL NUMERICAL RESULTS ==='
    "$python" -u "$project/reference.py" validate "$checkpoint" "$run"; or return 1
    echo '=== TENSORLIB AUTOREGRESSIVE GENERATION ==='
    lake env env "LEAN_PATH=$lean_path" lean --root="$project" --run "$project/Main.lean" "$checkpoint" "$run" generate "$prompt" "$count"; or return 1
    echo '=== INDEPENDENT GENERATION VALIDATION ==='
    "$python" -u "$project/reference.py" generation "$checkpoint" "$run" "$prompt" "$count"; or return 1
    echo 'PASS: TENSORLIB INFERENCE EXPERIMENT'
end
execute_experiment "$root" "$project" "$tlib" "$python" "$checkpoint" "$run" "$prompt" "$count" 2>&1 | tee "$report"
set -l codes $pipestatus
set -l result $codes[1]
if test "$codes[2]" -ne 0
    set result 1
end
if test $result -eq 0
    echo 'RUN_STATUS=PASS' | tee -a "$report"
else
    echo "RUN_STATUS=FAIL ($result)" | tee -a "$report"
end
echo "Handback: $report" | tee -a "$report"
echo "Artifacts: $run" | tee -a "$report"
if command -q nvim
    nvim "$report"
else
    echo "Neovim unavailable; report retained at $report"
end
exit $result
