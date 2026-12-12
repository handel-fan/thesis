import ast
import sys
import subprocess
from pathlib import Path

OUT = Path(__file__).resolve().parent / "artifacts"
OUT.mkdir(exist_ok=True)


def name(identifier):
    return ast.Name(id=identifier, ctx=ast.Load())


def attr(value, identifier):
    return ast.Attribute(
        value=value,
        attr=identifier,
        ctx=ast.Load()
    )


def torch_call(operation, *args):
    return ast.Call(
        func=attr(name("torch"), operation),
        args=list(args),
        keywords=[]
    )


def build_ast():
    forward = ast.FunctionDef(
        name="forward",
        args=ast.arguments(
            posonlyargs=[],
            args=[
                ast.arg(arg="self"),
                ast.arg(arg="a"),
                ast.arg(arg="b")
            ],
            kwonlyargs=[],
            kw_defaults=[],
            defaults=[]
        ),
        body=[
            ast.Return(
                value=torch_call(
                    "relu",
                    torch_call(
                        "matmul",
                        name("a"),
                        name("b")
                    )
                )
            )
        ],
        decorator_list=[]
    )

    model = ast.ClassDef(
        name="Model",
        bases=[
            attr(
                attr(name("torch"), "nn"),
                "Module"
            )
        ],
        keywords=[],
        body=[forward],
        decorator_list=[]
    )

    return ast.fix_missing_locations(
        ast.Module(
            body=[
                ast.Import(
                    names=[ast.alias(name="torch")]
                ),
                model
            ],
            type_ignores=[]
        )
    )


def generate_python():
    tree = build_ast()

    compile(tree, "<ast>", "exec")

    (OUT / "ast.txt").write_text(
        ast.dump(tree, indent=2) + "\n"
    )

    source = ast.unparse(tree)

    (OUT / "generated_model.py").write_text(
        source + "\n"
    )

    print(source)
    print("PASS: AST construction and Python generation")


def execute(mode):
    import torch

    sys.path.insert(0, str(OUT))
    from generated_model import Model

    model = Model().eval()

    a = torch.tensor([
        [1.0, 2.0],
        [3.0, 4.0]
    ])

    b = torch.tensor([
        [5.0, 6.0],
        [7.0, 8.0]
    ])

    expected = torch.tensor([
        [19.0, 22.0],
        [43.0, 50.0]
    ])

    if mode == "cuda":
        assert torch.cuda.is_available(), \
            "PyTorch CUDA unavailable"

        with torch.no_grad():
            result = model(a.cuda(), b.cuda())

        torch.cuda.synchronize()

        assert result.is_cuda
        torch.testing.assert_close(result.cpu(), expected)

        print(result)
        print("PASS: Direct PyTorch CUDA execution")
        return

    from torch_mlir import fx

    module = fx.export_and_import(
        model,
        a,
        b,
        output_type="stablehlo"
    )

    stablehlo = str(module)

    assert "stablehlo.dot" in stablehlo

    mlir_file = OUT / "model.mlir"
    mlir_file.write_text(stablehlo)

    print(stablehlo)
    print("PASS: StableHLO generation")

    if mode == "stablehlo":
        return

    import numpy as np
    import iree.runtime as rt

    target = sys.argv[2]
    binary = OUT / "model.vmfb"

    subprocess.run([
        "iree-compile",
        "--iree-input-type=stablehlo",
        "--iree-hal-target-device=cuda",
        "--iree-cuda-target=" + target,
        str(mlir_file),
        "-o", str(binary)
    ], check=True)

    print("PASS: StableHLO to CUDA compilation")

    compiled = rt.load_vm_flatbuffer(
        binary.read_bytes(),
        driver="cuda"
    )

    result = compiled.main(
        a.numpy(),
        b.numpy()
    ).to_host()

    np.testing.assert_allclose(
        result,
        expected.numpy(),
        rtol=1e-5,
        atol=1e-5
    )

    print(result)
    print("PASS: StableHLO pipeline GPU execution")


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else "ast"

    assert mode in ("ast", "cuda", "stablehlo", "gpu")

    if mode == "gpu" and len(sys.argv) != 3:
        raise SystemExit("Usage: python poc.py gpu sm_XX")

    generate_python()

    if mode != "ast":
        execute(mode)

