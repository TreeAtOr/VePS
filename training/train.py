"""Train a 2048-bit teacher, select 512 rows and tune only the final projection."""

import argparse
import hashlib
import io
import json
import random
from pathlib import Path

import torch
from torch.utils.data import DataLoader

from .data import LEVELS, PairDataset, dataset, subset
from .export import decode, export
from .model import HashNet, head_loss, signs, teacher_loss
from .selection import evaluate, select_rows


def update(optimizer, loss):
    optimizer.zero_grad(set_to_none=True)
    loss.backward()
    for group in optimizer.param_groups:
        torch.nn.utils.clip_grad_norm_(group["params"], 1.0, error_if_nonfinite=True)
    optimizer.step()


def train_teacher(rows, args):
    net = HashNet().to(args.device)
    opt = torch.optim.AdamW(net.parameters(), lr=3e-5, weight_decay=0)
    losses = []
    for epoch in range(args.epochs):
        level = LEVELS[min(3, 1 + 3 * epoch // args.epochs)]
        ds = PairDataset(rows, level, args.seed, True, epoch)
        loader = DataLoader(ds, batch_size=args.batch, shuffle=True)
        total = 0.0
        for step, (a, b, groups) in enumerate(loader):
            x = torch.cat((a, b)).to(args.device)
            if epoch == 0 and step == 0:
                net.calibrate(x)
                net.limit_input_weights()
            left, right = net(x).chunk(2)
            loss = teacher_loss(left, right, groups.to(args.device))
            update(opt, loss)
            net.limit_input_weights()
            total += float(loss.detach()) * len(a)
        losses.append(total / len(rows))
        print(f"Teacher {epoch + 1}: loss={losses[-1]:.5f}", flush=True)
    return net.eval(), losses


@torch.no_grad()
def cache(net, rows, args, *, train=False, rank=False):
    """Keep row order fixed across views. Cache features on CPU."""
    result = {}
    for level in ("hard",) if train else LEVELS:
        epoch = 11 if train else 17 if rank else 0
        ds = PairDataset(rows, level, args.seed, train, epoch)
        outputs, ids = [], []
        for a, b, g in DataLoader(ds, batch_size=args.batch):
            x = torch.cat((a, b)) if train else b
            features = net.features(x.to(args.device))
            if train:
                features = torch.stack(features.chunk(2), dim=1)
            if rank:
                features = signs(net.fc(features))
            outputs.append(features.cpu())
            ids.append(g)
        result[level] = torch.cat(outputs)
        if rank:
            result[level] = result[level].numpy()
    return result, torch.cat(ids)


@torch.no_grad()
def score(fc, data, args, threshold=None):
    views, groups = data
    codes = {}
    for name, x in views.items():
        z = torch.cat([fc(b.to(args.device)) for b in x.split(args.batch)])
        if not torch.isfinite(z).all():
            raise ValueError("nonfinite logits")
        codes[name] = signs(z).cpu().numpy()
    return evaluate(codes, groups.numpy(), threshold)


@torch.no_grad()
def prune(net, train, args):
    codes, groups = cache(net, subset(train, 1024, args.seed + 19), args, rank=True)
    keep = select_rows(codes, groups.numpy())
    reduced = torch.nn.Linear(net.fc.in_features, 512, device=args.device)
    reduced.weight.copy_(net.fc.weight[keep])
    reduced.bias.copy_(net.fc.bias[keep])
    net.fc = reduced
    return keep


@torch.no_grad()
def mine(fc, features, groups, args):
    initial = torch.cat(
        [fc(x[:, 0].to(args.device)) for x in features.split(args.batch)]
    )
    bits = signs(initial)
    g = groups.to(args.device)
    indices = []
    for i in range(0, len(bits), args.batch):
        scores = bits[i : i + args.batch] @ bits.T
        scores.masked_fill_(g[i : i + args.batch, None] == g[None, :], -torch.inf)
        indices.append(scores.argmax(1).cpu())
    return initial, torch.cat(indices)


def tune(net, train, validation, args):
    fc = net.fc
    history = [score(fc, validation, args)]
    views, groups = cache(net, train, args, train=True)
    x = views["hard"]
    initial, nearest = mine(fc, x, groups, args)
    opt = torch.optim.AdamW(fc.parameters(), lr=3e-6, weight_decay=0.0)
    best = -1.0
    for epoch in range(1, args.head_epochs + 1):
        for ids in torch.randperm(len(x)).split(args.batch):
            pairs = x[ids].to(args.device)
            negatives = x[nearest[ids], 0].to(args.device)
            a, b, c = fc(torch.cat((pairs[:, 0], pairs[:, 1], negatives))).chunk(3)
            update(opt, head_loss(a, b, c, initial[ids]))
        metric = score(fc, validation, args)
        history.append(metric)
        print(
            f"Head {epoch}: threshold={metric['threshold']} recall={metric['mean_tpr']:.4f}",
            flush=True,
        )
        if metric["mean_tpr"] > best:
            best = metric["mean_tpr"]
            selected = epoch
            torch.save(net.state_dict(), args.out / "selected.pt")
    net.load_state_dict(
        torch.load(
            args.out / "selected.pt", map_location=args.device, weights_only=True
        )
    )
    return selected, history


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--local", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--out", type=Path, default=Path("build/training"))
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--from-scratch", action="store_true")
    mode.add_argument(
        "--finetune",
        type=Path,
        nargs="?",
        const=Path("assets/model.bin"),
        help="tune the head of a 512-bit .bin or .pt model",
    )
    parser.add_argument("--head-epochs", type=int, default=6)
    parser.add_argument("--manifest", type=Path, help="path to the prepared manifest")
    parser.add_argument("--epochs", type=int, default=3, help="teacher epochs")
    parser.add_argument("--batch", type=int, default=16)
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--device", choices=("cpu", "cuda"), default="cpu")
    args = parser.parse_args()
    if args.local:
        if not args.from_scratch and not args.finetune:
            parser.error("choose --from-scratch or --finetune")
        args.manifest = args.manifest or Path("build/manifest.json")
    if args.batch < 2 or args.epochs < 1 or args.head_epochs < 1:
        parser.error("need batch >= 2 and epochs >= 1")
    torch.set_num_threads(1)
    torch.use_deterministic_algorithms(True)
    torch.backends.cudnn.benchmark = False
    torch.backends.cudnn.allow_tf32 = False
    torch.backends.cuda.matmul.allow_tf32 = False
    random.seed(args.seed)
    torch.manual_seed(args.seed)
    splits = dataset(args.manifest)
    args.out.mkdir(parents=True, exist_ok=False)
    train = splits["train"]
    initialization = None
    if args.finetune:
        checkpoint = args.finetune.read_bytes()
        initialization = hashlib.sha256(checkpoint).hexdigest()
        if args.finetune.suffix == ".bin":
            state = decode(checkpoint)
        else:
            state = torch.load(
                io.BytesIO(checkpoint), map_location="cpu", weights_only=True
            )
        net = HashNet(512)
        net.load_state_dict(state.get("ema", state))
        del checkpoint, state
        net.to(args.device).eval()
        losses, keep = [], None
    else:
        net, losses = train_teacher(train, args)
        keep = prune(net, train, args)
    val = cache(net, subset(splits["val"], 2048, args.seed + 1), args)
    selected, history = tune(net, train, val, args)
    test = cache(net, subset(splits["test"], 2048, args.seed + 2), args)
    result = score(net.fc, test, args, history[selected]["threshold"])
    bounds = export(net.state_dict(), args.out)
    report = {
        "data": hashlib.sha256(args.manifest.read_bytes()).hexdigest()
        if args.manifest
        else "synthetic-v1",
        "seed": args.seed,
        "device": args.device,
        "batch": args.batch,
        "initialization_sha256": initialization,
        "teacher_loss": losses,
        "selected_rows": keep,
        "validation_fp32": history,
        "selected_epoch": selected,
        "test_fp32": result,
        "model_sha256": bounds["model_sha256"],
    }
    (args.out / "run.json").write_text(
        json.dumps(report, indent=2, allow_nan=False) + "\n"
    )
    print("model SHA256", report["model_sha256"])


if __name__ == "__main__":
    main()
