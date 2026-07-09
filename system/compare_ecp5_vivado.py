#!/usr/bin/env python3
"""
ECP5 vs Vivado cross-toolchain comparison report.

Reads vivado_results.csv (produced by run_vivado.py) and emits:
  1. A combined per-design table (ECP5 Fmax | Vivado Fmax | ratio).
  2. The three "diagnostic" pair comparisons relevant to the rebuttal:
       - VWAP golden vs VWAP gpt-5.4 t2 (the `/` operator collapse)
       - SMA golden vs EMA golden (cross-task ranking)
       - S2 seq_4 vs S2 par_8 (the DSE counterintuitive choice)
       - S1 comb vs S1 pipelined
  3. Spearman rank correlation between ECP5 Fmax and Vivado Fmax across
     all designs with both values available.

Output goes to stdout (markdown) and optionally to a file.

Usage:
    python3 compare_ecp5_vivado.py [--out report.md]
"""

import argparse
import csv
import math
from pathlib import Path

SYSTEM_DIR = Path(__file__).resolve().parent
RESULTS_CSV = SYSTEM_DIR / "vivado_results.csv"


def load_rows():
    if not RESULTS_CSV.is_file():
        return []
    with open(str(RESULTS_CSV)) as f:
        return list(csv.DictReader(f))


def parse_float(s):
    try:
        return float(s)
    except (TypeError, ValueError):
        return None


def spearman(xs, ys):
    """Spearman rank correlation. Returns None if input too small."""
    if len(xs) < 3:
        return None
    n = len(xs)
    rx = ranks(xs)
    ry = ranks(ys)
    d2 = sum((rx[i] - ry[i]) ** 2 for i in range(n))
    return 1.0 - 6.0 * d2 / (n * (n * n - 1))


def ranks(vals):
    """Average-rank assignment (ties resolved by mean rank)."""
    indexed = sorted(enumerate(vals), key=lambda p: p[1])
    out = [0] * len(vals)
    i = 0
    while i < len(indexed):
        j = i
        while j + 1 < len(indexed) and indexed[j + 1][1] == indexed[i][1]:
            j += 1
        mean_rank = (i + j) / 2.0 + 1.0
        for k in range(i, j + 1):
            out[indexed[k][0]] = mean_rank
        i = j + 1
    return out


# ---------------------------------------------------------------------------
# Report sections
# ---------------------------------------------------------------------------
def section_combined_table(rows):
    out = ["## Per-design Fmax: ECP5 vs Vivado UltraScale+", ""]
    out.append("| Design | Task | Tag | ECP5 Fmax (MHz) | Vivado Fmax (MHz) | Ratio (Viv/ECP5) | LUT (Vivado) |")
    out.append("|---|---|---|---:|---:|---:|---:|")
    for r in rows:
        e = parse_float(r.get("ecp5_fmax_mhz"))
        v = parse_float(r.get("fmax_mhz"))
        ratio = "{:.2f}".format(v / e) if e and v else "-"
        out.append("| {} | {} | {} | {} | {} | {} | {} |".format(
            r.get("design_id", ""),
            r.get("task", ""),
            r.get("tag", "")[:40],
            "{:.2f}".format(e) if e else "-",
            "{:.2f}".format(v) if v else "-",
            ratio,
            r.get("lut_used", "-") or "-",
        ))
    return "\n".join(out)


def section_diagnostic_pairs(by_id):
    """Compare expected-to-rank-a-certain-way design pairs."""
    pairs = [
        ("VWAP `/` operator collapse",
         "VWAP_golden", "VWAP_gpt54_t2", "golden much faster"),
        ("Cross-task: SMA vs EMA (golden)",
         "SMA_golden", "EMA_golden", "SMA faster (simpler logic)"),
        ("DSE-S2: seq_4 vs par_8",
         "S2_ORDER_BOOK_seq_4", "S2_ORDER_BOOK_par_8", "seq_4 faster (the counterintuitive DSE finding)"),
        ("DSE-S1: comb vs pipelined",
         "S1_FAST_DEC_comb", "S1_FAST_DEC_pipelined", "comb faster"),
    ]
    out = ["", "## Diagnostic pair-rankings (does ranking transfer?)", ""]
    out.append("| Pair | Expected order | ECP5 Fmax | Vivado Fmax | ECP5 agrees? | Vivado agrees? |")
    out.append("|---|---|---|---|:---:|:---:|")
    for label, a, b, expectation in pairs:
        ra = by_id.get(a, {})
        rb = by_id.get(b, {})
        ea, va = parse_float(ra.get("ecp5_fmax_mhz")), parse_float(ra.get("fmax_mhz"))
        eb, vb = parse_float(rb.get("ecp5_fmax_mhz")), parse_float(rb.get("fmax_mhz"))
        ecp5_str = "{} ↔ {}".format(
            "{:.1f}".format(ea) if ea else "-",
            "{:.1f}".format(eb) if eb else "-",
        )
        viv_str = "{} ↔ {}".format(
            "{:.1f}".format(va) if va else "-",
            "{:.1f}".format(vb) if vb else "-",
        )
        ecp5_check = "✓" if (ea and eb and ea > eb) else ("✗" if (ea and eb) else "?")
        viv_check  = "✓" if (va and vb and va > vb) else ("✗" if (va and vb) else "?")
        out.append("| {} | {} | {} | {} | {} | {} |".format(
            label, expectation, ecp5_str, viv_str, ecp5_check, viv_check,
        ))
    return "\n".join(out)


def section_rank_correlation(rows):
    pairs = [
        (parse_float(r.get("ecp5_fmax_mhz")), parse_float(r.get("fmax_mhz")))
        for r in rows
    ]
    pairs = [(e, v) for e, v in pairs if e is not None and v is not None]
    out = ["", "## Spearman rank correlation between ECP5 Fmax and Vivado Fmax", ""]
    if len(pairs) < 3:
        out.append("Not enough paired data (n={}); need >=3 designs with both Fmax values.".format(len(pairs)))
        return "\n".join(out)
    rho = spearman([p[0] for p in pairs], [p[1] for p in pairs])
    out.append("n = {} designs with paired Fmax".format(len(pairs)))
    out.append("Spearman ρ = {:.3f}".format(rho))
    out.append("")
    interp = (
        "Strong agreement: the same designs rank in the same order on both toolchains."
        if rho is not None and rho >= 0.8 else
        "Moderate agreement."
        if rho is not None and rho >= 0.5 else
        "Weak agreement; cross-toolchain ranking is not preserved at this sample size."
    )
    out.append(interp)
    return "\n".join(out)


def section_vwap_callout(by_id):
    """Specific text-block highlight for the VWAP `/` operator case study."""
    g = by_id.get("VWAP_golden", {})
    b = by_id.get("VWAP_gpt54_t2", {})
    eg, vg = parse_float(g.get("ecp5_fmax_mhz")), parse_float(g.get("fmax_mhz"))
    eb, vb = parse_float(b.get("ecp5_fmax_mhz")), parse_float(b.get("fmax_mhz"))
    out = ["", "## VWAP case study (the rebuttal's main ammunition)", ""]
    if not (eg and eb and vg and vb):
        out.append("Data incomplete; cannot produce the cross-toolchain VWAP comparison yet.")
        return "\n".join(out)
    ecp5_ratio = eg / eb
    viv_ratio  = vg / vb
    out.append("| | ECP5 + NextPNR | Vivado + UltraScale+ |")
    out.append("|---|---:|---:|")
    out.append("| Golden (iterative division)            | {:.2f} MHz | {:.2f} MHz |".format(eg, vg))
    out.append("| GPT-5.4 trial 2 (combinational `/`)    | {:.2f} MHz | {:.2f} MHz |".format(eb, vb))
    out.append("| **Ratio (golden / LLM)**               | **{:.1f}×**  | **{:.1f}×**  |".format(ecp5_ratio, viv_ratio))
    out.append("")
    if viv_ratio >= 5:
        out.append(
            "The `/` operator on 48-bit operands collapses Fmax on Vivado UltraScale+ "
            "by the same order of magnitude as on ECP5+NextPNR, supporting the claim "
            "that the VWAP degradation finding transfers across FPGA toolchains."
        )
    else:
        out.append(
            "Vivado mitigates the `/` operator more aggressively than NextPNR. The "
            "degradation finding may require qualification."
        )
    return "\n".join(out)


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
def main():
    p = argparse.ArgumentParser()
    p.add_argument("--out", default=None, help="Write markdown report to file in addition to stdout.")
    args = p.parse_args()

    rows = load_rows()
    if not rows:
        print("No vivado_results.csv yet. Run `python3 run_vivado.py run` first.")
        return
    by_id = {r["design_id"]: r for r in rows}

    parts = [
        "# ECP5 vs Vivado UltraScale+ Cross-toolchain Validation",
        "",
        "Source data: `system/vivado_results.csv` (n={} designs).".format(len(rows)),
        section_combined_table(rows),
        section_diagnostic_pairs(by_id),
        section_vwap_callout(by_id),
        section_rank_correlation(rows),
    ]
    report = "\n".join(parts)
    print(report)
    if args.out:
        Path(args.out).write_text(report)
        print("\nReport written to {}".format(args.out), file=__import__("sys").stderr)


if __name__ == "__main__":
    main()
