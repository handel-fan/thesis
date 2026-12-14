import TensorLib.Ufunc

namespace TensorLibExtensions
open TensorLib

/-- Materialize a permutation in C order. Only zero-offset tensors are accepted:
    TensorLib's current indexing and copy routines disagree about offset units. -/
def permute (x : Tensor) (axes : List Nat) : Err Tensor := do
  if x.startIndex != 0 then throw "permute: nonzero offset unsupported"
  if axes.length != x.ndim || List.mergeSort axes != List.range x.ndim then
    throw "permute: invalid axis permutation"
  if x.unitStrides.length != x.ndim then throw "permute: invalid strides"
  let shape := Shape.mk (axes.map fun i => x.shape.val[i]!)
  let strides := axes.map fun i => x.unitStrides[i]!
  let view : Tensor := { x with shape := shape, unitStrides := strides }
  return view.copy

/-- Reverse all axes, like NumPy's default transpose. -/
def transpose (x : Tensor) : Err Tensor := permute x (List.range x.ndim).reverse

/-- Copy a rectangular interval of columns from a rank-two tensor. -/
def columns (x : Tensor) (first count : Nat) : Err Tensor := do
  let [rows, width] := x.shape.val | throw "columns: expected matrix"
  if x.startIndex != 0 || first + count > width then throw "columns: invalid interval"
  let mut data := ByteArray.emptyWithCapacity (rows * count * x.itemsize)
  for r in [0:rows] do
    for c in [first:first+count] do
      let bytes ← x.getDimIndex [r,c]
      data := data.append bytes
  return { dtype := x.dtype, shape := Shape.mk [rows,count], data := data }

/-- Join rank-two tensors along their column axis. -/
def joinColumns (xs : Array Tensor) : Err Tensor := do
  if xs.isEmpty then throw "joinColumns: empty input"
  let first := xs[0]!
  let [rows, _] := first.shape.val | throw "joinColumns: expected matrix"
  let mut width := 0
  for x in xs do
    let [r,c] := x.shape.val | throw "joinColumns: expected matrix"
    if r != rows || x.dtype != first.dtype || x.startIndex != 0 then
      throw "joinColumns: incompatible input"
    width := width + c
  let mut data := ByteArray.emptyWithCapacity (rows * width * first.itemsize)
  for r in [0:rows] do
    for x in xs do
      for c in [0:x.shape.val[1]!] do
        let bytes ← x.getDimIndex [r,c]
        data := data.append bytes
  return { dtype := first.dtype, shape := Shape.mk [rows,width], data := data }

/-- Gather rows of a rank-two tensor. Used for embedding lookup. -/
def gatherRows (x : Tensor) (ids : Array Nat) : Err Tensor := do
  let [rows,width] := x.shape.val | throw "gatherRows: expected matrix"
  if x.startIndex != 0 then throw "gatherRows: nonzero offset unsupported"
  let mut data := ByteArray.emptyWithCapacity (ids.size * width * x.itemsize)
  for i in ids do
    if i >= rows then throw "gatherRows: index out of range"
    for j in [0:width] do
      let bytes ← x.getDimIndex [i,j]
      data := data.append bytes
  return { dtype := x.dtype, shape := Shape.mk [ids.size,width], data := data }
end TensorLibExtensions
