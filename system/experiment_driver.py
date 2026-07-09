#!/usr/bin/env python3
"""
FinHardBench System-Level Experiment Driver

Two experiment modes:
  1. knob  — LLM selects per-stage knob configurations, system evaluated as whole
  2. adapt — LLM modifies module code in response to spec changes

Core loop:
  prompt LLM → execute (P&R or eval) → cache result → feedback → next round
"""

import os
import sys
import json
import hashlib
import time
import subprocess
import csv
import re
import argparse
from pathlib import Path

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------
BASE_DIR = Path(__file__).resolve().parent.parent
BENCH_DIR = BASE_DIR / "bench"
SYSTEM_DIR = BASE_DIR / "system"
STAGES_DIR = SYSTEM_DIR / "stages"
CACHE_DIR = SYSTEM_DIR / "cache"
RESULTS_DIR = SYSTEM_DIR / "results"
SCRIPTS_DIR = BASE_DIR / "scripts"

YOSYS = os.environ.get("YOSYS", "yosys")
NEXTPNR = "nextpnr-ecp5"

# Ensure LD_LIBRARY_PATH includes boost libs for nextpnr
_extra = "/usr/local/lib"
if _extra not in os.environ.get("LD_LIBRARY_PATH", ""):
    os.environ["LD_LIBRARY_PATH"] = _extra + ":" + os.environ.get("LD_LIBRARY_PATH", "")

# ---------------------------------------------------------------------------
# Pipeline definition
# ---------------------------------------------------------------------------
PIPELINE_STAGES = ["S0_UDP_RX", "S1_FAST_DEC", "S2_ORDER_BOOK",
                   "S3_STRATEGY", "S4_RISK_CHK", "S5_MATCH"]

# Load knob definitions
with open(SYSTEM_DIR / "pipeline_knobs.json") as f:
    KNOB_DEFS = json.load(f)


# ---------------------------------------------------------------------------
# FPGA evaluation (single module)
# ---------------------------------------------------------------------------
def run_cmd(cmd, timeout=120):
    """Run command, return (returncode, stdout, stderr)."""
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout,
                           env=os.environ)
        return p.returncode, p.stdout, p.stderr
    except subprocess.TimeoutExpired:
        return -1, "", "TIMEOUT"
    except Exception as e:
        return -1, "", str(e)


def eval_verilog_fpga(verilog_code, top_module, work_dir):
    """Run Yosys synthesis + NextPNR P&R on a single Verilog module.

    Returns dict with: ok, fmax_mhz, lc_used, reg2reg_ns, input_setup_ns,
    clk_to_output_ns, async_path_ns, error
    """
    os.makedirs(work_dir, exist_ok=True)
    result = {"ok": False, "fmax_mhz": None, "lc_used": None,
              "reg2reg_ns": None, "input_setup_ns": None,
              "clk_to_output_ns": None, "async_path_ns": None,
              "error": ""}

    # Write verilog
    vpath = os.path.join(work_dir, "design.v")
    with open(vpath, "w") as f:
        f.write(verilog_code)

    # Yosys synthesis
    json_path = os.path.join(work_dir, "synth.json")
    tcl = "read_verilog -sv {}; synth_ecp5 -top {} -json {}".format(
        vpath, top_module, json_path)
    rc, out, err = run_cmd([YOSYS, "-q", "-p", tcl], timeout=120)
    if rc != 0 or not os.path.isfile(json_path):
        result["error"] = "synthesis failed: " + err[:200]
        return result

    # NextPNR P&R
    cfg_path = os.path.join(work_dir, "design.cfg")
    report_path = os.path.join(work_dir, "report.json")
    rc, out, err = run_cmd(
        [NEXTPNR, "--85k", "--package", "CABGA381",
         "--json", json_path, "--textcfg", cfg_path,
         "--report", report_path, "--detailed-timing-report"],
        timeout=300)

    log = out + "\n" + err
    if "Program finished normally" not in log and rc != 0:
        result["error"] = "pnr failed: " + err[:200]
        return result

    result["ok"] = True

    # Parse Fmax
    m = re.search(r'Max frequency for clock.*?:\s*([\d.]+)\s*MHz', log)
    if m:
        result["fmax_mhz"] = float(m.group(1))

    # Parse LUTs
    m = re.search(r'TRELLIS_COMB:\s*(\d+)\s*/\s*(\d+)', log)
    if m:
        result["lc_used"] = int(m.group(1))

    # Parse timing report
    if os.path.isfile(report_path):
        try:
            with open(report_path) as f:
                report = json.load(f)
            for cp in report.get("critical_paths", []):
                pfrom = cp.get("from", "")
                pto = cp.get("to", "")
                delay = sum(h.get("delay", 0) for h in cp.get("path", []))
                if "posedge" in pfrom and "posedge" in pto and result["reg2reg_ns"] is None:
                    result["reg2reg_ns"] = round(delay, 3)
                elif "<async>" in pfrom and "posedge" in pto and result["input_setup_ns"] is None:
                    result["input_setup_ns"] = round(delay, 3)
                elif "posedge" in pfrom and "<async>" in pto and result["clk_to_output_ns"] is None:
                    result["clk_to_output_ns"] = round(delay, 3)
                elif "<async>" in pfrom and "<async>" in pto and result["async_path_ns"] is None:
                    result["async_path_ns"] = round(delay, 3)
        except Exception:
            pass

    return result


def eval_verilog_file(verilog_path, top_module):
    """Evaluate a Verilog file. Returns result dict."""
    with open(verilog_path) as f:
        code = f.read()
    work = os.path.join(str(CACHE_DIR), "tmp_eval_" + top_module)
    return eval_verilog_fpga(code, top_module, work)


# ---------------------------------------------------------------------------
# Result cache — keyed by (stage, config_name) or content hash
# ---------------------------------------------------------------------------
def _cache_key(stage, config_name):
    return "{}__{}".format(stage, config_name)


def _code_hash(code):
    return hashlib.sha256(code.encode()).hexdigest()[:16]


class ResultCache:
    """Simple JSON file cache for FPGA evaluation results."""

    def __init__(self, path=None):
        self.path = path or str(CACHE_DIR / "eval_cache.json")
        os.makedirs(os.path.dirname(self.path), exist_ok=True)
        if os.path.isfile(self.path):
            with open(self.path) as f:
                self.data = json.load(f)
        else:
            self.data = {}

    def get(self, key):
        return self.data.get(key)

    def put(self, key, value):
        self.data[key] = value
        self._save()

    def _save(self):
        with open(self.path, "w") as f:
            json.dump(self.data, f, indent=2)


# ---------------------------------------------------------------------------
# System-level metrics from per-stage results
# ---------------------------------------------------------------------------
def compute_system_metrics(stage_results):
    """Given dict {stage_name: eval_result}, compute system-level metrics.

    Returns dict with: global_fmax_mhz, total_luts, e2e_cycles, e2e_latency_ns
    """
    fmax_list = []
    total_luts = 0
    total_cycles = 0

    for stage in PIPELINE_STAGES:
        r = stage_results.get(stage, {})
        if not r.get("ok"):
            return {"error": "stage {} failed: {}".format(stage, r.get("error", "unknown")),
                    "global_fmax_mhz": None, "total_luts": None,
                    "e2e_cycles": None, "e2e_latency_ns": None}

        fmax = r.get("fmax_mhz")
        luts = r.get("lc_used", 0) or 0
        cycles = r.get("pipeline_stages", 1)

        if fmax is not None:
            fmax_list.append(fmax)
        total_luts += luts
        total_cycles += cycles

    if not fmax_list:
        return {"error": "no Fmax data", "global_fmax_mhz": None,
                "total_luts": total_luts, "e2e_cycles": total_cycles,
                "e2e_latency_ns": None}

    global_fmax = min(fmax_list)
    e2e_ns = total_cycles * (1000.0 / global_fmax) if global_fmax > 0 else None

    return {
        "global_fmax_mhz": round(global_fmax, 2),
        "bottleneck_stage": PIPELINE_STAGES[fmax_list.index(min(fmax_list))],
        "total_luts": total_luts,
        "e2e_cycles": total_cycles,
        "e2e_latency_ns": round(e2e_ns, 2) if e2e_ns else None,
        "per_stage_fmax": {PIPELINE_STAGES[i]: fmax_list[i]
                          for i in range(len(fmax_list))},
        "error": None,
    }


# ---------------------------------------------------------------------------
# Prompt templates
# ---------------------------------------------------------------------------
KNOB_SYSTEM_PROMPT = """You are a hardware architect optimizing a financial FPGA trading pipeline.

The pipeline has 6 stages:
{stage_descriptions}

Your goal: minimize end-to-end latency (ns) while staying within a LUT budget.

Constraints:
- Target Fmax >= {target_fmax} MHz
- LUT budget <= {lut_budget}
- End-to-end latency = sum(pipeline_stages) / min(all_stage_Fmax)

For each stage, choose a configuration from the available options."""

KNOB_ROUND_PROMPT = """Round {round_num}/{max_rounds}

Current system performance:
- Global Fmax: {global_fmax} MHz (bottleneck: {bottleneck})
- Total LUTs: {total_luts}
- E2E latency: {e2e_latency} ns ({e2e_cycles} cycles)

Per-stage results:
{per_stage_summary}

Available knob configurations per stage:
{available_configs}

Previous choices: {prev_choices}

Respond with a JSON object mapping each stage to your chosen config name.
Example: {{"S0_UDP_RX": "wide", "S1_FAST_DEC": "pipelined", ...}}

Think about which stage is the bottleneck and how to improve it.
Only output the JSON object, nothing else."""

ADAPT_SYSTEM_PROMPT = """You are a hardware engineer maintaining a financial FPGA trading system.

The system pipeline:
{pipeline_description}

You will receive a specification change request. Modify the affected Verilog module(s)
to implement the change while maintaining or improving timing performance.

Output ONLY the complete modified Verilog module(s), wrapped in ```verilog fences."""

ADAPT_ROUND_PROMPT = """Specification change:
{spec_change}

Current module code:
```verilog
{current_code}
```

Current performance:
- Fmax: {fmax} MHz
- LUTs: {luts}
- Critical path: {critical_path} ns

Requirements:
- Maintain functional correctness (must pass existing testbench)
- Target Fmax >= {target_fmax} MHz
- Minimize critical path delay

Output the complete modified Verilog module."""


# ---------------------------------------------------------------------------
# Experiment: Knob mode
# ---------------------------------------------------------------------------
def run_knob_experiment(llm_fn, max_rounds=10, target_fmax=100, lut_budget=5000):
    """Run knob selection experiment.

    Args:
        llm_fn: callable(prompt, system_prompt) -> str  (LLM API wrapper)
        max_rounds: number of exploration rounds
        target_fmax: target minimum Fmax in MHz
        lut_budget: maximum total LUTs
    """
    cache = ResultCache()
    history = []

    # Build stage descriptions for system prompt
    stage_descs = []
    for stage in PIPELINE_STAGES:
        info = KNOB_DEFS.get(stage, {})
        stage_descs.append("- {}: {}".format(stage, info.get("description", "?")))
    stage_desc_str = "\n".join(stage_descs)

    system_prompt = KNOB_SYSTEM_PROMPT.format(
        stage_descriptions=stage_desc_str,
        target_fmax=target_fmax,
        lut_budget=lut_budget)

    # Available configs per stage
    avail = {}
    for stage in PIPELINE_STAGES:
        info = KNOB_DEFS.get(stage, {})
        configs = info.get("configs", {})
        avail[stage] = configs

    avail_str = json.dumps(avail, indent=2)

    # Initial state: default configs
    current_choices = {}
    for stage in PIPELINE_STAGES:
        configs = avail.get(stage, {})
        if configs:
            current_choices[stage] = list(configs.keys())[0]  # first option as default
        else:
            current_choices[stage] = "default"

    for round_num in range(1, max_rounds + 1):
        print("\n=== Round {}/{} ===".format(round_num, max_rounds))

        # Evaluate current configuration
        stage_results = {}
        for stage in PIPELINE_STAGES:
            config_name = current_choices[stage]
            cache_key = _cache_key(stage, config_name)
            cached = cache.get(cache_key)
            if cached:
                stage_results[stage] = cached
                print("  {} [{}]: cached".format(stage, config_name))
            else:
                # Find and evaluate the Verilog file for this config
                vfile = find_stage_verilog(stage, config_name)
                if vfile and os.path.isfile(vfile):
                    print("  {} [{}]: evaluating...".format(stage, config_name))
                    r = eval_verilog_file(vfile, get_top_module(stage, config_name))
                    r["pipeline_stages"] = get_pipeline_stages(stage, config_name)
                    cache.put(cache_key, r)
                    stage_results[stage] = r
                else:
                    print("  {} [{}]: NO VERILOG FILE ({})".format(
                        stage, config_name, vfile))
                    stage_results[stage] = {
                        "ok": False, "error": "no verilog file",
                        "fmax_mhz": None, "lc_used": 0, "pipeline_stages": 1}

        # Compute system metrics
        sys_metrics = compute_system_metrics(stage_results)
        print("\n  System: Fmax={} MHz, LUTs={}, E2E={} ns ({} cycles)".format(
            sys_metrics.get("global_fmax_mhz", "?"),
            sys_metrics.get("total_luts", "?"),
            sys_metrics.get("e2e_latency_ns", "?"),
            sys_metrics.get("e2e_cycles", "?")))

        if sys_metrics.get("bottleneck_stage"):
            print("  Bottleneck: {}".format(sys_metrics["bottleneck_stage"]))

        # Record history
        history.append({
            "round": round_num,
            "choices": dict(current_choices),
            "system_metrics": sys_metrics,
            "stage_results": {s: {"fmax": r.get("fmax_mhz"),
                                   "luts": r.get("lc_used"),
                                   "ok": r.get("ok")}
                              for s, r in stage_results.items()},
        })

        if round_num == max_rounds:
            break

        # Build per-stage summary for LLM
        per_stage_lines = []
        for stage in PIPELINE_STAGES:
            r = stage_results.get(stage, {})
            per_stage_lines.append(
                "  {}: config={}, Fmax={}MHz, LUTs={}, ok={}".format(
                    stage, current_choices[stage],
                    r.get("fmax_mhz", "?"), r.get("lc_used", "?"),
                    r.get("ok", False)))

        prompt = KNOB_ROUND_PROMPT.format(
            round_num=round_num,
            max_rounds=max_rounds,
            global_fmax=sys_metrics.get("global_fmax_mhz", "?"),
            bottleneck=sys_metrics.get("bottleneck_stage", "?"),
            total_luts=sys_metrics.get("total_luts", "?"),
            e2e_latency=sys_metrics.get("e2e_latency_ns", "?"),
            e2e_cycles=sys_metrics.get("e2e_cycles", "?"),
            per_stage_summary="\n".join(per_stage_lines),
            available_configs=avail_str,
            prev_choices=json.dumps(current_choices))

        # Call LLM
        print("\n  Asking LLM for next configuration...")
        response = llm_fn(prompt, system_prompt)
        print("  LLM response: {}".format(response[:200]))

        # Parse LLM response
        new_choices = parse_knob_response(response, avail)
        if new_choices:
            current_choices.update(new_choices)
            print("  New choices: {}".format(current_choices))
        else:
            print("  WARNING: Could not parse LLM response, keeping current choices")

    # Save history
    os.makedirs(str(RESULTS_DIR), exist_ok=True)
    history_path = str(RESULTS_DIR / "knob_experiment_{}.json".format(
        int(time.time())))
    with open(history_path, "w") as f:
        json.dump(history, f, indent=2)
    print("\nHistory saved to {}".format(history_path))
    return history


def parse_knob_response(response, available_configs):
    """Extract JSON config choices from LLM response."""
    # Try to find JSON in the response
    # Look for { ... } block
    match = re.search(r'\{[^{}]*\}', response, re.DOTALL)
    if not match:
        return None
    try:
        choices = json.loads(match.group())
    except json.JSONDecodeError:
        return None

    # Validate choices
    validated = {}
    for stage, config_name in choices.items():
        if stage in available_configs:
            if config_name in available_configs[stage]:
                validated[stage] = config_name
            else:
                print("  WARNING: invalid config '{}' for stage {}".format(
                    config_name, stage))
    return validated


# ---------------------------------------------------------------------------
# Experiment: Adapt mode
# ---------------------------------------------------------------------------
SPEC_CHANGES = [
    # === Protocol Changes ===
    {
        "id": "fast_6fields",
        "description": "Exchange protocol update: FAST messages now contain 6 fields instead of 4. Add field4 and field5 outputs (32-bit each). Update field_count to support up to 6.",
        "affected_stage": "S1_FAST_DEC",
        "affected_module": "FAST_MSG",
        "category": "protocol",
    },
    {
        "id": "wider_price",
        "description": "Market data precision upgrade: price fields are now 32-bit Q23.8 instead of 24-bit Q15.8. Update all internal price processing to use WIDTH=32.",
        "affected_stage": "S2_ORDER_BOOK",
        "affected_module": "ORDER_BOOK_SIDE",
        "category": "protocol",
    },
    # === Strategy Changes ===
    {
        "id": "ema_to_macd",
        "description": "Strategy team is switching from single EMA to MACD signal. Replace the EMA module: instead of outputting a single EMA value, compute MACD = EMA(12) - EMA(26), signal_line = EMA(9) of MACD, and histogram = MACD - signal_line. Output all three as signed fixed-point. Use alpha approximations: EMA(12) alpha=39/256, EMA(26) alpha=19/256, EMA(9) alpha=51/256. Keep the same clk, rst_n, valid_in/valid_out interface.",
        "affected_stage": "S3_STRATEGY",
        "affected_module": "EMA",
        "category": "strategy",
    },
    {
        "id": "add_bollinger",
        "description": "Strategy team requires Bollinger Bands in addition to EMA: compute SMA(20) and standard deviation of the last 20 prices. Output upper_band = SMA + 2*stddev and lower_band = SMA - 2*stddev as new output ports alongside existing EMA output. Standard deviation can be approximated using mean absolute deviation × 1.25.",
        "affected_stage": "S3_STRATEGY",
        "affected_module": "EMA",
        "category": "strategy",
    },
    {
        "id": "add_vwap_signal",
        "description": "Strategy team wants to add a VWAP-based trading signal: when the current price crosses above VWAP, output buy_signal=1; when it crosses below, output sell_signal=1. Add volume_in input port (16-bit unsigned), and buy_signal/sell_signal output ports. Maintain running VWAP internally using cumulative price*volume / cumulative volume with 48-bit accumulators.",
        "affected_stage": "S3_STRATEGY",
        "affected_module": "EMA",
        "category": "strategy",
    },
    # === Risk/Compliance Changes ===
    {
        "id": "max_order_value",
        "description": "New regulatory requirement: reject orders where price * quantity > MAX_ORDER_VALUE parameter (default 24'sh100000 in Q15.8 fixed-point, approximately 1024.0). Add input ports price_in [23:0] and qty_in [15:0], and output flag max_value_exceeded. The check must be combinational (zero additional latency on the critical path).",
        "affected_stage": "S4_RISK_CHK",
        "affected_module": "POS_LIMIT",
        "category": "risk",
    },
    {
        "id": "circuit_breaker",
        "description": "Regulatory change: implement a circuit breaker. If the price moves more than 5% from the opening price within a trading session, halt all order processing. Add input ports: opening_price [23:0] (set once at session start via open_valid pulse), and output halt signal. When halt=1, the allow output must be forced to 0 regardless of position limit. The 5% threshold should be parameterizable.",
        "affected_stage": "S4_RISK_CHK",
        "affected_module": "POS_LIMIT",
        "category": "risk",
    },
    # === Market Structure Changes ===
    {
        "id": "time_priority_book",
        "description": "Market structure change: the order book currently sorts by price only. Change to price-time priority: orders at the same price level should be sorted by arrival time (earlier orders have higher priority). Add a timestamp input [15:0] that increments with each order. When cancelling, remove the specific order matching both price and timestamp. The best_price output remains the lowest price, but best_qty should reflect the oldest order's quantity at that price.",
        "affected_stage": "S2_ORDER_BOOK",
        "affected_module": "ORDER_BOOK_SIDE",
        "category": "market_structure",
    },
    {
        "id": "partial_fill_book",
        "description": "Market structure change: add support for partial fills in the order book. Add a new operation fill (input signal) with fill_qty. When fill is asserted, reduce the quantity of the best (lowest) price level by fill_qty. If fill_qty >= best_qty, remove that level entirely and expose the next level. Add output remaining_qty showing how much of the fill was not matched. This is needed for integration with the matching engine.",
        "affected_stage": "S2_ORDER_BOOK",
        "affected_module": "ORDER_BOOK_SIDE",
        "category": "market_structure",
    },
    # === Performance Optimization ===
    {
        "id": "pipeline_for_fmax",
        "description": "Performance requirement: the current design's Fmax is too low for the target deployment. Add pipeline registers to break the critical path. Insert at least one pipeline stage in the combinational logic path. The module should maintain functional correctness but is allowed to have 1 additional cycle of latency. Target: Fmax should improve by at least 30% compared to the unpipelined version.",
        "affected_stage": "S5_MATCH",
        "affected_module": "MATCH_ENGINE",
        "category": "performance",
    },
    # === New scenarios for added tasks ===
    {
        "id": "add_crc_check",
        "description": "Protocol integrity: the UDP receiver must now verify CRC32 checksums. Add a CRC32 computation over the received payload bytes. After data_last, compare the computed CRC against a 32-bit expected_crc input. Add output crc_error that asserts if the CRC does not match. Packets failing CRC should not assert pkt_done; instead assert crc_error for one cycle. The CRC polynomial is 0xEDB88320 (reflected Ethernet CRC-32, init=0xFFFFFFFF, final XOR=0xFFFFFFFF).",
        "affected_stage": "S0_UDP_RX",
        "affected_module": "UDP_RX",
        "category": "protocol",
    },
    {
        "id": "add_greeks_to_strategy",
        "description": "Strategy upgrade: the trading strategy now requires delta hedging. Replace the EMA-based signal with an option Greeks calculator. Given spot_price, strike_price (both Q15.8), time_to_expiry, and volatility (both Q8.8) as new input ports, compute and output delta (Q0.8, range 0-1). Use the approximation: d1 = (spot - strike) / (volatility * 4), delta = 0.5 + 0.5 * tanh(d1), where tanh can be approximated as x/(1+|x|) for small x. Keep clk, rst_n, valid_in/valid_out interface.",
        "affected_stage": "S3_STRATEGY",
        "affected_module": "EMA",
        "category": "strategy",
    },
    {
        "id": "binomial_double_steps",
        "description": "Precision improvement: the binomial tree pricer currently uses N_STEPS=8. Double it to N_STEPS=16 for better pricing accuracy. The module interface (spot, strike, up_factor, down_factor, discount, is_call, valid_in, option_price, valid_out) must remain the same. The internal register array must grow from 9 to 17 entries. The backward induction loop must now iterate 16 steps instead of 8. The valid_out latency will increase accordingly.",
        "affected_stage": "S3_STRATEGY",
        "affected_module": "BINOM_PRICER",
        "category": "performance",
    },
    {
        "id": "combo_margin_check",
        "description": "Risk upgrade: the multi-leg P&L calculator must now include a margin check. Add a parameter MAX_MARGIN (default 24'sh050000, approximately 1280.0 in Q15.8). After computing total_pnl, if total_pnl < -MAX_MARGIN (i.e., unrealized loss exceeds margin), assert a new output margin_call signal. This should be combinational, adding zero latency to the critical path.",
        "affected_stage": "S4_RISK_CHK",
        "affected_module": "MULTI_LEG_PNL",
        "category": "risk",
    },
    {
        "id": "hash_resize",
        "description": "Capacity upgrade: the symbol hash table is running out of space. Change HASH_WIDTH from 16 to 20 bits (expanding the table from 64K to 1M entries). The FNV-1a algorithm and interface remain the same; only the output truncation changes from hash[15:0] to hash[19:0]. Update the hash_out port width from [15:0] to [19:0].",
        "affected_stage": "S1_FAST_DEC",
        "affected_module": "SYMBOL_HASH",
        "category": "protocol",
    },
]


def run_adapt_experiment(llm_fn, spec_change_id, max_rounds=5, target_fmax=100):
    """Run adaptation experiment for a specific spec change.

    Args:
        llm_fn: callable(prompt, system_prompt) -> str
        spec_change_id: ID from SPEC_CHANGES list
        max_rounds: max LLM iterations
        target_fmax: target Fmax
    """
    cache = ResultCache()

    # Find the spec change
    change = None
    for sc in SPEC_CHANGES:
        if sc["id"] == spec_change_id:
            change = sc
            break
    if not change:
        print("Unknown spec change: {}".format(spec_change_id))
        return None

    module = change["affected_module"]
    module_dir = BENCH_DIR / module

    # Read current code
    golden_path = module_dir / "golden.v"
    with open(str(golden_path)) as f:
        current_code = f.read()

    # Read testbench (for verification)
    tb_path = module_dir / "testbench.v"

    # Evaluate current baseline
    print("=== Adapt experiment: {} ===".format(change["id"]))
    print("Change: {}".format(change["description"]))
    print("Affected: {} / {}".format(change["affected_stage"], module))

    system_prompt = ADAPT_SYSTEM_PROMPT.format(
        pipeline_description=", ".join(PIPELINE_STAGES))

    history = []

    for round_num in range(1, max_rounds + 1):
        print("\n--- Round {}/{} ---".format(round_num, max_rounds))

        # Evaluate current code
        code_hash = _code_hash(current_code)
        cached = cache.get("adapt_" + code_hash)
        if cached:
            eval_result = cached
        else:
            top = extract_top_module(current_code)
            if not top:
                print("  ERROR: Cannot extract top module")
                break
            work = os.path.join(str(CACHE_DIR), "adapt_{}_r{}".format(
                change["id"], round_num))
            eval_result = eval_verilog_fpga(current_code, top, work)

            # Also run simulation if testbench exists
            if os.path.isfile(str(tb_path)):
                sim_ok = run_simulation(current_code, str(tb_path), work)
                eval_result["sim_pass"] = sim_ok

            cache.put("adapt_" + code_hash, eval_result)

        print("  Fmax={}, LUTs={}, ok={}".format(
            eval_result.get("fmax_mhz", "?"),
            eval_result.get("lc_used", "?"),
            eval_result.get("ok")))

        history.append({
            "round": round_num,
            "code_hash": code_hash,
            "eval": eval_result,
        })

        if round_num == max_rounds:
            break

        # Ask LLM to adapt
        prompt = ADAPT_ROUND_PROMPT.format(
            spec_change=change["description"],
            current_code=current_code,
            fmax=eval_result.get("fmax_mhz", "?"),
            luts=eval_result.get("lc_used", "?"),
            critical_path=eval_result.get("reg2reg_ns", "?"),
            target_fmax=target_fmax)

        response = llm_fn(prompt, system_prompt)

        # Extract Verilog from response
        new_code = extract_verilog(response)
        if new_code:
            current_code = new_code
            print("  Got updated code ({} chars)".format(len(new_code)))
        else:
            print("  WARNING: Could not extract Verilog from response")

    # Save
    os.makedirs(str(RESULTS_DIR), exist_ok=True)
    path = str(RESULTS_DIR / "adapt_{}_{}.json".format(
        change["id"], int(time.time())))
    with open(path, "w") as f:
        json.dump(history, f, indent=2)
    print("\nHistory saved to {}".format(path))
    return history


# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------
def find_stage_verilog(stage, config_name):
    """Find the Verilog file for a stage+config combination."""
    # Explicit mapping of (stage, config) -> filename
    STAGE_FILES = {
        # S0: UDP_RX
        ("S0_UDP_RX", "narrow"):   "s0_udp_rx_w8.v",
        ("S0_UDP_RX", "medium"):   "s0_udp_rx_w16.v",
        ("S0_UDP_RX", "wide"):     "s0_udp_rx_w32.v",
        # S1: FAST decoder
        ("S1_FAST_DEC", "comb"):      "s1_fast_dec_comb.v",
        ("S1_FAST_DEC", "pipelined"): "s1_fast_dec_pipelined.v",
        # S2: Order book (arch × depth)
        ("S2_ORDER_BOOK", "seq_4"):   "s2_order_book_seq_4.v",
        ("S2_ORDER_BOOK", "seq_8"):   "s2_order_book_seq_8.v",
        ("S2_ORDER_BOOK", "seq_16"):  "s2_order_book_seq_16.v",
        ("S2_ORDER_BOOK", "par_4"):   "s2_order_book_par_4.v",
        ("S2_ORDER_BOOK", "par_8"):   "s2_order_book_par_8.v",
        ("S2_ORDER_BOOK", "par_16"):  "s2_order_book_par_16.v",
        # S3: Strategy
        ("S3_STRATEGY", "ema_lut"):   "s3_strategy_ema_lut.v",
        ("S3_STRATEGY", "ema_dsp"):   "s3_strategy_ema_dsp.v",
        ("S3_STRATEGY", "sma"):       "s3_strategy_sma.v",
        # S4: Risk check
        ("S4_RISK_CHK", "separate"):  "s4_risk_chk_separate.v",
        ("S4_RISK_CHK", "fused"):     "s4_risk_chk_fused.v",
        # S5: Match engine
        ("S5_MATCH", "comb"):         "s5_match_comb.v",
        ("S5_MATCH", "reg"):          "s5_match_reg.v",
    }

    fname = STAGE_FILES.get((stage, config_name))
    if fname:
        path = STAGES_DIR / fname
        if path.is_file():
            return str(path)

    # Fallback to bench golden
    info = KNOB_DEFS.get(stage, {})
    source_module = info.get("source_module", "")
    if source_module:
        golden = BENCH_DIR / source_module / "golden.v"
        if golden.is_file():
            return str(golden)
    return None


def get_top_module(stage, config_name=""):
    """Get the top module name for a stage+config."""
    # S0 uses a different module name
    if stage == "S0_UDP_RX":
        return "s0_udp_rx"
    # S3 SMA variant uses 'sma' module name
    if stage == "S3_STRATEGY" and config_name == "sma":
        return "sma"
    # Default mappings
    TOP_MAP = {
        "S1_FAST_DEC":   "fast_field_decoder",
        "S2_ORDER_BOOK": "order_book_side",
        "S3_STRATEGY":   "ema",
        "S4_RISK_CHK":   "pos_limit",
        "S5_MATCH":      "match_engine",
    }
    return TOP_MAP.get(stage, stage.lower())


def get_pipeline_stages(stage, config_name):
    """Get pipeline depth for a stage+config."""
    overrides = {
        ("S0_UDP_RX", "narrow"):   8,   # 8 cycles for 8-byte header at 1B/cycle
        ("S0_UDP_RX", "medium"):   4,   # 4 cycles at 2B/cycle
        ("S0_UDP_RX", "wide"):     2,   # 2 cycles at 4B/cycle
        ("S1_FAST_DEC", "comb"):   1,   # combinational output, still 1 cycle accumulate
        ("S1_FAST_DEC", "pipelined"): 2, # +1 output register
        ("S2_ORDER_BOOK", "seq_4"):  1,
        ("S2_ORDER_BOOK", "seq_8"):  1,
        ("S2_ORDER_BOOK", "seq_16"): 1,
        ("S2_ORDER_BOOK", "par_4"):  1,
        ("S2_ORDER_BOOK", "par_8"):  1,
        ("S2_ORDER_BOOK", "par_16"): 1,
        ("S3_STRATEGY", "ema_lut"):  1,
        ("S3_STRATEGY", "ema_dsp"):  1,
        ("S3_STRATEGY", "sma"):      1,
        ("S4_RISK_CHK", "separate"): 0,  # combinational
        ("S4_RISK_CHK", "fused"):    0,  # combinational
        ("S5_MATCH", "comb"):        0,  # combinational
        ("S5_MATCH", "reg"):         1,  # registered output
    }
    return overrides.get((stage, config_name), 1)


def extract_top_module(code):
    """Extract top module name from Verilog code."""
    m = re.search(r'module\s+(\w+)\s*[#(]', code)
    return m.group(1) if m else None


def extract_verilog(response):
    """Extract Verilog code from LLM response (between ```verilog fences)."""
    m = re.search(r'```(?:verilog|v)?\s*\n(.*?)```', response, re.DOTALL)
    if m:
        return m.group(1).strip()
    # Fallback: if response looks like pure verilog
    if "module " in response and "endmodule" in response:
        return response.strip()
    return None


def run_simulation(code, tb_path, work_dir):
    """Quick simulation check. Returns True if ALL TESTS PASSED."""
    os.makedirs(work_dir, exist_ok=True)
    design_path = os.path.join(work_dir, "design.v")
    with open(design_path, "w") as f:
        f.write(code)
    vvp_path = os.path.join(work_dir, "tb.vvp")
    rc, out, err = run_cmd(
        ["iverilog", "-g2012", "-o", vvp_path, design_path, tb_path], timeout=30)
    if rc != 0:
        return False
    rc, out, err = run_cmd(["vvp", vvp_path], timeout=30)
    return "ALL TESTS PASSED" in (out + err)


# ---------------------------------------------------------------------------
# LLM API wrapper (stub — replace with actual API call)
# ---------------------------------------------------------------------------
def make_llm_fn(provider="openrouter", model="anthropic/claude-sonnet-4-20250514", api_key=None):
    """Create an LLM call function.

    Returns: callable(prompt, system_prompt) -> str
    """
    if not api_key:
        api_key = os.environ.get("OPENROUTER_API_KEY", "")

    def call_llm(prompt, system_prompt=""):
        import urllib.request
        import urllib.error

        url = "https://openrouter.ai/api/v1/chat/completions"
        headers = {
            "Authorization": "Bearer " + api_key,
            "Content-Type": "application/json",
        }
        body = json.dumps({
            "model": model,
            "messages": [
                {"role": "system", "content": system_prompt},
                {"role": "user", "content": prompt},
            ],
            "temperature": 0.7,
            "max_tokens": 4096,
        }).encode()

        req = urllib.request.Request(url, data=body, headers=headers)
        try:
            with urllib.request.urlopen(req, timeout=120) as resp:
                data = json.loads(resp.read())
                return data["choices"][0]["message"]["content"]
        except (urllib.error.URLError, KeyError, Exception) as e:
            return "ERROR: " + str(e)

    return call_llm


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------
def main():
    parser = argparse.ArgumentParser(description="FinHardBench System Experiment Driver")
    sub = parser.add_subparsers(dest="mode")

    # Knob mode
    p_knob = sub.add_parser("knob", help="LLM selects per-stage knob configurations")
    p_knob.add_argument("--rounds", type=int, default=10)
    p_knob.add_argument("--target-fmax", type=int, default=100)
    p_knob.add_argument("--lut-budget", type=int, default=5000)
    p_knob.add_argument("--model", default="anthropic/claude-sonnet-4-20250514")
    p_knob.add_argument("--api-key", default=None)

    # Adapt mode
    p_adapt = sub.add_parser("adapt", help="LLM adapts module code to spec changes")
    p_adapt.add_argument("--change", required=True, choices=[s["id"] for s in SPEC_CHANGES])
    p_adapt.add_argument("--rounds", type=int, default=5)
    p_adapt.add_argument("--target-fmax", type=int, default=100)
    p_adapt.add_argument("--model", default="anthropic/claude-sonnet-4-20250514")
    p_adapt.add_argument("--api-key", default=None)

    # Eval-only mode (for testing)
    p_eval = sub.add_parser("eval-stages", help="Evaluate all stage variants (no LLM)")

    args = parser.parse_args()

    if args.mode == "knob":
        llm = make_llm_fn(model=args.model, api_key=args.api_key)
        run_knob_experiment(llm, max_rounds=args.rounds,
                           target_fmax=args.target_fmax,
                           lut_budget=args.lut_budget)

    elif args.mode == "adapt":
        llm = make_llm_fn(model=args.model, api_key=args.api_key)
        run_adapt_experiment(llm, args.change, max_rounds=args.rounds,
                            target_fmax=args.target_fmax)

    elif args.mode == "eval-stages":
        # Evaluate all stage variant files
        cache = ResultCache()
        for vfile in sorted(STAGES_DIR.glob("*.v")):
            top = extract_top_module(vfile.read_text())
            if top:
                print("Evaluating {} (top={})...".format(vfile.name, top))
                r = eval_verilog_file(str(vfile), top)
                print("  ok={} fmax={} luts={}".format(
                    r["ok"], r.get("fmax_mhz"), r.get("lc_used")))

    else:
        parser.print_help()


if __name__ == "__main__":
    main()
