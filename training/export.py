"""Write the VePS integer model and independently check its integer range."""

import argparse
import hashlib
import json
from fractions import Fraction
from pathlib import Path

import numpy as np

P = 21888242871839275222246405745257275088548364400416034343698204186575808495617
LIMIT = 1 << 252
# (module, output channels, input channels, kernel area, weight exponent)
LAYERS = (
    ("conv1", 64, 3, 16, 8),
    ("conv2", 128, 64, 9, 9),
    ("conv3", 1024, 128, 16, 9),
    ("fc", 512, 1024, 16, 13),
)
HEADER = b"VEPSBN01" + bytes(layer[-1] for layer in LAYERS)


def encode(state):
    data = bytearray(HEADER)
    scale = 255
    for name, outputs, inputs, area, exponent in LAYERS:
        scale <<= exponent
        w = state[name + ".weight"].detach().cpu().numpy()
        b = state[name + ".bias"].detach().cpu().numpy()
        shape = (outputs, inputs, int(area**0.5), int(area**0.5))
        if name == "fc":
            shape = (outputs, inputs * area)
        if (
            w.shape != shape
            or b.shape != (outputs,)
            or w.dtype != np.float32
            or b.dtype != np.float32
        ):
            raise ValueError(f"{name}: wrong tensor shape or dtype")
        if not (np.isfinite(w).all() and np.isfinite(b).all()):
            raise ValueError(f"{name}: nonfinite parameter")
        dtype = "i1" if name == "conv1" else "<i2"
        q = np.rint(w * (1 << exponent))
        if np.max(np.abs(q)) > np.iinfo(dtype).max:
            raise OverflowError(f"{name}: weight does not fit {dtype}")
        data.extend(q.astype(dtype).tobytes())
        for value in b:
            # Binary64 cannot represent the final scale times an FP32 bias.
            integer = round(Fraction(float(value)) * scale)
            if abs(integer) >= LIMIT:
                raise OverflowError(f"{name}: bias outside signed domain")
            data.extend((integer % P).to_bytes(32, "little"))
        scale *= scale
    return bytes(data)


def audit(data):
    """Derive bounds from the serialized coefficients, without PyTorch."""
    if not data.startswith(HEADER):
        raise ValueError("unexpected model header")
    offset = len(HEADER)
    bounds = [255] * 3
    scale = 255
    layers = {}
    for name, outputs, inputs, area, exponent in LAYERS:
        scale <<= exponent
        dtype = "i1" if name == "conv1" else "<i2"
        w = np.frombuffer(data, dtype, outputs * inputs * area, offset)
        offset += w.nbytes
        totals = np.abs(w.astype(np.int32)).reshape(outputs, inputs, area).sum(axis=2)
        # Python integers avoid overflow in the last two layers.
        pre = []
        for row in totals:
            raw = int.from_bytes(data[offset : offset + 32], "little")
            offset += 32
            if raw >= P:
                raise ValueError("noncanonical bias")
            pre.append(min(raw, P - raw) + sum(int(k) * v for k, v in zip(row, bounds)))
        bounds = pre if name == "fc" else [x * (x + scale) for x in pre]
        if max(pre + bounds) >= LIMIT:
            raise OverflowError(f"{name}: cannot establish signed 253-bit range")
        layers[name] = {
            "scale": str(scale),
            "pre": str(max(pre)),
            "post": str(max(bounds)),
            "pre_bits": max(pre).bit_length(),
            "post_bits": max(bounds).bit_length(),
        }
        scale *= scale
    if offset != len(data):
        raise ValueError("truncated or trailing model data")
    return {"model_sha256": hashlib.sha256(data).hexdigest(), "layers": layers}


def decode(data):
    """Approximate FP32 initialization from a range-checked integer model."""
    import torch

    audit(data)
    offset = len(HEADER)
    scale = 255
    state = {}
    for name, outputs, inputs, area, exponent in LAYERS:
        scale <<= exponent
        dtype = "i1" if name == "conv1" else "<i2"
        w = np.frombuffer(data, dtype, outputs * inputs * area, offset)
        offset += w.nbytes
        shape = (outputs, inputs, int(area**0.5), int(area**0.5))
        if name == "fc":
            shape = (outputs, inputs * area)
        state[name + ".weight"] = torch.from_numpy(
            w.astype(np.float32).reshape(shape)
        ) / (1 << exponent)
        bias = []
        for _ in range(outputs):
            raw = int.from_bytes(data[offset : offset + 32], "little")
            offset += 32
            bias.append((raw - P if raw > P // 2 else raw) / scale)
        state[name + ".bias"] = torch.tensor(bias, dtype=torch.float32)
        scale *= scale
    return state


def export(state, out):
    data = encode(state)
    report = audit(data)
    out.mkdir(parents=True, exist_ok=True)
    (out / "model.bin").write_bytes(data)
    (out / "bounds.json").write_text(json.dumps(report, indent=2) + "\n")
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("file", type=Path)
    parser.add_argument(
        "--out",
        type=Path,
        help="export a trusted local FP32 checkpoint instead of auditing a model",
    )
    args = parser.parse_args()
    if args.out:
        import torch

        state = torch.load(args.file, map_location="cpu", weights_only=True)
        report = export(state.get("ema", state), args.out)
    else:
        report = audit(args.file.read_bytes())
    print(json.dumps(report, indent=2))
