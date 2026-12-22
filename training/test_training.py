import hashlib
import json
import tempfile
import unittest
from pathlib import Path

import numpy as np
import torch

from .data import LEVELS, PairDataset, dataset, synthetic
from .export import audit, decode, encode
from .model import signs, straight_through
from .prepare import prepare
from .reference import hash_rgb
from .selection import evaluate, select_rows


class Pipeline(unittest.TestCase):
    def test_prepare(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp) / "images"
            for i in range(8):
                folder = root / str(i)
                folder.mkdir(parents=True)
                synthetic(i).save(folder / "original.png")
                synthetic(i + 8).save(folder / "variant.png")
            synthetic(0).save(root / "0" / "copy.png")
            paths = [Path(tmp) / name for name in ("one.json", "two.json")]
            for path in paths:
                prepare(root, path, group_by_parent=True)
            self.assertEqual(paths[0].read_bytes(), paths[1].read_bytes())
            splits = dataset(paths[0])
            self.assertEqual([len(x) for x in splits.values()], [8, 4, 4])
            synthetic(0).save(root / "1" / "copy.png")
            with self.assertRaisesRegex(ValueError, "duplicate"):
                prepare(root, Path(tmp) / "bad.json", group_by_parent=True)

    def test_dequantize(self):
        model = Path("assets/model.bin").read_bytes()
        restored = encode(decode(model))
        self.assertEqual(
            hashlib.sha256(restored).digest(), hashlib.sha256(model).digest()
        )

    def test_split_leakage(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "manifest.json"
            rows = [
                {"path": "unused", "id": i, "split": s, "group": "same"}
                for i, s in enumerate(("train", "test"))
            ]
            path.write_text(json.dumps({"records": rows}))
            with self.assertRaisesRegex(ValueError, "leaks"):
                dataset(path)

    def test_repeated_views(self):
        pairs = PairDataset(dataset(None)["train"], "hard", training=True, epoch=11)
        torch.testing.assert_close(pairs[3][1], pairs[3][1], rtol=0, atol=0)

    def test_tie_and_surrogate_gradient(self):
        x = torch.tensor([-1.0, 0.0, 1.0], requires_grad=True)
        bits = straight_through(x, 3)
        torch.testing.assert_close(bits, signs(x))
        self.assertEqual(bits[1].item(), 1)
        bits.sum().backward()
        self.assertEqual(x.grad[1].item(), 3)

    def test_one_threshold(self):
        bits = np.array([[1, 1], [-1, -1]], dtype=np.float32)
        codes = {level: bits for level in LEVELS}
        groups = np.arange(2)
        self.assertEqual(evaluate(codes, groups)["threshold"], 1)
        codes["hard"] = np.ones_like(bits)
        self.assertEqual(evaluate(codes, groups)["threshold"], -1)
        frozen = evaluate(codes, groups, 1)
        self.assertEqual(frozen["levels"]["hard"]["pair_fpr"], 0.5)
        self.assertEqual(frozen["threshold"], 1)

    def test_row_selection(self):
        rng = np.random.default_rng(42)
        bits = rng.choice([-1.0, 1.0], size=(10, 600)).astype(np.float32)
        rows = select_rows({level: bits for level in LEVELS}, np.arange(10))
        self.assertEqual(len(rows), 512)
        self.assertEqual(rows, sorted(set(rows)))

    def test_exported_model(self):
        data = Path("assets/model.bin").read_bytes()
        self.assertEqual(
            audit(data), json.loads(Path("assets/bounds.json").read_bytes())
        )
        for i in ("0", "1"):
            folder = Path("testdata") / i
            code = hash_rgb(data, (folder / "input.chw").read_bytes())
            self.assertEqual(code, (folder / "hash.bin").read_bytes())
