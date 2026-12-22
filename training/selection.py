"""Train-only output pruning and validation-only threshold calibration."""

import numpy as np

from .data import LEVELS


def tail_separation(gallery, query, groups):
    """Find up to four nearest negatives per query, then weight close pairs."""
    width = gallery.shape[1]
    pairs = []
    for start in range(0, len(query), 128):
        d = np.rint((width - query[start : start + 128] @ gallery.T) / 2).astype(
            np.int32
        )
        d[groups[start : start + len(d), None] == groups[None, :]] = width + 1
        for i, neighbors in enumerate(np.argsort(d, axis=1, kind="stable")[:, :4]):
            # A zero-distance pair cannot distinguish any candidate rows.
            pairs.extend(
                (int(d[i, j]), start + i, j) for j in neighbors if 0 < d[i, j] <= width
            )
    if not pairs:
        return None
    d, i, j = np.asarray(sorted(pairs)[:1024]).T
    return np.average(
        gallery[j] != query[i], axis=0, weights=1 / np.sqrt(np.maximum(d / width, 0.02))
    ).astype(np.float32)


def select_rows(codes, groups):
    a = codes["clean"]
    separation = [tail_separation(a, codes[level], groups) for level in LEVELS]
    valid = [s for s in separation if s is not None]
    if not valid:
        raise ValueError("all hard negatives coincide")
    flips = np.mean([(a != codes[level]).mean(0) for level in LEVELS[1:]], axis=0)
    x = np.concatenate([codes[level] for level in LEVELS])
    value = np.mean(valid, axis=0) - 0.5 * flips - 0.1 * np.abs(x.mean(0))
    priority = 0.05 + 0.95 * (value - value.min()) / max(float(np.ptp(value)), 1e-12)
    x -= x.mean(0)
    x /= np.maximum(np.linalg.norm(x, axis=0), 1e-8)
    corr = np.clip(np.abs(x.T @ x), 0, 1)
    redundancy = np.zeros_like(priority)
    chosen = []
    for _ in range(512):
        row = int(np.argmax(priority * (1 - 0.5 * redundancy**2)))
        chosen.append(row)
        priority[row] = -np.inf
        redundancy = np.maximum(redundancy, corr[row])
    return sorted(chosen)


def evaluate(codes, groups, threshold=None):
    """Select the largest shared threshold satisfying empirical pair FPR <= 1e-4."""
    gallery = codes["clean"]
    width = gallery.shape[1]
    different = groups[:, None] != groups[None, :]
    distances = {
        k: np.rint((width - v @ gallery.T) / 2).astype(np.int32)
        for k, v in codes.items()
    }
    if threshold is None:
        allowed = int(different.sum()) // 10000
        # First forbidden distance. A threshold of -1 rejects everything.
        threshold = min(
            int(np.partition(d[different], allowed)[allowed]) - 1
            for d in distances.values()
        )
    levels = {}
    for name, d in distances.items():
        fp = (d <= threshold) & different
        levels[name] = {
            "tpr": float((d.diagonal() <= threshold).mean()),
            "pair_fpr": float(fp.sum() / different.sum()),
            "query_any": float(fp.any(1).mean()),
            "exact_negative_pairs": int(((d == 0) & different).sum()),
        }
    return {
        "threshold": threshold,
        "mean_tpr": float(np.mean([levels[k]["tpr"] for k in LEVELS[1:]])),
        "levels": levels,
    }
