#!/usr/bin/env python3
"""
FinHardBench Evaluation Pipeline
=================================
4-stage evaluation of LLM-generated Verilog for fintech hardware tasks:
  Stage 1: Syntax check   (iverilog -g2012 -t null)
  Stage 2: Simulation      (iverilog + vvp, check for ALL TESTS PASSED)
  Stage 3: FPGA synthesis  (yosys, ECP5 target)
  Stage 4: FPGA P&R        (nextpnr-ecp5 --85k)

Usage:
  # Evaluate golden references only (baseline)
  python3 eval_pipeline.py --golden-only --bench-dir ../bench --output-csv golden_results.csv

  # Evaluate LLM outputs from a CSV
  python3 eval_pipeline.py --input-csv llm_outputs.csv --output-csv eval_results.csv
"""

import argparse
import csv
import os
import re
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor, as_completed
from typing import Dict, List, Optional, Tuple

# ---------------------------------------------------------------------------
# Tool paths
# ---------------------------------------------------------------------------
IVERILOG = "iverilog"
VVP = "vvp"
YOSYS = "yosys"
NEXTPNR = "nextpnr-ecp5"

# Extra library paths needed by nextpnr (boost shared libs)
_EXTRA_LIB_PATHS = [
    "/usr/local/lib",
]

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

def _make_env():
    # type: () -> Dict[str, str]
    """Build an environment dict with extra LD_LIBRARY_PATH entries."""
    env = dict(os.environ)
    existing = env.get("LD_LIBRARY_PATH", "")
    extra = ":".join(p for p in _EXTRA_LIB_PATHS if os.path.isdir(p))
    if extra:
        env["LD_LIBRARY_PATH"] = extra + (":" + existing if existing else "")
    return env


def extract_top_module(verilog_code):
    # type: (str) -> Optional[str]
    """Extract the first module name from Verilog source."""
    m = re.search(r'module\s+(\w+)\s*[#(]', verilog_code)
    return m.group(1) if m else None


def run_cmd(cmd, timeout=120, cwd=None, stdin_data=None):
    # type: (List[str], int, Optional[str], Optional[str]) -> Tuple[int, str, str]
    """Run a command and return (returncode, stdout, stderr).
    On timeout or other errors return a synthetic non-zero code.
    """
    try:
        proc = subprocess.run(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=timeout,
            cwd=cwd,
            input=stdin_data,
            universal_newlines=True,
            env=_make_env(),
        )
        return proc.returncode, proc.stdout, proc.stderr
    except subprocess.TimeoutExpired:
        return -1, "", "TIMEOUT after {}s".format(timeout)
    except OSError as e:
        return -2, "", "Command not found: {}".format(e)
    except Exception as e:
        return -3, "", "Error: {}".format(e)


# ---------------------------------------------------------------------------
# Evaluation stages
# ---------------------------------------------------------------------------

def stage1_syntax(verilog_path, timeout):
    # type: (str, int) -> Tuple[bool, str]
    """Stage 1: Syntax check with iverilog."""
    rc, stdout, stderr = run_cmd(
        [IVERILOG, "-g2012", "-t", "null", verilog_path],
        timeout=timeout,
    )
    ok = rc == 0
    log = (stdout + "\n" + stderr).strip()
    return ok, log


def stage2_simulate(design_path, testbench_path, work_dir, timeout):
    # type: (str, str, str, int) -> Tuple[bool, str]
    """Stage 2: Compile and simulate; look for ALL TESTS PASSED."""
    vvp_path = os.path.join(work_dir, "tb.vvp")

    # Compile
    rc, stdout, stderr = run_cmd(
        [IVERILOG, "-g2012", "-o", vvp_path, design_path, testbench_path],
        timeout=timeout,
    )
    if rc != 0:
        return False, "iverilog compile failed (rc={}):\n{}\n{}".format(rc, stdout, stderr)

    # Simulate
    rc, stdout, stderr = run_cmd(
        [VVP, vvp_path],
        timeout=timeout,
        cwd=work_dir,
    )
    sim_output = (stdout + "\n" + stderr).strip()
    passed = "ALL TESTS PASSED" in sim_output
    return passed, sim_output


def stage3_synthesize(verilog_path, top_module, work_dir, timeout):
    # type: (str, str, str, int) -> Tuple[bool, str, str]
    """Stage 3: Yosys synthesis targeting ECP5.
    Returns (ok, log, json_path).
    """
    json_path = os.path.join(work_dir, "synth.json")

    tcl_cmds = "read_verilog -sv {}; synth_ecp5 -top {} -json {}".format(
        verilog_path, top_module, json_path
    )

    rc, stdout, stderr = run_cmd(
        [YOSYS, "-p", tcl_cmds],
        timeout=timeout,
    )
    log = (stdout + "\n" + stderr).strip()
    ok = rc == 0 and os.path.isfile(json_path)
    return ok, log, json_path


def stage4_pnr(json_path, work_dir, timeout):
    # type: (str, str, int) -> Tuple[bool, str, Dict]
    """Stage 4: nextpnr-ecp5 place-and-route with detailed timing report.
    Returns (ok, log, metrics_dict).
    """
    asc_path = os.path.join(work_dir, "design.cfg")
    report_path = os.path.join(work_dir, "timing_report.json")

    rc, stdout, stderr = run_cmd(
        [NEXTPNR, "--85k", "--package", "CABGA381",
         "--json", json_path,
         "--textcfg", asc_path,
         "--report", report_path,
         "--detailed-timing-report"],
        timeout=timeout,
    )
    log = (stdout + "\n" + stderr).strip()
    ok = (rc == 0) or ("Program finished normally" in log)

    metrics = parse_nextpnr_metrics(log)

    # Parse detailed timing report for critical I/O path analysis
    if os.path.isfile(report_path):
        try:
            report_metrics = parse_timing_report(report_path)
            metrics.update(report_metrics)
        except Exception:
            pass

    return ok, log, metrics


def parse_timing_report(report_path):
    # type: (str) -> Dict[str, str]
    """Parse nextpnr JSON timing report to extract per-path-type delays.

    nextpnr reports three types of critical paths:
      - reg-to-reg (clk -> clk): determines Fmax
      - input-to-reg (async -> clk): input setup path
      - reg-to-output (clk -> async): clock-to-output path

    For sequential modules:
      critical_io_delay = input_setup + clk_to_output (single-cycle)
      or = pipeline_stages / Fmax (multi-cycle)

    For combinational modules:
      critical_io_delay = the async-to-async path delay
    """
    import json as _json
    metrics = {
        "reg2reg_ns": "",
        "input_setup_ns": "",
        "clk_to_output_ns": "",
        "async_path_ns": "",
    }

    with open(report_path, "r") as f:
        report = _json.load(f)

    paths = report.get("critical_paths", [])
    for cp in paths:
        path_from = cp.get("from", "")
        path_to = cp.get("to", "")
        hops = cp.get("path", [])
        total_delay = sum(h.get("delay", 0) for h in hops)

        if "posedge" in path_from and "posedge" in path_to:
            # reg-to-reg path (determines Fmax)
            if not metrics["reg2reg_ns"]:
                metrics["reg2reg_ns"] = "{:.3f}".format(total_delay)
        elif "<async>" in path_from and "posedge" in path_to:
            # input-to-reg (setup path)
            if not metrics["input_setup_ns"]:
                metrics["input_setup_ns"] = "{:.3f}".format(total_delay)
        elif "posedge" in path_from and "<async>" in path_to:
            # reg-to-output (clock-to-output)
            if not metrics["clk_to_output_ns"]:
                metrics["clk_to_output_ns"] = "{:.3f}".format(total_delay)
        elif "<async>" in path_from and "<async>" in path_to:
            # pure combinational path
            if not metrics["async_path_ns"]:
                metrics["async_path_ns"] = "{:.3f}".format(total_delay)

    return metrics


def parse_nextpnr_metrics(log):
    # type: (str) -> Dict[str, str]
    """Parse nextpnr log for Fmax, LC utilization, and timing info."""
    metrics = {
        "fmax_mhz": "",
        "lc_used": "",
        "lc_total": "",
        "timing_logic_ns": "",
        "timing_routing_ns": "",
        "timing_total_ns": "",
    }

    # Fmax: "Max frequency for clock 'clk': 123.45 MHz ..."
    # Also handles: "Max frequency for clock '$glbnet$clk': 123.45 MHz"
    # nextpnr may report multiple clocks; take the first one.
    fmax_match = re.search(
        r'Max frequency for clock.*?:\s*([\d.]+)\s*MHz', log
    )
    if fmax_match:
        metrics["fmax_mhz"] = fmax_match.group(1)

    # LC utilization: ECP5 uses "TRELLIS_COMB:" (combinational LUTs),
    # iCE40 uses "ICESTORM_LC:".  Also try "TRELLIS_SLICE:" as fallback.
    lc_match = re.search(
        r'TRELLIS_COMB:\s*(\d+)\s*/\s*(\d+)', log
    )
    if not lc_match:
        lc_match = re.search(
            r'TRELLIS_SLICE:\s*(\d+)\s*/\s*(\d+)', log
        )
    if not lc_match:
        lc_match = re.search(
            r'ICESTORM_LC:\s*(\d+)\s*/\s*(\d+)', log
        )
    if lc_match:
        metrics["lc_used"] = lc_match.group(1)
        metrics["lc_total"] = lc_match.group(2)

    # Timing from nextpnr summary line: "X.XX ns logic, Y.YY ns routing"
    timing_match = re.search(
        r'([\d.]+)\s*ns\s+logic\s*,\s*([\d.]+)\s*ns\s+routing', log
    )
    if timing_match:
        metrics["timing_logic_ns"] = timing_match.group(1)
        metrics["timing_routing_ns"] = timing_match.group(2)
        try:
            metrics["timing_total_ns"] = "{:.3f}".format(
                float(timing_match.group(1)) + float(timing_match.group(2)))
        except ValueError:
            pass
    else:
        # Fallback: try to compute from Fmax if timing not directly reported
        # Critical path delay = 1000 / Fmax_MHz
        if metrics["fmax_mhz"]:
            try:
                total = 1000.0 / float(metrics["fmax_mhz"])
                metrics["timing_total_ns"] = "{:.3f}".format(total)
            except (ValueError, ZeroDivisionError):
                pass

        # Try alternate patterns for logic/route split
        # "  x.xx ns logic, y.yy ns routing"
        split_match = re.search(
            r'([\d.]+)\s*ns\s+logic\s*,\s*([\d.]+)\s*ns\s+rout', log
        )
        if split_match:
            metrics["timing_logic_ns"] = split_match.group(1)
            metrics["timing_routing_ns"] = split_match.group(2)

    return metrics


# ---------------------------------------------------------------------------
# Per-task evaluation
# ---------------------------------------------------------------------------

def evaluate_task(task_id, verilog_code, bench_dir, timeout, is_golden=False):
    # type: (str, str, str, int, bool) -> Dict[str, object]
    """Run the full 4-stage evaluation for a single task.
    Returns a dict with all result columns.
    """
    result = {
        "task_id": task_id,
        "syntax_ok": False,
        "sim_pass": False,
        "synth_ok": False,
        "fpga_ok": False,
        "fmax_mhz": "",
        "lc_used": "",
        "lc_total": "",
        "timing_logic_ns": "",
        "timing_routing_ns": "",
        "timing_total_ns": "",
        "reg2reg_ns": "",
        "input_setup_ns": "",
        "clk_to_output_ns": "",
        "async_path_ns": "",
        "sim_output": "",
    }

    task_dir = os.path.join(bench_dir, task_id)
    testbench_path = os.path.join(task_dir, "testbench.v")

    # Extract top module
    top_module = extract_top_module(verilog_code)
    if not top_module:
        result["sim_output"] = "ERROR: Could not extract top module name from Verilog"
        return result

    # Create a temporary working directory for this evaluation
    work_dir = tempfile.mkdtemp(prefix="fhb_{}_".format(task_id))
    try:
        # Write the design file
        design_path = os.path.join(work_dir, "{}.v".format(top_module))
        with open(design_path, "w") as f:
            f.write(verilog_code)

        # --- Stage 1: Syntax check ---
        ok, log = stage1_syntax(design_path, timeout)
        result["syntax_ok"] = ok
        if not ok:
            result["sim_output"] = "SYNTAX ERROR:\n{}".format(log)
            return result

        # --- Stage 2: Simulation ---
        if os.path.isfile(testbench_path):
            passed, sim_output = stage2_simulate(
                design_path, testbench_path, work_dir, timeout
            )
            result["sim_pass"] = passed
            result["sim_output"] = sim_output
        else:
            result["sim_output"] = "NO TESTBENCH FOUND"

        # --- Stage 3: Synthesis ---
        synth_ok, synth_log, json_path = stage3_synthesize(
            design_path, top_module, work_dir, timeout
        )
        result["synth_ok"] = synth_ok
        if not synth_ok:
            if not result["sim_output"] or result["sim_output"] == "NO TESTBENCH FOUND":
                result["sim_output"] += "\nSYNTH ERROR:\n{}".format(synth_log[-500:])
            return result

        # --- Stage 4: FPGA P&R ---
        fpga_ok, pnr_log, metrics = stage4_pnr(
            json_path, work_dir, timeout
        )
        result["fpga_ok"] = fpga_ok
        result.update(metrics)

    finally:
        # Clean up temp dir
        import shutil
        shutil.rmtree(work_dir, ignore_errors=True)

    return result


# ---------------------------------------------------------------------------
# Discovery
# ---------------------------------------------------------------------------

def discover_tasks(bench_dir):
    # type: (str) -> List[str]
    """Return sorted list of task_id directories under bench_dir."""
    tasks = []
    for entry in sorted(os.listdir(bench_dir)):
        full = os.path.join(bench_dir, entry)
        if os.path.isdir(full):
            tasks.append(entry)
    return tasks


def discover_golden_tasks(bench_dir):
    # type: (str) -> List[Tuple[str, str]]
    """Return list of (task_id, verilog_code) for tasks with golden.v."""
    results = []
    for task_id in discover_tasks(bench_dir):
        golden_path = os.path.join(bench_dir, task_id, "golden.v")
        if os.path.isfile(golden_path):
            with open(golden_path, "r") as f:
                code = f.read()
            results.append((task_id, code))
    return results


# ---------------------------------------------------------------------------
# CSV I/O
# ---------------------------------------------------------------------------

COLUMNS = [
    "task_id", "syntax_ok", "sim_pass", "synth_ok", "fpga_ok",
    "fmax_mhz", "lc_used", "lc_total",
    "timing_logic_ns", "timing_routing_ns", "timing_total_ns",
    "reg2reg_ns", "input_setup_ns", "clk_to_output_ns", "async_path_ns",
    "sim_output",
]


def write_results_csv(path, rows):
    # type: (str, List[Dict]) -> None
    """Write evaluation results to CSV."""
    with open(path, "w") as f:
        writer = csv.DictWriter(f, fieldnames=COLUMNS, extrasaction="ignore")
        writer.writeheader()
        for row in rows:
            # Convert booleans to 1/0 for cleaner CSV
            out = dict(row)
            for key in ("syntax_ok", "sim_pass", "synth_ok", "fpga_ok"):
                out[key] = 1 if out.get(key) else 0
            # Truncate sim_output to prevent huge CSV cells
            sim_out = str(out.get("sim_output", ""))
            if len(sim_out) > 2000:
                sim_out = sim_out[:2000] + "... [truncated]"
            out["sim_output"] = sim_out
            writer.writerow(out)


def read_input_csv(path):
    # type: (str) -> List[Tuple[str, str]]
    """Read input CSV with columns (task_id, generated_code).
    Returns list of (task_id, verilog_code).
    """
    entries = []
    with open(path, "r") as f:
        reader = csv.DictReader(f)
        for row in reader:
            task_id = row["task_id"].strip()
            code = row["generated_code"]
            entries.append((task_id, code))
    return entries


# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

def main():
    parser = argparse.ArgumentParser(
        description="FinHardBench Evaluation Pipeline",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=__doc__,
    )
    parser.add_argument(
        "--bench-dir", type=str,
        default=os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "bench"),
        help="Path to benchmark directory (default: ../bench relative to script)",
    )
    parser.add_argument(
        "--input-csv", type=str, default=None,
        help="CSV file with columns (task_id, generated_code)",
    )
    parser.add_argument(
        "--output-csv", type=str, default="eval_results.csv",
        help="Output CSV path (default: eval_results.csv)",
    )
    parser.add_argument(
        "--golden-only", action="store_true",
        help="Only evaluate golden references (for baseline measurement)",
    )
    parser.add_argument(
        "--jobs", type=int, default=4,
        help="Number of parallel workers (default: 4)",
    )
    parser.add_argument(
        "--timeout", type=int, default=120,
        help="Per-stage timeout in seconds (default: 120)",
    )
    args = parser.parse_args()

    bench_dir = os.path.abspath(args.bench_dir)
    if not os.path.isdir(bench_dir):
        print("ERROR: Benchmark directory not found: {}".format(bench_dir), file=sys.stderr)
        sys.exit(1)

    # Determine what to evaluate
    if args.golden_only:
        entries = discover_golden_tasks(bench_dir)
        if not entries:
            print("No golden references found.", file=sys.stderr)
            sys.exit(1)
        print("Evaluating {} golden references...".format(len(entries)))
    elif args.input_csv:
        if not os.path.isfile(args.input_csv):
            print("ERROR: Input CSV not found: {}".format(args.input_csv), file=sys.stderr)
            sys.exit(1)
        entries = read_input_csv(args.input_csv)
        print("Evaluating {} generated designs from {}...".format(len(entries), args.input_csv))
    else:
        print("ERROR: Provide --input-csv or --golden-only", file=sys.stderr)
        sys.exit(1)

    # Run evaluations in parallel
    results = []
    with ThreadPoolExecutor(max_workers=args.jobs) as executor:
        future_to_task = {}
        for task_id, code in entries:
            future = executor.submit(
                evaluate_task, task_id, code, bench_dir,
                args.timeout, args.golden_only,
            )
            future_to_task[future] = task_id

        for future in as_completed(future_to_task):
            task_id = future_to_task[future]
            try:
                result = future.result()
            except Exception as e:
                result = {
                    "task_id": task_id,
                    "syntax_ok": False,
                    "sim_pass": False,
                    "synth_ok": False,
                    "fpga_ok": False,
                    "fmax_mhz": "",
                    "lc_used": "",
                    "lc_total": "",
                    "timing_logic_ns": "",
                    "timing_routing_ns": "",
                    "timing_total_ns": "",
                    "sim_output": "EXCEPTION: {}".format(e),
                }
            results.append(result)

            # Print progress
            status = []
            if result["syntax_ok"]:
                status.append("syntax:OK")
            else:
                status.append("syntax:FAIL")
            if result["sim_pass"]:
                status.append("sim:PASS")
            else:
                status.append("sim:FAIL")
            if result["synth_ok"]:
                status.append("synth:OK")
            else:
                status.append("synth:FAIL")
            if result["fpga_ok"]:
                fmax = result.get("fmax_mhz", "?")
                status.append("fpga:OK(Fmax={}MHz)".format(fmax))
            else:
                status.append("fpga:FAIL")
            print("  {:20s}  {}".format(task_id, " | ".join(status)))

    # Sort by task_id for stable output
    results.sort(key=lambda r: r["task_id"])

    # Write output
    output_path = os.path.abspath(args.output_csv)
    write_results_csv(output_path, results)
    print("\nResults written to {}".format(output_path))

    # Print summary
    n = len(results)
    syntax_ok = sum(1 for r in results if r["syntax_ok"])
    sim_pass = sum(1 for r in results if r["sim_pass"])
    synth_ok = sum(1 for r in results if r["synth_ok"])
    fpga_ok = sum(1 for r in results if r["fpga_ok"])
    print("\nSummary ({} tasks):".format(n))
    print("  Syntax OK : {}/{}".format(syntax_ok, n))
    print("  Sim  PASS : {}/{}".format(sim_pass, n))
    print("  Synth OK  : {}/{}".format(synth_ok, n))
    print("  FPGA  OK  : {}/{}".format(fpga_ok, n))


if __name__ == "__main__":
    main()
