import Model

open TensorLib TensorLibExtensions Shakespeare

set_option maxRecDepth 4096
set_option maxHeartbeats 0

/-- Serialize a logical tensor in C order; metadata is independently checked in Python. -/
def dumpTensor (dir : System.FilePath) (name : String) (tensor : Tensor) : IO Unit := do
  if tensor.dtype != .float32 || tensor.startIndex != 0 then
    throw (IO.userError s!"Cannot dump tensor {name}")
  let t := if tensor.isTriviallyReshapable then tensor else tensor.copy
  if t.data.size != t.nbytes then throw (IO.userError s!"Wrong byte count: {name}")
  IO.FS.writeBinFile (dir / (name ++ ".bin")) t.data
  IO.FS.writeFile (dir / (name ++ ".shape")) (reprStr t.shape.val)

/-- Python writes only input IDs as text; all model arithmetic is Lean. -/
def readIds (path : System.FilePath) : IO (Array Nat) := do
  let text ← IO.FS.readFile path
  let mut ids : Array Nat := #[]
  for word in text.splitOn " " do
    let some id := word.toNat? | throw (IO.userError s!"Invalid token: {word}")
    if id >= 65 then throw (IO.userError "Token out of range")
    ids := ids.push id
  return ids

def runValidation (w : ModelWeights) (run : System.FilePath) : IO Unit := do
  for name in ["case0", "case1", "short", "single"] do
    let ids ← readIds (run / "reference" / name / "ids.txt")
    let dir := run / "actual" / name
    IO.FS.createDirAll dir
    let start ← IO.monoMsNow
    let (_,trace) ← forward w ids
    let stop ← IO.monoMsNow
    for (stage,tensor) in trace do
      dumpTensor dir stage tensor
    IO.println s!"PASS_FORWARD {name} tokens={ids.size} stages={trace.size} elapsed_ms={stop-start}"

def encode (vocab : Array Char) (text : String) : Err (Array Nat) := do
  let mut ids : Array Nat := #[]
  for c in text.toList do
    let mut found : Option Nat := none
    for i in [0:vocab.size] do
      if vocab[i]! == c then found := some i
    let some id := found | throw s!"Unknown prompt character: {c}"
    ids := ids.push id
  if ids.isEmpty then throw "Empty prompt"
  return ids

def lastRow (x : Tensor) : Err Tensor := do
  let [rows,width] := x.shape.val | throw "lastRow: expected matrix"
  if rows == 0 then throw "lastRow: empty matrix"
  let mut values : Array Float32 := #[]
  for j in [0:width] do
    values := values.push (← atF32 x [rows-1,j])
  let t ← Tensor.ofFloat32List values.toList
  t.reshape (Shape.mk [1,width])

def chooseGreedy (row : Tensor) : Err Nat := do
  let mut best := 0
  let mut value ← atF32 row [0,0]
  for i in [1:65] do
    let candidate ← atF32 row [0,i]
    if value < candidate then
      best := i
      value := candidate
  return best

/-- A reproducible sampler with an explicit uniform draw in [0,1).
    RNG is experiment-local; it need not reproduce PyTorch's RNG. -/
def chooseSample (row : Tensor) (draw : Float32) : Err Nat := do
  let probabilities ← softmax row
  let mut cumulative : Float32 := 0
  let mut chosen := 64
  let mut found := false
  for i in [0:65] do
    cumulative := cumulative + (← atF32 probabilities [0,i])
    if !found && draw < cumulative then
      chosen := i
      found := true
  return chosen

def generate (w : ModelWeights) (run : System.FilePath) (vocab : Array Char)
    (prompt mode : String) (count : Nat) : IO Unit := do
  let dir := run / mode
  IO.FS.createDirAll dir
  let mut ids ← encode vocab prompt
  let mut text := prompt
  let mut state : Nat := 42
  let start ← IO.monoMsNow
  for step in [0:count] do
    let context := ids.extract (ids.size-64) ids.size
    let (logits,_) ← forward w context
    let row ← lastRow logits
    state := (1664525 * state + 1013904223) % 4294967296
    -- Use the top 24 bits so every possible draw is exactly representable in Float32.
    let draw := (state / 256).toFloat32 / 16777216
    let id ← if mode == "greedy" then chooseGreedy row else chooseSample row draw
    dumpTensor dir s!"step{step}" row
    IO.FS.writeFile (dir / s!"step{step}.token") (toString id)
    ids := ids.push id
    text := text.push vocab[id]!
    IO.println s!"GENERATE {mode} step={step+1}/{count} id={id}"
  let stop ← IO.monoMsNow
  IO.FS.writeFile (dir / "text.txt") text
  IO.println s!"GENERATION {mode} elapsed_ms={stop-start} tokens={count}"
  IO.println text

def main (args : List String) : IO Unit := do
  let [checkpoint, output, action, prompt, n] := args |
    throw (IO.userError "Usage: Main CHECKPOINT OUTPUT validate|generate PROMPT COUNT")
  let dir := System.FilePath.mk checkpoint
  let run := System.FilePath.mk output
  let start ← IO.monoMsNow
  let weights ← loadModel dir
  let stop ← IO.monoMsNow
  IO.println s!"PASS_WEIGHT_LOAD elapsed_ms={stop-start}"
  if action == "validate" then
    runValidation weights run
  else if action == "generate" then
    let some count := n.toNat? | throw (IO.userError "Invalid count")
    if count == 0 then throw (IO.userError "Count must be positive")
    let vocabText ← IO.FS.readFile (run / "reference" / "vocab.txt")
    let vocab := vocabText.toList.toArray
    if vocab.size != 65 then throw (IO.userError "Wrong vocabulary size")
    generate weights run vocab prompt "greedy" count
    generate weights run vocab prompt "sample" count
  else throw (IO.userError "Invalid action")
