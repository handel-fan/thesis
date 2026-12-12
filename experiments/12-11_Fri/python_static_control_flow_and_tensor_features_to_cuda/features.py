import torch
from functools import partial

MAX_STEPS = 16

# 01: Named function definitions
def named_function(x):
    return x + 1

# 02: Function parameters
def parameters(x, y):
    return x + y

# 03: Function calls
def function_calls(x, y):
    return named_function(x) * y

# 04: Anonymous functions
def anonymous_function(x, y):
    f = lambda a: a + 2
    return f(x)

# 05: Higher-order functions
def apply(f, x):
    return f(x)

def higher_order(x, y):
    return apply(named_function, x)

# 06: Closures
def closures(x, y):
    def inner(a):
        return a + y
    return inner(x)

# 07: Partial application
def partial_application(x, y):
    f = partial(torch.add, x)
    return f(y)

# 08: Local let bindings
def let_bindings(x, y):
    a = x + y
    b = a * 2
    return b - x

# 09: Numeric literals
def numeric_literals(x, y):
    return x * 3.5 + 2

# 10: Arithmetic
def arithmetic(x, y):
    return ((x + y) * (x - y)) / 2

# 11: Static Boolean operations
def boolean_operations(x, y):
    a = x.shape[0] == 2
    b = y.shape[1] == 2
    if a and b and not False:
        return x + y
    return x - y

# 12: Tensor comparisons
def comparisons(x, y):
    return x > y, x == y, x < y

# 13: Static conditionals
def conditionals(x, y):
    if x.shape[0] == 2:
        return x + y
    return x - y

# 14: Nested expressions
def nested_expressions(x, y):
    return (x + y) * (x - y) + x @ y

# 15: Tuples and destructuring
def tuples(x, y):
    pair = (x + y, x - y)
    a, b = pair
    return a * b

# 16: Static pattern matching
def pattern_matching(x, y):
    operation = ("add", 2)
    match operation:
        case ("add", n):
            return x + y * n
        case ("sub", n):
            return x - y * n
        case _:
            return x

# 17: Function composition
def double(x):
    return x * 2

def composition(x, y):
    return named_function(double(x))

# 18: Type annotations
def type_annotations(
    x: torch.Tensor,
    y: torch.Tensor
) -> torch.Tensor:
    return x + y

# 19: Tensor operations
def tensor_operations(x, y):
    return x @ y

# 20: Chained tensor operations
def chained_operations(x, y):
    return torch.relu(x @ y + x)

# 21: Variable references
def variable_references(x, y):
    a = x
    b = a
    return b + y

# 22: Multiple return values
def return_values(x, y):
    return x + y, x @ y

# 23: Constants
SCALE = 2.5

def constants(x, y):
    return x * SCALE + y

# 24: Ordinary recursion
def recursive_sum(x, n):
    if n == 0:
        return x
    return x + recursive_sum(x, n - 1)

def ordinary_recursion(x, y):
    return recursive_sum(x, 4)

# 25: Tail recursion
def tail_recursive(x, accumulator, n):
    if n == 0:
        return accumulator
    return tail_recursive(
        x, accumulator + x, n - 1
    )

def tail_recursion(x, y):
    return tail_recursive(x, y, 4)

# 26: Trampoline
def bounce(x, accumulator, n):
    if n == 0:
        return accumulator
    return lambda: bounce(
        x, accumulator + x, n - 1
    )

def trampoline(x, y):
    result = bounce(x, y, 4)
    steps = 0

    while callable(result):
        if steps >= MAX_STEPS:
            raise RuntimeError("Trampoline limit exceeded")
        result = result()
        steps += 1

    return result

# 27: Fixed-count for loops
def for_loop(x, y):
    result = x
    for i in range(4):
        result = result @ y
    return result

# 28: Fixed-count while loops
def while_loop(x, y):
    result = x
    i = 0
    while i < 4:
        result = result @ y
        i += 1
    return result

# 29: Broadcasting
def broadcasting(x, y):
    return x + y[0]

# 30: Tensor reductions
def reductions(x, y):
    return torch.sum(x * y, dim=1)

# 31: Tensor-dependent elementwise selection
def elementwise_selection(x, y):
    return torch.where(x > y, x, y)

# 32: Tensor Boolean operations
def tensor_boolean_operations(x, y):
    a = x > 0
    b = y > 0
    return torch.logical_and(
        a, torch.logical_not(b)
    )

# 33: Combined representative ML computation
def combined_ml_computation(x, y):
    def layer(z):
        return torch.relu(z @ y + x)

    result = x

    for i in range(4):
        result = layer(result)

    return torch.softmax(result, dim=-1)


TESTS = [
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
