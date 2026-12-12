/-
Compile-time experiment: find calls to a function tagged @[ltom_poc],
read its declared tensor types, and write a StableHLO matmul template.

This pass observes LCNF; it does not change the compiled Lean program.
It does not translate arbitrary function bodies or construct a custom AST yet.

Reading order (execution during compilation):
  inspectCompiledDeclaration -> inspectFunctionBody -> inspectCodeNode
  -> inspectFunctionCall -> readFunctionSignature -> readMlirTensorType
  -> readDimensions -> readNaturalNumber
  inspectFunctionCall -> emitStableHLO

Style: use obj.field only for structure fields; call other functions explicitly.
`Option T` means a value of type T or none. `CompilerM T` is a compiler
computation producing T, with access to compiler effects. `Unit` carries no
useful result. In CompilerM, `pure ()` means finish without doing anything.
-/

import Lean
import TensorLib.Ufunc

-- 1. Tensor type and marker --------------------------------------------------

namespace LtomPoc

-- The dimensions and elementType are type parameters, not stored fields.
-- raw is the actual TensorLib tensor; the wrapper does not validate its shape.
structure TypedTensor (dimensions : List Nat) (elementType : TensorLib.Dtype) where
  raw : TensorLib.Tensor

end LtomPoc

-- Register the attribute used by Main.lean to mark the target function.
initialize ltomPocAttr : Lean.TagAttribute ←
  Lean.registerTagAttribute `ltom_poc "Find this function during early LCNF compilation"

-- 2. Read natural-number literals and tensor shapes -------------------------

-- Input: an Expr representing a natural-number literal, e.g. 2.
-- Output: some 2, or none if the expression is not a supported literal.
-- Expr is Lean's data structure representing elaborated terms and types.
private def readNaturalNumber (expression : Lean.Expr) : Option Nat :=
  match expression with
  | Lean.Expr.lit (Lean.Literal.natVal number) =>
    Option.some number
  | _ =>
    -- An overloaded numeric literal may be an application of OfNat.ofNat.
    -- Double backticks produce a declaration name, not a function call.
    if Lean.Expr.isAppOf expression ``OfNat.ofNat then
      let argumentsArray := Lean.Expr.getAppArgs expression
      let argumentsList := Array.toList argumentsArray
      -- Arguments: type, literal number, typeclass instance.
      match argumentsList with
      | [_, Lean.Expr.lit (Lean.Literal.natVal number), _] =>
        Option.some number
      | _ => Option.none
    else
      Option.none

-- Input: an Expr representing a list of natural numbers, e.g. [2, 2].
-- Output: some [2, 2] as an ordinary List Nat, or none.
-- partial permits recursion without a termination proof.
private partial def readDimensions (expression : Lean.Expr) : Option (List Nat) :=
  if Lean.Expr.isAppOf expression `List.nil then
    Option.some []
  else if Lean.Expr.isAppOf expression `List.cons then
    let argumentsArray := Lean.Expr.getAppArgs expression
    let argumentsList := Array.toList argumentsArray
    -- Arguments: element type, first element, remaining list.
    match argumentsList with
    | [_, firstDimensionExpression, remainingDimensionsExpression] =>
      match readNaturalNumber firstDimensionExpression with
      | Option.none => Option.none
      | Option.some firstDimension =>
        match readDimensions remainingDimensionsExpression with
        | Option.none => Option.none
        | Option.some remainingDimensions =>
          Option.some (List.cons firstDimension remainingDimensions)
    | _ => Option.none
  else
    Option.none

-- 3. Read tensor types and function signatures ------------------------------

-- Input: an Expr representing TypedTensor [2, 2] Dtype.float32.
-- Output: some "tensor<2x2xf32>", or none for an unsupported type.
private def readMlirTensorType (expression : Lean.Expr) : Option String := do
  if not (Lean.Expr.isAppOf expression ``LtomPoc.TypedTensor) then
    Option.none
  else
    let argumentsArray := Lean.Expr.getAppArgs expression
    let argumentsList := Array.toList argumentsArray

    match argumentsList with
    | [dimensionsExpression, elementTypeExpression] =>
      -- In an Option computation, ← extracts the result of some or returns none.
      let dimensions ← readDimensions dimensionsExpression

      match elementTypeExpression with
      | Lean.Expr.const elementTypeName _ =>
        if elementTypeName == ``TensorLib.Dtype.float32 then
          let dimensionsAsStrings := List.map toString dimensions
          let shapeText := String.intercalate "x" dimensionsAsStrings
          return "tensor<" ++ shapeText ++ "xf32>"
        else
          Option.none
      | _ => Option.none
    | _ => Option.none

private structure MatmulTypes where
  leftOperandType : String
  rightOperandType : String
  resultType : String

-- Input: an Expr representing a function's declared type, A -> B -> C.
-- Output: three MLIR type strings in MatmulTypes, or none.
-- forallE represents a function parameter and the remaining function type.
-- Its four fields are parameter name, parameter type, body type, binder info.
private def readFunctionSignature (functionType : Lean.Expr) : Option MatmulTypes := do
  match functionType with
  | Lean.Expr.forallE _ leftParameterType remainingFunctionType _ =>
    match remainingFunctionType with
    | Lean.Expr.forallE _ rightParameterType resultType _ =>
      -- Each ← returns none from this function if the type cannot be read.
      let leftOperandType ← readMlirTensorType leftParameterType
      let rightOperandType ← readMlirTensorType rightParameterType
      let outputType ← readMlirTensorType resultType
      return {
        leftOperandType := leftOperandType
        rightOperandType := rightOperandType
        resultType := outputType
      }
    | _ => Option.none
  | _ => Option.none

-- 4. Write the StableHLO template -------------------------------------------

-- Input: three MLIR type strings.
-- Output: writes artifacts/matmul.mlir and logs a message; no returned data.
private def emitStableHLO (types : MatmulTypes) : Lean.Compiler.LCNF.CompilerM Unit := do
  let leftType := types.leftOperandType
  let rightType := types.rightOperandType
  let outputType := types.resultType

  let lines : List String := [
    "module {",
    "  func.func @matmul(%x: " ++ leftType ++ ", %y: " ++ rightType ++ ") -> " ++ outputType ++ " {",
    "    %z = stablehlo.dot %x, %y : (" ++ leftType ++ ", " ++ rightType ++ ") -> " ++ outputType,
    "    return %z : " ++ outputType,
    "  }",
    "}"
  ]
  let stablehloText := String.intercalate "\n" lines ++ "\n"

  -- Relative to the thesis project root. The directory must already exist.
  let outputPath : System.FilePath :=
    "experiments/tlib_to_ast_poc/artifacts/matmul.mlir"

  -- IO.FS.writeFile produces an IO action; liftM runs it in CompilerM.
  liftM (IO.FS.writeFile outputPath stablehloText)
  Lean.logInfo m!"[POC] StableHLO written directly to matmul.mlir"

-- 5. Inspect one named function application --------------------------------

-- Input: called function name, compiler argument objects, result binder name.
-- Example: let z := matmul2x2 x y
--   functionName = matmul2x2; operands = references to x and y; resultName = z.
-- Output: emits the MLIR file only for a tagged call with supported types and
-- two arguments. Unsupported tagged calls log errors; untagged calls do nothing.
private def inspectFunctionCall
    (functionName : Lean.Name)
    (operands : Array (Lean.Compiler.LCNF.Arg Lean.Compiler.LCNF.Purity.pure))
    (resultName : Lean.Name) : Lean.Compiler.LCNF.CompilerM Unit := do

  let environment ← Lean.getEnv
  let isTagged := Lean.TagAttribute.hasTag ltomPocAttr environment functionName

  if isTagged then
    -- getConstInfo returns ConstantInfo; its type is accessed by a function.
    let declaration ← Lean.getConstInfo functionName
    let functionType := Lean.ConstantInfo.type declaration

    match readFunctionSignature functionType with
    | Option.some types =>
      let operandList := Array.toList operands
      match operandList with
      | [leftOperand, rightOperand] =>
        let leftOperandExpression := Lean.Compiler.LCNF.Arg.toExpr leftOperand
        let rightOperandExpression := Lean.Compiler.LCNF.Arg.toExpr rightOperand

        Lean.logInfo m!"[POC] call={functionName}"
        Lean.logInfo m!"[POC] operand0={leftOperandExpression} type={types.leftOperandType}"
        Lean.logInfo m!"[POC] operand1={rightOperandExpression} type={types.rightOperandType}"
        Lean.logInfo m!"[POC] result={resultName} type={types.resultType}"
        emitStableHLO types
      | _ =>
        let operandCount := Array.size operands
        Lean.logError m!"[POC_ERROR] Expected 2 LCNF operands, found {operandCount}"
    | Option.none =>
      Lean.logError m!"[POC_ERROR] Cannot read tensor types from {functionType}"

-- 6. Inspect code nodes and entire compiled function bodies -----------------

-- Input: one LCNF Code node, e.g. a let binding, return, or branching node.
-- Output: calls inspectFunctionCall if this node binds a named application.
-- Other nodes are ignored here. Traversal is handled by inspectFunctionBody.
private def inspectCodeNode
    (node : Lean.Compiler.LCNF.Code Lean.Compiler.LCNF.Purity.pure)
    : Lean.Compiler.LCNF.CompilerM Unit :=
  match node with
  | Lean.Compiler.LCNF.Code.let binding _ =>
    -- A let node contains the binding and the remaining code. The latter is
    -- visited by the traversal, so we do not need it in this function.
    match binding.value with
    | Lean.Compiler.LCNF.LetValue.const functionName _ operands _ =>
      -- binding.binderName is a stored structure field.
      inspectFunctionCall functionName operands binding.binderName
    | _ => pure ()
  | _ => pure ()

-- Input: the complete LCNF body of ONE compiled declaration.
-- Output: visits every Code node, performing inspectCodeNode's effects.
-- Code.forM is a recursive tree traversal, including nested local functions,
-- join points and case branches. It calls inspectCodeNode on each visited node.
private def inspectFunctionBody
    (body : Lean.Compiler.LCNF.Code Lean.Compiler.LCNF.Purity.pure)
    : Lean.Compiler.LCNF.CompilerM Unit :=
  Lean.Compiler.LCNF.Code.forM body inspectCodeNode

-- Input: ONE compiled declaration (name, parameters, type, implementation).
-- Output: that same declaration unchanged, after inspecting its body if present.
private def inspectCompiledDeclaration
    (declaration : Lean.Compiler.LCNF.Decl Lean.Compiler.LCNF.Purity.pure)
    : Lean.Compiler.LCNF.CompilerM (Lean.Compiler.LCNF.Decl Lean.Compiler.LCNF.Purity.pure) := do
  match declaration.value with
  | Lean.Compiler.LCNF.DeclValue.code body =>
    inspectFunctionBody body
  | Lean.Compiler.LCNF.DeclValue.extern _ =>
    pure ()
  return declaration

-- 7. Register the compiler pass --------------------------------------------

-- mkPerDeclaration receives the pass name, compiler phase, and callback.
-- Lean invokes inspectCompiledDeclaration separately for each declaration
-- processed by this pass. Merely constructing this Pass does not inspect code.
private def ltomPocPass : Lean.Compiler.LCNF.Pass :=
  Lean.Compiler.LCNF.Pass.mkPerDeclaration
    `ltomPocPass
    Lean.Compiler.LCNF.Phase.base
    inspectCompiledDeclaration

-- Install the pass after Lean's existing init pass. The installer requires
-- a callback returning a Pass; the unused callback argument is ignored.
@[cpass] meta def installLtomPoc : Lean.Compiler.LCNF.PassInstaller :=
  Lean.Compiler.LCNF.PassInstaller.installAfter
    Lean.Compiler.LCNF.Phase.base
    `init
    (fun _ => ltomPocPass)
