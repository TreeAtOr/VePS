"""The spatial dimensions and flatten order are shared with network.go."""

import torch
from torch import nn
from torch.nn import functional as F


class HashNet(nn.Module):
    def __init__(self, bits=2048):
        super().__init__()
        self.conv1 = nn.Conv2d(3, 64, 4, stride=4)
        self.conv2 = nn.Conv2d(64, 128, 3, stride=2, padding=1)
        self.conv3 = nn.Conv2d(128, 1024, 4, stride=4)
        self.fc = nn.Linear(1024 * 4 * 4, bits)
        for layer in self.children():
            nn.init.kaiming_normal_(layer.weight, nonlinearity="linear")
            nn.init.zeros_(layer.bias)

    def features(self, x):
        for conv in (self.conv1, self.conv2, self.conv3):
            z = conv(x)
            x = z * (z + 1)
        return x.flatten(1)

    def forward(self, x):
        return self.fc(self.features(x))

    @torch.no_grad()
    def limit_input_weights(self):
        """Project the first layer onto the symmetric int8 export range."""
        self.conv1.weight.clamp_(-127 / 256, 127 / 256)

    @torch.no_grad()
    def calibrate(self, x):
        """Center activations using one train batch. No normalization at inference."""
        for layer in self.children():
            if layer is self.fc:
                x = x.flatten(1)
            z = layer(x)
            dims = (0,) if layer is self.fc else (0, 2, 3)
            gain = (0.5 / z.std(dims, unbiased=False).clamp_min(0.08)).clamp(0.15, 1.0)
            layer.weight.mul_(gain.reshape(-1, *([1] * (layer.weight.ndim - 1))))
            layer.bias.sub_(z.mean(dims)).mul_(gain)
            if layer is not self.fc:
                z = layer(x)
                x = z * (z + 1)


def signs(x):
    return (x >= 0).float() * 2 - 1


def straight_through(x, slope):
    soft = torch.tanh(slope * x)
    return soft + (signs(x) - soft).detach()


def contrastive(z, groups):
    z = F.normalize(z, dim=1)
    scores = z @ z.T / 0.12
    eye = torch.eye(len(z), dtype=torch.bool, device=z.device)
    same = (groups[:, None] == groups[None, :]) & ~eye
    logp = scores.masked_fill(eye, -torch.inf).log_softmax(dim=1)
    return -(logp.masked_fill(~same, 0).sum(1) / same.sum(1)).mean()


def teacher_loss(a, b, groups):
    """A compact from-scratch objective for the public training recipe."""
    z = torch.cat((a, b))
    ids = groups.repeat(2)
    soft = torch.tanh(2 * z)
    u, v = soft.chunk(2)
    hard = straight_through(z, 2)
    distance = (1 - hard @ hard.T / z.shape[1]) / 2
    negative = distance.masked_fill(ids[:, None] == ids[None, :], 2).min(1).values
    positive = distance[: len(a), len(a) :].diagonal()
    return (
        contrastive(z, ids)
        + 0.7 * contrastive(soft, ids)
        + 0.25 * (u - v).square().mean()
        + 0.15 * (z.abs() - 1).square().mean()
        + 0.1 * soft.mean(0).square().mean()
        + 8 * F.relu(0.35 - negative).square().mean()
        + 2 * F.relu(positive - 0.05).square().mean()
    )


def head_loss(a, b, c, initial):
    """One positive and one fixed nearest other-group negative per anchor."""

    def distance(x, y):
        return (1 - (x * y).mean(1)) / 2

    u, v, n = (straight_through(z, 3) for z in (a, b, c))
    pos = distance(u, v)
    neg = torch.minimum(distance(u, n), distance(v, n))
    penalties = (
        F.relu(pos - 0.12).square()
        + 4 * F.relu(0.36 - neg).square()
        + 2 * F.relu(0.10 + pos - neg).square()
    )
    return penalties.mean() + 0.2 * F.mse_loss(a, initial)
