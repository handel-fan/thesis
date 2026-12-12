from pathlib import Path
import sys

import numpy as np
import torch
from torch import Tensor

SOURCE: Path = Path(sys.argv[1])
OUT: Path = Path(sys.argv[2])

sys.path.insert(0, str(SOURCE))
from features import TESTS

TensorResult = Tensor | tuple[Tensor, ...]


def normalize(result: TensorResult) -> tuple[Tensor, ...]:
    return result if isinstance(result, tuple) else (result,)


def main() -> None:
    x: Tensor = torch.tensor(
        [[1., -2.], [3., 4.]], dtype=torch.float32
    )
    y: Tensor = torch.tensor(
        [[2., 1.], [-1., 2.]], dtype=torch.float32
    )

    cases: list[tuple[Tensor, Tensor]] = [
        (x, y),
        (x + 1, y - 0.5),
    ]

    for index, function in enumerate(TESTS, 1):
        name: str = f"{index:02d}_{function.__name__}"

        for case, (a, b) in enumerate(cases, 1):
            with torch.no_grad():
                result: TensorResult = (
                    function(a) if index == 1
                    else function(a, b)
                )

            arrays: dict[str, np.ndarray] = {
                "input_0": a.numpy(),
                "input_1": b.numpy(),
            }

            for j, output in enumerate(normalize(result)):
                arrays[f"expected_{j}"] = output.numpy()

            np.savez(
                OUT / f"{name}_{case}.npz",
                **arrays,
            )

        print("PASS REFERENCE:", name)


if __name__ == "__main__":
    main()
