#!/usr/bin/env fish
# Each run is isolated. The handback report is opened even on failure.
set -l project (realpath (dirname (status --current-filename)))
set -l experiments (realpath "$project/../..")
set -l root (realpath "$experiments/..")
set -l python "$experiments/.venv/bin/python"
mkdir -p "$project/handback" "$project/runs"; or exit 1
set -l stamp (date +%Y%m%d_%H%M%S)
set -l handback (mktemp -d "$project/handback/"$stamp"_tinyshakespeare_training_assessment.XXXXXX"); or exit 1
set -l run "$project/runs/"(basename "$handback")
mkdir "$run"; or exit 1
set -l report "$handback/assessment.txt"
set -lx PYTHONDONTWRITEBYTECODE 1
set -lx OMP_NUM_THREADS 2
set -lx MKL_NUM_THREADS 2
function execute_experiment --argument-names project root python run
    echo '=== EXPERIMENT ENVIRONMENT ==='
    date --iso-8601=seconds
    echo "Experiment: $project"
    echo "Artifacts: $run"
    echo "Python: $python"
    uname -a
    git -C "$root" rev-parse HEAD; or return 1
    echo '=== SOURCE FILE CHECKSUMS ==='
    sha256sum "$project"/*.py "$project"/tests/*.py "$project/run.fish"; or return 1
    test -x "$python"; or begin
        echo 'ERROR: existing experiments/.venv Python missing'
        return 1
    end
    command -q nvidia-smi; or begin
        echo 'ERROR: nvidia-smi unavailable'
        return 1
    end
    nvidia-smi; or return 1
    cd "$project"; or return 1
    "$python" -u train.py --preflight; or return 1
    echo '=== MODEL AND EXPORT UNIT TESTS ==='
    # Successful synthetic tests are not the actual training experiment.
    "$python" -u -m unittest discover -s tests -v > "$run/unit_tests.log" 2>&1
    set -l result $status
    if test $result -ne 0
        cat "$run/unit_tests.log"
        return $result
    end
    tail -n 5 "$run/unit_tests.log"
    echo 'PASS: unit tests (causality, batching, training, generation, exports)'
    "$python" -u train.py --dataset "$project/data/input.txt" --output "$run"; or return 1
    echo '=== FINAL ARTIFACT INVENTORY ==='
    find "$run" -type f -printf '%P %s bytes\n' | sort
    echo '=== POST-TRAINING GPU STATUS ==='
    nvidia-smi; or return 1
end
execute_experiment "$project" "$root" "$python" "$run" 2>&1 | tee "$report"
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
echo "Handback report: $report" | tee -a "$report"
echo "Artifacts: $run" | tee -a "$report"
if command -q nvim
    nvim "$report"
else
    echo "Neovim unavailable; report retained at $report"
end
exit $result
