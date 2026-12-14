import TensorLibExtensions.NN

namespace Shakespeare
open TensorLib TensorLibExtensions
open TensorLib.Tensor.Ufunc

structure LinearWeights where
  weight : Tensor
  bias : Tensor
  deriving Inhabited

structure NormWeights where
  gamma : Tensor
  beta : Tensor
  deriving Inhabited

structure BlockWeights where
  ln1 : NormWeights
  query : LinearWeights
  key : LinearWeights
  value : LinearWeights
  output : LinearWeights
  ln2 : NormWeights
  expand : LinearWeights
  contract : LinearWeights
  deriving Inhabited

structure ModelWeights where
  tokenEmbedding : Tensor
  positionEmbedding : Tensor
  blocks : Array BlockWeights
  finalNorm : NormWeights
  head : LinearWeights

abbrev Trace := Array (String × Tensor)

/-- Load the original .npy file and check the exact payload, not printed decimals. -/
def loadWeight (dir : System.FilePath) (name : String) (dims : List Nat) : IO Tensor := do
  let path := dir / "weights" / (name ++ ".npy")
  let npy ← Npy.parseFile path
  let tensor ← Tensor.ofNpy npy
  if tensor.dtype != .float32 || tensor.shape.val != dims ||
      tensor.startIndex != 0 || tensor.data.size != tensor.nbytes ||
      !tensor.isTriviallyReshapable then
    throw (IO.userError s!"Invalid parameter metadata: {name}")
  if npy.order != .littleEndian ||
      tensor.data != npy.data.extract npy.startIndex (npy.startIndex + npy.nbytes) then
    throw (IO.userError s!"Parameter payload mismatch: {name}")
  IO.println s!"PASS_WEIGHT {name} {dims} {tensor.nbytes} bytes"
  return tensor

def loadLinear (dir : System.FilePath) (stem : String) (inWidth outWidth : Nat) : IO LinearWeights := do
  let weight ← loadWeight dir (stem ++ ".weight") [outWidth,inWidth]
  let bias ← loadWeight dir (stem ++ ".bias") [outWidth]
  return { weight := weight, bias := bias }

def loadNorm (dir : System.FilePath) (stem : String) : IO NormWeights := do
  let gamma ← loadWeight dir (stem ++ ".weight") [64]
  let beta ← loadWeight dir (stem ++ ".bias") [64]
  return { gamma := gamma, beta := beta }

def loadBlock (dir : System.FilePath) (i : Nat) : IO BlockWeights := do
  let p := s!"blocks.{i}."
  let ln1 ← loadNorm dir (p ++ "ln1")
  let query ← loadLinear dir (p ++ "attention.query") 64 64
  let key ← loadLinear dir (p ++ "attention.key") 64 64
  let value ← loadLinear dir (p ++ "attention.value") 64 64
  let output ← loadLinear dir (p ++ "attention.output") 64 64
  let ln2 ← loadNorm dir (p ++ "ln2")
  let expand ← loadLinear dir (p ++ "expand") 64 256
  let contract ← loadLinear dir (p ++ "contract") 256 64
  return { ln1 := ln1, query := query, key := key, value := value, output := output,
           ln2 := ln2, expand := expand, contract := contract }

def loadModel (dir : System.FilePath) : IO ModelWeights := do
  let tokenEmbedding ← loadWeight dir "token_embedding.weight" [65,64]
  let positionEmbedding ← loadWeight dir "position_embedding.weight" [64,64]
  let blocks ← (#[0,1] : Array Nat).mapM (loadBlock dir)
  let finalNorm ← loadNorm dir "final_norm"
  let head ← loadLinear dir "lm_head" 64 65
  return { tokenEmbedding := tokenEmbedding, positionEmbedding := positionEmbedding,
           blocks := blocks, finalNorm := finalNorm, head := head }

def applyLinear (w : LinearWeights) (x : Tensor) : Err Tensor := linear x w.weight w.bias

def applyNorm (w : NormWeights) (x : Tensor) : Err Tensor := layerNorm x w.gamma w.beta 0.00001

/-- One sequence at a time. Every attention head uses TensorLib's rank-two matmul. -/
def attention (w : BlockWeights) (x : Tensor) (stem : String) : Err (Tensor × Trace) := do
  let q ← applyLinear w.query x
  let k ← applyLinear w.key x
  let v ← applyLinear w.value x
  let mut trace : Trace := #[(stem ++ "q",q),(stem ++ "k",k),(stem ++ "v",v)]
  let mut outputs : Array Tensor := #[]
  for h in [0:4] do
    let qh ← columns q (h*16) 16
    let kh ← columns k (h*16) 16
    let vh ← columns v (h*16) 16
    let (scores, probabilities, result) ← scaledDotProductAttention qh kh vh
    let hp := stem ++ s!"head{h}."
    trace := trace.push (hp ++ "scores",scores)
    trace := trace.push (hp ++ "probabilities",probabilities)
    trace := trace.push (hp ++ "values",result)
    outputs := outputs.push result
  let joined ← joinColumns outputs
  let result ← applyLinear w.output joined
  return (result, (trace.push (stem ++ "joined",joined)).push (stem ++ "output",result))

def block (w : BlockWeights) (x : Tensor) (p : String) : Err (Tensor × Trace) := do
  let normalized ← applyNorm w.ln1 x
  let (a,trace) ← attention w normalized (p ++ "attention.")
  let residual ← add x a
  let normalized2 ← applyNorm w.ln2 residual
  let expanded ← applyLinear w.expand normalized2
  let activated ← relu expanded
  let contracted ← applyLinear w.contract activated
  let result ← add residual contracted
  let stages : Trace := #[(p ++ "ln1",normalized)] ++ trace ++
    #[(p ++ "residual1",residual),(p ++ "ln2",normalized2),(p ++ "expand",expanded),
      (p ++ "relu",activated),(p ++ "contract",contracted),(p ++ "output",result)]
  return (result,stages)

def forward (w : ModelWeights) (ids : Array Nat) : Err (Tensor × Trace) := do
  if ids.isEmpty || ids.size > 64 then throw "Invalid sequence length"
  let tokens ← gatherRows w.tokenEmbedding ids
  let positions ← gatherRows w.positionEmbedding (List.range ids.size).toArray
  let mut x ← add tokens positions
  let mut trace : Trace := #[("token_embedding",tokens),("position_embedding",positions),("embedding",x)]
  for i in [0:w.blocks.size] do
    let (y,stages) ← block w.blocks[i]! x s!"block{i}."
    x := y
    trace := trace ++ stages
  let normalized ← applyNorm w.finalNorm x
  let logits ← applyLinear w.head normalized
  return (logits, (trace.push ("final_norm",normalized)).push ("logits",logits))
end Shakespeare
