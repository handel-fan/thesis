"""Python language features for compiler testing."""

from functools import partial
from typing import Callable, Final, TypeAlias

import torch
from torch import Tensor

UnaryOperation: TypeAlias = Callable[[Tensor], Tensor]
FeatureResult: TypeAlias = (
    Tensor | tuple[Tensor, Tensor] | tuple[Tensor, Tensor, Tensor]
)
BinaryOperation: TypeAlias = Callable[[Tensor, Tensor], FeatureResult]
BounceResult: TypeAlias = Tensor | Callable[[], "BounceResult"]

MAX_STEPS: Final[int] = 16

# 01: Named function definitions
def named_function(x: Tensor) -> Tensor:
    """Add one to every tensor element."""
    return x + 1

# 02: Function parameters
def parameters(x: Tensor, y: Tensor) -> Tensor:
    """Add two tensor parameters."""
    return x + y

# 03: Function calls
def function_calls(x: Tensor, y: Tensor) -> Tensor:
    """Multiply a named function result by a tensor."""
    return named_function(x) * y

# 04: Anonymous functions
def anonymous_function(x: Tensor, y: Tensor) -> Tensor:
    """Define and invoke an anonymous tensor operation."""
    operation: UnaryOperation = lambda a: a + 2
    return operation(x)

# 05: Higher-order functions
def apply(f: UnaryOperation, x: Tensor) -> Tensor:
    """Apply a supplied unary function to a tensor."""
    return f(x)

def higher_order(x: Tensor, y: Tensor) -> Tensor:
    """Pass a named function to a higher-order function."""
    return apply(named_function, x)

# 06: Closures
def closures(x: Tensor, y: Tensor) -> Tensor:
    """Capture a tensor from the enclosing function scope."""
    def inner(a: Tensor) -> Tensor:
        """Add the captured tensor to the supplied tensor."""
        return a + y
    return inner(x)

# 07: Partial application
def partial_application(x: Tensor, y: Tensor) -> Tensor:
    """Bind one argument of torch.add."""
    operation: UnaryOperation = partial(torch.add, x)
    return operation(y)

# 08: Local let bindings
def let_bindings(x: Tensor, y: Tensor) -> Tensor:
    """Bind and reuse intermediate tensor expressions."""
    summed: Tensor = x + y
    doubled: Tensor = summed * 2
    return doubled - x

# 09: Numeric literals
def numeric_literals(x: Tensor, y: Tensor) -> Tensor:
    """Combine tensor arithmetic with numeric literals."""
    return x * 3.5 + 2

# 10: Arithmetic
def arithmetic(x: Tensor, y: Tensor) -> Tensor:
    """Combine four basic arithmetic operations."""
    return ((x + y) * (x - y)) / 2

# 11: Static Boolean operations
def boolean_operations(x: Tensor, y: Tensor) -> Tensor:
    """Combine predicates based on static tensor shapes."""
    has_two_rows: bool = x.shape[0] == 2
    has_two_columns: bool = y.shape[1] == 2
    if has_two_rows and has_two_columns and not False:
        return x + y
    return x - y

# 12: Tensor comparisons
def comparisons(x: Tensor, y: Tensor) -> tuple[Tensor, Tensor, Tensor]:
    """Return three elementwise comparison tensors."""
    return x > y, x == y, x < y

# 13: Static conditionals
def conditionals(x: Tensor, y: Tensor) -> Tensor:
    """Select an operation using a static tensor dimension."""
    if x.shape[0] == 2:
        return x + y
    return x - y

# 14: Nested expressions
def nested_expressions(x: Tensor, y: Tensor) -> Tensor:
    """Combine nested tensor arithmetic expressions."""
    return (x + y) * (x - y) + x @ y

# 15: Tuples and destructuring
def tuples(x: Tensor, y: Tensor) -> Tensor:
    """Construct and destructure a pair of tensors."""
    pair: tuple[Tensor, Tensor] = (x + y, x - y)
    summed: Tensor
    difference: Tensor
    summed, difference = pair
    return summed * difference

# 16: Static pattern matching
def pattern_matching(x: Tensor, y: Tensor) -> Tensor:
    """Match a statically known operation descriptor."""
    operation: tuple[str, int] = ("add", 2)
    n: int
    match operation:
        case ("add", n):
            return x + y * n
        case ("sub", n):
            return x - y * n
        case _:
            return x

# 17: Function composition
def double(x: Tensor) -> Tensor:
    """Multiply every tensor element by two."""
    return x * 2

def composition(x: Tensor, y: Tensor) -> Tensor:
    """Compose two named tensor functions."""
    return named_function(double(x))

# 18: Type annotations
def type_annotations(x: Tensor, y: Tensor) -> Tensor:
    """Add tensors using explicit type annotations."""
    return x + y

# 19: Tensor operations
def tensor_operations(x: Tensor, y: Tensor) -> Tensor:
    """Perform matrix multiplication."""
    return x @ y

# 20: Chained tensor operations
def chained_operations(x: Tensor, y: Tensor) -> Tensor:
    """Chain matrix multiplication, addition and ReLU."""
    return torch.relu(x @ y + x)

# 21: Variable references
def variable_references(x: Tensor, y: Tensor) -> Tensor:
    """Reference a tensor through successive bindings."""
    first_reference: Tensor = x
    second_reference: Tensor = first_reference
    return second_reference + y

# 22: Multiple return values
def return_values(x: Tensor, y: Tensor) -> tuple[Tensor, Tensor]:
    """Return addition and matrix multiplication together."""
    return x + y, x @ y

# 23: Constants
SCALE: Final[float] = 2.5

def constants(x: Tensor, y: Tensor) -> Tensor:
    """Use a module-level constant in tensor arithmetic."""
    return x * SCALE + y

# 24: Ordinary recursion
def recursive_sum(x: Tensor, n: int) -> Tensor:
    """Recursively add a tensor with a fixed recursion depth."""
    if n == 0:
        return x
    return x + recursive_sum(x, n - 1)

def ordinary_recursion(x: Tensor, y: Tensor) -> Tensor:
    """Invoke ordinary recursion with a fixed depth."""
    return recursive_sum(x, 4)

# 25: Tail recursion
def tail_recursive(x: Tensor, accumulator: Tensor, n: int) -> Tensor:
    """Accumulate tensor additions using tail recursion."""
    if n == 0:
        return accumulator
    return tail_recursive(
        x, accumulator + x, n - 1
    )

def tail_recursion(x: Tensor, y: Tensor) -> Tensor:
    """Invoke tail recursion with a fixed depth."""
    return tail_recursive(x, y, 4)

# 26: Trampoline
def bounce(x: Tensor, accumulator: Tensor, n: int) -> BounceResult:
    """Return a completed tensor or deferred recursive call."""
    if n == 0:
        return accumulator
    return lambda: bounce(
        x, accumulator + x, n - 1
    )

def trampoline(x: Tensor, y: Tensor) -> Tensor:
    """Invoke deferred calls until a tensor is returned."""
    result: BounceResult = bounce(x, y, 4)
    steps: int = 0

    while callable(result):
        if steps >= MAX_STEPS:
            raise RuntimeError("Trampoline limit exceeded")
        result = result()
        steps += 1

    return result

# 27: Fixed-count for loops
def for_loop(x: Tensor, y: Tensor) -> Tensor:
    """Perform repeated matrix multiplication in a fixed for loop."""
    result: Tensor = x
    iteration: int
    for iteration in range(4):
        result = result @ y
    return result

# 28: Fixed-count while loops
def while_loop(x: Tensor, y: Tensor) -> Tensor:
    """Perform repeated matrix multiplication in a fixed while loop."""
    result: Tensor = x
    iteration: int = 0
    while iteration < 4:
        result = result @ y
        iteration += 1
    return result

# 29: Broadcasting
def broadcasting(x: Tensor, y: Tensor) -> Tensor:
    """Broadcast a tensor row across another tensor."""
    return x + y[0]

# 30: Tensor reductions
def reductions(x: Tensor, y: Tensor) -> Tensor:
    """Multiply tensors and reduce along dimension one."""
    return torch.sum(x * y, dim=1)

# 31: Tensor-dependent elementwise selection
def elementwise_selection(x: Tensor, y: Tensor) -> Tensor:
    """Select elements using a tensor comparison."""
    return torch.where(x > y, x, y)

# 32: Tensor Boolean operations
def tensor_boolean_operations(x: Tensor, y: Tensor) -> Tensor:
    """Combine elementwise Boolean tensors."""
    x_positive: Tensor = x > 0
    y_positive: Tensor = y > 0
    return torch.logical_and(
        x_positive, torch.logical_not(y_positive)
    )

# 33: Combined representative ML computation
def combined_ml_computation(x: Tensor, y: Tensor) -> Tensor:
    """Apply four matrix-based layers and softmax."""
    def layer(z: Tensor) -> Tensor:
        """Apply matrix multiplication, addition and ReLU."""
        return torch.relu(z @ y + x)

    result: Tensor = x

    iteration: int
    for iteration in range(4):
        result = layer(result)

    return torch.softmax(result, dim=-1)


TESTS: list[UnaryOperation | BinaryOperation] = [
    named_function,
    parameters,
    function_calls,
    anonymous_function,
    higher_order,
    closures,
    partial_application,
    let_bindings,
    numeric_literals,
    arithmetic,
    boolean_operations,
    comparisons,
    conditionals,
    nested_expressions,
    tuples,
    pattern_matching,
    composition,
    type_annotations,
    tensor_operations,
    chained_operations,
    variable_references,
    return_values,
    constants,
    ordinary_recursion,
    tail_recursion,
    trampoline,
    for_loop,
    while_loop,
    broadcasting,
    reductions,
    elementwise_selection,
    tensor_boolean_operations,
    combined_ml_computation,
]
