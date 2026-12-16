import Lean
import TensorLib.Ufunc

namespace TensorTagProbe

-- A shorter name for an LCNF variable assignment.
private abbrev LetDecl :=
  Lean.Compiler.LCNF.LetDecl Lean.Compiler.LCNF.Purity.pure

-- Information associated with one tensor.
private structure TensorInfo where
  tensor : Lean.FVarId
  source : Lean.FVarId
  rows : Lean.Expr
  cols : Lean.Expr
  dtype : Lean.Expr

-- Look up a variable assignment.
-- Example: _x.1 -> 2
private def lookupAssignedExpression
    (assignments : List (Lean.FVarId × Lean.Expr))
    (identifier : Lean.FVarId) : Option Lean.Expr :=
  match List.find? (fun (pair : Lean.FVarId × Lean.Expr) => pair.1 == identifier) assignments with
  | some pair => some pair.2
  | none => none

-- Recover the expression supplied as a metadata argument.
private def readMetadataArgument
    (assignments : List (Lean.FVarId × Lean.Expr))
    (argument : Lean.Compiler.LCNF.Arg Lean.Compiler.LCNF.Purity.pure)
    : Option Lean.Expr :=
  match argument with
  | Lean.Compiler.LCNF.Arg.fvar identifier =>
    lookupAssignedExpression assignments identifier
  | Lean.Compiler.LCNF.Arg.type expression _ =>
    some expression
  | Lean.Compiler.LCNF.Arg.erased =>
    none

-- Called by forM for each instruction.
-- StateM maintains a list of assignments while traversing.
private def saveInstruction
    (instruction : Lean.Compiler.LCNF.Code Lean.Compiler.LCNF.Purity.pure)
    : StateM (List LetDecl) Unit := do
  match instruction with
  | Lean.Compiler.LCNF.Code.let letDecl _ =>
    modify (fun (saved : List LetDecl) => letDecl :: saved)
  | _ =>
    pure ()

-- Collect every variable assignment from the LCNF body.
private def collectLetDecls
    (code : Lean.Compiler.LCNF.Code Lean.Compiler.LCNF.Purity.pure)
    : List LetDecl :=

  let initial_letDecls : List LetDecl := []

  let traversal : StateM (List LetDecl) Unit :=
    Lean.Compiler.LCNF.Code.forM
      (m := StateM (List LetDecl)) code saveInstruction

  let (_, backwards) := StateT.run (m := Id) traversal initial_letDecls
  List.reverse backwards

-- Given a tensor variable, find its tensorTag call.
-- Recover its dimensions and dtype from the assignments.
private def findTensor
    (letDecls : List LetDecl)
    (assignments : List (Lean.FVarId × Lean.Expr))
    (tensor : Lean.FVarId) : Option TensorInfo :=

  match List.find? (fun (letDecl : LetDecl) =>
      letDecl.fvarId == tensor) letDecls with
  | none => none
  | some letDecl =>
    match letDecl.value with
    | Lean.Compiler.LCNF.LetValue.const functionName _ arguments _ =>
      if functionName == `tensorTag then
        match (Array.toList arguments) with
        | [rowArg, colArg, dtypeArg, tensorArg] => do
          let Lean.Compiler.LCNF.Arg.fvar source := tensorArg
            | none
          let rows ← readMetadataArgument assignments rowArg
          let cols ← readMetadataArgument assignments colArg
          let dtype ← readMetadataArgument assignments dtypeArg
          some {
            tensor := tensor
            source := source
            rows := rows
            cols := cols
            dtype := dtype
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
  let dir := "../../experiments/11-29_Sun/tlib_to_python_direct_gpu_poc/artifacts/"
  liftM (IO.FS.writeFile (dir ++ "generated_model.py") source)
  liftM (IO.FS.writeFile (dir ++ "metadata.json") (Lean.Json.compress metadata))
  Lean.logInfo "[POC] Python source and tensor metadata emitted"

-- THIS IS A CALLBACK. 
-- Also, CompilerM is a monad. Unit returns nothing
private def inspectCode
    (code : Lean.Compiler.LCNF.Code Lean.Compiler.LCNF.Purity.pure)
    (params : Array (Lean.Compiler.LCNF.Param Lean.Compiler.LCNF.Purity.pure))
    : Lean.Compiler.LCNF.CompilerM Unit := do
  let letDecls := collectLetDecls code
  -- Very simple. Take the letdecls, make a tuple of (ident, right_side_expr)
  let assignments := List.map (fun (letDecl : LetDecl) =>
    (letDecl.fvarId, Lean.Compiler.LCNF.LetValue.toExpr letDecl.value)) letDecls
  let [leftParam, rightParam] := Array.toList params
    | throwError "Expected two parameters"
  let leftSource := leftParam.fvarId
  let rightSource := rightParam.fvarId
  let tags := List.filterMap (fun (letDecl : LetDecl) =>
    findTensor letDecls assignments letDecl.fvarId) letDecls
  let some leftTag := List.find? (fun (tag : TensorInfo) => tag.source == leftSource) tags
    | throwError "Missing left input tag"
  let some rightTag := List.find? (fun (tag : TensorInfo) => tag.source == rightSource) tags
    | throwError "Missing right input tag"
  let some leftSpec := tensorSpec leftTag | throwError "Unsupported left tensor tag"
  let some rightSpec := tensorSpec rightTag | throwError "Unsupported right tensor tag"
  for letDecl in letDecls do
    match letDecl.value with
    | Lean.Compiler.LCNF.LetValue.const functionName _ arguments _ =>
      if functionName == `matmul2x2 then
        let [left, right] := (Array.toList arguments) | throwError "Expected two matmul arguments"
        let Lean.Compiler.LCNF.Arg.fvar leftId := left
          | throwError "Expected a variable as the left matmul operand"
        let Lean.Compiler.LCNF.Arg.fvar rightId := right
          | throwError "Expected a variable as the right matmul operand"
        let some leftInfo := findTensor letDecls assignments leftId
          | throwError "Missing matmul left operand tag"
        let some rightInfo := findTensor letDecls assignments rightId
          | throwError "Missing matmul right operand tag"
        let parameterName := fun (source : Lean.FVarId) =>
          if source == leftSource then some "left"
          else if source == rightSource then some "right" else none
        let some leftName := parameterName leftInfo.source | throwError "Unsupported left operand"
        let some rightName := parameterName rightInfo.source | throwError "Unsupported right operand"
        let product := letDecl.fvarId
        let some resultTag := List.find? (fun (tag : TensorInfo) => tag.source == product) tags
          | throwError "Missing matmul result tag"
        let some resultSpec := tensorSpec resultTag | throwError "Unsupported result tensor tag"
        emitPython leftName rightName leftSpec rightSpec resultSpec
        return ()
    | _ => pure ()
  throwError "No supported matmul call found"

-- Inspect the selected declaration without replacing it.
private def inspectDeclaration
    (declaration : Lean.Compiler.LCNF.Decl Lean.Compiler.LCNF.Purity.pure)
    : Lean.Compiler.LCNF.CompilerM (Lean.Compiler.LCNF.Decl Lean.Compiler.LCNF.Purity.pure) := do
  if declaration.name == `taggedMatmul then
    match declaration.value with
    | Lean.Compiler.LCNF.DeclValue.code code =>
      let _inspectionResult : Unit ← inspectCode code declaration.params
      -- We don't need to edit declaration before handing it back to the compiler.
      return declaration
      -- We really should be erroring here.
    | Lean.Compiler.LCNF.DeclValue.extern _ =>
      return declaration
  else
    return declaration

def tensorTagPass : Lean.Compiler.LCNF.Pass :=
  Lean.Compiler.LCNF.Pass.mkPerDeclaration
    `tensorTagPass Lean.Compiler.LCNF.Phase.base inspectDeclaration

end TensorTagProbe
