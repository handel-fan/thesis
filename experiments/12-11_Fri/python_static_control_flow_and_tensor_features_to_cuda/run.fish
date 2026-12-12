#!/usr/bin/env fish

set -l project (realpath (dirname (status --current-filename)))
set -l experiments (realpath "$project/../..")
set -l venv "$experiments/.venv"
set -l python "$venv/bin/python"

test -x "$python"; or exit 1

set -lx PATH "$venv/bin" $PATH
set -lx PYTHONDONTWRITEBYTECODE 1

set -l work (mktemp -d /tmp/thesis_pytorch.XXXXXX)
or exit 1

echo "=== PYTORCH FEATURE EXPERIMENT ==="
echo "Output workspace: $work"

mkdir -p "$work/tests" "$work/reports/gpu_execution"
or exit 1

cp "$project"/*.py "$work/"
or exit 1

cp "$project/tests/__init__.py" \
   "$project/tests/test_cases.py" \
   "$work/tests/"
or exit 1

cd "$work"
or exit 1

echo "=== GENERATE REFERENCES ==="

"$python" -u reference.py "$work" "$work/tests/references"
or exit 1

echo "=== COMPARE WITH COMMITTED REFERENCES ==="

"$python" -c "
import sys
from pathlib import Path
import numpy as np

original, generated = map(Path, sys.argv[1:])

names = {p.name for p in original.glob(\"*.npz\")}
assert len(names) == 66
assert names == {p.name for p in generated.glob(\"*.npz\")}

for name in sorted(names):
    with np.load(original / name, allow_pickle=False) as old:
        with np.load(generated / name, allow_pickle=False) as new:
            assert set(old.files) == set(new.files)
            for key in old.files:
                assert old[key].shape == new[key].shape
                assert old[key].dtype == new[key].dtype
                np.testing.assert_array_equal(old[key], new[key])

print(\"PASS: 66/66 reference datasets unchanged\")
" "$project/tests/references" "$work/tests/references"
or exit 1

echo "=== PYTORCH TO STABLEHLO ==="

"$python" -u experiment.py
or exit 1

grep -Fx "PASSED: 33/33" reports/summary.txt
or exit 1

echo "=== STABLEHLO TO CUDA ==="

"$python" -u compile_gpu.py
or exit 1

set -l binaries "$work"/artifacts/*/model.vmfb

test (count $binaries) -eq 33
or exit 1

echo "=== GPU EXECUTION ==="

for binary in $binaries
    set -l feature (basename (dirname "$binary"))
    set -l log "$work/reports/gpu_execution/$feature.log"

    echo "=== $feature ==="

    "$python" -u execute_gpu.py \
        "$binary" "$work/tests/references" 2>&1 | tee "$log"

    set -l codes $pipestatus

    test "$codes[1]" -eq 0; or exit 1
    test "$codes[2]" -eq 0; or exit 1

    grep -qx "PASS_CASE_1" "$log"; or exit 1
    grep -qx "PASS_CASE_2" "$log"; or exit 1
end

echo "PASS: 33/33 StableHLO compilations"
echo "PASS: 33/33 CUDA programs"
echo "PASS: 66/66 numerical validation cases"
echo "Output workspace: $work"
echo "=== SUCCESS: PYTORCH FEATURE EXPERIMENT ==="
