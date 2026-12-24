# /// script
# requires-python = ">=3.12,<3.13"
# dependencies = ["torch==2.7.0", "coremltools==9.0", "numpy==2.2.6", "pillow==13.0.0", "typer==0.29.3"]
# ///
"""Compare exported packages on identical synthetic patches, on a Mac CPU.

    uv run Training/evaluate_repeat.py TabTurn/RepeatSign.mlpackage
    uv run Training/evaluate_repeat.py old.mlpackage new.mlpackage --review-last --seed 100 --count 12000

The second set uses small, closely spaced dots. The third includes three-dot
repeats and double heavy strokes. Add --include-crowded for partial occlusion
by notes, flags and slurs. These tests do not measure staff detection,
the left edge of a system, multi-staff voting or playing order.
"""

import argparse
import hashlib
from pathlib import Path

import coremltools as ct
import numpy as np
from numpy.typing import NDArray
from repeat_sign import BENCHMARK_STYLES, STYLES, Sign, drawn


def reviewed_scores(
    model: ct.models.MLModel, patches: NDArray[np.float32], raw: NDArray[np.float32]
) -> tuple[NDArray[np.float32], NDArray[np.bool_]]:
    """Mirror SignReader.reviewed, with zero ink outside the translated crop."""
    out = raw.copy()
    agrees = np.ones(len(raw), dtype=bool)
    uncertain = np.flatnonzero(raw.max(1) < 0.85)
    print(f"rechecked={len(uncertain)}/{len(raw)}")
    for i in uncertain:
        patch = patches[i]

        def predict(view):
            result = model.predict({"patch": np.ascontiguousarray(view[None])})["scores"]
            return np.asarray(result, dtype=np.float32).reshape(len(Sign))

        flipped = predict(patch[:, :, ::-1])
        votes = [raw[i], flipped[[0, 1, 3, 2, 4]]]
        padded = np.pad(patch, ((0, 0), (1, 1), (1, 1)))
        _, h, w = patch.shape
        for x, y in ((2, 1), (0, 1), (1, 2), (1, 0)):
            votes.append(predict(padded[:, y : y + h, x : x + w]))
        views = np.asarray(votes)
        out[i] = views.mean(0)
        agrees[i] = np.count_nonzero(views.argmax(1) == out[i].argmax()) * 2 >= len(views)
    return out, agrees


def report(
    truth: NDArray[np.int64], scores: NDArray[np.float32], agrees: NDArray[np.bool_] | None = None
) -> NDArray[np.bool_]:
    if scores.shape != (len(truth), len(Sign)) or not np.isfinite(scores).all():
        raise ValueError("Expected five finite scores for every patch")
    if (scores < 0).any() or (scores > 1).any() or not np.allclose(scores.sum(1), 1, atol=0.002):
        raise ValueError("Expected probabilities summing to one")
    guess = scores.argmax(1)
    table = np.zeros((len(Sign), len(Sign)), dtype=np.int64)
    np.add.at(table, (truth, guess), 1)
    print(table)
    print(f"top-1 {table.trace()}/{len(truth)} ({table.trace() / len(truth):.3%})")

    # ScoreScan accepts a repeat from a single staff only at probability >= 0.5.
    # A wrong direction is counted once, separately from misses and false alarms.
    repeat = truth >= Sign.START
    accepted = (guess >= Sign.START) & (scores.max(1) >= 0.5)

    def counts(ok):
        exact = np.count_nonzero(ok & (guess == truth))
        false = np.count_nonzero(ok & ~repeat)
        missed = np.count_nonzero(~ok & repeat)
        wrong = np.count_nonzero(ok & repeat & (guess != truth))
        return f"exact={exact} false={false}/{(~repeat).sum()} missed={missed}/{repeat.sum()} wrong-direction={wrong}"

    print(counts(accepted))
    if agrees is not None:
        # Synthetic crops have no sequence. Show both possible preceding contexts.
        print("without-opening", counts(accepted & ((guess < Sign.END) | agrees)))
    return np.where(repeat, accepted & (guess == truth), ~accepted)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("packages", type=Path, nargs="+")
    parser.add_argument("--count", type=int, default=8000, help="patches per set")
    parser.add_argument("--seed", type=int, default=8, help="first seed, incremented by two per style")
    parser.add_argument(
        "--review-last", action="store_true", help="also run the app's six-view check on the last model"
    )
    parser.add_argument("--include-crowded", action="store_true", help="also score crowded notes separately")
    args = parser.parse_args()
    if args.count < 1 or args.seed < 0:
        parser.error("count must be positive and seed nonnegative")
    models = []
    for package in args.packages:
        weights = package / "Data/com.apple.CoreML/weights/weight.bin"
        digest = hashlib.sha256(weights.read_bytes()).hexdigest()
        models.append((package, ct.models.MLModel(str(package), compute_units=ct.ComputeUnit.CPU_ONLY)))
        print(f"{package} weights SHA-256 {digest}")
    print("Rows = truth, columns = top-1 prediction", [sign.name for sign in Sign])
    for offset, name in enumerate(STYLES if args.include_crowded else BENCHMARK_STYLES):
        seed = args.seed + 2 * offset
        patches, labels = drawn(args.count, seed, style=name)
        print(f"\n{name} seed={seed} count={len(labels)}", flush=True)
        for package, model in models:
            scores = np.vstack([model.predict({"patch": p[None]})["scores"] for p in patches.numpy()]).astype(
                np.float32
            )
            print(package)
            raw_ok = report(labels.numpy(), scores)
            if args.review_last and model is models[-1][1]:
                reviewed, agrees = reviewed_scores(model, patches.numpy(), scores)
                new_ok = report(labels.numpy(), reviewed, agrees)
                print(
                    f"review-corrected={np.count_nonzero(~raw_ok & new_ok)} "
                    f"review-introduced={np.count_nonzero(raw_ok & ~new_ok)}"
                )


if __name__ == "__main__":
    main()
