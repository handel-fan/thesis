from pathlib import Path
import sys
import json

import numpy as np
from numpy.typing import NDArray
import iree.runtime as rt

Array = NDArray[np.generic]
Value = rt.DeviceArray | np.ndarray
Result = Value | tuple[Value, ...] | list[Value]


def to_host(value: Value) -> Array:
    if isinstance(value, rt.DeviceArray):
        return value.to_host()
    return np.asarray(value)


def normalize(result: Result) -> tuple[Array, ...]:
    if isinstance(result, (tuple, list)):
        return tuple(to_host(value) for value in result)
    return (to_host(result),)


def compare(actual: Array, expected: Array) -> None:
    print("Expected:", expected)
    print("Actual:  ", actual)

    assert actual.shape == expected.shape

    if expected.dtype == np.bool_:
        assert actual.dtype in (
            np.dtype("bool"),
            np.dtype("int8"),
            np.dtype("uint8"),
        )
        np.testing.assert_array_equal(actual, expected)
    else:
        assert actual.dtype == expected.dtype

        np.testing.assert_allclose(
            actual,
            expected,
            rtol=1e-5,
            atol=1e-5,
            equal_nan=False,
        )


def main() -> None:
    binary: Path = Path(sys.argv[1])
    references: Path = Path(sys.argv[2])
    name: str = binary.parent.name

    module = rt.load_vm_flatbuffer(
        binary.read_bytes(),
        driver="cuda",
    )

    names: list[str] = module.vm_module.function_names

    print("Exported functions:", names)

    entry: str

    if "main" in names:
        entry = "main"
    elif "forward" in names:
        entry = "forward"
    else:
        candidates: list[str] = [
            n for n in names if not n.startswith("__")
        ]
        assert len(candidates) == 1, candidates
        entry = candidates[0]

    vm_function = module.vm_module.lookup_function(entry)
    reflection: dict[str, str] = vm_function.reflection

    print("Entry:", entry)
    print("Reflection:", reflection)

    argument_count: int = 2

    if "iree.abi" in reflection:
        abi = json.loads(reflection["iree.abi"])
        argument_count = len(abi["a"])

    assert argument_count in (1, 2)
    print("Argument count:", argument_count)

    function = module[entry]

    for case in (1, 2):
        print("=== CASE", case, "===")

        with np.load(
            references / f"{name}_{case}.npz",
            allow_pickle=False,
        ) as data:

            inputs: list[Array] = [
                data["input_0"],
                data["input_1"],
            ][:argument_count]

            expected: tuple[Array, ...] = tuple(
                data[key]
                for key in sorted(data.files)
                if key.startswith("expected_")
            )

            result: Result = function(*inputs)
            actual: tuple[Array, ...] = normalize(result)

            assert len(actual) == len(expected)

            for a, b in zip(actual, expected):
                compare(a, b)

            print(f"PASS_CASE_{case}", flush=True)


if __name__ == "__main__":
    main()
