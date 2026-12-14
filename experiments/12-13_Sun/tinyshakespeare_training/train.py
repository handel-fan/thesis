import argparse
import json
import math
import platform
import sys
import time
from dataclasses import asdict
from pathlib import Path

import numpy as np
import torch
import torch.nn.functional as F

from config import Config
from dataset import batch, load
from export_weights import export_and_verify
from model import GPT, generate


def preflight():
    print('=== PYTHON AND CUDA PREFLIGHT ===', flush=True)
    print('Python:', sys.version)
    print('Executable:', sys.executable)
    print('Platform:', platform.platform())
    print('PyTorch:', torch.__version__)
    print('NumPy:', np.__version__)
    print('PyTorch CUDA:', torch.version.cuda)
    if not torch.cuda.is_available():
        raise RuntimeError('CUDA is required; no CPU fallback for the training experiment')
    print('GPU:', torch.cuda.get_device_name(0))
    print('Capability:', torch.cuda.get_device_capability(0))
    free, total = torch.cuda.mem_get_info(0)
    print('Free / total GPU bytes:', free, total)
    assert torch.ones(1, device='cuda').item() == 1
    print('PASS: CUDA preflight', flush=True)


def loss_for(model, x, y):
    logits = model(x)
    return F.cross_entropy(logits.reshape(-1, logits.size(-1)), y.reshape(-1))


@torch.no_grad()
def evaluate(model, data, cfg, device, seed):
    model.eval()
    rng = torch.Generator().manual_seed(seed)
    losses = []
    for _ in range(cfg.eval_batches):
        x, y = batch(data, cfg.context, cfg.batch_size, rng, device)
        losses.append(loss_for(model, x, y).item())
    return sum(losses) / len(losses)


def train(model, train_ids, val_ids, cfg, device, output):
    opt = torch.optim.AdamW(model.parameters(), lr=cfg.lr,
                           betas=(cfg.beta1, cfg.beta2), weight_decay=cfg.weight_decay)
    rng = torch.Generator().manual_seed(cfg.seed + 1)
    records = []
    start = time.perf_counter()
    if device.type == 'cuda':
        torch.cuda.reset_peak_memory_stats()

    def measure(step):
        tr = evaluate(model, train_ids, cfg, device, cfg.seed + 2)
        va = evaluate(model, val_ids, cfg, device, cfg.seed + 3)
        assert math.isfinite(tr) and math.isfinite(va)
        row = {'step': step, 'train_loss': tr, 'validation_loss': va,
               'validation_perplexity': math.exp(va),
               'elapsed_seconds': round(time.perf_counter() - start, 3)}
        records.append(row)
        with (output / 'metrics.jsonl').open('a') as stream:
            stream.write(json.dumps(row) + '\n')
        print('METRICS:', json.dumps(row), flush=True)

    measure(0)
    for step in range(1, cfg.steps + 1):
        model.train()
        x, y = batch(train_ids, cfg.context, cfg.batch_size, rng, device)
        opt.zero_grad(set_to_none=True)
        loss = loss_for(model, x, y)
        if not torch.isfinite(loss).item():
            raise RuntimeError(f'Nonfinite training loss at step {step}')
        loss.backward()
        opt.step()
        if step == 1 or step % 100 == 0:
            print(f'Step {step}/{cfg.steps}: minibatch loss={loss.item():.6f}', flush=True)
        if step % cfg.eval_every == 0 or step == cfg.steps:
            measure(step)
    if device.type == 'cuda':
        torch.cuda.synchronize()
        print('Peak CUDA allocated bytes:', torch.cuda.max_memory_allocated())
        print('Peak CUDA reserved bytes:', torch.cuda.max_memory_reserved())
    print('Training and evaluation seconds:', time.perf_counter() - start)
    print('Training tokens processed:', cfg.steps * cfg.batch_size * cfg.context)
    return records


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--preflight', action='store_true')
    parser.add_argument('--output', type=Path)
    parser.add_argument('--dataset', type=Path)
    args = parser.parse_args()
    if args.preflight:
        preflight()
        return
    if args.output is None or args.dataset is None:
        parser.error('--output and --dataset are required')
    output = args.output
    cfg = Config()
    device = torch.device('cuda:0')
    torch.manual_seed(cfg.seed)
    torch.cuda.manual_seed_all(cfg.seed)
    torch.set_float32_matmul_precision('highest')
    print('\n=== MODEL CONFIGURATION ===')
    print(json.dumps(asdict(cfg), indent=2))
    print('Matmul precision:', torch.get_float32_matmul_precision())
    print('TF32 matmul enabled:', torch.backends.cuda.matmul.allow_tf32)
    train_ids, val_ids, chars = load(args.dataset, output)
    model = GPT(cfg, len(chars)).to(device=device, dtype=torch.float32)
    print(model)
    print('Trainable parameters:', sum(p.numel() for p in model.parameters()))
    prompt = torch.tensor([[chars.index('\n')]], dtype=torch.long, device=device)
    before = generate(model, prompt, cfg.sample_tokens, cfg.seed + 4)
    text_before = ''.join(chars[i] for i in before[0].tolist())
    print('\n=== TEXT BEFORE TRAINING ===\n' + text_before)
    (output / 'before.txt').write_text(text_before)
    print('\n=== TRAINING ===')
    records = train(model, train_ids, val_ids, cfg, device, output)
    after = generate(model, prompt, cfg.sample_tokens, cfg.seed + 4)
    text_after = ''.join(chars[i] for i in after[0].tolist())
    print('\n=== TEXT AFTER TRAINING ===\n' + text_after)
    (output / 'after.txt').write_text(text_after)
    fixture = torch.stack((val_ids[:cfg.context], val_ids[cfg.context:2*cfg.context]))
    export_and_verify(model, cfg, len(chars), output, fixture)
    print('\n=== FINAL SUMMARY ===')
    print('Initial metrics:', records[0])
    print('Final metrics:', records[-1])
    if not (records[-1]['train_loss'] < records[0]['train_loss'] and
            records[-1]['validation_loss'] < records[0]['validation_loss']):
        raise RuntimeError('Training and validation losses did not both decrease')
    print('PASS: training and validation losses decreased')
    print('Artifacts:', output)
    print('PASS: TRAINING EXPERIMENT')


if __name__ == '__main__':
    main()
