import math

import torch
from torch import Tensor, nn

from config import Config


class Attention(nn.Module):
    def __init__(self, cfg: Config):
        super().__init__()
        assert cfg.width % cfg.heads == 0
        self.heads = cfg.heads
        self.head_width = cfg.width // cfg.heads
        self.query = nn.Linear(cfg.width, cfg.width)
        self.key = nn.Linear(cfg.width, cfg.width)
        self.value = nn.Linear(cfg.width, cfg.width)
        self.output = nn.Linear(cfg.width, cfg.width)
        self.register_buffer('mask', torch.ones(cfg.context, cfg.context,
                             dtype=torch.bool).tril(), persistent=False)

    def split(self, x: Tensor) -> Tensor:
        b, t, _ = x.shape
        return x.reshape(b, t, self.heads, self.head_width).transpose(1, 2)

    def forward(self, x: Tensor) -> Tensor:
        b, t, c = x.shape
        q = self.split(self.query(x))
        k = self.split(self.key(x))
        v = self.split(self.value(x))
        scores = (q @ k.transpose(-2, -1)) / math.sqrt(self.head_width)
        scores = scores.masked_fill(~self.mask[:t, :t], float('-inf'))
        probabilities = torch.softmax(scores, dim=-1)
        joined = (probabilities @ v).transpose(1, 2).reshape(b, t, c)
        return self.output(joined)


class Block(nn.Module):
    def __init__(self, cfg: Config):
        super().__init__()
        self.ln1 = nn.LayerNorm(cfg.width, eps=cfg.eps)
        self.attention = Attention(cfg)
        self.ln2 = nn.LayerNorm(cfg.width, eps=cfg.eps)
        self.expand = nn.Linear(cfg.width, cfg.ff_width)
        self.contract = nn.Linear(cfg.ff_width, cfg.width)

    def forward(self, x: Tensor) -> Tensor:
        x = x + self.attention(self.ln1(x))
        return x + self.contract(torch.relu(self.expand(self.ln2(x))))


class GPT(nn.Module):
    def __init__(self, cfg: Config, vocab_size: int):
        super().__init__()
        self.context = cfg.context
        self.token_embedding = nn.Embedding(vocab_size, cfg.width)
        self.position_embedding = nn.Embedding(cfg.context, cfg.width)
        self.blocks = nn.ModuleList(Block(cfg) for _ in range(cfg.blocks))
        self.final_norm = nn.LayerNorm(cfg.width, eps=cfg.eps)
        self.lm_head = nn.Linear(cfg.width, vocab_size)
        self.apply(self.initialize)

    @staticmethod
    def initialize(module: nn.Module) -> None:
        if isinstance(module, (nn.Linear, nn.Embedding)):
            nn.init.normal_(module.weight, mean=0.0, std=0.02)
            if isinstance(module, nn.Linear) and module.bias is not None:
                nn.init.zeros_(module.bias)

    def forward(self, ids: Tensor) -> Tensor:
        _, t = ids.shape
        if not 0 < t <= self.context:
            raise ValueError(f'invalid context length {t}')
        pos = torch.arange(t, device=ids.device)
        x = self.token_embedding(ids) + self.position_embedding(pos)
        for block in self.blocks:
            x = block(x)
        return self.lm_head(self.final_norm(x))


@torch.no_grad()
def generate(model: GPT, ids: Tensor, count: int, seed: int) -> Tensor:
    model.eval()
    generator = torch.Generator(device='cpu').manual_seed(seed)
    for _ in range(count):
        logits = model(ids[:, -model.context:])[:, -1, :]
        probabilities = torch.softmax(logits, dim=-1).cpu()
        next_id = torch.multinomial(probabilities, 1, generator=generator)
        ids = torch.cat((ids, next_id.to(ids.device)), dim=1)
    return ids
