"""Independent PyTorch reference. No retraining and no modification of checkpoint."""
import hashlib
import json
import math
import sys
from pathlib import Path

import numpy as np
import torch

HERE = Path(__file__).resolve().parent
TRAINING = HERE.parent / 'tinyshakespeare_training'
sys.dont_write_bytecode = True


def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def load_model(checkpoint: Path):
    expected_source = {
        'model.py': '2d6186355d8a5f2efaa5f943bd7db133146074b22adb7972d2039dc733a59e9d',
        'config.py': '51740efbbef8dfe0759e161200ebb997129a1121cf977c5143be83389c4babf0',
    }
    for name, digest in expected_source.items():
        assert sha(TRAINING / name) == digest, f'Training source changed: {name}'
    sys.path.insert(0, str(TRAINING))
    from config import Config
    from model import GPT

    torch.set_num_threads(2)
    torch.set_float32_matmul_precision('highest')
    manifest = json.loads((checkpoint / 'manifest.json').read_text())
    cfg = Config(**manifest['config'])
    assert (cfg.context, cfg.width, cfg.heads, cfg.blocks, cfg.ff_width, cfg.eps) == (64, 64, 4, 2, 256, 1e-5)
    assert manifest['vocab_size'] == 65
    assert manifest['parameter_count'] == 112577
    assert manifest['raw_parameter_bytes'] == 450308
    pinned = json.loads((HERE / 'checkpoint_sha256.json').read_text())
    entries = {entry['name']: entry for entry in manifest['parameters']}
    assert len(entries) == len(manifest['parameters']) == 38
    assert set(entries) == set(pinned)
    native = torch.load(checkpoint / 'model.pt', map_location='cpu', weights_only=True)
    assert set(native) == set(entries)
    assert set((checkpoint / 'weights').glob('*.npy')) == {checkpoint / 'weights' / (name + '.npy') for name in entries}
    for name, entry in entries.items():
        file = checkpoint / 'weights' / (name + '.npy')
        assert entry['file'] == 'weights/' + name + '.npy'
        assert sha(file) == entry['sha256'] == pinned[name], name
        arr = np.load(file, allow_pickle=False)
        assert arr.dtype == np.dtype('<f4') and arr.flags.c_contiguous
        assert list(arr.shape) == entry['shape'] and np.isfinite(arr).all()
        # Compare bytes, including signed zeros.
        assert arr.tobytes() == native[name].detach().contiguous().numpy().tobytes(), name
    model = GPT(cfg, 65).eval()
    model.load_state_dict(native, strict=True)
    vocab = json.loads((checkpoint / 'vocabulary.json').read_text())
    chars = vocab['id_to_char']
    assert len(chars) == len(set(chars)) == 65 and all(len(c) == 1 for c in chars)
    assert ''.join(chars) == "\n !$&',-.3:;?ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
    assert vocab['char_to_id'] == {ch: i for i, ch in enumerate(chars)}
    print('PASS: exact training model source, 38 pinned weight hashes, checkpoint bytes and vocabulary')
    return model, chars


@torch.no_grad()
def stages(model, ids):
    """Trace the same architecture using independent PyTorch operations."""
    result = {}
    tokens = model.token_embedding(ids)
    positions = model.position_embedding(torch.arange(ids.numel()))
    x = tokens + positions
    result.update(token_embedding=tokens, position_embedding=positions, embedding=x)
    for i, block in enumerate(model.blocks):
        p = f'block{i}.'
        a = block.attention
        n = block.ln1(x)
        result[p + 'ln1'] = n
        q, k, v = a.query(n), a.key(n), a.value(n)
        ap = p + 'attention.'
        result.update({ap + 'q': q, ap + 'k': k, ap + 'v': v})
        outputs = []
        for h in range(4):
            s = slice(h * 16, (h + 1) * 16)
            scores = (q[:, s] @ k[:, s].T) / math.sqrt(16)
            probs = torch.softmax(scores.masked_fill(~a.mask[:ids.numel(), :ids.numel()], -torch.inf), dim=-1)
            values = probs @ v[:, s]
            hp = ap + f'head{h}.'
            result.update({hp + 'scores': scores, hp + 'probabilities': probs, hp + 'values': values})
            outputs.append(values)
        joined = torch.cat(outputs, dim=-1)
        attention = a.output(joined)
        residual = x + attention
        n2 = block.ln2(residual)
        expanded = block.expand(n2)
        activated = torch.relu(expanded)
        contracted = block.contract(activated)
        x = residual + contracted
        result.update({ap + 'joined': joined, ap + 'output': attention,
                       p + 'residual1': residual, p + 'ln2': n2, p + 'expand': expanded,
                       p + 'relu': activated, p + 'contract': contracted, p + 'output': x})
    n = model.final_norm(x)
    result['final_norm'] = n
    result['logits'] = model.lm_head(n)
    torch.testing.assert_close(result['logits'], model(ids.unsqueeze(0))[0], rtol=1e-4, atol=1e-5)
    return result


@torch.no_grad()
def prepare(checkpoint: Path, run: Path):
    model, chars = load_model(checkpoint)
    ref = run / 'reference'
    ref.mkdir()
    (ref / 'vocab.txt').write_text(''.join(chars), encoding='utf-8')
    ids = np.load(checkpoint / 'reference_input_ids.npy', allow_pickle=False)
    logits = np.load(checkpoint / 'reference_logits.npy', allow_pickle=False)
    assert ids.shape == (2, 64) and ids.dtype == np.int64
    assert logits.shape == (2, 64, 65) and logits.dtype == np.float32
    assert ((ids >= 0) & (ids < 65)).all() and np.isfinite(logits).all()
    torch.testing.assert_close(model(torch.from_numpy(ids)), torch.from_numpy(logits), rtol=1e-4, atol=1e-5)
    for name, seq in [('case0', ids[0]), ('case1', ids[1]), ('short', ids[0, :7]), ('single', ids[1, :1])]:
        directory = ref / name
        directory.mkdir()
        (directory / 'ids.txt').write_text(' '.join(map(str, seq)))
        traced = stages(model, torch.from_numpy(seq))
        if name in ('case0', 'case1'):
            torch.testing.assert_close(traced['logits'], torch.from_numpy(logits[int(name[-1])]), rtol=1e-4, atol=1e-5)
        for stage, tensor in traced.items():
            np.save(directory / (stage + '.npy'), tensor.numpy(), allow_pickle=False)
        print(f'PASS_REFERENCE {name} {len(traced)} stages, {len(seq)} tokens')


def actual_tensor(directory, stage, expected_shape):
    shape = json.loads((directory / (stage + '.shape')).read_text())
    assert shape == list(expected_shape), (stage, shape, expected_shape)
    raw = (directory / (stage + '.bin')).read_bytes()
    assert len(raw) == math.prod(shape) * 4, stage
    return np.frombuffer(raw, dtype='<f4').reshape(shape)


def compare(actual, expected, label):
    assert np.isfinite(actual).all() and np.isfinite(expected).all(), label
    diff = np.abs(actual.astype(np.float64) - expected.astype(np.float64))
    max_abs = float(diff.max())
    rmse = float(np.sqrt(np.mean(diff ** 2)))
    passed = bool(np.allclose(actual, expected, rtol=1e-4, atol=1e-5))
    return {'label': label, 'shape': list(expected.shape), 'max_abs': max_abs, 'rmse': rmse, 'pass': passed}


def validate(checkpoint: Path, run: Path):
    results = []
    for name in ('case0', 'case1', 'short', 'single'):
        expected_dir = run / 'reference' / name
        actual_dir = run / 'actual' / name
        files = sorted(expected_dir.glob('*.npy'))
        assert len(files) == 53, (name, len(files))
        expected_stages = {file.stem for file in files}
        assert {file.stem for file in actual_dir.glob('*.bin')} == expected_stages
        assert {file.stem for file in actual_dir.glob('*.shape')} == expected_stages
        for file in files:
            expected = np.load(file, allow_pickle=False)
            actual = actual_tensor(actual_dir, file.stem, expected.shape)
            result = compare(actual, expected, f'{name}/{file.stem}')
            results.append(result)
            print(('PASS' if result['pass'] else 'FAIL'), json.dumps(result))
    # Direct comparison against the original exported training reference, not only the trace implementation.
    expected = np.load(checkpoint / 'reference_logits.npy', allow_pickle=False)
    actual = np.stack([actual_tensor(run / 'actual' / f'case{i}', 'logits', (64, 65)) for i in range(2)])
    result = compare(actual, expected, 'original_training_reference_logits')
    results.append(result)
    print(('PASS' if result['pass'] else 'FAIL'), json.dumps(result))
    (run / 'validation.json').write_text(json.dumps(results, indent=2))
    failures = [r['label'] for r in results if not r['pass']]
    print(f'Numerical comparisons: {len(results)-len(failures)}/{len(results)}; rtol=1e-4 atol=1e-5')
    assert not failures, f'Numerical mismatch: {failures}'
    print('PASS_NUMERICAL_VALIDATION')


@torch.no_grad()
def validate_generation(checkpoint: Path, run: Path, prompt: str, count: int):
    model, chars = load_model(checkpoint)
    mapping = {ch: i for i, ch in enumerate(chars)}
    records = []
    for mode in ('greedy', 'sample'):
        directory = run / mode
        ids = [mapping[c] for c in prompt]
        state = 42
        for step in range(count):
            row = model(torch.tensor([ids[-64:]], dtype=torch.long))[0, -1:].numpy()
            actual = actual_tensor(directory, f'step{step}', row.shape)
            check = compare(actual, row, f'{mode}/step{step}')
            token = int((directory / f'step{step}.token').read_text())
            assert 0 <= token < 65
            state = (1664525 * state + 1013904223) % 4294967296
            if mode == 'greedy':
                reference_token = int(row.argmax())
                assert token == int(actual.argmax()), (mode, step, token)
            else:
                draw = np.float32(state // 256) / np.float32(16777216)
                probabilities = torch.softmax(torch.from_numpy(row), dim=-1).numpy()[0]
                cumulative = np.cumsum(probabilities, dtype=np.float32)
                reference_token = min(int(np.searchsorted(cumulative, draw, side='right')), 64)
            check.update(token=token, reference_token=reference_token, token_match=token == reference_token)
            records.append(check)
            print(('PASS' if check['pass'] else 'FAIL'), json.dumps(check))
            ids.append(token)
        actual_text = (directory / 'text.txt').read_text()
        assert actual_text == ''.join(chars[i] for i in ids)
        print(f'{mode} generated text: {actual_text!r}')
    (run / 'generation_validation.json').write_text(json.dumps(records, indent=2))
    assert all(r['pass'] for r in records), 'Generation logit mismatch'
    assert all(r['token_match'] for r in records if r['label'].startswith('greedy/')), 'Greedy reference mismatch'
    print(f'PASS_GENERATION: {len(records)} logit comparisons; token matches {sum(r["token_match"] for r in records)}/{len(records)}')
    print('Sampling token differences, if any, are reported separately from logit errors.')


def main():
    mode, checkpoint, run, *rest = sys.argv[1:]
    checkpoint, run = Path(checkpoint), Path(run)
    if mode == 'prepare':
        prepare(checkpoint, run)
    elif mode == 'validate':
        validate(checkpoint, run)
    elif mode == 'generation':
        prompt, count = rest
        validate_generation(checkpoint, run, prompt, int(count))
    else:
        raise ValueError(mode)


if __name__ == '__main__':
    main()
