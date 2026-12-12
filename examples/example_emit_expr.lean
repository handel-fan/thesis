import Lean

open Lean Elab Command

def square (x : Nat) : Nat := x * x

run_cmd do
  let info ← getConstInfo ``square

  let expr ← match info.value? with
    | some expression => pure expression
    | none => throwError "No body"

  logInfo (reprStr expr)
