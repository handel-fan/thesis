"""Input tensor definitions shared by all 33 feature tests."""

from typing import TypeAlias

import torch
from torch import Tensor

TensorInputs: TypeAlias = tuple[Tensor, Tensor]


def make_test_cases() -> tuple[TensorInputs, TensorInputs]:
    """Construct the two independent input cases for each feature."""

    x: Tensor = torch.tensor(
        [[1.0, -2.0], [3.0, 4.0]],
        dtype=torch.float32,
    )

    y: Tensor = torch.tensor(
        [[2.0, 1.0], [-1.0, 2.0]],
        dtype=torch.float32,
    )

    first_case: TensorInputs = (x, y)
    second_case: TensorInputs = (x + 1, y - 0.5)

    return first_case, second_case
