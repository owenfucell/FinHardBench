#!/usr/bin/env python3
"""
FinHardBench System-Level DSE Driver
SQLite-backed, multi-seed, worker-parallel.

Usage:
  # Setup: populate DB with all (model, seed) combos
  python run_dse.py setup --trials 5 --rounds 5

  # Run: launch N workers that claim & execute experiments
  python run_dse.py run --jobs 4

  # Single model test
  python run_dse.py run --model anthropic/claude-sonnet-4.6 --seed 0

  # Status check
  python run_dse.py status

  # Eval-only (no LLM)
  python run_dse.py eval --config '{"S0_UDP_RX":"wide",...}'
"""

import os, sys, json, time, hashlib, re, argparse, subprocess, random
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor, as_completed
import dse_db

# ---------------------------------------------------------------------------
# Paths & Config
# ---------------------------------------------------------------------------
SYSTEM_DIR = Path(__file__).resolve().parent
BASE_DIR = SYSTEM_DIR.parent
STAGES_DIR = SYSTEM_DIR / "stages"
CACHE_DIR = SYSTEM_DIR / "cache"
RESULTS_DIR = SYSTEM_DIR / "results"

YOSYS = os.environ.get("YOSYS", "yosys")
NEXTPNR = "nextpnr-ecp5"

_extra = "/usr/local/lib"
if _extra not in os.environ.get("LD_LIBRARY_PATH", ""):
    os.environ["LD_LIBRARY_PATH"] = _extra + ":" + os.environ.get("LD_LIBRARY_PATH", "")

PIPELINE_STAGES = ["S0_UDP_RX", "S1_FAST_DEC", "S2_ORDER_BOOK",
                   "S3_STRATEGY", "S4_RISK_CHK", "S5_MATCH"]

# Stage -> config -> (verilog_file, top_module, pipeline_depth)
STAGE_CONFIGS = {
    "S0_UDP_RX": {
        "narrow":  ("s0_udp_rx_w8.v",  "s0_udp_rx", 8),
        "medium":  ("s0_udp_rx_w16.v", "s0_udp_rx", 4),
        "wide":    ("s0_udp_rx_w32.v", "s0_udp_rx", 2),
    },
    "S1_FAST_DEC": {
        "comb":      ("s1_fast_dec_comb.v",      "fast_field_decoder", 1),
        "pipelined": ("s1_fast_dec_pipelined.v",  "fast_field_decoder", 2),
    },
    "S2_ORDER_BOOK": {
        "seq_4":  ("s2_order_book_seq_4.v",  "order_book_side", 1),
        "seq_8":  ("s2_order_book_seq_8.v",  "order_book_side", 1),
        "seq_16": ("s2_order_book_seq_16.v", "order_book_side", 1),
        "par_4":  ("s2_order_book_par_4.v",  "order_book_side", 1),
        "par_8":  ("s2_order_book_par_8.v",  "order_book_side", 1),
        "par_16": ("s2_order_book_par_16.v", "order_book_side", 1),
    },
    "S3_STRATEGY": {
        "ema_lut": ("s3_strategy_ema_lut.v", "ema", 1),
        "ema_dsp": ("s3_strategy_ema_dsp.v", "ema", 1),
        "sma":     ("s3_strategy_sma.v",     "sma", 1),
    },
    "S4_RISK_CHK": {
        "separate": ("s4_risk_chk_separate.v", "pos_limit", 0),
        "fused":    ("s4_risk_chk_fused.v",    "pos_limit", 0),
    },
    "S5_MATCH": {
        "comb": ("s5_match_comb.v", "match_engine", 0),
        "reg":  ("s5_match_reg.v",  "match_engine", 1),
    },
}

MAX_LLM_RETRIES = 3


def run_cmd(cmd, timeout=300):
    try:
        p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           timeout=timeout, env=os.environ)
        return p.returncode, p.stdout.decode("utf-8", errors="replace"), p.stderr.decode("utf-8", errors="replace")
    except subprocess.TimeoutExpired:
        return -1, "", "TIMEOUT"
    except Exception as e:
        return -1, "", str(e)


def eval_stage(stage, config_name):
    """Evaluate a single stage config. Returns dict with fmax_mhz, lc_used, pipeline_depth, ok."""
    cached = dse_db.get_fpga_cache(stage, config_name)
    if cached:
        return cached

    t0 = time.time()
    info = STAGE_CONFIGS.get(stage, {}).get(config_name)
    if not info:
        return {"ok": False, "error": "unknown config", "fmax_mhz": None, "lc_used": 0, "pipeline_depth": 0}

    vfile, top, depth = info
    vpath = str(STAGES_DIR / vfile)
    if not os.path.isfile(vpath):
        return {"ok": False, "error": "file not found: " + vfile, "fmax_mhz": None, "lc_used": 0, "pipeline_depth": depth}

    work = str(CACHE_DIR / "eval_{}_{}".format(stage, config_name))
    os.makedirs(work, exist_ok=True)

    # Yosys synthesis
    json_out = os.path.join(work, "synth.json")
    rc, out, err = run_cmd([YOSYS, "-p",
        "read_verilog -sv {}; synth_ecp5 -top {} -json {}".format(vpath, top, json_out)])
    if rc != 0 or not os.path.isfile(json_out):
        result = {"ok": False, "error": "synth fail", "fmax_mhz": None, "lc_used": 0, "pipeline_depth": depth}
        cache.put(stage, config_name, result)
        return result

    # NextPNR P&R
    cfg_out = os.path.join(work, "design.cfg")
    report_out = os.path.join(work, "report.json")
    rc, out, err = run_cmd([NEXTPNR, "--85k", "--package", "CABGA381",
        "--json", json_out, "--textcfg", cfg_out,
        "--report", report_out, "--detailed-timing-report"])
    log = out + "\n" + err

    ok = "Program finished normally" in log or rc == 0

    # Parse Fmax
    fmax = None
    m = re.search(r'Max frequency for clock.*?:\s*([\d.]+)\s*MHz', log)
    if m:
        fmax = float(m.group(1))

    # Parse LUTs
    lc = 0
    m = re.search(r'TRELLIS_COMB:\s*(\d+)', log)
    if m:
        lc = int(m.group(1))

    # Parse timing from report JSON
    timing = {}
    if os.path.isfile(report_out):
        try:
            with open(report_out) as f:
                rpt = json.load(f)
            for cp in rpt.get("critical_paths", []):
                pf, pt = cp.get("from", ""), cp.get("to", "")
                delay = sum(h.get("delay", 0) for h in cp.get("path", []))
                if "<async>" in pf and "<async>" in pt:
                    timing["async_ns"] = round(delay, 3)
                elif "posedge" in pf and "posedge" in pt and "reg2reg_ns" not in timing:
                    timing["reg2reg_ns"] = round(delay, 3)
                elif "<async>" in pf and "posedge" in pt and "setup_ns" not in timing:
                    timing["setup_ns"] = round(delay, 3)
                elif "posedge" in pf and "<async>" in pt and "clk2out_ns" not in timing:
                    timing["clk2out_ns"] = round(delay, 3)
        except Exception:
            pass

    result = {"ok": ok, "fmax_mhz": fmax, "lc_used": lc,
              "pipeline_depth": depth, "timing": timing}
    dse_db.put_fpga_cache(stage, config_name, result, eval_sec=time.time() - t0)
    return result


def eval_system(choices):
    """Evaluate full system given per-stage choices. Returns system metrics."""
    stage_results = {}
    for stage in PIPELINE_STAGES:
        config = choices.get(stage, list(STAGE_CONFIGS[stage].keys())[0])
        stage_results[stage] = eval_stage(stage, config)

    # System metrics
    fmax_list = []
    total_luts = 0
    total_cycles = 0
    bottleneck = None
    min_fmax = float('inf')

    for stage in PIPELINE_STAGES:
        r = stage_results[stage]
        if not r.get("ok"):
            return {"ok": False, "error": "stage {} failed".format(stage),
                    "stage_results": stage_results}
        fmax = r.get("fmax_mhz")
        if fmax is not None:
            fmax_list.append((stage, fmax))
            if fmax < min_fmax:
                min_fmax = fmax
                bottleneck = stage
        total_luts += r.get("lc_used", 0)
        total_cycles += r.get("pipeline_depth", 0)

    global_fmax = min_fmax if fmax_list else None
    e2e_ns = round(total_cycles * 1000.0 / global_fmax, 2) if global_fmax and global_fmax > 0 else None

    return {
        "ok": True,
        "global_fmax_mhz": round(global_fmax, 2) if global_fmax else None,
        "bottleneck": bottleneck,
        "total_luts": total_luts,
        "e2e_cycles": total_cycles,
        "e2e_latency_ns": e2e_ns,
        "stage_results": {s: {"fmax": r.get("fmax_mhz"), "luts": r.get("lc_used"),
                               "depth": r.get("pipeline_depth"), "ok": r.get("ok")}
                          for s, r in stage_results.items()},
    }


# ---------------------------------------------------------------------------
# Config hashing & deduplication (from RVLLM)
# ---------------------------------------------------------------------------
def config_key(choices):
    """Hashable key for a config combo."""
    return tuple(sorted(choices.items()))


# ---------------------------------------------------------------------------
# LLM API (OpenRouter, with retry logic from RVLLM)
# ---------------------------------------------------------------------------
def call_llm(model_id, messages, api_key, temperature=0.7, max_tokens=2048):
    """Call OpenRouter API. Returns (response_text, usage_dict)."""
    import urllib.request, urllib.error

    body = json.dumps({
        "model": model_id,
        "messages": messages,
        "temperature": temperature,
        "max_tokens": max_tokens,
    }).encode()

    req = urllib.request.Request(
        "https://openrouter.ai/api/v1/chat/completions",
        data=body,
        headers={
            "Authorization": "Bearer " + api_key,
            "Content-Type": "application/json",
            "HTTP-Referer": "https://anonymous.4open.science/r/finhb",
            "X-Title": "FinHardBench",
        })

    try:
        with urllib.request.urlopen(req, timeout=120) as resp:
            data = json.loads(resp.read())
            text = data["choices"][0]["message"]["content"]
            usage = data.get("usage", {})
            return text, usage
    except Exception as e:
        return None, {"error": str(e)}


def call_llm_with_retry(model_id, messages, api_key, retries=MAX_LLM_RETRIES):
    """Call LLM with retry logic. Returns (text, usage) or (None, error)."""
    for attempt in range(retries):
        text, usage = call_llm(model_id, messages, api_key)
        if text is not None:
            return text, usage
        print("    LLM attempt {}/{} failed: {}".format(attempt + 1, retries, usage.get("error", "?")))
        time.sleep(2 ** attempt)  # exponential backoff
    return None, {"error": "all {} retries failed".format(retries)}


# ---------------------------------------------------------------------------
# Context building (adapted from RVLLM's 6-block context)
# ---------------------------------------------------------------------------
def build_system_prompt():
    """Static system prompt describing the pipeline and task."""
    stage_desc = []
    for stage in PIPELINE_STAGES:
        configs = STAGE_CONFIGS[stage]
        opts = ", ".join(configs.keys())
        stage_desc.append("  {}: options=[{}]".format(stage, opts))

    return """You are a hardware architect optimizing a 6-stage financial FPGA trading pipeline.

Pipeline: UDP_RX → FAST_DEC → ORDER_BOOK → STRATEGY → RISK_CHK → MATCH_ENGINE

Available configurations per stage:
{}

System metrics:
- Global Fmax = min(all stage Fmax) — slowest stage is the bottleneck
- E2E latency = sum(pipeline_depths) / global_Fmax (in nanoseconds)
- Total LUTs = sum(all stage LUTs)

Your goal: MINIMIZE end-to-end latency while keeping total LUTs under 5000.

When asked, respond with ONLY a JSON object mapping each stage to your chosen config.
Example: {{"S0_UDP_RX": "wide", "S1_FAST_DEC": "pipelined", "S2_ORDER_BOOK": "par_8", "S3_STRATEGY": "ema_lut", "S4_RISK_CHK": "separate", "S5_MATCH": "reg"}}""".format("\n".join(stage_desc))


def build_context(history, tried_keys):
    """Build context blocks from trial history (RVLLM-style)."""
    blocks = []

    if not history:
        blocks.append("This is Round 1. No prior results. Make your initial choice based on your understanding of the tradeoffs.")
        return "\n\n".join(blocks)

    # Block 1: Best result so far
    valid = [h for h in history if h["metrics"].get("ok") and h["metrics"].get("e2e_latency_ns")]
    if valid:
        best = min(valid, key=lambda h: h["metrics"]["e2e_latency_ns"])
        blocks.append("BEST SO FAR (Round {}): E2E={:.2f}ns, Fmax={:.1f}MHz, LUTs={}, config={}".format(
            best["round"], best["metrics"]["e2e_latency_ns"],
            best["metrics"]["global_fmax_mhz"], best["metrics"]["total_luts"],
            json.dumps(best["choices"])))

    # Block 2: Most recent result
    last = history[-1]
    m = last["metrics"]
    blocks.append("LAST RESULT (Round {}): E2E={}ns, Fmax={}MHz, LUTs={}, bottleneck={}".format(
        last["round"],
        m.get("e2e_latency_ns", "FAIL"), m.get("global_fmax_mhz", "?"),
        m.get("total_luts", "?"), m.get("bottleneck", "?")))

    # Block 3: Per-stage breakdown of last result
    sr = m.get("stage_results", {})
    lines = []
    for stage in PIPELINE_STAGES:
        r = sr.get(stage, {})
        lines.append("  {} [{}]: Fmax={}MHz, LUTs={}, depth={}".format(
            stage, last["choices"].get(stage, "?"),
            r.get("fmax", "?"), r.get("luts", "?"), r.get("depth", "?")))
    blocks.append("PER-STAGE BREAKDOWN:\n" + "\n".join(lines))

    # Block 4: Full history summary
    hist_lines = []
    for h in history:
        hm = h["metrics"]
        hist_lines.append("  R{}: E2E={}ns Fmax={}MHz LUTs={} cfg={}".format(
            h["round"], hm.get("e2e_latency_ns", "FAIL"),
            hm.get("global_fmax_mhz", "?"), hm.get("total_luts", "?"),
            json.dumps(h["choices"])))
    blocks.append("FULL HISTORY:\n" + "\n".join(hist_lines))

    # Block 5: Tried configs count
    blocks.append("CONFIGS TRIED: {}/432 total. Avoid repeating previous configs.".format(len(tried_keys)))

    # Block 6: Instruction
    blocks.append("Based on the bottleneck analysis, choose a NEW configuration to improve E2E latency. Output ONLY the JSON object.")

    return "\n\n".join(blocks)


def parse_config_response(text):
    """Extract config JSON from LLM response."""
    if not text:
        return None
    # Try to find JSON block
    m = re.search(r'\{[^{}]+\}', text, re.DOTALL)
    if not m:
        return None
    try:
        cfg = json.loads(m.group())
    except json.JSONDecodeError:
        return None

    # Validate
    valid = {}
    for stage in PIPELINE_STAGES:
        val = cfg.get(stage)
        if val and val in STAGE_CONFIGS.get(stage, {}):
            valid[stage] = val
        else:
            # Use default if invalid
            valid[stage] = list(STAGE_CONFIGS[stage].keys())[0]
    return valid


def random_config():
    """Generate a random valid config."""
    import random
    return {stage: random.choice(list(configs.keys()))
            for stage, configs in STAGE_CONFIGS.items()}


# ---------------------------------------------------------------------------
# Main DSE loop
# ---------------------------------------------------------------------------
def run_dse(model_id, seed, api_key, n_rounds=5):
    """Run one DSE experiment (model × seed). Resumable via SQLite."""
    system_prompt = build_system_prompt()

    # Check how many rounds already done (for resume)
    done = dse_db.get_round_count(model_id, seed)
    history = dse_db.get_rounds(model_id, seed)
    tried_keys = dse_db.get_tried_configs(model_id, seed)

    print("\n" + "=" * 60)
    print("DSE | Model: {} | Seed: {} | Rounds: {}/{} (resume from {})".format(
        model_id, seed, n_rounds, n_rounds, done))
    print("=" * 60)

    # Set random seed for fallback config generation
    random.seed(seed * 1000 + done)

    for rnd in range(done + 1, n_rounds + 1):
        print("\n--- Round {}/{} ---".format(rnd, n_rounds))

        # Build context from DB history
        context = build_context(history, tried_keys)

        # Call LLM
        messages = [
            {"role": "system", "content": system_prompt},
            {"role": "user", "content": context},
        ]
        text, usage = call_llm_with_retry(model_id, messages, api_key)

        # Parse response
        choices = parse_config_response(text) if text else None

        if choices is None:
            print("  LLM parse failed, using random config")
            choices = random_config()

        # Dedup check
        ck = config_key(choices)
        ck_str = "|".join("{}={}".format(k, v) for k, v in sorted(choices.items()))
        if ck_str in tried_keys:
            print("  WARNING: duplicate config, using random")
            for _ in range(100):
                choices = random_config()
                ck_str = "|".join("{}={}".format(k, v) for k, v in sorted(choices.items()))
                if ck_str not in tried_keys:
                    break

        tried_keys.add(ck_str)
        print("  Config: {}".format(json.dumps(choices)))

        # Evaluate system
        metrics = eval_system(choices)
        print("  Result: E2E={}ns, Fmax={}MHz, LUTs={}, bottleneck={}".format(
            metrics.get("e2e_latency_ns", "FAIL"),
            metrics.get("global_fmax_mhz", "?"),
            metrics.get("total_luts", "?"),
            metrics.get("bottleneck", "?")))

        # Save to DB
        dse_db.save_round(model_id, seed, rnd, choices, metrics, text, usage)

        # Update in-memory history for next round's context
        history.append({
            "round": rnd,
            "choices": choices,
            "metrics": metrics,
        })

    dse_db.finish_experiment(model_id, seed)
    return history


# ---------------------------------------------------------------------------
# Worker loop (claims experiments from DB)
# ---------------------------------------------------------------------------
def worker_loop(api_key, n_rounds=5):
    """Worker that keeps claiming and running pending experiments."""
    while True:
        job = dse_db.claim_experiment()
        if job is None:
            print("No more pending experiments.")
            break
        model_id, seed = job
        print("\nWorker claimed: {} seed={}".format(model_id, seed))
        try:
            run_dse(model_id, seed, api_key, n_rounds=n_rounds)
        except Exception as e:
            print("ERROR in {} seed={}: {}".format(model_id, seed, e))
            dse_db.finish_experiment(model_id, seed, status="error")


def setup_experiments(n_trials=5, n_rounds=5):
    """Populate DB with all (model, seed) experiments."""
    dse_db.init_db()
    with open(str(SYSTEM_DIR / "models.json")) as f:
        models = json.load(f)["models"]

    count = 0
    for m in models:
        for seed in range(n_trials):
            dse_db.create_experiment(m["id"], m["tag"], seed, n_rounds)
            count += 1
    print("Created {} experiments ({} models × {} seeds)".format(
        count, len(models), n_trials))
    return count


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------
def main():
    parser = argparse.ArgumentParser(description="FinHardBench System DSE")
    sub = parser.add_subparsers(dest="cmd")

    # Setup: populate DB
    p_setup = sub.add_parser("setup", help="Create experiments in DB")
    p_setup.add_argument("--trials", type=int, default=5, help="Seeds per model")
    p_setup.add_argument("--rounds", type=int, default=5, help="Rounds per trial")

    # Run: launch workers
    p_run = sub.add_parser("run", help="Run experiments (worker mode)")
    p_run.add_argument("--jobs", type=int, default=1, help="Parallel workers")
    p_run.add_argument("--rounds", type=int, default=5)
    p_run.add_argument("--model", type=str, help="Run single model only")
    p_run.add_argument("--seed", type=int, default=None, help="Run single seed only")
    p_run.add_argument("--api-key", type=str, default=None)

    # Status
    sub.add_parser("status", help="Show experiment status")

    # Eval-only
    p_eval = sub.add_parser("eval", help="Evaluate a config (no LLM)")
    p_eval.add_argument("--config", type=str, required=True)

    args = parser.parse_args()
    api_key = getattr(args, "api_key", None) or os.environ.get("OPENROUTER_API_KEY", "")

    if args.cmd == "setup":
        setup_experiments(n_trials=args.trials, n_rounds=args.rounds)

    elif args.cmd == "run":
        dse_db.init_db()
        if args.model and args.seed is not None:
            # Single experiment
            dse_db.create_experiment(args.model, args.model.split("/")[-1], args.seed, args.rounds)
            run_dse(args.model, args.seed, api_key, n_rounds=args.rounds)
        elif args.jobs > 1:
            # Parallel workers
            with ThreadPoolExecutor(max_workers=args.jobs) as pool:
                futures = [pool.submit(worker_loop, api_key, args.rounds)
                           for _ in range(args.jobs)]
                for f in as_completed(futures):
                    try:
                        f.result()
                    except Exception as e:
                        print("Worker error: {}".format(e))
        else:
            worker_loop(api_key, n_rounds=args.rounds)

    elif args.cmd == "status":
        dse_db.init_db()
        exps = dse_db.get_experiment_status()
        print("{:<45} {:>4} {:>10} {:>6}".format("model", "seed", "status", "rounds"))
        print("-" * 70)
        for e in exps:
            n_done = dse_db.get_round_count(e["model_id"], e["seed"])
            print("{:<45} {:>4} {:>10} {}/{}".format(
                e["model_id"], e["seed"], e["status"], n_done, e["n_rounds"]))

    elif args.cmd == "eval":
        dse_db.init_db()
        choices = json.loads(args.config)
        metrics = eval_system(choices)
        print(json.dumps(metrics, indent=2))

    else:
        parser.print_help()


if __name__ == "__main__":
    main()
