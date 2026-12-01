# Jegan Graduate Thesis

## Overview

**Execute formally verified machine learning models on GPUs**

Write machine learning programs in Lean using TensorLib, formally verify properties such as numerical error bounds using Lean's theorem proving capabilities, then transpile the verified programs to PyTorch for GPU execution, with an idea of how error accrues in your model.

This project also explores downstream compilation through Torch-MLIR and IREE,
and benchmarks them against naive Lean execution of the written machine learning
programs.

## Motivation

Numerical errors can accumulate across millions of tensor operations in machine learning models. Formal verification allows the user to establish mathematical guarantees on error accrual, reducing hallucination risk.

## Current Architecture

## Proposed Architecture

## Current TensorLib Examples

### Lean → PyTorch

## Proposed Compilation Examples

### Lean → StableHLO

## Challenges

- **Lean language coverage:** Determining which Lean language constructs to support.
- **Architecture:** The compiler architecture has been reworked several times as limitations in previous approaches have surfaced.
- **Compiler pass placement:** Determining which stage of Lean's compilation pipeline is most suitable for transpilation.
- **Tensor metadata:** Preserving tensor shapes and data types throughout compilation.
- **Higher-order functions:** Determining how to lower Lean's functional abstractions.
- **Correctness:** Ensuring transpilation preserves the properties verified in Lean.
- **Research scope:** Determining how much of Lean can reasonably be supported within a master's thesis.
