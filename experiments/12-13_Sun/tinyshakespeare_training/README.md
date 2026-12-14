# TinyShakespeare training

Independent training experiment; no changes to TensorLib, prior experiments,
shared environment, or thesis compiler passes. Run from the thesis root:

    fish experiments/12-13_Sun/tinyshakespeare_training/run.fish

Uses the existing `experiments/.venv/bin/python` with PyTorch and NumPy.
No packages are installed. CUDA is mandatory for the actual experiment.
The preflight and CPU unit tests run before the dataset download. The only
network request is for Karpathy's original TinyShakespeare input.txt, cached
under data/. The URL is not commit-pinned; the actual SHA-256 is recorded.

Architecture: character tokenizer sorted by Unicode code point; contiguous
90/10 split; pre-LayerNorm decoder with learned absolute positions, separate
biased Q/K/V/output projections, causal attention, ReLU MLP, residuals, final
LayerNorm, untied biased output head, no dropout. Float32, no AMP, highest
matmul precision. AdamW. Config values are in config.py. The 65-character
configuration contains 112,577 parameters (450,308 raw bytes).

Each run writes `runs/<timestamp>_tinyshakespeare_training_assessment.<id>/`.
It contains model.pt (weights only), one .npy per state_dict entry, manifest,
vocabulary, dataset metadata, metrics, text samples, reference inputs/logits,
and unit test log. PyTorch linear weights are [out, in]; no transposition
is applied to exported arrays. The independent CPU reconstructed model and
native state_dict model must agree exactly, and GPU logits must agree within
rtol=1e-4 and atol=1e-5. This is an empirical check, not a proof. The training
loop uses fixed evaluation samples to compare initial and final loss. No
claim of deterministic bitwise CUDA training across runs is made.

Hand back the complete text file opened in Neovim:
`handback/<timestamp>_tinyshakespeare_training_assessment.<id>/assessment.txt`.
In Neovim use `:%y+` if clipboard integration exists, or select/copy by the
usual terminal workflow. The report is retained on failure as well.
No git commits or pushes are made automatically. Generated data, weights,
and reports are ignored by Git. Do not remove the run if its report is needed.
