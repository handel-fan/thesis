import hashlib
import json
from pathlib import Path
from urllib.request import urlopen

import torch

URL = 'https://raw.githubusercontent.com/karpathy/char-rnn/master/data/tinyshakespeare/input.txt'


def validate(raw: bytes) -> str:
    text = raw.decode('utf-8')
    if not 1_000_000 <= len(text) <= 1_200_000 or len(set(text)) != 65:
        raise ValueError('Unexpected TinyShakespeare length or vocabulary size')
    if 'First Citizen:' not in text:
        raise ValueError('Missing expected dataset marker')
    return text


def load(path: Path, output: Path):
    print('Dataset source:', URL, flush=True)
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        print('Downloading dataset:', path, flush=True)
        with urlopen(URL, timeout=60) as response:
            raw = response.read(2_000_000)
        validate(raw)
        temp = path.with_suffix('.download')
        with temp.open('xb') as stream:
            stream.write(raw)
        temp.replace(path)
    else:
        print('Using cached dataset:', path, flush=True)
        raw = path.read_bytes()
    text = validate(raw)
    chars = sorted(set(text))
    mapping = {ch: i for i, ch in enumerate(chars)}
    ids = torch.tensor([mapping[ch] for ch in text], dtype=torch.long)
    split = len(ids) * 9 // 10
    metadata = {'source': URL, 'sha256': hashlib.sha256(raw).hexdigest(),
                'bytes': len(raw), 'characters': len(text), 'vocab_size': len(chars),
                'train_tokens': split, 'validation_tokens': len(ids) - split}
    print(json.dumps(metadata, indent=2), flush=True)
    print('Vocabulary:', repr(chars), flush=True)
    (output / 'dataset.json').write_text(json.dumps(metadata, indent=2))
    (output / 'vocabulary.json').write_text(json.dumps({'id_to_char': chars,
        'char_to_id': mapping}, indent=2, ensure_ascii=True))
    return ids[:split], ids[split:], chars


def batch(data, context, batch_size, generator, device):
    starts = torch.randint(len(data) - context, (batch_size,), generator=generator)
    indices = starts[:, None] + torch.arange(context + 1)[None, :]
    windows = data[indices].to(device)
    return windows[:, :-1], windows[:, 1:]
