# /// script
# requires-python = ">=3.12,<3.13"
# dependencies = ["torch==2.7.0", "coremltools==9.0", "numpy==2.2.6", "pillow==13.0.0", "typer==0.29.3"]
# ///
"""Train TabTurn's barline classifier on drawn patches and export it for Core ML.

No scanned or purchased score is read: every training patch is drawn here.

    uv run Training/repeat_sign.py TabTurn/RepeatSign.mlpackage
"""

from dataclasses import dataclass
from enum import IntEnum
from pathlib import Path
from typing import Final, Literal

import coremltools as ct
import numpy as np
import torch
import typer
from numpy.typing import NDArray
from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont
from torch import Tensor, nn

# The app cuts every candidate the same way (ScoreScan.swift): a 48 x 48 square
# with the staff's outer lines at rows 8 and 40 and the barline in the middle.
SIZE: Final = 48
STAFF_TOP: Final = 8.0
STAFF_HEIGHT: Final = 32.0
OVERSAMPLE: Final = 4
FONTS: Final = (
    "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
    "/System/Library/Fonts/Supplemental/Arial.ttf",
    "/System/Library/Fonts/Supplemental/Times New Roman Bold.ttf",
    "/System/Library/Fonts/Supplemental/AppleGothic.ttf",
)
GLYPHS: Final = "0123456789()~TABHDEFlI|[]가나다라마바사"

type Style = Literal["original", "compact", "alternate", "crowded"]
BENCHMARK_STYLES: Final[tuple[Style, ...]] = ("original", "compact", "alternate")
STYLES: Final[tuple[Style, ...]] = (*BENCHMARK_STYLES, "crowded")
type Patch = NDArray[np.float32]
type Stroke = tuple[float, float]


class Sign(IntEnum):
    """What stands in the middle of a patch. The app reads the same order."""

    OTHER = 0
    PLAIN = 1
    START = 2
    END = 3
    BOTH = 4


SHARE: Final = (0.25, 0.30, 0.17, 0.17, 0.11)


@dataclass(frozen=True, slots=True)
class Staff:
    """One staff in patch units."""

    lines: int
    top: float
    height: float
    weight: float
    centre: float

    @property
    def spacing(self) -> float:
        return self.height / (self.lines - 1)

    @property
    def bottom(self) -> float:
        return self.top + self.height


class Canvas:
    """Draws in patch units on an oversampled sheet. Ink 0 is paper, 255 is black."""

    def __init__(self) -> None:
        self.image = Image.new("L", (SIZE * OVERSAMPLE,) * 2, 0)
        self.pen = ImageDraw.Draw(self.image)

    def box(self, x0: float, y0: float, x1: float, y1: float, ink: int = 255) -> None:
        k = OVERSAMPLE
        self.pen.rectangle((x0 * k, y0 * k, max(x0 * k + 1, x1 * k), max(y0 * k + 1, y1 * k)), fill=ink)

    def dot(self, x: float, y: float, radius: float) -> None:
        k = OVERSAMPLE
        self.pen.ellipse(((x - radius) * k, (y - radius) * k, (x + radius) * k, (y + radius) * k), fill=255)

    def line(self, start: tuple[float, float], end: tuple[float, float], width: float) -> None:
        k = OVERSAMPLE
        self.pen.line((start[0] * k, start[1] * k, end[0] * k, end[1] * k), fill=255, width=max(1, round(width * k)))

    def head(self, x: float, y: float, size: float) -> None:
        k = OVERSAMPLE
        turn = np.linspace(0, 2 * np.pi, 24)
        across, down = 0.65 * size * np.cos(turn), 0.42 * size * np.sin(turn)
        tilt = np.deg2rad(-22)
        xs = x + across * np.cos(tilt) - down * np.sin(tilt)
        ys = y + across * np.sin(tilt) + down * np.cos(tilt)
        self.pen.polygon([(float(a) * k, float(b) * k) for a, b in zip(xs, ys, strict=True)], fill=255)

    def flagged(self, x: float, top: float, bottom: float, flags: int, size: float) -> None:
        """A short note: its flags hang where repeat dots would sit when a barline follows."""
        self.box(x, top, x + 0.2 * size, bottom)
        self.head(x - 0.5 * size, bottom, size)
        for index in range(flags):
            y = top + index * 0.8 * size
            self.line((x, y), (x + 0.5 * size, y + 0.7 * size), 0.3 * size)
            self.line((x + 0.5 * size, y + 0.7 * size), (x + 0.55 * size, y + 1.6 * size), 0.15 * size)

    def text(self, glyph: str, x: float, y: float, size: float, font: str) -> None:
        k = OVERSAMPLE
        self.pen.text(
            (x * k, y * k), glyph, fill=255, anchor="mm", font=ImageFont.truetype(font, max(4, round(size * k)))
        )


def barline(sign: Sign, rng: np.random.Generator, unit: float | None = None) -> tuple[list[Stroke], bool, bool]:
    """Vertical strokes as (offset, width) from the sign's left edge, and whether dots sit left and right."""
    # Engraving fonts draw the thick stroke about half a staff space wide and nearly as far from the thin one.
    if unit is None:
        thin, thick = rng.uniform(0.6, 1.8), rng.uniform(2.5, 6.0)
        gap = rng.uniform(1.0, 3.5 if sign is Sign.BOTH else 5.0)
    else:
        thin, thick = unit * rng.uniform(0.10, 0.19), unit * rng.uniform(0.38, 0.60)
        gap = unit * rng.uniform(0.26, 0.49)
    shape = rng.random()
    match sign:
        case Sign.PLAIN:
            if unit is not None and rng.random() < 0.6:
                # Force a decision from the dots, even on a final or reversed double bar.
                strokes, _, _ = barline(Sign.START if rng.random() < 0.5 else Sign.END, rng, unit)
                return strokes, False, False
            if shape < 0.55:
                return [(0, thin)], False, False
            if shape < 0.70:
                return [(0, thin), (thin + gap, thin)], False, False
            if shape < 0.82:
                return [(0, thin), (thin + gap, thick)], False, False
            if shape < 0.92:
                return [(0, thick), (thick + gap, thin)], False, False
            return [(0, thick)], False, False
        case Sign.START:
            first = thick if shape < 0.94 else thin
            return [(0, first), (first + gap, thin)], False, True
        case Sign.END:
            last = thick if shape < 0.94 else thin
            return [(0, thin), (thin + gap, last)], True, False
        case Sign.BOTH:
            if shape < 0.65:
                return [(0, thin), (thin + gap, thick), (thin + thick + 2 * gap, thin)], True, True
            if shape < 0.92:
                second = thin + gap
                return (
                    [(0, thin), (second, thick), (second + thick + gap, thick), (second + 2 * (thick + gap), thin)],
                    True,
                    True,
                )
            return [(0, thin), (thin + gap, thin)], True, True
        case Sign.OTHER:
            raise ValueError(sign)


def repeat_dots(staff: Staff, rng: np.random.Generator) -> float:
    """Distance of the two repeat dots from the middle of the staff."""
    match staff.lines:
        case 5:
            return staff.spacing * (rng.uniform(0.42, 0.58) if rng.random() < 0.85 else rng.uniform(0.3, 1.2))
        case 4:
            return staff.spacing * rng.uniform(0.3, 1.2)
        case _:
            return staff.spacing * (float(rng.choice((0.5, 1.0, 1.5))) + rng.uniform(-0.1, 0.1))


def draw_sign(
    canvas: Canvas, staff: Staff, sign: Sign, rng: np.random.Generator, unit: float | None, style: Style
) -> tuple[float, float]:
    """Draw a barline with its dots. Returns the sign's left and right edge."""
    strokes, left, right = barline(sign, rng, unit)
    # Two thin strokes can carry dots on either side. Also draw them bare,
    # so the model cannot infer the direction from line thickness alone.
    if style == "crowded" and unit is not None and rng.random() < 0.4:
        thin, gap = unit * rng.uniform(0.10, 0.19), unit * rng.uniform(0.26, 0.49)
        strokes = [(0, thin), (thin + gap, thin)]
    # Older editions sometimes put two heavy strokes between the dot pairs.
    # Include the same double bar without dots so width alone is no shortcut.
    if style == "alternate" and sign in (Sign.BOTH, Sign.PLAIN) and rng.random() < 0.65:
        wide = staff.spacing * rng.uniform(0.45, 0.80)
        gap = staff.spacing * rng.uniform(0.10, 0.30)
        strokes = [(0, wide), (wide + gap, wide)]
    width = strokes[-1][0] + strokes[-1][1]
    x0 = staff.centre - width / 2
    top = -4.0 if rng.random() < 0.35 else staff.top
    bottom = SIZE + 4.0 if rng.random() < 0.35 else staff.bottom
    for offset, stroke in strokes:
        canvas.box(x0 + offset, top, x0 + offset + stroke, bottom)
    if unit is None:
        radius, away = rng.uniform(1.0, 2.6), rng.uniform(1.4, 4.5)
        reach = repeat_dots(staff, rng)
    else:
        radius, away = unit * rng.uniform(0.15, 0.24), unit * rng.uniform(0.11, 0.30)
        reach = staff.spacing * (0.5 if staff.lines == 5 else 1.0)
    middle = staff.top + staff.height / 2 + rng.uniform(-0.08, 0.08) * staff.spacing
    for side, x in ((left, x0 - away - radius), (right, x0 + width + away + radius)):
        if side:
            # Some engravers fill all three central spaces on even-line staves.
            if style == "alternate" and staff.lines % 2 == 0:
                canvas.dot(x, middle, radius)
            canvas.dot(x, middle - reach, radius)
            canvas.dot(x, middle + reach, radius)
    if sign is Sign.PLAIN and unit is not None and rng.random() < (0.8 if style == "crowded" else 0.5):
        x = x0 - away - radius if rng.random() < 0.5 else x0 + width + away + radius
        canvas.dot(x, middle + rng.choice((-reach, reach)), radius)
    elif sign is Sign.PLAIN and rng.random() < 0.3:
        # A dotted note or chord beside an ordinary barline must not read as a repeat.
        side = -1 if rng.random() < 0.5 else 1
        edge = x0 if side < 0 else x0 + width
        tease = rng.random()
        if tease < 0.4:
            canvas.dot(edge + side * (away + radius), middle + rng.uniform(-1, 1) * staff.height / 2, radius)
        elif tease < 0.7:
            x = edge + side * rng.uniform(8, 16)
            canvas.dot(x, middle - reach, radius)
            canvas.dot(x, middle + reach, radius)
        else:
            y = staff.top + rng.uniform(0.1, 0.3) * staff.height
            canvas.dot(edge + side * (away + radius), y, radius)
            canvas.dot(edge + side * (away + radius), y + staff.spacing, radius)
    return x0, x0 + width


def draw_stem(canvas: Canvas, staff: Staff, x: float, rng: np.random.Generator) -> None:
    """A note stem that crosses the whole staff, with its head and sometimes a beam."""
    thin = rng.uniform(0.5, 1.5)
    top, bottom = staff.top - rng.uniform(0, 10), staff.bottom + rng.uniform(0, 10)
    canvas.box(x, top, x + thin, bottom)
    size = staff.spacing * rng.uniform(1.0, 1.4)
    up = rng.random() < 0.5
    canvas.head(x - 0.55 * size + thin if up else x + 0.55 * size, bottom if up else top, size)
    if rng.random() < 0.5:
        y = top if up else bottom
        canvas.line(
            (x - rng.uniform(0, 30), y + rng.uniform(-4, 4)),
            (x + rng.uniform(0, 30), y + rng.uniform(-4, 4)),
            staff.spacing * rng.uniform(0.4, 0.65),
        )


def draw_other(canvas: Canvas, staff: Staff, rng: np.random.Generator) -> tuple[float, float]:
    """Ink that crosses the staff like a barline but is not one."""
    shape = rng.random()
    if shape < 0.65:
        count = int(rng.integers(1, 4))
        step = rng.uniform(1.5, 0.8 * staff.spacing)
        left = staff.centre - step * (count - 1) / 2
        for index in range(count):
            draw_stem(canvas, staff, left + index * step, rng)
        if rng.random() < 0.25:
            radius, reach = rng.uniform(1.0, 2.6), repeat_dots(staff, rng)
            x = left + (count - 1) * step + rng.uniform(2.5, 6)
            middle = staff.top + staff.height / 2
            canvas.dot(x, middle - reach, radius)
            canvas.dot(x, middle + reach, radius)
        return left, left + (count - 1) * step
    if shape < 0.9:
        glyph = str(rng.choice(list("0123456789HBDEFTl|[]")))
        canvas.text(
            glyph,
            staff.centre,
            staff.top + staff.height * rng.uniform(0.3, 0.7),
            staff.height * rng.uniform(0.5, 1.2),
            str(rng.choice(FONTS[:3])),
        )
        return staff.centre - 2, staff.centre + 2
    width = rng.uniform(3, 8)
    canvas.box(
        staff.centre - width / 2,
        staff.top - rng.uniform(0, 8),
        staff.centre + width / 2,
        staff.top + staff.height * rng.uniform(0.5, 1.0),
    )
    return staff.centre - width / 2, staff.centre + width / 2


def clutter(canvas: Canvas, staff: Staff, clear: tuple[float, float], rng: np.random.Generator) -> None:
    """Notes, tablature numbers, lyrics, beams and slurs, no closer to the sign than `clear`."""
    for _ in range(int(rng.integers(0, 6))):
        x = clear[0] - rng.uniform(0, 20) if rng.random() < 0.5 else clear[1] + rng.uniform(0, 20)
        y = rng.uniform(0, SIZE)
        kind = rng.random()
        if kind < 0.15:
            size = staff.spacing * rng.uniform(1.0, 1.4)
            canvas.flagged(
                x, staff.top + rng.uniform(-4, 8), staff.bottom + rng.uniform(-8, 6), int(rng.integers(1, 4)), size
            )
        elif kind < 0.3:
            size = staff.spacing * rng.uniform(1.0, 1.4)
            canvas.head(x, y, size)
            if rng.random() < 0.8:
                canvas.box(x + 0.55 * size, y - rng.uniform(8, 26), x + 0.55 * size + rng.uniform(0.5, 1.4), y)
            if rng.random() < 0.3:
                canvas.dot(x + size * 1.3, y, rng.uniform(0.8, 1.6))
        elif kind < 0.55:
            glyph = str(rng.choice(list(GLYPHS)))
            line = staff.top + staff.spacing * int(rng.integers(0, staff.lines))
            where = line if rng.random() < 0.6 else y
            size = staff.spacing * rng.uniform(0.9, 1.6)
            if where == line:
                canvas.box(x - size * 0.35, where - 1.2, x + size * 0.35, where + 1.2, ink=0)
            canvas.text(glyph, x, where, size, str(rng.choice(FONTS)))
        elif kind < 0.7:
            canvas.line(
                (x - rng.uniform(6, 30), y + rng.uniform(-3, 3)),
                (x + rng.uniform(6, 30), y + rng.uniform(-3, 3)),
                staff.spacing * rng.uniform(0.35, 0.65),
            )
        elif kind < 0.82:
            canvas.dot(x, y, rng.uniform(0.8, 2.0))
        elif kind < 0.92:
            k = OVERSAMPLE
            span, rise = rng.uniform(10, 40), rng.uniform(3, 9)
            canvas.pen.arc(
                ((x - span) * k, (y - rise) * k, (x + span) * k, (y + rise) * k),
                180 if rng.random() < 0.5 else 0,
                360 if rng.random() < 0.5 else 180,
                fill=255,
                width=max(1, round(rng.uniform(0.5, 1.2) * k)),
            )
        else:
            canvas.box(x - 4, y, x + 4, y + rng.uniform(0.5, 1.0))


def close_neighbor(canvas: Canvas, staff: Staff, left: float, right: float, rng: np.random.Generator) -> None:
    """Draw a note or slur near a bar. Its placement does not depend on the label."""
    size = staff.spacing * rng.uniform(1.0, 1.4)
    side = rng.choice((-1, 1))
    edge = left if side < 0 else right
    y = staff.top + staff.height / 2 + rng.choice((-1, 1)) * staff.spacing * rng.uniform(0.5, 1.3)
    shape = rng.random()
    if shape < 0.35:
        # Flags can approach either space holding a repeat dot.
        canvas.flagged(
            left - 0.56 * size - rng.uniform(1.5, 5),
            staff.top + rng.uniform(-5, 2),
            staff.bottom + rng.uniform(-4, 6),
            int(rng.integers(1, 4)),
            size,
        )
    elif shape < 0.7:
        canvas.head(edge + side * (0.60 * size + rng.uniform(1.4, 4.5)), y, size)
    else:
        # A faded slur tip beside a single dot can look like a second dot.
        start = edge + side * rng.uniform(1, 5)
        canvas.line((start, y), (start + side * rng.uniform(7, 24), y + rng.uniform(-5, 5)), rng.uniform(0.5, 1.3))


def draw(sign: Sign, rng: np.random.Generator, *, style: Style = "original") -> Patch:
    """One patch as the app would cut it, as ink from 0 (paper) to 1 (black)."""
    choices = (4, 5, 6, 6) if style == "compact" else (4, 5, 5, 5, 6)
    lines = int(rng.choice((4, 4, 5, 6, 6, 6) if style == "crowded" else choices))
    staff = Staff(
        lines,
        STAFF_TOP + rng.uniform(-1.2, 1.2),
        STAFF_HEIGHT * rng.uniform(0.94, 1.06),
        rng.uniform(0.5, 1.4),
        SIZE / 2 + rng.uniform(-1.5, 1.5),
    )
    canvas = Canvas()
    if rng.random() < 0.3:
        canvas.box(
            rng.uniform(-10, 30),
            rng.uniform(-10, 30),
            rng.uniform(20, 60),
            rng.uniform(20, 60),
            ink=int(rng.integers(10, 50)),
        )
    # SMuFL dimensions use music-font staff spaces. On TAB, string spacing
    # can be considerably larger than the font unit used for bars and dots.
    unit = None
    if style == "alternate":
        unit = staff.spacing * rng.uniform(0.87, 1.12)
    elif style in ("compact", "crowded"):
        unit = staff.spacing * (rng.uniform(0.86, 1.1) if lines == 5 else rng.uniform(0.60, 0.97))
    if sign is Sign.OTHER:
        left, right = draw_other(canvas, staff, rng)
    else:
        left, right = draw_sign(canvas, staff, sign, rng, unit, style)
    # Repeat dots keep their side to themselves; anything else may crowd the sign.
    clutter(
        canvas,
        staff,
        (
            left - (11.0 if sign in (Sign.END, Sign.BOTH) else 3.5),
            right + (11.0 if sign in (Sign.START, Sign.BOTH) else 3.5),
        ),
        rng,
    )
    if style == "crowded":
        close_neighbor(canvas, staff, left, right, rng)
    reach = rng.random()
    start = left if reach > 0.85 and sign is not Sign.OTHER else -2.0
    end = right if 0.70 < reach <= 0.85 and sign is not Sign.OTHER else SIZE + 2.0
    # Composite pale staff lines without erasing darker marks at crossings.
    rules = Canvas() if unit is not None else canvas
    density = int(rng.integers(75, 256)) if unit is not None else 255
    weight = unit * rng.uniform(0.07, 0.16) if unit is not None else staff.weight
    for index in range(staff.lines):
        y = staff.top + index * staff.spacing
        rules.box(start, y - weight / 2, end, y + weight / 2, ink=density)
    if unit is not None:
        canvas.image = ImageChops.lighter(canvas.image, rules.image)
    image = canvas.image.rotate(
        rng.uniform(-1.2, 1.2), resample=Image.Resampling.BILINEAR, translate=(rng.uniform(-3, 3), rng.uniform(-3, 3))
    )
    image = image.resize((SIZE, SIZE), Image.Resampling.BOX)
    if rng.random() < 0.6:
        image = image.filter(ImageFilter.GaussianBlur(rng.uniform(0.1, 0.7)))
    ink = np.asarray(image, dtype=np.float32) / 255 * rng.uniform(0.6, 1.0)
    return np.clip(ink + rng.normal(0, 0.02, ink.shape), 0, 1).astype(np.float32)


def drawn(count: int, seed: int, *, style: Style = "original") -> tuple[Tensor, Tensor]:
    rng = np.random.default_rng(seed)
    signs = rng.choice(len(Sign), size=count, p=SHARE)
    patches = np.empty((count, SIZE, SIZE), dtype=np.float32)
    for index, sign in enumerate(signs):
        patches[index] = draw(Sign(int(sign)), rng, style=style)
    return torch.from_numpy(patches).unsqueeze(1), torch.from_numpy(signs)


class RepeatNet(nn.Module):
    """Four small convolutions; the 6 x 6 grid keeps which side the dots are on."""

    def __init__(self) -> None:
        super().__init__()
        layers: list[nn.Module] = []
        for before, after, pooled in ((1, 16, True), (16, 32, True), (32, 64, True), (64, 64, False)):
            layers += [nn.Conv2d(before, after, 3, padding=1), nn.BatchNorm2d(after), nn.ReLU()]
            if pooled:
                layers.append(nn.MaxPool2d(2))
        self.features = nn.Sequential(*layers)
        self.head = nn.Sequential(
            nn.Flatten(), nn.Dropout(0.2), nn.Linear(64 * 6 * 6, 64), nn.ReLU(), nn.Linear(64, len(Sign))
        )

    def forward(self, patch: Tensor) -> Tensor:
        return self.head(self.features(patch))


class Scored(nn.Module):
    """The exported model answers with one probability per sign."""

    def __init__(self, net: RepeatNet) -> None:
        super().__init__()
        self.net = net

    def forward(self, patch: Tensor) -> Tensor:
        return torch.softmax(self.net(patch), dim=1)


def training_loss(logits: Tensor, targets: Tensor) -> Tensor:
    """Keep every example, with extra emphasis on hard signs and ordinary bars."""
    losses = nn.functional.cross_entropy(logits, targets, label_smoothing=0.05, reduction="none")
    # A false closing sign can send the player back to the start of a score.
    # Select from the current training batch only, never from the test sets.
    costs = losses * (1.0 + 0.5 * (targets == Sign.PLAIN).float())
    hardest = costs.topk(max(1, len(costs) // 8), sorted=False).values
    return costs.mean() + 0.125 * hardest.mean()


def train(patches: Tensor, signs: Tensor, epochs: int) -> RepeatNet:
    device = torch.device("mps" if torch.backends.mps.is_available() else "cpu")
    net = RepeatNet().to(device)
    steps = epochs * (len(patches) // 256)
    optimizer = torch.optim.AdamW(net.parameters(), lr=2e-3, weight_decay=1e-4)
    schedule = torch.optim.lr_scheduler.OneCycleLR(optimizer, max_lr=4e-3, total_steps=steps)
    patches, signs = patches.to(device), signs.to(device)
    # Reflect entire shuffled batches on alternate steps. Swapping the two
    # directions keeps a start with dots on the right and an end on the left.
    reflected = torch.tensor([Sign.OTHER, Sign.PLAIN, Sign.END, Sign.START, Sign.BOTH], device=device)
    for epoch in range(epochs):
        net.train()
        order = torch.randperm(len(patches), device=device)
        total = 0.0
        for step, batch in enumerate(order[: steps // epochs * 256].split(256)):
            optimizer.zero_grad()
            inputs, targets = patches[batch], signs[batch]
            if step % 2:
                inputs, targets = inputs.flip(-1), reflected[targets]
            value = training_loss(net(inputs), targets)
            value.backward()
            optimizer.step()
            schedule.step()
            total += float(value)
        print(f"epoch {epoch + 1}/{epochs} loss {total / (steps // epochs):.4f}", flush=True)
    return net.cpu().eval()


def confusion(net: RepeatNet, patches: Tensor, signs: Tensor) -> NDArray[np.int64]:
    with torch.no_grad():
        guesses = torch.cat([net(batch).argmax(1) for batch in patches.split(1024)])
    table = np.zeros((len(Sign), len(Sign)), dtype=np.int64)
    for truth, guess in zip(signs.tolist(), guesses.tolist(), strict=True):
        table[truth, guess] += 1
    return table


def main(output: Path, count: int = 384_000, epochs: int = 12, seed: int = 7) -> None:
    """Draw patches, train, report held-out results and write the Core ML package."""
    if count < 256 or epochs < 1 or seed < 0:
        raise typer.BadParameter("Use at least 256 patches, one epoch and a nonnegative seed.")
    torch.manual_seed(seed)
    # Keep the previous distribution dominant. Each style uses a separate
    # training seed and the following seed is reserved for its validation set.
    busy = count // 6
    extra = (count - busy) // 8
    sizes = (count - busy - 4 * extra, 3 * extra, extra, busy)
    print(f"Drawing {sizes} patches in styles {STYLES}, seed {seed}", flush=True)
    # Fill one contiguous training buffer. Only one temporary group is live.
    patches = torch.empty(count, 1, SIZE, SIZE)
    signs = torch.empty(count, dtype=torch.long)
    start = 0
    for offset, (style, size) in enumerate(zip(STYLES, sizes, strict=True)):
        patches[start : start + size], signs[start : start + size] = drawn(size, seed + 2 * offset, style=style)
        start += size
    net = train(patches, signs, epochs)
    for offset, name in enumerate(STYLES):
        held, held_signs = drawn(8_000, seed + 2 * offset + 1, style=name)
        table = confusion(net, held, held_signs)
        print(name, "held-out rows = drawn sign, columns = answer:", [sign.name for sign in Sign])
        print(table)
        print(f"held-out accuracy {np.trace(table) / table.sum():.4f}")
    example = torch.zeros(1, 1, SIZE, SIZE)
    model = ct.convert(
        torch.jit.trace(Scored(net).eval(), example),
        convert_to="mlprogram",
        inputs=[ct.TensorType(name="patch", shape=example.shape)],
        outputs=[ct.TensorType(name="scores")],
        minimum_deployment_target=ct.target.iOS17,
    )
    model.short_description = (
        "Barline at the centre of a 48 x 48 staff patch: other, plain, repeat start, repeat end, both."
    )
    model.author = "TabTurn"
    model.license = "Trained only on patches drawn by Training/repeat_sign.py."
    model.version = "3"
    model.user_defined_metadata["training"] = (
        f"synthetic: original={sizes[0]}, compact={sizes[1]}, alternate={sizes[2]}, "
        f"crowded={sizes[3]}, flip=True, hard=1/8, plain_weight=1.5, epochs={epochs}, seed={seed}"
    )
    model.save(str(output))


if __name__ == "__main__":
    typer.run(main)
