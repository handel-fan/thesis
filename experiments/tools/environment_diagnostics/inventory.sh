#!/usr/bin/env bash
set -euo pipefail

root="$HOME/handel_house/uml_handel/thesis"
cd "$root"

echo "=== VERIFY GIT STATE ==="

git fetch origin

[[ "$(git branch --show-current)" == "main" ]]
[[ "$(git rev-parse --short=7 HEAD)" == "892f336" ]]
[[ "$(git rev-parse --short=7 origin/main)" == "d528d58" ]]

git diff --cached --quiet

while IFS= read -r entry; do
    [[ "${entry:0:3}" == " D " ]] || {
        echo "STOP: Unexpected tracked modification: $entry"
        exit 1
    }

    path="${entry:3}"

    if git cat-file -e "origin/main:$path" 2>/dev/null; then
        echo "STOP: Remote still tracks locally deleted file: $path"
        exit 1
    fi
done < <(git status --porcelain --untracked-files=no)

echo "=== CREATE SAFETY BACKUP ==="

backup="$HOME/.local/share/thesis-sync-backups/$(date +%Y%m%d-%H%M%S)-$$"

mkdir -p "$backup/local" "$backup/remote" "$backup/remote-deletions"

export THESIS_SYNC_BACKUP="$backup"

echo "Backup: $backup"

echo "=== RECOVER PREVIOUS DIAGNOSTIC SCRIPTS ==="

python3 - << "PY"
import os
import shlex
import subprocess
from pathlib import Path

history_path = Path.home() / ".local/share/fish/fish_history"
backup = Path(os.environ["THESIS_SYNC_BACKUP"])

history = history_path.read_text().splitlines()


def decode_history(text):
    result = ""
    index = 0

    while index < len(text):

        character = text[index]

        if character == "\\" and index + 1 < len(text):

            following = text[index + 1]

            if following == "n":
                result += "\
"
                index += 2
                continue

            if following == "\\":
                result += "\\"
                index += 2
                continue

        result += character
        index += 1

    return result


def recover_script(log_path, marker):

    for line in reversed(history):

        if not line.startswith("- cmd: "):
            continue

        if log_path not in line:
            continue

        command = decode_history(line[len("- cmd: "):])

        try:
            arguments = shlex.split(command)
        except ValueError:
            continue

        if arguments[:2] != ["bash", "-c"]:
            continue

        if log_path not in arguments[3:]:
            continue

        script = arguments[2]

        if marker not in script:
            continue

        return script

    raise RuntimeError("Could not recover script for " + log_path)


audit = recover_script(
    "/tmp/thesis_environment_audit.log",
    "20 EXISTING PIPELINE CONFIGURATION",
)

inventory = recover_script(
    "/tmp/thesis_comprehensive_inventory.log",
    "32 FINAL GIT STATUS",
)

# Run Lean checks from the pinned thesis directory.
audit = audit.replace(
    "section \"16 LEAN TOOLCHAIN\"",
    "cd \"$root\" || exit 1\
\
section \"16 LEAN TOOLCHAIN\"",
)

for filename, source in [
    ("audit.sh", audit),
    ("inventory.sh", inventory),
]:

    destination = backup / filename

    destination.write_text(
        "#!/usr/bin/env bash\
" + source.strip() + "\
"
    )

    subprocess.run(
        ["bash", "-n", str(destination)],
        check=True,
    )

    print("RECOVERED AND VALIDATED:", filename)
PY

echo "=== BACK UP FILES REMOVED BY REMOTE ==="

while IFS= read -r -d "" path; do
    if [[ -f "$path" ]]; then
        cp -a --parents "$path" "$backup/remote-deletions"
    fi
done < <(
    git diff --no-renames --diff-filter=D --name-only -z HEAD origin/main
)

echo "=== CHECK EXISTING TENSORLIB EXPERIMENT ==="

direct="experiments/11-29_Sun/tlib_to_python_direct_gpu_poc"

files=(
    .gitignore
    Main.lean
    Probe.lean
    README.md
    backend.py
    run.fish
)

for name in "${files[@]}"; do

    path="$direct/$name"

    [[ -f "$path" ]]

    git show "origin/main:$path" > "$backup/remote/$name"

    if cmp -s "$path" "$backup/remote/$name"; then

        echo "MATCHES REMOTE: $path"

    elif [[ "$name" == "README.md" ]]; then

        echo "README DIFFERENCE:"
        diff -u "$path" "$backup/remote/$name" || true

    else

        echo "STOP: Unexpected local source difference"
        diff -u "$path" "$backup/remote/$name" || true
        exit 1

    fi

done

echo "=== BACK UP COLLIDING UNTRACKED FILES ==="

for name in "${files[@]}"; do
    mv "$direct/$name" "$backup/local/$name"
done

echo "=== FAST-FORWARD LOCAL MAIN ==="

if ! git merge --ff-only origin/main; then

    echo "Synchronization failed. Restoring missing local files."

    for name in "${files[@]}"; do
        if [[ ! -e "$direct/$name" ]]; then
            cp -a "$backup/local/$name" "$direct/$name"
        fi
    done

    exit 1

fi

echo "=== CREATE PERMANENT EXPERIMENT SCRIPTS ==="

python3 - << "PY"
import os
from pathlib import Path

root = Path.cwd()
experiments = root / "experiments"

diagnostics = experiments / "environment_diagnostics"
loops = experiments / "python_while_loop_to_gpu_poc"
features = experiments / "python_language_features_to_stablehlo_gpu_poc"
direct = experiments / "tlib_to_python_direct_gpu_poc"

backup = Path(os.environ["THESIS_SYNC_BACKUP"])

for directory in [diagnostics, loops, features, direct]:
    directory.mkdir(exist_ok=True)


def save(directory, filename, contents, executable=False):

    destination = directory / filename

    if destination.exists():
        raise RuntimeError("Refusing to overwrite: " + str(destination))

    destination.write_text(contents.strip() + "\
")

    if executable:
        destination.chmod(0o755)

    print("SAVED:", destination.relative_to(root))


# ==========================================
# ENVIRONMENT DIAGNOSTICS
# ==========================================

for filename in ["audit.sh", "inventory.sh"]:

    source = (backup / filename).read_text()

    save(
        diagnostics,
        filename,
        source,
        executable=True,
    )


save(diagnostics, "gpu_environment.sh", """
#!/usr/bin/env bash

directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
root="$(realpath "$directory/../..")"

default_venv="$root/experiments/.venv"

venv="${THESIS_GPU_VENV:-$default_venv}"
python="$venv/bin/python"

if [[ ! -x "$python" ]]; then
    echo "Python environment unavailable: $venv"
    return 1
fi

export PATH="$venv/bin:$PATH"
export PYTHONDONTWRITEBYTECODE=1

echo "Python environment: $venv"
""", executable=True)


save(diagnostics, "run_python.sh", """
#!/usr/bin/env bash

set -euo pipefail

directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "$directory/gpu_environment.sh"

launcher="$venv/bin/iree-compile"

shim=""

cleanup() {
    if [[ -n "$shim" ]]; then
        rm -rf -- "$shim"
    fi
}

trap cleanup EXIT

echo "=== VERIFY IREE COMPILER ==="

if ! "$launcher" --version; then

    echo "Testing relocated Python launcher"

    "$python" "$launcher" --version

    shim="$(mktemp -d)"

    export IREE_REAL_PYTHON="$python"
    export IREE_REAL_COMPILER="$launcher"

    cat > "$shim/iree-compile" << "SH"
#!/bin/sh
exec "$IREE_REAL_PYTHON" "$IREE_REAL_COMPILER" "$@"
SH

    chmod +x "$shim/iree-compile"

    export PATH="$shim:$PATH"

    iree-compile --version

fi

script="$1"

shift

cd "$(dirname "$script")"

"$python" -u "$script" "$@"
""", executable=True)


save(diagnostics, "verify.sh", """
#!/usr/bin/env bash

set -uo pipefail

directory="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

source "$directory/gpu_environment.sh" || exit 1

check() {
    echo
    echo "COMMAND: $*"
    "$@"
    echo "EXIT STATUS: $?"
}

echo "=== NVIDIA DRIVER ==="

check uptime
check uname -r
check cat /sys/module/nvidia/version
check modinfo -F version nvidia
check timeout 20 nvidia-smi

echo "=== PYTORCH GPU EXECUTION ==="

check "$python" -c "
import torch

print(torch.__version__)
print(torch.cuda.is_available())

assert torch.cuda.is_available()

x = torch.ones((2, 2), device=\\"cuda\\")
result = torch.matmul(x, x)

torch.testing.assert_close(
    result.cpu(),
    torch.full((2, 2), 2.0),
)

print(result)
print(\\"PASS: GPU computation\\")
"

echo "=== IREE CUDA DEVICE ==="

check "$python" -c "
import iree.runtime as runtime

driver = runtime.get_driver(\\"cuda\\")

print(driver.query_available_devices())
print(driver.create_default_device())
"

echo "=== IREE COMPILER ==="

check "$python" "$venv/bin/iree-compile" --version

echo "=== PYTHON DEPENDENCY CONSISTENCY ==="

check "$python" -m pip check

echo "=== AVAILABLE PYTORCH VERSIONS ==="

check timeout 60 "$python" -m pip index versions torch \
    --index-url https://pypi.org/simple

echo "=== AVAILABLE TORCH-MLIR VERSIONS ==="

check timeout 60 "$python" -m pip index versions torch-mlir \
    --pre --no-index \
    --find-links https://github.com/llvm/torch-mlir-release/releases/expanded_assets/dev-wheels

echo "=== AVAILABLE IREE VERSIONS ==="

check timeout 60 "$python" -m pip index versions iree-base-compiler

check timeout 60 "$python" -m pip index versions iree-base-runtime

echo "=== PROJECT LEAN TOOLCHAIN ==="

cd "$root"

check cat lean-toolchain
check elan toolchain list
""", executable=True)


save(diagnostics, "run.fish", """
#!/usr/bin/env fish

set -l directory (realpath (dirname (status filename)))

set -l operation audit

if test (count $argv) -gt 0
    set operation $argv[1]
end

switch $operation
    case audit verify inventory
    case "*"
        echo "Usage: run.fish audit|verify|inventory"
        exit 1
end

mkdir -p "$directory/artifacts"

set -l log (mktemp "$directory/artifacts/$operation.XXXXXX.log")

bash "$directory/$operation.sh" 2>&1 | tee "$log"

set -l result $pipestatus[1]

nvim "$log"

exit $result
""", executable=True)


save(diagnostics, "README.md", """
# Thesis environment diagnostics

Reusable diagnostics for the Linux compiler experiments.

## Commands

- `fish run.fish audit`: comprehensive environment audit.
- `fish run.fish verify`: NVIDIA, PyTorch, IREE and available package versions.
- `fish run.fish inventory`: repository and experiment inventory.

The inventory fetches remote Git references without merging or pushing.

Reports are saved under artifacts and opened in Neovim.

## Observed environment, December 11, 2026

- Ubuntu 24.04.5 LTS.
- NVIDIA RTX 3070, compute capability 8.6.
- Python 3.13.5.
- PyTorch 2.9.1+cu128.
- Torch-MLIR 20261101.
- IREE compiler and runtime 3.14.0.
- NumPy 2.1.3.
- Lean 4.35.0 for the thesis and TensorLib.

These are observed versions, not a validated dependency lock.

The NVIDIA kernel module was 580.178.04 while installed libraries
and the on-disk module were 580.196.07. GPU execution was unavailable.

The previous Python environment was relocated and inherits packages
from Anaconda.

gpu_environment.sh resolves the environment.

run_python.sh handles obsolete IREE launcher paths using a temporary
wrapper. It does not modify installed packages.

Set THESIS_GPU_VENV to select another Python environment.
""")


# ==========================================
# LINALG LOOP EXPERIMENT
# ==========================================

save(loops, "experiment_linalg.py", """
import subprocess
from pathlib import Path

import numpy as np
import torch
from torch_mlir import fx
import iree.runtime as rt

from experiment import Model
from experiment import reference_result


def main():

    artifacts = Path(__file__).resolve().parent / "artifacts_linalg"
    artifacts.mkdir(exist_ok=True)

    model = Model().eval()

    matrix = torch.tensor(
        [[1, 1], [0, 1]],
        dtype=torch.float32,
    )

    count = torch.tensor(3, dtype=torch.int32)

    print("=== STAGE 1: LINALG LOWERING ===")

    module = fx.export_and_import(
        model,
        count,
        matrix,
        output_type="linalg-on-tensors",
    )

    linalg_ir = str(module)

    mlir_path = artifacts / "model.mlir"
    mlir_path.write_text(linalg_ir)

    print(linalg_ir)

    assert "scf.while" in linalg_ir

    print("PASS: Runtime loop preserved in SCF")

    print("=== STAGE 2: CUDA COMPILATION ===")

    binary_path = artifacts / "model.vmfb"

    subprocess.run(
        [
            "iree-compile",
            "--iree-hal-target-device=cuda",
            "--iree-cuda-target=sm_86",
            str(mlir_path),
            "-o",
            str(binary_path),
        ],
        check=True,
    )

    print("PASS: CUDA compilation")

    print("=== STAGE 3: CUDA EXECUTION ===")

    binary = binary_path.read_bytes()

    compiled = rt.load_vm_flatbuffer(
        binary,
        driver="cuda",
    )

    for iterations in [0, 1, 3, 5]:

        count = torch.tensor(
            iterations,
            dtype=torch.int32,
        )

        expected = reference_result(
            iterations,
            matrix,
        )

        device_result = compiled.main(
            count.numpy(),
            matrix.numpy(),
        )

        actual = device_result.to_host()

        np.testing.assert_allclose(
            actual,
            expected.numpy(),
            rtol=1e-5,
            atol=1e-5,
        )

        print("Iterations:", iterations)
        print(actual)
        print("PASS")

    print("=== ALL TESTS PASSED ===")


if __name__ == "__main__":
    main()
""")


# ==========================================
# REUSABLE EXPERIMENT RUNNERS
# ==========================================

def create_runner(directory, runner_name, script_name):

    source = """
#!/usr/bin/env fish

set -l directory (realpath (dirname (status filename)))

set -l environment "$directory/../environment_diagnostics"

mkdir -p "$directory/artifacts"

set -l log (mktemp "$directory/artifacts/run.XXXXXX.log")

bash "$environment/run_python.sh" "$directory/SCRIPT_NAME" 2>&1 | tee "$log"

set -l result $pipestatus[1]

nvim "$log"

exit $result
"""

    source = source.replace("SCRIPT_NAME", script_name)

    save(
        directory,
        runner_name,
        source,
        executable=True,
    )


create_runner(loops, "run.fish", "experiment.py")

create_runner(
    loops,
    "run_linalg.fish",
    "experiment_linalg.py",
)

create_runner(features, "run.fish", "experiment.py")


# ==========================================
# EXPERIMENT DOCUMENTATION
# ==========================================

save(loops, "README.md", """
# Python while loop to GPU

Tests runtime-dependent loops with PyTorch and existing compilers.

## Primary StableHLO experiment

    fish run.fish

Pipeline:

Python -> PyTorch -> Torch-MLIR -> StableHLO -> IREE -> CUDA

The model is compiled once and tested with iteration counts
0, 1, 3 and 5.

The experiment requires a stablehlo.while operation in the generated IR.

## Separate exploratory Linalg experiment

    fish run_linalg.fish

This tests an alternative lowering route independently.
It is not part of the primary StableHLO pipeline.

## Previous observations

PyTorch execution and export succeeded.

The installed Torch-MLIR StableHLO conversion failed while
legalizing torch.constant.int.

The Linalg experiment has not been executed.

See ../environment_diagnostics/README.md for the observed environment.
""")


save(features, "README.md", """
# Python language features to StableHLO GPU

Twenty-seven independent tests covering the proposed Lean language
features through their Python and PyTorch equivalents.

    fish run.fish

All tests use the same compiler pipeline:

Python -> PyTorch -> Torch-MLIR -> StableHLO -> IREE -> CUDA

Each test records the first failing stage and continues to the next test.

Generated graphs, MLIR, binaries, errors and summaries are stored
under artifacts.

## Previous observations, December 11, 2026

22 of 27 tests generated StableHLO successfully.

Five tests failed before CUDA compilation:

- Runtime-dependent ordinary Python conditional.
- Structured torch.cond.
- Runtime-dependent pattern matching.
- Runtime-dependent ordinary Python while loop.
- Structured torch.while_loop.

The remaining 22 tests encountered a broken IREE executable launcher.

No complete GPU execution was established.

The NVIDIA driver mismatch must be resolved before rerunning.

See ../environment_diagnostics/README.md for environment details.

These experiments test downstream compilation feasibility.
They do not implement the Lean-to-Python translator.
""")


# ==========================================
# IGNORE GENERATED FILES
# ==========================================

ignore_rules = """
/artifacts/
/artifacts_linalg/
/.venv/
__pycache__/
*.pyc
*.vmfb
*.log
*.bak.*
"""

for directory in [diagnostics, loops, features]:

    save(
        directory,
        ".gitignore",
        ignore_rules,
    )


# ==========================================
# EXISTING TENSORLIB EXPERIMENT RUNNER
# ==========================================

runner = direct / "run.fish"

source = runner.read_text()

old_root = "set -l root /home/handel/handel_house/uml_handel/thesis"

new_root = "set -l root (realpath (dirname (status filename))/../..)"

if old_root not in source:
    raise RuntimeError("Unexpected TensorLib root configuration")

source = source.replace(old_root, new_root)

old_venv = (
    "set -l venv "
    "\\"$root/experiments/.venv\\""
)

if old_venv not in source:
    raise RuntimeError("Unexpected TensorLib environment configuration")

source = source.replace(old_venv, "")

old_backend = (
    "set -lx PATH \\"$venv/bin\\" $PATH\\
\\
"
    "\\"$venv/bin/python\\" -u \\"$poc/backend.py\\""
)

if old_backend not in source:
    raise RuntimeError("Unexpected TensorLib execution configuration")

new_backend = (
    "bash \\"$root/experiments/tools/environment_diagnostics/run_python.sh\\" "
    "\\"$poc/backend.py\\""
)

source = source.replace(old_backend, new_backend)

save(
    direct,
    "pipeline.fish",
    source,
    executable=True,
)

runner.write_text("""
#!/usr/bin/env fish

set -l directory (realpath (dirname (status filename)))

mkdir -p "$directory/artifacts"

set -l log (mktemp "$directory/artifacts/run.XXXXXX.log")

fish "$directory/pipeline.fish" 2>&1 | tee "$log"

set -l result $pipestatus[1]

nvim "$log"

exit $result
""".strip() + "\
")

runner.chmod(0o755)

readme = direct / "README.md"

contents = readme.read_text()

contents = contents.replace(
    "experiments/.venv",
    "experiments/.venv",
)

contents += """

The runner uses the shared environment helper in
../environment_diagnostics. THESIS_GPU_VENV can override the environment.

run.fish captures a diagnostic report and opens it in Neovim.
pipeline.fish contains the actual compilation and execution commands.
"""

readme.write_text(contents)

print("UPDATED:", runner.relative_to(root))
print("UPDATED:", readme.relative_to(root))
PY

echo "=== VALIDATE ALL PYTHON AND SHELL SCRIPTS ==="

python3 - << "PY"
import ast
import subprocess
from pathlib import Path

directories = [
    Path("experiments/tools/environment_diagnostics"),
    Path("experiments/old/out_of_scope/runtime_dependent_while_loop_to_gpu"),
    Path("experiments/old/out_of_scope/python_features_including_runtime_control_flow"),
    Path("experiments/11-29_Sun/tlib_to_python_direct_gpu_poc"),
]

for directory in directories:

    for path in sorted(directory.iterdir()):

        if path.suffix == ".py":
            ast.parse(path.read_text(), filename=str(path))

        elif path.suffix == ".sh":
            subprocess.run(
                ["bash", "-n", str(path)],
                check=True,
            )

        elif path.suffix == ".fish":
            subprocess.run(
                ["fish", "-n", str(path)],
                check=True,
            )

        else:
            continue

        print("SYNTAX PASS:", path)
PY

echo "=== STAGE ONLY INTENDED EXPERIMENT FILES ==="

git add -- \
    experiments/tools/environment_diagnostics/.gitignore \
    experiments/tools/environment_diagnostics/README.md \
    experiments/tools/environment_diagnostics/audit.sh \
    experiments/tools/environment_diagnostics/inventory.sh \
    experiments/tools/environment_diagnostics/verify.sh \
    experiments/tools/environment_diagnostics/gpu_environment.sh \
    experiments/tools/environment_diagnostics/run_python.sh \
    experiments/tools/environment_diagnostics/run.fish \
    experiments/old/out_of_scope/runtime_dependent_while_loop_to_gpu/.gitignore \
    experiments/old/out_of_scope/runtime_dependent_while_loop_to_gpu/README.md \
    experiments/old/out_of_scope/runtime_dependent_while_loop_to_gpu/experiment.py \
    experiments/old/out_of_scope/runtime_dependent_while_loop_to_gpu/experiment_linalg.py \
    experiments/old/out_of_scope/runtime_dependent_while_loop_to_gpu/run.fish \
    experiments/old/out_of_scope/runtime_dependent_while_loop_to_gpu/run_linalg.fish \
    experiments/old/out_of_scope/python_features_including_runtime_control_flow/.gitignore \
    experiments/old/out_of_scope/python_features_including_runtime_control_flow/README.md \
    experiments/old/out_of_scope/python_features_including_runtime_control_flow/experiment.py \
    experiments/old/out_of_scope/python_features_including_runtime_control_flow/run.fish \
    experiments/11-29_Sun/tlib_to_python_direct_gpu_poc/README.md \
    experiments/11-29_Sun/tlib_to_python_direct_gpu_poc/run.fish \
    experiments/11-29_Sun/tlib_to_python_direct_gpu_poc/pipeline.fish

echo "=== CHECK STAGED CONTENTS ==="

git diff --cached --check

git diff --cached --stat
git diff --cached --name-status

if git diff --cached --name-only | grep -E \
    "(^|/)(artifacts|artifacts_linalg|\.venv|__pycache__|old)/|\.vmfb$|\.pyc$|\.log$"
then
    echo "STOP: Unexpected generated or archived files staged"
    exit 1
fi

echo "=== COMMIT ==="

git commit -m "feat(experiments): persist compiler feature probes and environment diagnostics"

echo "=== PUSH ==="

git push origin HEAD:main

echo "=== VERIFY REMOTE SYNCHRONIZATION ==="

git fetch origin

git rev-list --left-right --count HEAD...origin/main

[[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]]

echo "=== COMMITTED FILES ==="

git show --stat --oneline HEAD

echo "=== REMAINING LOCAL CHANGES ==="

git status --short

echo "=== FINAL BRANCH STATUS ==="

git branch -vv

echo "=== SAFETY BACKUP ==="

echo "$backup"

echo "=== SUCCESS: SCRIPTS SAVED, COMMITTED AND SYNCHRONIZED ==="
