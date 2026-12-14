from dataclasses import dataclass


@dataclass(frozen=True)
class Config:
    context: int = 64
    width: int = 64
    heads: int = 4
    blocks: int = 2
    ff_width: int = 256
    batch_size: int = 64
    steps: int = 2000
    lr: float = 0.001
    weight_decay: float = 0.01
    beta1: float = 0.9
    beta2: float = 0.999
    seed: int = 42
    eval_every: int = 200
    eval_batches: int = 20
    sample_tokens: int = 400
    eps: float = 1e-5
