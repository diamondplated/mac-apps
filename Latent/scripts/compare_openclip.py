#!/usr/bin/env python3
"""Gate for an open_clip_torch bump in Latent: compare converted CLIP encoders, old vs new.

usage (one venv per version, run one at a time):
  <venv>/bin/python compare_openclip.py dump <Latent/scripts dir> <outdir>
  <venv>/bin/python compare_openclip.py diff <outdir-old> <outdir-new>

`dump` runs the repo's own convert_openclip.main() (pinned, hash-checked weights),
then predicts with the saved CoreML packages. Needs macOS. `diff` exits 1 when
any encoder moved.
"""
import hashlib, json, sys
from pathlib import Path
import numpy as np

PROMPTS = ["a photo of a cat", "a photo of a dog", "a red sports car on a road",
           "snow covered mountains at sunset", "a plate of food on a wooden table",
           "a scanned document with printed text", "two people smiling at a birthday party",
           "an abstract pattern of blue and yellow stripes"]


def images():
    """8 deterministic RGB images, NCHW float32 in [0, 1] (the app's input contract)."""
    y, x = np.mgrid[0:224, 0:224].astype(np.float32) / 223
    z, o = np.zeros_like(x), np.ones_like(x)
    disc = ((x - .5) ** 2 + (y - .5) ** 2 < .09).astype(np.float32)
    stripes = (np.sin(40 * x) > 0).astype(np.float32)
    check = ((np.floor(x * 8) + np.floor(y * 8)) % 2).astype(np.float32)
    rng = np.random.default_rng(0)
    out = [np.stack(c) for c in ([x, y, 1 - x], [disc, z + .2, 1 - disc], [stripes, stripes, 1 - stripes],
                                 [check, check, check], [y, y * .5, z], [o * .5, o * .5, o * .5])]
    out += [rng.random((3, 224, 224)), np.repeat(np.repeat(rng.random((3, 14, 14)), 16, 1), 16, 2)]
    return [np.asarray(a, np.float32)[None] for a in out]


def dump(scripts, outdir):
    sys.path.insert(0, scripts)
    import torch, coremltools as ct, open_clip, convert_openclip as c
    out = Path(outdir); out.mkdir(parents=True, exist_ok=True)
    c.OUTPUT_DIR, c.TOKENIZER_DIR = out, out
    c.IMAGE_OUT, c.TEXT_OUT = out / "image.mlpackage", out / "text.mlpackage"
    c.MERGES_OUT = out / "merges.txt"
    assert c.main() == 0

    model = c.load_model(); model.train(False)
    state = {k: [list(v.shape), str(v.dtype), hashlib.sha256(v.detach().cpu().contiguous().numpy().tobytes()).hexdigest()]
             for k, v in model.state_dict().items()}
    mods = {n: type(m).__name__ for n, m in model.named_modules()}
    acts = {}
    for m in model.modules():
        if type(m).__name__ in ("GELU", "QuickGELU", "ReLU", "SiLU"):
            acts[type(m).__name__] = acts.get(type(m).__name__, 0) + 1
    tokens = open_clip.get_tokenizer("ViT-B-32")(PROMPTS)
    imgs = images()
    with torch.no_grad():
        ti = np.concatenate([c.build_image_module(model)(torch.from_numpy(a)).numpy() for a in imgs])
        tt = np.concatenate([model.encode_text(tokens[i:i + 1]).numpy() for i in range(len(PROMPTS))])
    im = ct.models.MLModel(str(c.IMAGE_OUT)); tm = ct.models.MLModel(str(c.TEXT_OUT))
    def first(d): return np.asarray(next(iter(d.values()))).reshape(1, -1)
    ci = np.concatenate([first(im.predict({"image": a})) for a in imgs])
    cx = np.concatenate([first(tm.predict({"tokens": tokens[i:i + 1].numpy().astype(np.int32)})) for i in range(len(PROMPTS))])
    np.savez(out / "emb.npz", torch_image=ti, torch_text=tt, coreml_image=ci, coreml_text=cx, tokens=tokens.numpy())
    ops = {}
    for name, m in (("image", im), ("text", tm)):
        prog = m.get_spec().mlProgram
        counts = {}
        for f in prog.functions.values():
            for b in f.block_specializations.values():
                for op in b.operations:
                    counts[op.type] = counts.get(op.type, 0) + 1
        ops[name] = dict(sorted(counts.items()))
    json.dump({"versions": {"open_clip": open_clip.__version__, "torch": torch.__version__,
                            "coremltools": ct.__version__, "numpy": np.__version__},
               "state": state, "modules": mods, "activations": acts, "coreml_ops": ops,
               "merges_sha256": hashlib.sha256(c.MERGES_OUT.read_bytes()).hexdigest()},
              open(out / "meta.json", "w"), indent=1)
    print("dumped", open_clip.__version__)


def cos(a, b):
    a, b = a.astype(np.float64), b.astype(np.float64)
    return (a * b).sum(1) / np.linalg.norm(a, axis=1) / np.linalg.norm(b, axis=1)


def diff(a, b):
    ma, mb = (json.load(open(Path(d) / "meta.json")) for d in (a, b))
    ea, eb = (np.load(Path(d) / "emb.npz") for d in (a, b))
    print("old", ma["versions"]); print("new", mb["versions"])
    state = ma["state"] == mb["state"]
    print(f"state_dict: {len(ma['state'])} vs {len(mb['state'])} tensors; names, shapes, dtypes, bytes equal: {state}")
    print("activations:", ma["activations"], "vs", mb["activations"])
    for k in ("modules", "coreml_ops", "merges_sha256"):
        print(f"{k} equal: {ma[k] == mb[k]}")
    print("coreml image ops:", mb["coreml_ops"]["image"])
    print("coreml text ops:", mb["coreml_ops"]["text"])
    print("tokens equal:", np.array_equal(ea["tokens"], eb["tokens"]))
    ok = state and ma["activations"] == mb["activations"] and np.array_equal(ea["tokens"], eb["tokens"]) and ma["merges_sha256"] == mb["merges_sha256"]
    for k in ("coreml_image", "coreml_text", "torch_image", "torch_text"):
        c = cos(ea[k], eb[k])
        ok &= bool(len(c) == 8 and c.min() >= 0.999999)
        print(f"old vs new {k}: n={len(c)} min cosine={c.min():.12f} max abs diff={np.abs(ea[k]-eb[k]).max():.3g} bit-identical={np.array_equal(ea[k], eb[k])}")
    for label, e in (("old", ea), ("new", eb)):
        for side in ("image", "text"):
            v = e[f"coreml_{side}"].astype(np.float64); v /= np.linalg.norm(v, axis=1, keepdims=True)
            off = (v @ v.T)[~np.eye(8, dtype=bool)].max()
            print(f"{label} {side}: min cosine CoreML vs PyTorch={cos(e[f'coreml_{side}'], e[f'torch_{side}']).min():.8f}; max cosine between DIFFERENT inputs={off:.4f}")
    rank = lambda e: np.argsort(-(e["coreml_text"] @ e["coreml_image"].T), axis=1)
    same = np.array_equal(rank(ea), rank(eb))
    print("text->image ranking equal:", same)
    print("GATE:", "PASS" if ok and same else "FAIL")
    sys.exit(0 if ok and same else 1)


if __name__ == "__main__":
    {"dump": dump, "diff": diff}[sys.argv[1]](*sys.argv[2:])
