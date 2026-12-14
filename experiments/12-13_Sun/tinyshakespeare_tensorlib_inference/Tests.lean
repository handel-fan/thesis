import TensorLibExtensions.NN

open TensorLib TensorLibExtensions
open TensorLib.Tensor.Ufunc

def matrix (dims : List Nat) (values : List Float32) : Err Tensor := do
  let t ← Tensor.ofFloat32List values
  t.reshape (Shape.mk dims)

def check (condition : Bool) (name : String) : IO Unit := do
  if !condition then throw (IO.userError s!"FAIL_TEST {name}")
  IO.println s!"PASS_TEST {name}"

def main : IO Unit := do
  let x ← matrix [2,3] [1,2,3,4,5,6]
  let expected ← matrix [3,2] [1,4,2,5,3,6]
  IO.println s!"UPSTREAM_TRANSPOSE_CORRECT={x.transpose.arrayEqual expected}"
  let transposed ← transpose x
  check (transposed.arrayEqual expected) "transpose rectangular"
  let roundtrip ← transpose transposed
  check (roundtrip.arrayEqual x) "transpose twice"
  let cube ← matrix [2,2,3] [0,1,2,3,4,5,6,7,8,9,10,11]
  let permuted ← permute cube [1,2,0]
  let expectedCube ← matrix [2,3,2] [0,6,1,7,2,8,3,9,4,10,5,11]
  check (permuted.arrayEqual expectedCube) "rank3 permute"
  check (!(permute cube [0,0,1]).isOk) "invalid permutation"
  let left ← columns x 0 1
  let right ← columns x 1 2
  let joined ← joinColumns #[left,right]
  check (joined.arrayEqual x) "column split and join"
  let rows ← gatherRows x #[1,0,1]
  let expectedRows ← matrix [3,3] [4,5,6,1,2,3,4,5,6]
  check (rows.arrayEqual expectedRows) "gather rows"
  let product ← matmul x transposed
  let expectedProduct ← matrix [2,2] [14,32,32,77]
  check (product.arrayEqual expectedProduct) "TensorLib matmul"
  let negative ← matrix [1,4] [-3,2,-1,5]
  let activated ← relu negative
  let expectedRelu ← matrix [1,4] [0,2,0,5]
  check (activated.arrayEqual expectedRelu) "relu"
  let large ← matrix [1,3] [1000,1001,1002]
  let probs ← softmax large
  let p ← atF32 probs [0,2]
  check (decide (0.6652 < p ∧ p < 0.6653)) "stable softmax"
  let score ← matrix [2,2] [1,9,0,0]
  let masked ← causalSoftmax score
  let expectedMask ← matrix [2,2] [1,0,0.5,0.5]
  check (masked.arrayEqual expectedMask) "causal softmax"
  let gamma ← matrix [3] [1,1,1]
  let beta ← matrix [3] [0,0,0]
  let norm ← layerNorm x gamma beta 0.00001
  let v ← atF32 norm [0,0]
  check (decide (-1.225 < v ∧ v < -1.224)) "layer normalization"
  IO.println "PASS_EXTENSION_TESTS"
