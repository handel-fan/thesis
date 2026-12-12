"""Compile all 33 StableHLO programs into CUDA executable modules."""

import subprocess
from pathlib import Path

from iree.compiler.tools.binaries import find_tool

ROOT = Path(__file__).resolve().parent
ARTIFACTS = ROOT / "artifacts"
REPORTS = ROOT / "reports" / "gpu_compilation"


def main():
    REPORTS.mkdir(parents=True, exist_ok=True)

    programs = sorted(ARTIFACTS.glob("*/stablehlo.mlir"))

    if len(programs) != 33:
        raise RuntimeError(
            f"Expected 33 StableHLO programs, found {len(programs)}"
        )

    compiler = find_tool("iree-compile")

    for program in programs:
        feature = program.parent.name
        binary = program.parent / "model.vmfb"
        log = REPORTS / f"{feature}.log"

        command = [
            compiler,
            "--iree-input-type=stablehlo",
            "--iree-hal-target-device=cuda",
            "--iree-cuda-target=sm_86",
            str(program),
            "-o",
            str(binary),
        ]

        process = subprocess.run(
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

    print("PASS: 33/33 CUDA compilations")


if __name__ == "__main__":
    main()
