"""Statistical analyses for finite numeric observations and explicit missing cells."""

from collections.abc import Iterable
from math import fsum, isfinite, sqrt
from numbers import Real
from statistics import mean, stdev, variance

from scipy.special import poch
from scipy.stats import t as student_t

Sample = Iterable[float | None]


def _number(value: float) -> float:
    if isinstance(value, bool) or not isinstance(value, Real) or not isfinite(value):
        raise ValueError("Statistics require finite numeric values.")
    return float(value)


def _observations(values: Sample) -> tuple[list[float], int]:
    measured = []
    missing = 0
    for value in values:
        if value is None:
            missing += 1
        else:
            measured.append(_number(value))
    return measured, missing


def _summary(values: list[float], missing: int) -> dict:
    n = len(values)
    deviation = stdev(values) if n > 1 else None
    return {
        "n": n,
        "n_missing": missing,
        "mean": mean(values) if n else None,
        "stdev": deviation,
        "se": deviation / sqrt(n) if deviation is not None else None,
    }


def describe(values: Sample) -> dict:
    return _summary(*_observations(values))


def _inference(estimate, se, df, null, confidence, alternative):
    null, confidence = _number(null), _number(confidence)
    if not 0 < confidence < 1:
        raise ValueError("The confidence level must be strictly between 0 and 1.")
    if se <= 0:
        raise ValueError("The test requires nonzero sample variation.")
    t_value = (estimate - null) / se
    alpha = 1 - confidence
    if alternative == "two-sided":
        p = 2 * student_t.sf(abs(t_value), df)
        margin = float(student_t.isf(alpha / 2, df)) * se
        interval = (estimate - margin, estimate + margin)
    elif alternative == "greater":
        p = student_t.sf(t_value, df)
        interval = (estimate - float(student_t.isf(alpha, df)) * se, None)
    elif alternative == "less":
        p = student_t.cdf(t_value, df)
        interval = (None, estimate + float(student_t.isf(alpha, df)) * se)
    else:
        raise ValueError("The alternative must be two-sided, less, or greater.")
    for value in (estimate, se, df, t_value, p, *(x for x in interval if x is not None)):
        _number(value)
    return {
        "estimate": estimate, "standard_error": se, "df": df, "t": t_value,
        "p_value": float(p), "confidence_interval": interval, "confidence_level": confidence,
        "null": null, "alternative": alternative,
    }


def one_sample_t(values: Sample, null_mean: float, *, confidence=0.95, alternative="two-sided") -> dict:
    summary = describe(values)
    if summary["n"] < 2:
        raise ValueError("The test requires at least two observations.")
    result = _inference(summary["mean"], summary["se"], summary["n"] - 1, null_mean, confidence, alternative)
    return {"method": "one_sample_t", "samples": [summary], **result}


def paired_t(first: Sample, second: Sample, null_difference=0.0, *, confidence=0.95, alternative="two-sided") -> dict:
    first, second = list(first), list(second)
    if len(first) != len(second):
        raise ValueError("Paired columns must have the same length.")
    pairs = [(_number(a), _number(b)) for a, b in zip(first, second, strict=True) if a is not None and b is not None]
    differences = [a - b for a, b in pairs] + [None] * (len(first) - len(pairs))
    result = one_sample_t(differences, null_difference, confidence=confidence, alternative=alternative)
    result["method"] = "paired_t"
    return result


def two_sample_t(first: Sample, second: Sample, null_difference=0.0, *,
                 equal_variance=False, confidence=0.95, alternative="two-sided") -> dict:
    a, missing_a = _observations(first)
    b, missing_b = _observations(second)
    n_a, n_b = len(a), len(b)
    if min(n_a, n_b) < 2:
        raise ValueError("The test requires at least two observations per sample.")
    var_a, var_b = variance(a), variance(b)
    if equal_variance:
        df = n_a + n_b - 2
        pooled = ((n_a - 1) * var_a + (n_b - 1) * var_b) / df
        se = sqrt(pooled * (1 / n_a + 1 / n_b))
    else:
        weight_a, weight_b = var_a / n_a, var_b / n_b
        combined = weight_a + weight_b
        if combined == 0:
            raise ValueError("The test requires nonzero sample variation.")
        se = sqrt(combined)
        df = 1 / ((weight_a / combined)**2 / (n_a - 1) + (weight_b / combined)**2 / (n_b - 1))
    result = _inference(mean(a) - mean(b), se, df, null_difference, confidence, alternative)
    method = "pooled_two_sample_t" if equal_variance else "welch_t"
    return {"method": method, "samples": [_summary(a, missing_a), _summary(b, missing_b)], **result}


def normal_capability(values: Sample, subgroup_size: int, lsl: float, usl: float) -> dict:
    """Use contiguous subgroups and the c4-corrected pooled within standard deviation."""
    lsl, usl = _number(lsl), _number(usl)
    if lsl >= usl:
        raise ValueError("The lower specification limit must be below the upper limit.")
    rows = list(values)
    if type(subgroup_size) is not int or subgroup_size < 2 or len(rows) % subgroup_size:
        raise ValueError("Use complete blocks with a subgroup size of at least two.")
    groups = [
        _observations(rows[start:start + subgroup_size])[0]
        for start in range(0, len(rows), subgroup_size)
    ]
    measured = [value for group in groups for value in group]
    df = sum(max(len(group) - 1, 0) for group in groups)
    if df == 0:
        raise ValueError("Within-subgroup variation requires at least two observations in a subgroup.")
    sum_squares = fsum((len(group) - 1) * variance(group) for group in groups if len(group) > 1)
    c4 = sqrt(2 / df) * float(poch(df / 2, 0.5))
    within = sqrt(sum_squares / df) / c4
    overall = stdev(measured)
    if within <= 0 or overall <= 0:
        raise ValueError("Capability indices require nonzero within and overall variation.")
    center = mean(measured)
    span = _number(usl - lsl)
    near_limit = _number(min(center - lsl, usl - center))
    cp, cpk = _capability_indices(span, near_limit, within)
    pp, ppk = _capability_indices(span, near_limit, overall)
    return {
        "method": "normal_capability_pooled_c4", "n": len(measured),
        "n_missing": len(rows) - len(measured), "subgroups": len(groups), "subgroup_size": subgroup_size,
        "mean": center, "lsl": lsl, "usl": usl, "sigma_within": within, "sigma_overall": overall,
        "cp": cp, "cpk": cpk, "pp": pp, "ppk": ppk,
    }


def _capability_indices(span: float, near_limit: float, sigma: float) -> tuple[float, float]:
    return _number((span / 6) / sigma), _number((near_limit / 3) / sigma)
