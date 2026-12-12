import sys
import json
import traceback
import subprocess
from pathlib import Path

import torch

from torch_mlir import fx
from torch_mlir.compiler_utils import (
    OutputType,
    lower_mlir_module,
)

from features import TESTS

ROOT = Path(__file__).resolve().parent
ARTIFACTS = ROOT / "artifacts"
REPORTS = ROOT / "reports"

assert len(TESTS) == 33
assert len({f.__name__ for f in TESTS}) == 33


class Model(torch.nn.Module):
    def __init__(self, function):
        super().__init__()
        self.function = function

    def forward(self, x, y):
        if self.function.__name__ == "named_function":
            return self.function(x)
        return self.function(x, y)


def run_test(index):
    function = TESTS[index]
    name = f"{index + 1:02d}_{function.__name__}"
    directory = ARTIFACTS / name
    directory.mkdir(parents=True, exist_ok=True)

    status = directory / "status.json"

    def record(stage, result, error=None):
        status.write_text(json.dumps({
            "name": name,
            "stage": stage,
            "result": result,
            "error": error,
        }, indent=2))

        print(f"{stage}: {result}", flush=True)

    x = torch.tensor([
        [1.0, -2.0],
        [3.0, 4.0],
    ], dtype=torch.float32)

    y = torch.tensor([
        [2.0, 1.0],
        [-1.0, 2.0],
    ], dtype=torch.float32)

    model = Model(function).eval()
    inputs = (x, y)
    alternate_inputs = (x + 1, y - 0.5)

    stage = "PYTORCH_EXECUTION"

    try:
        record(stage, "RUNNING")

        with torch.no_grad():
            expected = model(*inputs)
            alternate_expected = model(*alternate_inputs)

        (directory / "expected.txt").write_text(
            repr(expected) + "\n" + repr(alternate_expected)
        )

        record(stage, "PASS")

        stage = "PYTORCH_EXPORT"
        record(stage, "RUNNING")

        exported = torch.export.export(
            model, inputs, strict=False
        )

        (directory / "exported_graph.txt").write_text(
            str(exported.graph_module)
        )

        with torch.no_grad():
            torch.testing.assert_close(
                exported.module()(*inputs),
                expected,
            )
            torch.testing.assert_close(
                exported.module()(*alternate_inputs),
                alternate_expected,
            )

        record(stage, "PASS")

        stage = "TORCH_BACKEND_IR"
        record(stage, "RUNNING")

        module = fx.export_and_import(
            exported,
            output_type="torch",
        )

        (directory / "torch_backend.mlir").write_text(
            str(module)
        )

        record(stage, "PASS")

        stage = "STABLEHLO"
        record(stage, "RUNNING")

        module = lower_mlir_module(
            False,
            OutputType.STABLEHLO,
            module,
        )

        if not module.operation.verify():
            raise RuntimeError("MLIR verification failed")

        text = str(module)

        (directory / "stablehlo.mlir").write_text(text)

        print("StableHLO operation count:",
              text.count("stablehlo."))

        record(stage, "PASS")

    except Exception as error:
        details = traceback.format_exc()

        (directory / "error.txt").write_text(details)

        print(details, flush=True)
        record(stage, "FAIL", str(error))

        return 1

    return 0


def run_all():
    REPORTS.mkdir(parents=True, exist_ok=True)
    results = []

    print("\n=== 33 FEATURE TESTS ===")

    for index, function in enumerate(TESTS):
        name = f"{index + 1:02d}_{function.__name__}"
        directory = ARTIFACTS / name
        directory.mkdir(parents=True, exist_ok=True)

        print(f"\n=== {name} ===", flush=True)

        log = directory / "diagnostics.log"
        status = directory / "status.json"

        try:
            with log.open("w") as handle:
                process = subprocess.run(
                    [
                        sys.executable,
                        "-u",
                        __file__,
                        "--test",
                        str(index),
                    ],
                    stdout=handle,
                    stderr=subprocess.STDOUT,
                    timeout=180,
                )

            if status.exists():
                result = json.loads(status.read_text())
            else:
                result = {
                    "name": name,
                    "stage": "PROCESS_START",
                    "result": "FAIL",
                }

            if process.returncode != 0:
                result["result"] = "FAIL"
                result["exit_code"] = process.returncode

        except subprocess.TimeoutExpired:
            result = (
                json.loads(status.read_text())
                if status.exists()
                else {"name": name, "stage": "UNKNOWN"}
            )
            result["result"] = "TIMEOUT"

        status.write_text(json.dumps(result, indent=2))
        results.append(result)

        print(
            result["result"],
            result["stage"],
            flush=True,
        )

    print("\n=== FINAL SUMMARY ===")

    lines = []

    for result in results:
        line = (
            "{:<7} {:<35} {}".format(
                result["result"],
                result["name"],
                result["stage"],
            )
        )
        lines.append(line)
        print(line)

    passed = sum(
        r["result"] == "PASS" and r["stage"] == "STABLEHLO"
        for r in results
    )

    summary = f"PASSED: {passed}/{len(TESTS)}"

    print("\n" + summary)

    (REPORTS / "summary.txt").write_text(
        "\n".join(lines) + "\n\n" + summary + "\n"
    )

    (REPORTS / "results.json").write_text(
        json.dumps(results, indent=2)
    )

    print("\nArtifacts:", ARTIFACTS)

    return int(passed != len(TESTS))


if __name__ == "__main__":
    if len(sys.argv) == 3 and sys.argv[1] == "--test":
        sys.exit(run_test(int(sys.argv[2])))

    sys.exit(run_all())
