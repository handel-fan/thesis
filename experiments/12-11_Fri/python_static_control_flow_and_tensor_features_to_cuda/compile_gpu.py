"""Compile StableHLO programs into CUDA-targeted IREE executable modules."""

import subprocess

from pathlib import Path
from typing import Final

from iree.compiler.tools.binaries import find_tool

ROOT: Final[Path] = Path(__file__).resolve().parent
ARTIFACTS: Final[Path] = ROOT / "artifacts"
REPORTS: Final[Path] = ROOT / "reports" / "gpu_compilation"

EXPECTED_PROGRAM_COUNT: Final[int] = 33
CUDA_TARGET: Final[str] = "sm_86"


def compile_program(
    compiler: str,
    program: Path,
) -> None:
    """Compile one StableHLO program and persist compiler diagnostics."""

    feature: str = program.parent.name
    binary: Path = program.parent / "model.vmfb"
    log: Path = REPORTS / f"{feature}.log"

    command: list[str] = [
        compiler,
        "--iree-input-type=stablehlo",
        "--iree-hal-target-device=cuda",
        f"--iree-cuda-target={CUDA_TARGET}",
        str(program),
        "-o",
        str(binary),
    ]

    process: subprocess.CompletedProcess[str] = subprocess.run(
        command,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )

    log.write_text(process.stdout)

    if process.returncode != 0:
        print(process.stdout)
        raise RuntimeError(f"Compilation failed: {feature}")

    if not binary.is_file():
        raise RuntimeError(f"Missing GPU binary: {feature}")

    print(f"PASS: {feature}", flush=True)


def main() -> None:
    """Discover and compile all 33 StableHLO feature programs."""

    REPORTS.mkdir(parents=True, exist_ok=True)

    programs: list[Path] = sorted(
        ARTIFACTS.glob("*/stablehlo.mlir")
    )

    if len(programs) != EXPECTED_PROGRAM_COUNT:
        raise RuntimeError(
            f"Expected {EXPECTED_PROGRAM_COUNT} StableHLO programs, "
            f"found {len(programs)}"
        )

    compiler: str = find_tool("iree-compile")

    program: Path

    for program in programs:
        compile_program(compiler, program)

    print(
        f"PASS: {len(programs)}/{EXPECTED_PROGRAM_COUNT} "
        "CUDA compilations"
    )


if __name__ == "__main__":
    main()
