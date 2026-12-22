import json
import tempfile
import unittest
from pathlib import Path

import numpy as np
import torch

from .data import LEVELS, PairDataset, dataset
from .export import audit
from .model import signs, straight_through
from .reference import hash_rgb
from .selection import evaluate, select_rows


class Pipeline(unittest.TestCase):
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
