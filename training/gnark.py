"""Export a trained checkpoint and compile native tools pinned to its digest."""

import argparse
import subprocess
from pathlib import Path

import torch

from .export import export


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--backend", choices=["gnark"], required=True)
    parser.add_argument("--run", type=Path, default=Path("build/training"))
    args = parser.parse_args()
    state = torch.load(args.run / "selected.pt", map_location="cpu", weights_only=True)
    report = export(state, args.run)
    dest = args.run / "bin"
    dest.mkdir(exist_ok=True)
    subprocess.run(
        [
            "go",
            "build",
            "-trimpath",
            "-buildvcs=false",
            "-ldflags",
            "-X veps.modelSHA256=" + report["model_sha256"],
            "-o",
            str(dest) + "/",
            "./cmd/hash",
            "./cmd/prove",
            "./cmd/verify",
            "./cmd/witness",
        ],
        check=True,
    )
    print("model SHA256", report["model_sha256"])
    print("native tools", dest)


if __name__ == "__main__":
    main()
