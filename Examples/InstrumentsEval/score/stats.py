# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
"""Order statistics, the distribution-free CI on the median, Wilson intervals and the bootstrap."""

import math
import random
import statistics
from fractions import Fraction


def percentile(values, q):
    """Linear interpolation (Hyndman and Fan type 7, numpy's default)."""
    xs = sorted(values)
    if not xs:
        return None
    position = (len(xs) - 1) * q
    lower = math.floor(position)
    upper = min(lower + 1, len(xs) - 1)
    return xs[lower] + (xs[upper] - xs[lower]) * (position - lower)


def median_ci(values, level=0.95):
    """[x(j), x(n+1-j)] with the largest j whose coverage reaches `level` (Le Boudec, Thm 2.1)."""
    xs = sorted(values)
    n = len(xs)
    if n < 6:
        return None, None, None
    best = None
    total = 2 ** n
    covered = total - 2
    comb = 1
    for j in range(1, n // 2 + 1):
        if j > 1:
            comb = comb * (n - j + 2) // (j - 1)
            covered -= 2 * comb
        if covered * 10 ** 9 < round(level * 10 ** 9) * total:
            break
        best = (j, float(Fraction(covered, total)))
    if best is None:
        return None, None, None
    j, coverage = best
    return xs[j - 1], xs[n - j], coverage


def summary(values):
    xs = [v for v in values if v is not None]
    n = len(xs)
    if not n:
        return {"n": 0}
    lo, hi, level = median_ci(xs)
    return {
        "n": n, "p50": percentile(xs, 0.5), "ci_low": lo, "ci_high": hi,
        "ci_level": round(level, 4) if level else None,
        "p90": percentile(xs, 0.9) if n >= 10 else None,
        "p95": percentile(xs, 0.95) if n >= 29 else None,
        "min": xs[0] if n == 1 else min(xs), "max": max(xs),
        "sd": statistics.stdev(xs) if n > 1 else None,
        "abs_p50": percentile([abs(x) for x in xs], 0.5),
        "abs_p95": percentile([abs(x) for x in xs], 0.95) if n >= 29 else None,
    }


def wilson(k, n, z=1.959964):
    if n == 0:
        return None, None
    p = k / n
    denominator = 1 + z * z / n
    centre = (p + z * z / (2 * n)) / denominator
    half = z * math.sqrt(p * (1 - p) / n + z * z / (4 * n * n)) / denominator
    return max(0.0, centre - half), min(1.0, centre + half)


def bootstrap_median_difference(a, b, resamples=10_000, seed=1353):
    """95 % percentile-bootstrap interval for median(a) - median(b)."""
    if len(a) < 2 or len(b) < 2:
        return None, None
    rng = random.Random(seed)
    diffs = []
    for _ in range(resamples):
        ra = [a[rng.randrange(len(a))] for _ in a]
        rb = [b[rng.randrange(len(b))] for _ in b]
        diffs.append(statistics.median(ra) - statistics.median(rb))
    diffs.sort()
    return diffs[int(0.025 * resamples)], diffs[int(0.975 * resamples) - 1]
