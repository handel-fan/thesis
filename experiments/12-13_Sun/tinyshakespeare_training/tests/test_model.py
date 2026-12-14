from dataclasses import replace
from pathlib import Path
import tempfile
import unittest

import torch

from config import Config
from dataset import batch
from export_weights import export_and_verify
from model import GPT, generate
from train import train


class ModelTests(unittest.TestCase):
    def test_real_configuration(self):
        model = GPT(Config(), 65).eval()
        self.assertEqual(sum(p.numel() for p in model.parameters()), 112577)
        x = torch.randint(65, (2, 64))
        y = x.clone()
        y[:, 32:] = (y[:, 32:] + 1) % 65
        with torch.no_grad():
            a, b = model(x), model(y)
        self.assertEqual(a.shape, (2, 64, 65))
        torch.testing.assert_close(a[:, :32], b[:, :32], atol=0, rtol=0)

    def test_batch_shift(self):
        data = torch.arange(100)
        x, y = batch(data, 8, 4, torch.Generator().manual_seed(42), 'cpu')
        self.assertTrue(torch.equal(x + 1, y))

    def test_training_export_generate(self):
        torch.manual_seed(42)
        cfg = replace(Config(), context=8, width=8, heads=2, blocks=1,
                      ff_width=16, batch_size=4, steps=3, eval_batches=2, eval_every=1)
        model = GPT(cfg, 5)
        ids = torch.arange(256) % 5
        original = model.lm_head.weight.detach().clone()
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory)
            train(model, ids, ids, cfg, torch.device('cpu'), path)
            self.assertFalse(torch.equal(original, model.lm_head.weight))
            example = ids[:8].reshape(1, 8)
            self.assertEqual(generate(model, example, 3, 42).shape, (1, 11))
            export_and_verify(model, cfg, 5, path, example)
            self.assertTrue((path / 'manifest.json').is_file())


if __name__ == '__main__':
    unittest.main()
