#!/usr/bin/env fish
set -l directory (realpath (dirname (status filename)))
set -l root (realpath "$directory/../..")
set -l venv "$root/experiments/old/python_ast_to_stablehlo_gpu_poc/.venv"
set -lx PATH "$venv/bin" $PATH
set -lx PYTHONDONTWRITEBYTECODE 1
mkdir -p "$directory/artifacts"
set -l log (mktemp "$directory/artifacts/run.XXXXXX.log")
"$venv/bin/python" -u "$directory/experiment.py" 2>&1 | tee "$log"
set -l result $pipestatus[1]
nvim "$log"
exit $result
