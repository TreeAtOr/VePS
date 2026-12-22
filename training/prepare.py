"""Split a folder of images by source identity."""

import argparse
import hashlib
import json
import os
import random
from pathlib import Path

from PIL import Image, ImageOps


def prepare(root, output, seed=42, group_by_parent=False):
    root, output = root.resolve(), output.resolve()
    if not root.is_dir():
        raise ValueError(f"missing image directory: {root}")
    formats = {
        ext for ext, fmt in Image.registered_extensions().items() if fmt in Image.OPEN
    }
    rows, seen = [], {}
    for path in sorted(root.rglob("*")):
        if not path.is_file() or path.suffix.lower() not in formats:
            continue
        with Image.open(path) as im:
            rgb = ImageOps.exif_transpose(im).convert("RGB")
            digest = hashlib.sha256(f"{rgb.width}x{rgb.height}:".encode())
            digest.update(rgb.tobytes())
        uid = digest.hexdigest()
        group = path.parent.relative_to(root).as_posix() if group_by_parent else uid
        if uid in seen:
            if seen[uid] != group:
                raise ValueError(f"duplicate image in different groups: {path}")
            continue
        seen[uid] = group
        rows.append(
            {
                "path": Path(os.path.relpath(path, output.parent)).as_posix(),
                "id": uid,
                "group": group,
            }
        )
    groups = sorted(set(seen.values()))
    if len(groups) < 6:
        raise ValueError("need at least six distinct groups for train/val/test")
    random.Random(seed).shuffle(groups)
    n = max(2, len(groups) // 10)
    split = {
        g: "test" if i < n else "val" if i < 2 * n else "train"
        for i, g in enumerate(groups)
    }
    for row in rows:
        row["split"] = split[row["group"]]
    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("x", encoding="utf-8") as f:
        json.dump(
            {"seed": seed, "group_by_parent": group_by_parent, "records": rows},
            f,
            indent=2,
        )
        f.write("\n")
    print(f"{output}: {len(rows)} images, {len(groups)} groups")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--out", type=Path, default=Path("build/manifest.json"))
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument(
        "--group-by-parent",
        action="store_true",
        help="treat each parent folder as one source identity",
    )
    args = parser.parse_args()
    prepare(args.directory, args.out, args.seed, args.group_by_parent)
