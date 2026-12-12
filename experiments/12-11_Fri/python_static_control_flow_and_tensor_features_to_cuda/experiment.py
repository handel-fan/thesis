"""Compile and validate Python language features through StableHLO."""

import sys
import json
import traceback
import subprocess

from pathlib import Path
from typing import Final, Literal, NotRequired, TextIO, TypedDict, cast

import torch
from torch import Tensor
from torch_mlir import fx, ir
from torch_mlir.compiler_utils import (
    OutputType,
    lower_mlir_module,
)

from features import (
    TESTS,
    UnaryOperation,
    BinaryOperation,
    FeatureResult,
)

ROOT: Final[Path] = Path(__file__).resolve().parent
ARTIFACTS: Final[Path] = ROOT / "artifacts"
REPORTS: Final[Path] = ROOT / "reports"

CompilationStage = Literal[
    "PYTORCH_EXECUTION",
    "PYTORCH_EXPORT",
    "TORCH_BACKEND_IR",
    "STABLEHLO",
    "PROCESS_START",
    "UNKNOWN",
]

TestOutcome = Literal[
    "RUNNING",
    "PASS",
    "FAIL",
    "TIMEOUT",
]

FeatureFunction = UnaryOperation | BinaryOperation
TensorInputs = tuple[Tensor, Tensor]


class TestResult(TypedDict):
    """Describe the recorded result of a feature compilation test."""

    name: str
    stage: CompilationStage
    result: TestOutcome
    error: NotRequired[str | None]
    exit_code: NotRequired[int]


assert len(TESTS) == 33
assert len({function.__name__ for function in TESTS}) == 33


class Model(torch.nn.Module):
    """Adapt a Python feature function for PyTorch export."""

    def __init__(
        self: "Model",
        function: FeatureFunction,
    ) -> None:
        """Store the feature function to be executed and exported."""
        super().__init__()
        self.function: FeatureFunction = function

    def forward(
        self: "Model",
        x: Tensor,
        y: Tensor,
    ) -> FeatureResult:
        """Execute the feature function with its required arguments."""
        if self.function.__name__ == "named_function":
            return cast(UnaryOperation, self.function)(x)

        return cast(BinaryOperation, self.function)(x, y)


def run_test(index: int) -> int:
    """Execute and lower one feature, returning a process exit code."""

    function: FeatureFunction = TESTS[index]
    name: str = f"{index + 1:02d}_{function.__name__}"

    directory: Path = ARTIFACTS / name
    directory.mkdir(parents=True, exist_ok=True)

    status: Path = directory / "status.json"

    def record(
        stage: CompilationStage,
        result: TestOutcome,
        error: str | None = None,
    ) -> None:
        """Persist and print the current compilation stage result."""

        status_record: TestResult = {
            "name": name,
            "stage": stage,
            "result": result,
            "error": error,
        }

        status.write_text(json.dumps(status_record, indent=2))

        print(f"{stage}: {result}", flush=True)

    x: Tensor = torch.tensor([
        [1.0, -2.0],
        [3.0, 4.0],
    ], dtype=torch.float32)

    y: Tensor = torch.tensor([
        [2.0, 1.0],
        [-1.0, 2.0],
    ], dtype=torch.float32)

    model: Model = Model(function).eval()

    inputs: TensorInputs = (x, y)
    alternate_inputs: TensorInputs = (x + 1, y - 0.5)

    stage: CompilationStage = "PYTORCH_EXECUTION"

    try:
        record(stage, "RUNNING")

        with torch.no_grad():
            expected: FeatureResult = model(*inputs)
            alternate_expected: FeatureResult = model(*alternate_inputs)

        (directory / "expected.txt").write_text(
            repr(expected) + "\n" + repr(alternate_expected)
        )

        record(stage, "PASS")

        stage = "PYTORCH_EXPORT"
        record(stage, "RUNNING")

        exported: torch.export.ExportedProgram = torch.export.export(
            model,
            inputs,
            strict=False,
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

        module: ir.Module = fx.export_and_import(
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

        stablehlo_text: str = str(module)

        (directory / "stablehlo.mlir").write_text(stablehlo_text)

        operation_count: int = stablehlo_text.count("stablehlo.")

        print("StableHLO operation count:", operation_count)

        record(stage, "PASS")

    except Exception as error:
        details: str = traceback.format_exc()

        (directory / "error.txt").write_text(details)

        print(details, flush=True)
        record(stage, "FAIL", str(error))

        return 1

    return 0


def run_all() -> int:
    """Run all feature tests in isolated subprocesses and report results."""

    REPORTS.mkdir(parents=True, exist_ok=True)

    results: list[TestResult] = []

    print("\n=== 33 FEATURE TESTS ===")

    index: int
    function: FeatureFunction
    result: TestResult

    for index, function in enumerate(TESTS):
        name: str = f"{index + 1:02d}_{function.__name__}"

        directory: Path = ARTIFACTS / name
        directory.mkdir(parents=True, exist_ok=True)

        print(f"\n=== {name} ===", flush=True)

        log: Path = directory / "diagnostics.log"
        status: Path = directory / "status.json"

        command: list[str] = [
            sys.executable,
            "-u",
            __file__,
            "--test",
            str(index),
        ]

        try:
            handle: TextIO

            with log.open("w") as handle:
                process: subprocess.CompletedProcess[bytes] = (
                    subprocess.run(
                        command,
                        stdout=handle,
                        stderr=subprocess.STDOUT,
                        timeout=180,
                    )
                )

            if status.exists():
                result = cast(
                    TestResult,
                    json.loads(status.read_text()),
                )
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
                cast(TestResult, json.loads(status.read_text()))
                if status.exists()
                else {
                    "name": name,
                    "stage": "UNKNOWN",
                    "result": "TIMEOUT",
                }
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

    lines: list[str] = []

    for result in results:
        line: str = "{:<7} {:<35} {}".format(
            result["result"],
            result["name"],
            result["stage"],
        )

        lines.append(line)
        print(line)

    passed: int = sum(
        result["result"] == "PASS"
        and result["stage"] == "STABLEHLO"
        for result in results
    )

    summary: str = f"PASSED: {passed}/{len(TESTS)}"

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
