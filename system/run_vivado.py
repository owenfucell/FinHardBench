#!/usr/bin/env python3
"""
Cross-toolchain validation driver: re-run a curated subset of FinHardBench
designs through Xilinx Vivado (UltraScale+) and compare the resulting Fmax /
LUT / critical-path rankings against the already-cached ECP5 / NextPNR results.

The point is to provide direct empirical evidence for the rebuttal that
relative architectural decisions transfer across FPGA toolchains, i.e. that
the ECP5 numbers in gen_exp.db / dse.db are not an artifact of one open-source
tool flow.

Usage:
    # One-shot run of the canonical subset:
    python3 run_vivado.py run --part xcku5p-ffvb676-2-e

    # Inspect status:
    python3 run_vivado.py status

The Vivado executable is located via $XILINX_VIVADO/bin/vivado or by direct
PATH discovery. The actual synthesis + P&R flow lives in vivado_synth.tcl.
"""

import argparse
import csv
import json
import os
import re
import shutil
import sqlite3
import subprocess
import sys
import time
from pathlib import Path

SYSTEM_DIR = Path(__file__).resolve().parent
BASE_DIR = SYSTEM_DIR.parent
BENCH_DIR = BASE_DIR / "bench"
STAGES_DIR = SYSTEM_DIR / "stages"
GEN_DB = BASE_DIR / "scripts" / "gen_exp.db"
DSE_DB = SYSTEM_DIR / "dse.db"
RESULTS_CSV = SYSTEM_DIR / "vivado_results.csv"
WORK_ROOT = SYSTEM_DIR / "vivado_work"
TCL_SCRIPT = SYSTEM_DIR / "vivado_synth.tcl"

# ---------------------------------------------------------------------------
# Curated design subset for cross-toolchain validation.
#
# Each entry yields one Vivado run. Sources:
#   - {"path": "..."}              : path to a .v file (e.g. bench/<T>/golden.v)
#   - {"db_gen": (model, task, trial)} : pull generated_code from gen_exp.db
#   - {"db_stage": (stage, config)}    : pull stage Verilog from system/stages
# ---------------------------------------------------------------------------
DESIGNS = [
    # --- Pillar 1: VWAP `/` operator collapse (the key case study) ---
    {
        "design_id": "VWAP_golden",
        "task": "VWAP", "tag": "golden",
        "top": "vwap",
        "source": {"path": "bench/VWAP/golden.v"},
        "ecp5_fmax_mhz": 215.94,  # from results/golden_baseline_v2.csv
        "expected_fast": True,
    },
    {
        "design_id": "VWAP_gpt54_t2",
        "task": "VWAP", "tag": "gpt-5.4 t=2 (uses '/' operator)",
        "top": "vwap",
        "source": {"db_gen": ("openai/gpt-5.4", "VWAP", 2)},
        "ecp5_fmax_mhz": 2.95,    # from gen_exp.db
        "expected_fast": False,
    },

    # --- Pillar 2: cross-task ranking (golden references) ---
    {
        "design_id": "SMA_golden",
        "task": "SMA", "tag": "golden",
        "top": "sma",
        "source": {"path": "bench/SMA/golden.v"},
        "ecp5_fmax_mhz": 131.77,
        "expected_fast": True,
    },
    {
        "design_id": "EMA_golden",
        "task": "EMA", "tag": "golden",
        "top": "ema",
        "source": {"path": "bench/EMA/golden.v"},
        "ecp5_fmax_mhz": 76.68,
        "expected_fast": False,
    },
    {
        "design_id": "RSI_golden",
        "task": "RSI", "tag": "golden",
        "top": "rsi",
        "source": {"path": "bench/RSI/golden.v"},
        "ecp5_fmax_mhz": 10.39,
        "expected_fast": False,
    },
    {
        "design_id": "ORDER_BOOK_SIDE_golden",
        "task": "ORDER_BOOK_SIDE", "tag": "golden",
        "top": "order_book_side",
        "source": {"path": "bench/ORDER_BOOK_SIDE/golden.v"},
        "ecp5_fmax_mhz": 33.32,
    },

    # --- Pillar 3: "deployable but wrong" case study (RSI always-100) ---
    {
        "design_id": "RSI_claude46_t1",
        "task": "RSI", "tag": "claude-4.6 t=1 (sim fail, routed)",
        "top": "rsi",
        "source": {"db_gen": ("anthropic/claude-sonnet-4.6", "RSI", 1)},
        "ecp5_fmax_mhz": 3.88,
        "expected_fast": False,
    },

    # --- Pillar 4: L5 option pricing (T9qo Q1 cross-validation) ---
    {
        "design_id": "BS_CALL_PRICE_golden",
        "task": "BS_CALL_PRICE", "tag": "golden",
        "top": "bs_call_price",
        "source": {"path": "bench/BS_CALL_PRICE/golden.v"},
        "ecp5_fmax_mhz": None,  # not in golden_baseline_v2.csv
    },
    {
        "design_id": "BS_CALL_PRICE_gemini_t1",
        "task": "BS_CALL_PRICE", "tag": "gemini-3.1 t=1 (sigmoid for N(x))",
        "top": "bs_call_price",
        "source": {"db_gen": ("google/gemini-3.1-flash-lite-preview", "BS_CALL_PRICE", 1)},
        "ecp5_fmax_mhz": 3.29,
    },

    # --- Pillar 5: DSE stage variants (the counterintuitive optimum) ---
    {
        "design_id": "S2_ORDER_BOOK_seq_4",
        "task": "DSE-S2", "tag": "seq_4 (the DSE-optimal choice)",
        "top": "order_book_side",
        "source": {"path": "system/stages/s2_order_book_seq_4.v"},
        "ecp5_fmax_mhz": 46.52,
    },
    {
        "design_id": "S2_ORDER_BOOK_par_8",
        "task": "DSE-S2", "tag": "par_8 (LLMs tend to pick this initially)",
        "top": "order_book_side",
        "source": {"path": "system/stages/s2_order_book_par_8.v"},
        "ecp5_fmax_mhz": 34.73,
    },
    {
        "design_id": "S1_FAST_DEC_comb",
        "task": "DSE-S1", "tag": "comb (the DSE-optimal choice)",
        "top": "fast_field_decoder",
        "source": {"path": "system/stages/s1_fast_dec_comb.v"},
        "ecp5_fmax_mhz": 713.78,
    },
    {
        "design_id": "S1_FAST_DEC_pipelined",
        "task": "DSE-S1", "tag": "pipelined (alternative)",
        "top": "fast_field_decoder",
        "source": {"path": "system/stages/s1_fast_dec_pipelined.v"},
        "ecp5_fmax_mhz": 640.61,
    },
]


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
def find_vivado():
    """Locate the vivado executable. Honors $XILINX_VIVADO if set."""
    xv = os.environ.get("XILINX_VIVADO")
    if xv:
        cand = Path(xv) / "bin" / "vivado"
        if cand.is_file():
            return str(cand)
    found = shutil.which("vivado")
    if found:
        return found
    # Fall back to standard install layout.
    for root in [
        Path("/home/weiminf/Xilinx"),
        Path("/opt/Xilinx"),
        Path("/tools/Xilinx"),
    ]:
        for cand in root.glob("*/Vivado/*/bin/vivado"):
            return str(cand)
    return None


def resolve_source(entry, work_dir):
    """Materialize the Verilog source for a DESIGNS entry into work_dir/design.v.
    Returns the on-disk path or None on failure with an error string in entry.
    """
    src = entry["source"]
    out_path = work_dir / "design.v"
    if "path" in src:
        src_path = BASE_DIR / src["path"]
        if not src_path.is_file():
            return None, "source file missing: {}".format(src_path)
        shutil.copyfile(str(src_path), str(out_path))
        return str(out_path), None
    if "db_gen" in src:
        model_id, task_id, trial = src["db_gen"]
        conn = sqlite3.connect(str(GEN_DB))
        row = conn.execute(
            "SELECT generated_code FROM jobs WHERE model_id=? AND task_id=? AND trial=?",
            (model_id, task_id, trial),
        ).fetchone()
        conn.close()
        if not row or not row[0]:
            return None, "no code in gen_exp.db for {}/{}/{}".format(model_id, task_id, trial)
        out_path.write_text(row[0])
        return str(out_path), None
    return None, "unknown source spec: {}".format(src)


def parse_metrics(metrics_path):
    """Parse Vivado-emitted metrics.json. Tolerant of empty fields."""
    if not metrics_path.is_file():
        return {"ok": False, "error": "metrics.json missing"}
    try:
        with open(str(metrics_path)) as f:
            return json.load(f)
    except Exception as e:
        return {"ok": False, "error": "metrics.json parse error: {}".format(e)}


# ---------------------------------------------------------------------------
# Per-design Vivado invocation
# ---------------------------------------------------------------------------
def run_one(entry, vivado_exe, part, clk_period_ns, timeout_s):
    design_id = entry["design_id"]
    work_dir = WORK_ROOT / design_id
    if work_dir.exists():
        shutil.rmtree(str(work_dir))
    work_dir.mkdir(parents=True, exist_ok=True)

    src_path, err = resolve_source(entry, work_dir)
    if src_path is None:
        return {**entry, "ok": False, "error": err, "elapsed_s": 0.0}

    cmd = [
        vivado_exe, "-mode", "batch",
        "-source", str(TCL_SCRIPT),
        "-tclargs", src_path, entry["top"], part, str(work_dir), str(clk_period_ns),
    ]
    log_file = work_dir / "vivado.log"

    print("VIVADO[{}]: invoking on part={} top={}".format(design_id, part, entry["top"]))
    t0 = time.time()
    with open(str(log_file), "w") as logf:
        try:
            rc = subprocess.call(cmd, stdout=logf, stderr=subprocess.STDOUT, timeout=timeout_s)
        except subprocess.TimeoutExpired:
            return {**entry, "ok": False, "error": "TIMEOUT", "elapsed_s": time.time() - t0}
    elapsed = time.time() - t0

    metrics = parse_metrics(work_dir / "metrics.json")
    result = {**entry, "elapsed_s": elapsed, "rc": rc}
    result.update(metrics)
    # Note: ok already populated from metrics.json when tcl succeeded.
    print("VIVADO[{}]: rc={} fmax={} ns={} luts={} elapsed={:.1f}s".format(
        design_id, rc,
        result.get("fmax_mhz", ""),
        result.get("crit_path_ns", ""),
        result.get("lut_used", ""),
        elapsed,
    ))
    return result


# ---------------------------------------------------------------------------
# CSV I/O
# ---------------------------------------------------------------------------
CSV_FIELDS = [
    "design_id", "task", "tag", "top",
    "ecp5_fmax_mhz",
    "fmax_mhz", "wns_ns", "crit_path_ns",
    "lut_used", "ff_used", "dsp_used", "bram_used",
    "has_clk", "part", "clk_period_ns",
    "ok", "error", "rc", "elapsed_s",
]


def write_results(rows, path):
    with open(str(path), "w", newline="") as f:
        w = csv.DictWriter(f, fieldnames=CSV_FIELDS, extrasaction="ignore")
        w.writeheader()
        for r in rows:
            w.writerow({k: r.get(k, "") for k in CSV_FIELDS})


def read_results(path):
    if not path.is_file():
        return []
    with open(str(path)) as f:
        return list(csv.DictReader(f))


# ---------------------------------------------------------------------------
# Commands
# ---------------------------------------------------------------------------
def cmd_run(args):
    vivado_exe = args.vivado or find_vivado()
    if not vivado_exe:
        sys.exit("ERROR: cannot locate vivado executable. Set XILINX_VIVADO or pass --vivado.")
    if not TCL_SCRIPT.is_file():
        sys.exit("ERROR: vivado_synth.tcl missing at {}".format(TCL_SCRIPT))

    WORK_ROOT.mkdir(parents=True, exist_ok=True)

    existing = {r["design_id"]: r for r in read_results(RESULTS_CSV)}
    rows = []
    for entry in DESIGNS:
        if args.only and entry["design_id"] not in args.only:
            continue
        if entry["design_id"] in existing and not args.force:
            print("VIVADO[{}]: cached, skipping (use --force to rerun)".format(entry["design_id"]))
            rows.append(existing[entry["design_id"]])
            continue
        result = run_one(entry, vivado_exe, args.part, args.clk_period, args.timeout)
        rows.append(result)
        # Keep CSV up to date after every design so a long run is resumable.
        merged = {r["design_id"]: r for r in rows}
        for k, v in existing.items():
            merged.setdefault(k, v)
        write_results(list(merged.values()), RESULTS_CSV)

    print("\nResults written to {}".format(RESULTS_CSV))
    cmd_status(args)


def cmd_status(_args):
    rows = read_results(RESULTS_CSV)
    if not rows:
        print("No results yet.")
        return
    hdr = "{:<30s} {:>10s} {:>10s} {:>10s} {:>6s} {:>10s}".format(
        "design_id", "ECP5 Fmax", "Vivado Fmax", "Crit ns", "LUT", "elapsed_s")
    print(hdr)
    print("-" * len(hdr))
    for r in rows:
        ok = str(r.get("ok", "")).lower() in ("true", "1")
        marker = "" if ok else " (FAIL)"
        print("{:<30s} {:>10s} {:>10s} {:>10s} {:>6s} {:>10s}{}".format(
            r.get("design_id", ""),
            r.get("ecp5_fmax_mhz", "") or "-",
            r.get("fmax_mhz", "") or "-",
            r.get("crit_path_ns", "") or "-",
            r.get("lut_used", "") or "-",
            r.get("elapsed_s", "") or "-",
            marker,
        ))


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------
def main():
    p = argparse.ArgumentParser(description="Vivado cross-toolchain validation runner")
    sub = p.add_subparsers(dest="cmd", required=True)

    pr = sub.add_parser("run", help="Run Vivado on the curated design subset")
    pr.add_argument("--vivado", default=None, help="Path to vivado executable")
    pr.add_argument("--part",   default="xcku5p-ffvb676-2-e",
                    help="Target UltraScale+ part (default xcku5p, available in Vivado ML Standard)")
    pr.add_argument("--clk-period", type=float, default=5.0,
                    dest="clk_period", help="Target clock period in ns (default 5.0)")
    pr.add_argument("--timeout", type=int, default=1800,
                    help="Per-design timeout in seconds (default 1800)")
    pr.add_argument("--only", nargs="*", default=None,
                    help="Limit to specified design_id(s)")
    pr.add_argument("--force", action="store_true",
                    help="Re-run designs even if results already exist")
    pr.set_defaults(func=cmd_run)

    ps = sub.add_parser("status", help="Print current results table")
    ps.set_defaults(func=cmd_status)

    args = p.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
