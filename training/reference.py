"""Small, slow integer oracle for comparing Go inference to the exported model."""

import numpy as np
from numpy.lib.stride_tricks import sliding_window_view

from .export import HEADER, LAYERS, P, audit


def hash_rgb(model, rgb):
    audit(model)
    image = np.frombuffer(rgb, np.uint8).reshape(3, 128, 128)
    x = 2 * image.astype(object) - 255
    offset = len(HEADER)
    scale = 255
    for (name, outputs, inputs, area, exponent), stride, pad in zip(
        LAYERS, (4, 2, 4, 4), (0, 1, 0, 0), strict=True
    ):
        scale <<= exponent
        k = int(area**0.5)
        weights = np.frombuffer(
            model, "i1" if name == "conv1" else "<i2", outputs * inputs * area, offset
        )
        offset += weights.nbytes
        bias = []
        for _ in range(outputs):
            b = int.from_bytes(model[offset : offset + 32], "little")
            offset += 32
            bias.append(b if b < P // 2 else b - P)
        padded = np.pad(x, ((0, 0), (pad, pad), (pad, pad)))
        patches = sliding_window_view(padded, (k, k), axis=(1, 2))[
            :, ::stride, ::stride
        ]
        side = patches.shape[1]
        columns = patches.transpose(0, 3, 4, 1, 2).reshape(inputs * area, -1)
        columns = np.frompyfunc(int, 1, 1)(
            columns
        )  # Padding may introduce fixed-width NumPy scalars.
        # Cast only one output block at a time to unbounded Python integers.
        rows = weights.reshape(outputs, -1)
        logits = np.empty((outputs, side * side), dtype=object)
        for start in range(0, outputs, 64):
            block = rows[start : start + 64].astype(object)
            logits[start : start + 64] = block @ columns
        logits += np.array(bias, dtype=object)[:, None]
        if name == "fc":
            return np.packbits(logits[:, 0] >= 0, bitorder="big").tobytes()
        x = (logits * (logits + scale)).reshape(outputs, side, side)
        scale *= scale
