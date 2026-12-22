"""Identity splits and deterministic, paired RGB views."""

import hashlib
import io
import json
import math
import random

import numpy as np
import torch
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter, ImageOps
from torch.utils.data import Dataset

SIZE = 128
LEVELS = ("clean", "mild", "medium", "hard")


def synthetic(index):
    """Small procedural corpus for exercising the pipeline, not benchmarking."""
    rng = np.random.default_rng(index)
    cells = rng.integers(0, 256, (8, 8, 3), dtype=np.uint8)
    return Image.fromarray(cells).resize((SIZE, SIZE), Image.Resampling.BILINEAR)


def load_rgb(row):
    if "synthetic" in row:
        return synthetic(row["synthetic"])
    with Image.open(row["path"]) as image:
        return ImageOps.exif_transpose(image).convert("RGB")


def dataset(manifest):
    if manifest is None:
        rows = [
            {
                "id": str(i),
                "group": str(i),
                "synthetic": i,
                "split": "train" if i < 32 else "val" if i < 48 else "test",
            }
            for i in range(64)
        ]
    else:
        rows = json.loads(manifest.read_bytes())["records"]
        for row in rows:
            row["path"] = manifest.parent / row["path"]
    result = {name: [] for name in ("train", "val", "test")}
    assigned = {}
    for row in rows:
        split = row["split"]
        for key in ("id", "group"):
            if assigned.setdefault((key, row[key]), split) != split:
                raise ValueError(f"{key} leaks across splits")
        result[split].append(row)
    for name, part in result.items():
        if len({x["group"] for x in part}) < 2:
            raise ValueError(f"{name} needs at least two groups")
    return result


def subset(rows, size, seed):
    return random.Random(seed).sample(rows, size) if len(rows) > size else rows


def to_tensor(image):
    rgb = image.resize((SIZE, SIZE), Image.Resampling.BILINEAR)
    return (
        torch.from_numpy(np.array(rgb, copy=True)).permute(2, 0, 1).float() / 127.5 - 1
    )


def augment(im, level, r):
    # Geometry/photometric transforms occur on a bounded-size working image.
    im = im.copy()
    im.thumbnail((384, 384), Image.Resampling.LANCZOS)

    hard = level == "hard"
    medium = level in ("medium", "hard")
    # Keep enough source content; no collages with unrelated identities.
    if r.random() < (0.75 if hard else 0.55 if medium else 0.3):
        w, h = im.size
        min_area = 0.60 if hard else 0.78 if medium else 0.90
        s = math.sqrt(r.uniform(min_area, 1))
        nw = max(1, min(w, round(w * s)))
        nh = max(1, min(h, round(h * s)))
        x = r.randint(0, w - nw)
        y = r.randint(0, h - nh)
        im = im.crop((x, y, x + nw, y + nh))
    if r.random() < (0.5 if medium else 0.15):
        im = ImageOps.mirror(im)
    if r.random() < (0.35 if hard else 0.15 if medium else 0.10):
        angle = (
            (r.choice([0, 90, 180, 270]) + r.uniform(-8, 8))
            if hard and r.random() < 0.35
            else r.uniform(-12 if hard else -5, 12 if hard else 5)
        )
        im = im.rotate(
            angle, Image.Resampling.BILINEAR, expand=True, fillcolor=(0, 0, 0)
        )
    if medium and r.random() < (0.15 if hard else 0.04):
        w, h = im.size
        dx = w * (0.09 if hard else 0.035)
        dy = h * (0.09 if hard else 0.035)
        if w > 1 and h > 1:
            corners = [(0, 0), (w - 1, 0), (w - 1, h - 1), (0, h - 1)]
            dst = [(x + r.uniform(-dx, dx), y + r.uniform(-dy, dy)) for x, y in corners]
            matrix = []
            rhs = []
            for (x, y), (u, v) in zip(dst, corners):
                matrix.extend(
                    (
                        [x, y, 1, 0, 0, 0, -u * x, -u * y],
                        [0, 0, 0, x, y, 1, -v * x, -v * y],
                    )
                )
                rhs.extend([u, v])
            try:
                coeff = np.linalg.solve(np.array(matrix), np.array(rhs))
                im = im.transform(
                    im.size,
                    Image.Transform.PERSPECTIVE,
                    coeff.tolist(),
                    Image.Resampling.BILINEAR,
                    fillcolor=(0, 0, 0),
                )
            except np.linalg.LinAlgError:
                pass
    if medium and r.random() < (0.25 if hard else 0.10):
        w, h = im.size
        p = max(1, int(min(w, h) * r.uniform(0.03, 0.12 if hard else 0.07)))
        im = ImageOps.expand(im, border=p, fill=r.choice(["black", "white"]))
    if r.random() < 0.7:
        a = 0.32 if hard else 0.20 if medium else 0.10
        for cls in (ImageEnhance.Brightness, ImageEnhance.Contrast, ImageEnhance.Color):
            im = cls(im).enhance(r.uniform(1 - a, 1 + a))
    if medium and r.random() < (0.12 if hard else 0.04):
        im = ImageOps.grayscale(im).convert("RGB")
    if r.random() < (0.45 if hard else 0.30 if medium else 0.15):
        buf = io.BytesIO()
        fmt = r.choice(["JPEG", "WEBP"]) if medium else "JPEG"
        try:
            im.save(
                buf,
                format=fmt,
                quality=r.randint(35 if hard else 55 if medium else 75, 90),
            )
            buf.seek(0)
            with Image.open(buf) as dec:
                im = dec.convert("RGB")
        except OSError:
            pass
    if medium and r.random() < (0.30 if hard else 0.15):
        w, h = im.size
        s = min(1, r.uniform(65 if hard else 100, 150) / max(1, min(w, h)))
        im = im.resize(
            (max(1, round(w * s)), max(1, round(h * s))),
            r.choice([Image.Resampling.BILINEAR, Image.Resampling.NEAREST]),
        ).resize((w, h), Image.Resampling.BILINEAR)
    if r.random() < (0.30 if hard else 0.10 if medium else 0.03):
        im = im.filter(ImageFilter.GaussianBlur(r.uniform(0.3, 1.6 if hard else 0.8)))
    if medium and r.random() < (0.25 if hard else 0.08):
        im = im.convert("RGBA")
        ov = Image.new("RGBA", im.size)
        d = ImageDraw.Draw(ov)
        w, h = im.size
        if r.random() < 0.5:
            d.text(
                (r.randrange(max(1, w - 30)), r.randrange(max(1, h - 12))),
                r.choice(["LIVE", "SAMPLE", "@user", "2024"]),
                fill=(255, 255, 255, 150),
            )
        else:
            d.rectangle((0, 0, w, max(1, int(h * 0.07))), fill=(0, 0, 0, 100))
        im = Image.alpha_composite(im, ov).convert("RGB")
    t = to_tensor(im)
    if medium and r.random() < (0.20 if hard else 0.08):
        g = torch.Generator().manual_seed(r.getrandbits(63))
        t = (
            t
            + torch.randn(t.shape, generator=g)
            * r.uniform(0.008, 0.045 if hard else 0.02)
        ).clamp(-1, 1)
    return t


class PairDataset(Dataset):
    def __init__(self, records, level="mild", seed=42, training=False, epoch=0):
        self.records = records
        self.level = level
        self.seed = seed
        self.training = training
        self.epoch = epoch
        self.groups = {
            g: i for i, g in enumerate(sorted({x["group"] for x in records}))
        }

    def __len__(self):
        return len(self.records)

    def __getitem__(self, i):
        row = self.records[i]
        im = load_rgb(row)
        # Fixed validation by identity; epoch-dependent training. No process-global RNG.
        r = random.Random(
            int.from_bytes(
                hashlib.blake2b(
                    f"{self.seed}:{self.epoch}:{row['id']}".encode(), digest_size=8
                ).digest(),
                "little",
            )
        )
        a = to_tensor(im)
        if self.training and r.random() < 0.20:
            a = augment(im, "mild", r)
        level = self.level
        # Continue seeing easier examples in later stages to preserve learned invariance.
        if self.training and level == "medium" and r.random() < 0.30:
            level = "mild"
        elif self.training and level == "hard":
            level = r.choices(["mild", "medium", "hard"], [0.20, 0.30, 0.50])[0]
        b = a if level == "clean" else augment(im, level, r)
        return a, b, self.groups[row["group"]]
