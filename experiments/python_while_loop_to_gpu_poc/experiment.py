import sys
import subprocess
from pathlib import Path

import numpy as np
import torch
from torch_mlir import fx
import iree.runtime as rt


ARTIFACTS = Path(__file__).resolve().parent / "artifacts"


def loop_condition(remaining, matrix):
    should_continue = remaining > 0
    return should_continue


def loop_body(remaining, matrix):
    next_remaining = remaining - 1
    next_matrix = torch.matmul(matrix, matrix)

    return next_remaining, next_matrix


class Model(torch.nn.Module):

    def forward(self, count, matrix):

        final_count, final_matrix = torch.while_loop(
            loop_condition,
            loop_body,
            (count, matrix),
        )

        return final_matrix


def reference_result(count, matrix):

    result = matrix.clone()

    for iteration in range(count):
        result = torch.matmul(result, result)

    return result


def main():

    print("=== ENVIRONMENT ===")
    print("Python:", sys.version)
    print("PyTorch:", torch.__version__)
    print("PyTorch CUDA:", torch.version.cuda)
    print("torch.while_loop available:", hasattr(torch, "while_loop"))

    model = Model().eval()

    matrix = torch.tensor(
        [[1, 1], [0, 1]],
        dtype=torch.float32,
    )

    example_count = torch.tensor(3, dtype=torch.int32)

    print("=== STAGE 1: PYTORCH EXECUTION ===")

    actual = model(example_count, matrix)
    expected = reference_result(3, matrix)

    torch.testing.assert_close(actual, expected)

    print(actual)
    print("PASS: PyTorch while_loop")

    print("=== STAGE 2: PYTORCH EXPORT ===")

    exported = torch.export.export(
        model,
        (example_count, matrix),
    )

    graph = str(exported.graph_module.graph)

    print(exported)

    (ARTIFACTS / "exported_graph.txt").write_text(
        str(exported)
    )

    assert "higher_order.while_loop" in graph

    print("PASS: Loop preserved in exported graph")

    print("=== STAGE 3: STABLEHLO LOWERING ===")

    module = fx.export_and_import(
        model,
        example_count,
        matrix,
        output_type="stablehlo",
    )

    stablehlo = str(module)

    mlir_path = ARTIFACTS / "model.mlir"

    mlir_path.write_text(stablehlo)

    print(stablehlo)

    assert "stablehlo.while" in stablehlo

    print("PASS: stablehlo.while generated")

    print("=== STAGE 4: CUDA COMPILATION ===")

    binary_path = ARTIFACTS / "model.vmfb"

    subprocess.run(
        [
            "iree-compile",
            "--iree-input-type=stablehlo",
            "--iree-hal-target-device=cuda",
            "--iree-cuda-target=sm_86",
            str(mlir_path),
            "-o",
            str(binary_path),
        ],
        check=True,
    )

    print("PASS: CUDA compilation")

    print("=== STAGE 5: CUDA EXECUTION ===")

    binary = binary_path.read_bytes()

    compiled = rt.load_vm_flatbuffer(
        binary,
        driver="cuda",
    )

    for count in [0, 1, 3, 5]:

        count_tensor = torch.tensor(
            count,
            dtype=torch.int32,
        )

        expected = reference_result(count, matrix)

        device_result = compiled.main(
            count_tensor.numpy(),
            matrix.numpy(),
        )

        actual = device_result.to_host()

        np.testing.assert_allclose(
            actual,
            expected.numpy(),
            rtol=1e-5,
            atol=1e-5,
        )

        print("Iteration count:", count)
        print(actual)
        print("PASS")

    print("=== ALL TESTS PASSED ===")


if __name__ == "__main__":
    main()
