import Lean
import TensorLib.Ufunc

namespace TensorTagProbe

-- A shorter name for an LCNF variable assignment.
private abbrev Binding :=
  Lean.Compiler.LCNF.LetDecl Lean.Compiler.LCNF.Purity.pure

-- Information associated with one tensor.
private structure TensorInfo where
  tensor : Lean.Expr
  source : Lean.Expr
  rows : Lean.Expr
  cols : Lean.Expr
  dtype : Lean.Expr

-- Look up a variable assignment.
-- Example: _x.1 -> 2
private def resolve
    (assignments : List (Lean.Expr × Lean.Expr))
    (argument : Lean.Expr) : Lean.Expr :=
  match assignments.find? (fun (pair : Lean.Expr × Lean.Expr) => pair.1 == argument) with
  | some pair => pair.2
  | none => argument

-- Called by forM for each instruction.
-- StateM maintains a list of assignments while traversing.
private def saveInstruction
    (instruction : Lean.Compiler.LCNF.Code Lean.Compiler.LCNF.Purity.pure)
    : StateM (List Binding) Unit := do
  match instruction with
  | Lean.Compiler.LCNF.Code.let binding _ =>
    modify (fun (saved : List Binding) => binding :: saved)
  | _ =>
    pure ()

-- Collect every variable assignment from the LCNF body.
private def collectBindings
    (code : Lean.Compiler.LCNF.Code Lean.Compiler.LCNF.Purity.pure)
    : List Binding :=

  let traversal : StateM (List Binding) Unit :=
    Lean.Compiler.LCNF.Code.forM
      (m := StateM (List Binding)) code saveInstruction

  let (_, backwards) := traversal.run []
  backwards.reverse

-- Given a tensor variable, find its tensorTag call.
-- Recover its dimensions and dtype from the assignments.
private def findTensor
    (bindings : List Binding)
    (assignments : List (Lean.Expr × Lean.Expr))
    (tensor : Lean.Expr) : Option TensorInfo :=

  match bindings.find? (fun (binding : Binding) =>
      Lean.Expr.fvar binding.fvarId == tensor) with
  | none => none
  | some binding =>
    match binding.value with
    | Lean.Compiler.LCNF.LetValue.const functionName _ arguments _ =>
      if functionName == `tensorTag then
        match arguments.toList with
        | [rowArg, colArg, dtypeArg, tensorArg] =>
          some {
            tensor := tensor
            source := tensorArg.toExpr
            rows := resolve assignments rowArg.toExpr
            cols := resolve assignments colArg.toExpr
            dtype := resolve assignments dtypeArg.toExpr
          }
        | _ => none
      else
        none
    | _ => none

-- Reused from LtomPocSupport.lean: decode a Lean natural-number literal.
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

-- Convert the recovered tag to Python tensor metadata, not an MLIR type.
private def tensorSpec (info : TensorInfo) : Option Lean.Json := do
  let rows ← readNaturalNumber info.rows
  let cols ← readNaturalNumber info.cols
  if !(Lean.Expr.isConstOf info.dtype ``TensorLib.Dtype.float32) then
    none
  else
    return Lean.Json.mkObj [
      ("shape", Lean.toJson [rows, cols]),
      ("dtype", Lean.Json.str "float32")
    ]

-- Translate the recognized matmul call to Python source.
private def emitMatmul (left right : String) : String :=
  s!"torch.matmul({left}, {right})"

-- The fixed model wrapper is boilerplate; the expression comes from LCNF.
private def emitPythonModel (body : String) : String :=
  "import torch\n\n" ++
  "class Model(torch.nn.Module):\n" ++
  "    def forward(self, left, right):\n" ++
  s!"        return {body}\n"

-- Emit Python source and compile-time tensor metadata as separate files.
private def emitPython (left right : String) (leftSpec rightSpec resultSpec : Lean.Json)
    : Lean.Compiler.LCNF.CompilerM Unit := do
  let source := emitPythonModel (emitMatmul left right)
  let metadata := Lean.Json.mkObj [
    ("inputs", Lean.Json.arr #[leftSpec, rightSpec]),
    ("result", resultSpec)
  ]
  let dir := "../../experiments/tlib_to_python_direct_gpu_poc/artifacts/"
  liftM (IO.FS.writeFile (dir ++ "generated_model.py") source)
  liftM (IO.FS.writeFile (dir ++ "metadata.json") (Lean.Json.compress metadata))
  Lean.logInfo "[POC] Python source and tensor metadata emitted"

private def inspectCode
    (code : Lean.Compiler.LCNF.Code Lean.Compiler.LCNF.Purity.pure)
    (params : Array (Lean.Compiler.LCNF.Param Lean.Compiler.LCNF.Purity.pure))
    : Lean.Compiler.LCNF.CompilerM Unit := do
  let bindings := collectBindings code
  let assignments := bindings.map (fun (binding : Binding) =>
    (Lean.Expr.fvar binding.fvarId, binding.value.toExpr))
  let [leftParam, rightParam] := params.toList
    | throwError "Expected two parameters"
  let leftSource := Lean.Expr.fvar leftParam.fvarId
  let rightSource := Lean.Expr.fvar rightParam.fvarId
  let tags := bindings.filterMap (fun binding =>
    findTensor bindings assignments (Lean.Expr.fvar binding.fvarId))
  let some leftTag := tags.find? (fun tag => tag.source == leftSource)
    | throwError "Missing left input tag"
  let some rightTag := tags.find? (fun tag => tag.source == rightSource)
    | throwError "Missing right input tag"
  let some leftSpec := tensorSpec leftTag | throwError "Unsupported left tensor tag"
  let some rightSpec := tensorSpec rightTag | throwError "Unsupported right tensor tag"
  for binding in bindings do
    match binding.value with
    | Lean.Compiler.LCNF.LetValue.const functionName _ arguments _ =>
      if functionName == `matmul2x2 then
        let [left, right] := arguments.toList | throwError "Expected two matmul arguments"
        let some leftInfo := findTensor bindings assignments left.toExpr
          | throwError "Missing matmul left operand tag"
        let some rightInfo := findTensor bindings assignments right.toExpr
          | throwError "Missing matmul right operand tag"
        let parameterName := fun (source : Lean.Expr) =>
          if source == leftSource then some "left"
          else if source == rightSource then some "right" else none
        let some leftName := parameterName leftInfo.source | throwError "Unsupported left operand"
        let some rightName := parameterName rightInfo.source | throwError "Unsupported right operand"
        let product := Lean.Expr.fvar binding.fvarId
        let some resultTag := tags.find? (fun tag => tag.source == product)
          | throwError "Missing matmul result tag"
        let some resultSpec := tensorSpec resultTag | throwError "Unsupported result tensor tag"
        emitPython leftName rightName leftSpec rightSpec resultSpec
        return ()
    | _ => pure ()
  throwError "No supported matmul call found"

-- Keep the pass registration and traversal style of the original Probe.
private def inspectDeclaration
    (declaration : Lean.Compiler.LCNF.Decl Lean.Compiler.LCNF.Purity.pure)
    : Lean.Compiler.LCNF.CompilerM (Lean.Compiler.LCNF.Decl Lean.Compiler.LCNF.Purity.pure) := do
  if declaration.name == `taggedMatmul then
    declaration.value.forCodeM (fun code => inspectCode code declaration.params)
  return declaration

def tensorTagPass : Lean.Compiler.LCNF.Pass :=
  Lean.Compiler.LCNF.Pass.mkPerDeclaration
    `tensorTagPass Lean.Compiler.LCNF.Phase.base inspectDeclaration

end TensorTagProbe
