import json
import subprocess
import sys
from pathlib import Path

import numpy as np
import torch
from torch_mlir import fx
import iree.runtime as rt

OUT = Path(__file__).resolve().parent / "artifacts"


def load_model():
    metadata = json.loads((OUT / "metadata.json").read_text())
    data = json.loads((OUT / "tensors.json").read_text())
    print((OUT / "generated_model.py").read_text(), flush=True)
    sys.path.insert(0, str(OUT))
    from generated_model import Model
    inputs = tuple(
        torch.tensor(values, dtype=getattr(torch, spec["dtype"])).reshape(spec["shape"])
        for values, spec in zip(data["inputs"], metadata["inputs"], strict=True)
    )
    result_spec = metadata["result"]
    expected = torch.tensor(data["expected"], dtype=getattr(torch, result_spec["dtype"]))
    assert list(expected.shape) == result_spec["shape"]
    return Model().eval(), inputs, expected


def main():
    model, inputs, expected = load_model()
    print("PASS: Lean-generated Python -> PyTorch tensors", flush=True)
    module = fx.export_and_import(model, *inputs, output_type="stablehlo")
    stablehlo = str(module)
    assert "stablehlo.dot" in stablehlo
    mlir = OUT / "model.mlir"
    mlir.write_text(stablehlo)
    print(stablehlo, flush=True)
    print("PASS: StableHLO generation", flush=True)
    binary = OUT / "model.vmfb"
    subprocess.run([
        "iree-compile", "--iree-input-type=stablehlo",
        "--iree-hal-target-device=cuda", "--iree-cuda-target=sm_86",
        str(mlir), "-o", str(binary),
    ], check=True)
    print("PASS: StableHLO to CUDA compilation", flush=True)
    compiled = rt.load_vm_flatbuffer(binary.read_bytes(), driver="cuda")
    result = compiled.main(*(tensor.numpy() for tensor in inputs)).to_host()
    np.testing.assert_allclose(result, expected.numpy(), rtol=1e-5, atol=1e-5)
    print(result, flush=True)
    print("PASS: StableHLO GPU result matches TensorLib", flush=True)


if __name__ == "__main__":
    main()
