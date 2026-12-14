import hashlib
import json
from dataclasses import asdict
from pathlib import Path

import numpy as np
import torch

from model import GPT


def export_and_verify(model, cfg, vocab_size, output: Path, example_ids):
    weights = output / 'weights'
    weights.mkdir()
    state = {name: value.detach().cpu().contiguous()
             for name, value in model.state_dict().items()}
    torch.save(state, output / 'model.pt')
    native = torch.load(output / 'model.pt', map_location='cpu', weights_only=True)
    assert set(native) == set(state)
    manifest = []
    reloaded = {}
    print('\n=== PARAMETER EXPORT AND TENSOR STATISTICS ===')
    for name, tensor in state.items():
        array = tensor.numpy()
        assert array.dtype == np.float32
        assert np.isfinite(array).all(), name
        assert torch.equal(native[name], tensor), name
        file = weights / (name + '.npy')
        np.save(file, array, allow_pickle=False)
        restored = np.load(file, allow_pickle=False)
        assert restored.dtype == array.dtype and restored.shape == array.shape
        np.testing.assert_array_equal(restored, array)
        reloaded[name] = torch.from_numpy(restored)
        stats = {'name': name, 'file': str(file.relative_to(output)),
                 'shape': list(array.shape), 'dtype': str(array.dtype),
                 'elements': array.size, 'bytes': array.nbytes,
                 'file_bytes': file.stat().st_size,
                 'sha256': hashlib.sha256(file.read_bytes()).hexdigest(),
                 'min': float(array.min()), 'max': float(array.max()),
                 'mean': float(array.mean(dtype=np.float64)),
                 'std': float(array.std(dtype=np.float64)),
                 'nan_count': int(np.isnan(array).sum()),
                 'inf_count': int(np.isinf(array).sum()),
                 'sample_flat': array.ravel()[:8].tolist()}
        manifest.append(stats)
        print(json.dumps(stats), flush=True)
    info = {'config': asdict(cfg), 'vocab_size': vocab_size,
            'linear_weight_layout': '[out_features, in_features]; y = x @ W.T + b',
            'embedding_layout': '[num_embeddings, embedding_dim]',
            'architecture': 'pre-LayerNorm; learned absolute position embeddings; '
                            'causal scaled dot product attention; ReLU; residuals; '
                            'final LayerNorm; untied biased output head; no dropout',
            'parameters': manifest,
            'parameter_count': sum(item['elements'] for item in manifest),
            'raw_parameter_bytes': sum(item['bytes'] for item in manifest)}
    (output / 'manifest.json').write_text(json.dumps(info, indent=2))
    cpu = GPT(cfg, vocab_size).eval()
    cpu.load_state_dict(native, strict=True)
    rebuilt = GPT(cfg, vocab_size).eval()
    rebuilt.load_state_dict(reloaded, strict=True)
    model.eval()
    with torch.no_grad():
        expected = cpu(example_ids.cpu())
        actual = rebuilt(example_ids.cpu())
        device_expected = model(example_ids.to(next(model.parameters()).device)).cpu()
    torch.testing.assert_close(actual, expected, rtol=0, atol=0)
    torch.testing.assert_close(actual, device_expected, rtol=1e-4, atol=1e-5)
    assert torch.isfinite(actual).all()
    np.save(output / 'reference_input_ids.npy', example_ids.cpu().numpy(), allow_pickle=False)
    np.save(output / 'reference_logits.npy', expected.numpy(), allow_pickle=False)
    print('PASS: PyTorch checkpoint and all NumPy parameters exactly match')
    print('PASS: independently reconstructed CPU logits exactly match')
    print('PASS: original device and CPU logits agree within tolerance')
    print('Device vs CPU max absolute logit error:', (actual - device_expected).abs().max().item())
    print('Reference input shape:', list(example_ids.shape))
    print('Reference logits shape:', list(expected.shape))
    print('Example token IDs:', example_ids[0, :16].tolist())
    print('Example final-position logits:', expected[0, -1, :8].tolist())
    print('Parameter count:', info['parameter_count'])
    print('Raw parameter bytes:', info['raw_parameter_bytes'])
    print('Checkpoint bytes:', (output / 'model.pt').stat().st_size)
    print('NPY total bytes:', sum(item['file_bytes'] for item in manifest))
