import TensorLibExtensions.Shape

namespace TensorLibExtensions
open TensorLib
open TensorLib.Tensor.Ufunc

/-- Initial numerical contract: Float32, zero-offset tensors, Float32 accumulation. -/
def requireF32 (x : Tensor) : Err Unit := do
  if x.dtype != .float32 || x.startIndex != 0 then
    throw "expected a zero-offset Float32 tensor"

def atF32 (x : Tensor) (idx : List Nat) : Err Float32 := do
  requireF32 x
  if !x.dimIndexInRange idx then throw "atF32: invalid index"
  let bytes ← x.getDimIndex idx
  Dtype.byteArrayToFloat32 .float32 bytes

def scalar (v : Float32) : Err Tensor := Tensor.arrayScalarFloat32 v

def sqrt (x : Tensor) : Err Tensor := do
  requireF32 x
  unop x (Dtype.sqrt .float32)

def relu (x : Tensor) : Err Tensor := do
  requireF32 x
  unop x fun bytes => do
    let v ← Dtype.byteArrayToFloat32 .float32 bytes
    Dtype.byteArrayOfFloat32 .float32 (if v < 0 then 0 else v)

/-- Last-axis maximum, retaining a singleton dimension for broadcasting.
    Rank two is the initial supported contract. -/
def rowMax (x : Tensor) : Err Tensor := do
  requireF32 x
  let [rows,width] := x.shape.val | throw "rowMax: expected matrix"
  if width == 0 then throw "rowMax: empty row"
  let mut values : Array Float32 := #[]
  for i in [0:rows] do
    let mut m ← atF32 x [i,0]
    for j in [1:width] do
      let v ← atF32 x [i,j]
      if m < v then m := v
    values := values.push m
  let t ← Tensor.ofFloat32List values.toList
  t.reshape (Shape.mk [rows,1])

def rowSum (x : Tensor) : Err Tensor := do
  requireF32 x
  let [rows,_] := x.shape.val | throw "rowSum: expected matrix"
  let s ← sum x (some [1])
  s.reshape (Shape.mk [rows,1])

def rowMean (x : Tensor) : Err Tensor := do
  let [_,width] := x.shape.val | throw "rowMean: expected matrix"
  if width == 0 then throw "rowMean: empty row"
  div (← rowSum x) (← scalar width.toFloat32)

def rowVariance (x : Tensor) : Err Tensor := do
  let centered ← sub x (← rowMean x)
  rowMean (← mul centered centered)

/-- Stable last-axis softmax. Inputs must have at least one finite entry per row. -/
def softmax (x : Tensor) : Err Tensor := do
  let shifted ← sub x (← rowMax x)
  let e ← exp shifted
  div e (← rowSum e)

/-- Boolean mask has true at positions to replace. Exact shape for now. -/
def maskedFill (x mask : Tensor) (value : Float32) : Err Tensor := do
  requireF32 x
  if mask.dtype != .bool || mask.shape != x.shape || mask.startIndex != 0 then
    throw "maskedFill: incompatible mask"
  let bytes ← Dtype.byteArrayOfFloat32 .float32 value
  let mut result := x.copy
  for idx in x.shape.belist do
    let flag ← mask.getDimIndex idx
    if flag.data[0]! != 0 then
      result ← result.setDimIndex idx bytes
  return result

/-- True above the diagonal: forbid attention to future positions. -/
def causalMask (length : Nat) : Tensor := Id.run do
  let mut data := ByteArray.emptyWithCapacity (length * length)
  for i in [0:length] do
    for j in [0:length] do
      data := data.push (if j > i then 1 else 0)
  return { dtype := .bool, shape := Shape.mk [length,length], data := data }

def causalSoftmax (scores : Tensor) : Err Tensor := do
  let [rows,cols] := scores.shape.val | throw "causalSoftmax: expected matrix"
  if rows != cols || rows == 0 then throw "causalSoftmax: expected nonempty square matrix"
  softmax (← maskedFill scores (causalMask rows) (Float32.ofBits 0xff800000))

/-- Population variance (divide by width), matching PyTorch LayerNorm. -/
def layerNorm (x gamma beta : Tensor) (eps : Float32) : Err Tensor := do
  requireF32 x
  requireF32 gamma
  requireF32 beta
  let [_,width] := x.shape.val | throw "layerNorm: expected matrix"
  if gamma.shape.val != [width] || beta.shape.val != [width] || eps <= 0 then
    throw "layerNorm: incompatible parameters"
  let centered ← sub x (← rowMean x)
  let variance ← rowMean (← mul centered centered)
  let denom ← sqrt (← add variance (← scalar eps))
  let normalized ← div centered denom
  add (← mul normalized gamma) beta

/-- PyTorch stores linear weights as [out_features,in_features].
    This accepts the original layout. -/
def linear (x weight bias : Tensor) : Err Tensor := do
  requireF32 x
  requireF32 weight
  requireF32 bias
  let [outWidth,inWidth] := weight.shape.val | throw "linear: expected weight matrix"
  let [_,width] := x.shape.val | throw "linear: expected input matrix"
  if width != inWidth || bias.shape.val != [outWidth] then throw "linear: shape mismatch"
  add (← matmul x (← transpose weight)) bias
/-- Scaled dot-product causal attention for a single head. Returns unmasked
    scores, masked probabilities, and the weighted values for diagnostics. -/
def scaledDotProductAttention (q k v : Tensor) : Err (Tensor × Tensor × Tensor) := do
  requireF32 q
  requireF32 k
  requireF32 v
  let [tokens,width] := q.shape.val | throw "attention: expected query matrix"
  if tokens == 0 || width == 0 || k.shape.val != [tokens,width] then
    throw "attention: incompatible query/key shape"
  let [valueTokens,_] := v.shape.val | throw "attention: expected value matrix"
  if valueTokens != tokens then throw "attention: incompatible value shape"
  let scores ← div (← matmul q (← transpose k)) (← scalar (Float32.sqrt width.toFloat32))
  let probabilities ← causalSoftmax scores
  let result ← matmul probabilities v
  return (scores, probabilities, result)
end TensorLibExtensions
