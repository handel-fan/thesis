import subprocess
import traceback
import functools
import tempfile
from pathlib import Path

import numpy as np
import torch
from torch_mlir import fx
import iree.runtime as rt


CONSTANT = 4


# ==========================================
# LANGUAGE FEATURE IMPLEMENTATIONS
# ==========================================

def add(x, y):
    result = x + y
    return result


def named_function(x, y):
    result = add(x, y)
    return result


def anonymous_function(x, y):
    operation = lambda a, b: a + b
    result = operation(x, y)
    return result


def apply_function(operation, x, y):
    result = operation(x, y)
    return result


def higher_order_function(x, y):
    result = apply_function(add, x, y)
    return result


def closure(x, y):

    def inner(value):
        result = value + y
        return result

    result = inner(x)
    return result


def partial_application(x, y):
    operation = functools.partial(add, x)
    result = operation(y)
    return result


def local_bindings(x, y):
    left = x
    right = y
    result = left + right
    return result


def numeric_literals(x, y):
    intermediate = x + y
    result = intermediate + 7
    return result


def arithmetic(x, y):
    added = x + y
    subtracted = x - y
    multiplied = added * subtracted
    divided = multiplied / y
    return divided


def boolean_operations(x, y):
    first = x > y
    second = x > 0
    third = y < 0

    combined = torch.logical_and(first, second)
    negated = torch.logical_not(third)
    result = torch.logical_and(combined, negated)

    return result


def comparison(x, y):
    result = x <= y
    return result


def static_conditional(x, y):
    if x.ndim == 0:
        result = x + y
    else:
        result = x - y

    return result


def dynamic_python_conditional(x, y):
    if x > y:
        result = x + y
    else:
        result = x - y

    return result


def conditional_true(x, y):
    return x + y


def conditional_false(x, y):
    return x - y


def structured_conditional(x, y):
    predicate = x > y

    result = torch.cond(
        predicate,
        conditional_true,
        conditional_false,
        (x, y),
    )

    return result


def nested_expressions(x, y):
    return (x + y) * y


def tuple_destructuring(x, y):
    pair = (x, y)
    left, right = pair
    result = left + right
    return result


def tuple_return(x, y):
    first = x + y
    second = x - y
    return first, second


def pattern_matching(x, y):
    expression = ("add", x, y)

    match expression:
        case ("add", left, right):
            return left + right
        case ("subtract", left, right):
            return left - right

    raise ValueError("Unsupported expression")


def dynamic_pattern_matching(x, y):
    match x:
        case 6:
            return x + y
        case _:
            return x - y


def add_one(x):
    return x + 1


def double(x):
    return x * 2


def compose(first, second):

    def combined(value):
        intermediate = first(value)
        result = second(intermediate)
        return result

    return combined


def function_composition(x, y):
    operation = compose(add_one, double)
    initial = x + y
    result = operation(initial)
    return result


def type_annotations(
    x: torch.Tensor,
    y: torch.Tensor,
) -> torch.Tensor:
    result: torch.Tensor = x + y
    return result


def constants(x, y):
    intermediate = x + y
    result = intermediate + CONSTANT
    return result


def tensor_operations(x, y):
    result = torch.matmul(x, y)
    return result


def chained_tensor_operations(x, y):
    product = torch.matmul(x, y)
    added = product + x
    result = added * 2
    return result


# ==========================================
# RECURSION AND LOOPS
# ==========================================

def tail_recursive_helper(remaining, value):

    if remaining == 0:
        return value

    next_remaining = remaining - 1
    next_value = value + 1

    return tail_recursive_helper(
        next_remaining,
        next_value,
    )


def static_tail_recursion(x, y):
    initial = x + y
    result = tail_recursive_helper(3, initial)
    return result


def static_python_while(x, y):
    remaining = 3
    value = x + y

    while remaining > 0:
        value = value + 1
        remaining = remaining - 1

    return value


def dynamic_python_while(count, matrix):
    remaining = count
    value = matrix

    while remaining > 0:
        value = torch.matmul(value, value)
        remaining = remaining - 1

    return value


def loop_condition(remaining, matrix):
    return remaining > 0


def loop_body(remaining, matrix):
    next_remaining = remaining - 1
    next_matrix = torch.matmul(matrix, matrix)

    return next_remaining, next_matrix


def structured_while(count, matrix):

    final_count, final_matrix = torch.while_loop(
        loop_condition,
        loop_body,
        (count, matrix),
    )

    return final_matrix


# ==========================================
# EXPERIMENT DRIVER
# ==========================================

class Model(torch.nn.Module):

    def __init__(self, operation):
        super().__init__()
        self.operation = operation

    def forward(self, x, y):
        result = self.operation(x, y)
        return result


def check_result(actual, expected):

    if isinstance(expected, tuple):

        if len(actual) != len(expected):
            raise AssertionError("Incorrect result count")

        for index in range(len(expected)):
            check_result(actual[index], expected[index])

        return

    if isinstance(actual, torch.Tensor):
        actual = actual.detach().cpu().numpy()

    elif hasattr(actual, "to_host"):
        actual = actual.to_host()

    expected_array = np.asarray(expected)

    np.testing.assert_allclose(
        actual,
        expected_array,
        rtol=1e-5,
        atol=1e-5,
    )


def run_test(
    artifacts,
    name,
    operation,
    examples,
    required_ir_operations=(),
):

    print()
    print("=" * 60)
    print("TEST:", name)
    print("=" * 60)

    directory = artifacts / name
    directory.mkdir(exist_ok=True)

    model = Model(operation).eval()

    stage = "PYTHON EXECUTION"

    try:

        print("STAGE:", stage)

        for inputs, expected in examples:
            result = model(*inputs)
            check_result(result, expected)

        print("PASS:", stage)

        example_inputs = examples[0][0]

        stage = "PYTORCH EXPORT"
        print("STAGE:", stage)

        exported = torch.export.export(
            model,
            example_inputs,
        )

        graph_path = directory / "exported_graph.txt"
        graph_path.write_text(str(exported))

        print("PASS:", stage)

        stage = "STABLEHLO LOWERING"
        print("STAGE:", stage)

        module = fx.export_and_import(
            model,
            *example_inputs,
            output_type="stablehlo",
        )

        stablehlo = str(module)

        mlir_path = directory / "model.mlir"
        mlir_path.write_text(stablehlo)

        if required_ir_operations:

            operation_found = False

            for required in required_ir_operations:
                if required in stablehlo:
                    operation_found = True

            if not operation_found:
                raise AssertionError(
                    "Required control-flow operation missing: "
                    + str(required_ir_operations)
                )

        print("PASS:", stage)

        stage = "CUDA COMPILATION"
        print("STAGE:", stage)

        binary_path = directory / "model.vmfb"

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

        print("PASS:", stage)

        stage = "CUDA EXECUTION"
        print("STAGE:", stage)

        binary = binary_path.read_bytes()

        compiled = rt.load_vm_flatbuffer(
            binary,
            driver="cuda",
        )

        for inputs, expected in examples:

            numpy_inputs = []

            for value in inputs:
                numpy_inputs.append(value.numpy())

            actual = compiled.main(*numpy_inputs)

            check_result(actual, expected)

            print("Result:", actual)
            print("PASS: Result matches reference")

        print("PASS:", stage)
        print("FINAL RESULT: PASS")

        return name, "PASS"

    except Exception:

        error = traceback.format_exc()

        error_path = directory / "error.txt"
        error_path.write_text(error)

        print(error)
        print("FINAL RESULT: FAILED AT", stage)

        return name, "FAILED AT " + stage


# ==========================================
# INPUTS AND EXPECTED RESULTS
# ==========================================

def scalar_examples(first_expected, second_expected):

    first_x = torch.tensor(6.0, dtype=torch.float32)
    first_y = torch.tensor(2.0, dtype=torch.float32)

    second_x = torch.tensor(3.0, dtype=torch.float32)
    second_y = torch.tensor(4.0, dtype=torch.float32)

    return [
        ((first_x, first_y), first_expected),
        ((second_x, second_y), second_expected),
    ]


def main():

    print("=== ENVIRONMENT ===")
    print("PyTorch:", torch.__version__)
    print("CUDA version:", torch.version.cuda)

    artifact_root = Path(__file__).resolve().parent / "artifacts"

    artifacts = Path(
        tempfile.mkdtemp(
            prefix="run_",
            dir=artifact_root,
        )
    )

    print("Artifacts:", artifacts)

    matrix_a = torch.tensor(
        [[1, 2], [3, 4]],
        dtype=torch.float32,
    )

    matrix_b = torch.tensor(
        [[2, 1], [1, 2]],
        dtype=torch.float32,
    )

    matrix_examples = [
        (
            (matrix_a, matrix_b),
            [[4, 5], [10, 11]],
        ),
        (
            (matrix_b, matrix_a),
            [[5, 8], [7, 10]],
        ),
    ]

    chained_examples = [
        (
            (matrix_a, matrix_b),
            [[10, 14], [26, 30]],
        ),
        (
            (matrix_b, matrix_a),
            [[14, 18], [16, 24]],
        ),
    ]

    loop_matrix = torch.tensor(
        [[1, 1], [0, 1]],
        dtype=torch.float32,
    )

    loop_examples = []

    for count in [3, 0, 1, 5]:

        count_tensor = torch.tensor(
            count,
            dtype=torch.int32,
        )

        expected = [
            [1, 2 ** count],
            [0, 1],
        ]

        example = (
            (count_tensor, loop_matrix),
            expected,
        )

        loop_examples.append(example)

    tests = [

        ("01_named_functions_parameters_calls_returns",
         named_function, scalar_examples(8, 7), ()),

        ("02_anonymous_functions",
         anonymous_function, scalar_examples(8, 7), ()),

        ("03_higher_order_functions",
         higher_order_function, scalar_examples(8, 7), ()),

        ("04_closures",
         closure, scalar_examples(8, 7), ()),

        ("05_partial_application",
         partial_application, scalar_examples(8, 7), ()),

        ("06_local_bindings_and_references",
         local_bindings, scalar_examples(8, 7), ()),

        ("07_numeric_literals",
         numeric_literals, scalar_examples(15, 14), ()),

        ("08_arithmetic",
         arithmetic, scalar_examples(16, -1.75), ()),

        ("09_boolean_operations",
         boolean_operations, scalar_examples(True, False), ()),

        ("10_comparisons",
         comparison, scalar_examples(False, True), ()),

        ("11_static_python_if",
         static_conditional, scalar_examples(8, 7), ()),

        ("12_dynamic_python_if",
         dynamic_python_conditional, scalar_examples(8, -1), ()),

        ("13_structured_torch_cond",
         structured_conditional, scalar_examples(8, -1),
         ("stablehlo.if", "stablehlo.case")),

        ("14_nested_expressions",
         nested_expressions, scalar_examples(16, 28), ()),

        ("15_tuple_destructuring",
         tuple_destructuring, scalar_examples(8, 7), ()),

        ("16_tuple_return",
         tuple_return, scalar_examples((8, 4), (7, -1)), ()),

        ("17_pattern_matching",
         pattern_matching, scalar_examples(8, 7), ()),

        ("18_dynamic_pattern_matching",
         dynamic_pattern_matching, scalar_examples(8, -1), ()),

        ("19_function_composition",
         function_composition, scalar_examples(18, 16), ()),

        ("20_type_annotations",
         type_annotations, scalar_examples(8, 7), ()),

        ("21_constants",
         constants, scalar_examples(12, 11), ()),

        ("22_tensor_operations",
         tensor_operations, matrix_examples, ()),

        ("23_chained_tensor_operations",
         chained_tensor_operations, chained_examples, ()),

        ("24_static_tail_recursion",
         static_tail_recursion, scalar_examples(11, 10), ()),

        ("25_static_python_while",
         static_python_while, scalar_examples(11, 10), ()),

        ("26_dynamic_python_while",
         dynamic_python_while, loop_examples, ("stablehlo.while",)),

        ("27_structured_torch_while",
         structured_while, loop_examples, ("stablehlo.while",)),
    ]

    results = []

    for name, operation, examples, required_operations in tests:

        result = run_test(
            artifacts,
            name,
            operation,
            examples,
            required_operations,
        )

        results.append(result)

    print()
    print("=" * 60)
    print("FINAL SUMMARY")
    print("=" * 60)

    passed = 0
    failed = 0

    summary_lines = []

    for name, result in results:

        line = result + " | " + name

        print(line)
        summary_lines.append(line)

        if result == "PASS":
            passed = passed + 1
        else:
            failed = failed + 1

    print()
    print("PASSED:", passed)
    print("FAILED:", failed)
    print("TOTAL:", len(results))
    print("ARTIFACTS:", artifacts)

    summary_path = artifacts / "summary.txt"
    summary_path.write_text("\n".join(summary_lines) + "\n")

    if failed > 0:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
