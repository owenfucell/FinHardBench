#!/usr/bin/env python3
"""
Experiment 1: Single-module code generation.
LLM reads design_description.txt → generates Verilog → eval_pipeline evaluates.

Usage:
  python run_gen.py setup --trials 3
  python run_gen.py run --jobs 10
  python run_gen.py status
"""

import os, sys, json, time, re, argparse, subprocess, sqlite3
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor, as_completed

BASE_DIR = Path(__file__).resolve().parent.parent
BENCH_DIR = BASE_DIR / "bench"
SCRIPTS_DIR = BASE_DIR / "scripts"
DB_PATH = str(SCRIPTS_DIR / "gen_exp.db")

YOSYS = os.environ.get("YOSYS", "yosys")
NEXTPNR = "nextpnr-ecp5"
IVERILOG = "iverilog"
VVP = "vvp"

_extra = "/usr/local/lib"
if _extra not in os.environ.get("LD_LIBRARY_PATH", ""):
    os.environ["LD_LIBRARY_PATH"] = _extra + ":" + os.environ.get("LD_LIBRARY_PATH", "")

MODELS = [
    ("anthropic/claude-sonnet-4.6", "claude-4.6"),
    ("openai/gpt-5.4", "gpt-5.4"),
    ("google/gemini-3.1-flash-lite-preview", "gemini-3.1"),
    ("deepseek/deepseek-v3.2", "deepseek-v3.2"),
    ("minimax/minimax-m2.7", "minimax-m2.7"),
    ("mistralai/mistral-large-2512", "mistral-large"),
]

# Get all task IDs
TASKS = sorted([d.name for d in BENCH_DIR.iterdir()
                if d.is_dir() and (d / "design_description.txt").exists()])


# ---------------------------------------------------------------------------
# DB
# ---------------------------------------------------------------------------
def init_db():
    conn = sqlite3.connect(DB_PATH, timeout=30)
    conn.execute("PRAGMA journal_mode=WAL")
    conn.execute("PRAGMA busy_timeout=10000")
    conn.executescript("""
        CREATE TABLE IF NOT EXISTS jobs (
            model_id    TEXT NOT NULL,
            model_tag   TEXT,
            task_id     TEXT NOT NULL,
            trial       INTEGER NOT NULL,
            status      TEXT NOT NULL DEFAULT 'pending',
            generated_code TEXT,
            llm_response TEXT,
            syntax_ok   INTEGER,
            sim_pass    INTEGER,
            synth_ok    INTEGER,
            fpga_ok     INTEGER,
            fmax_mhz    REAL,
            lc_used     INTEGER,
            reg2reg_ns  REAL,
            input_setup_ns REAL,
            clk_to_output_ns REAL,
            async_path_ns REAL,
            sim_output  TEXT,
            error       TEXT,
            gen_sec     REAL,
            eval_sec    REAL,
            created_at  REAL,
            PRIMARY KEY (model_id, task_id, trial)
        );
    """)
    conn.commit()
    conn.close()


def claim_job():
    conn = sqlite3.connect(DB_PATH, timeout=30)
    conn.execute("PRAGMA busy_timeout=10000")
    row = conn.execute(
        "SELECT model_id, model_tag, task_id, trial FROM jobs WHERE status='pending' LIMIT 1"
    ).fetchone()
    if row is None:
        conn.close()
        return None
    model_id, model_tag, task_id, trial = row
    conn.execute(
        "UPDATE jobs SET status='running', created_at=? WHERE model_id=? AND task_id=? AND trial=?",
        (time.time(), model_id, task_id, trial))
    conn.commit()
    conn.close()
    return model_id, model_tag, task_id, trial


def save_result(model_id, task_id, trial, result):
    conn = sqlite3.connect(DB_PATH, timeout=30)
    conn.execute("PRAGMA busy_timeout=10000")
    conn.execute("""
        UPDATE jobs SET
            status=?, generated_code=?, llm_response=?,
            syntax_ok=?, sim_pass=?, synth_ok=?, fpga_ok=?,
            fmax_mhz=?, lc_used=?, reg2reg_ns=?, input_setup_ns=?,
            clk_to_output_ns=?, async_path_ns=?, sim_output=?, error=?,
            gen_sec=?, eval_sec=?
        WHERE model_id=? AND task_id=? AND trial=?
    """, (
        result.get("status", "done"),
        result.get("generated_code", "")[:50000],
        result.get("llm_response", "")[:5000],
        result.get("syntax_ok"), result.get("sim_pass"),
        result.get("synth_ok"), result.get("fpga_ok"),
        result.get("fmax_mhz"), result.get("lc_used"),
        result.get("reg2reg_ns"), result.get("input_setup_ns"),
        result.get("clk_to_output_ns"), result.get("async_path_ns"),
        result.get("sim_output", "")[:2000], result.get("error", ""),
        result.get("gen_sec"), result.get("eval_sec"),
        model_id, task_id, trial,
    ))
    conn.commit()
    conn.close()


# ---------------------------------------------------------------------------
# LLM call
# ---------------------------------------------------------------------------
def call_llm(model_id, prompt, api_key, max_retries=3):
    import urllib.request
    for attempt in range(max_retries):
        try:
            body = json.dumps({
                "model": model_id,
                "messages": [
                    {"role": "system", "content": "You are an expert hardware designer. Generate synthesizable Verilog code. Output ONLY the complete Verilog module wrapped in ```verilog fences. No explanations."},
                    {"role": "user", "content": prompt},
                ],
                "temperature": 0.7,
                "max_tokens": 4096,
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
            with urllib.request.urlopen(req, timeout=120) as resp:
                data = json.loads(resp.read())
                return data["choices"][0]["message"]["content"]
        except Exception as e:
            if attempt < max_retries - 1:
                time.sleep(2 ** attempt)
            else:
                return None


def extract_verilog(response):
    if not response:
        return None
    m = re.search(r'```(?:verilog|v|systemverilog)?\s*\n(.*?)```', response, re.DOTALL)
    if m:
        return m.group(1).strip()
    if "module " in response and "endmodule" in response:
        start = response.index("module ")
        end = response.rindex("endmodule") + len("endmodule")
        return response[start:end].strip()
    return None


# ---------------------------------------------------------------------------
# Eval pipeline (inline, per-task)
# ---------------------------------------------------------------------------
def run_cmd(cmd, timeout=120):
    try:
        p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                           timeout=timeout, env=os.environ)
        return p.returncode, p.stdout.decode("utf-8", errors="replace"), p.stderr.decode("utf-8", errors="replace")
    except subprocess.TimeoutExpired:
        return -1, "", "TIMEOUT"
    except Exception as e:
        return -1, "", str(e)


def evaluate_code(verilog_code, task_id):
    """Full 4-stage eval. Returns result dict."""
    import tempfile
    result = {"syntax_ok": False, "sim_pass": False, "synth_ok": False, "fpga_ok": False}

    task_dir = BENCH_DIR / task_id
    tb_path = str(task_dir / "testbench.v")

    # Extract top module
    m = re.search(r'module\s+(\w+)\s*[#(]', verilog_code)
    if not m:
        result["error"] = "no module found"
        return result
    top = m.group(1)

    work = tempfile.mkdtemp(prefix="gen_{}_".format(task_id))
    design_path = os.path.join(work, "{}.v".format(top))
    with open(design_path, "w") as f:
        f.write(verilog_code)

    # Stage 1: Syntax
    rc, out, err = run_cmd([IVERILOG, "-g2012", "-t", "null", design_path])
    result["syntax_ok"] = (rc == 0)
    if not result["syntax_ok"]:
        result["error"] = "syntax: " + err[:300]
        return result

    # Stage 2: Simulation
    if os.path.isfile(tb_path):
        vvp_path = os.path.join(work, "tb.vvp")
        rc, out, err = run_cmd([IVERILOG, "-g2012", "-o", vvp_path, design_path, tb_path])
        if rc == 0:
            rc, out, err = run_cmd([VVP, vvp_path], timeout=30)
            sim_out = out + "\n" + err
            result["sim_pass"] = "ALL TESTS PASSED" in sim_out
            result["sim_output"] = sim_out[:1000]
        else:
            result["sim_output"] = "compile fail: " + err[:300]

    # Stage 3: Synthesis
    json_path = os.path.join(work, "synth.json")
    rc, out, err = run_cmd([YOSYS, "-p",
        "read_verilog -sv {}; synth_ecp5 -top {} -json {}".format(design_path, top, json_path)])
    result["synth_ok"] = (rc == 0 and os.path.isfile(json_path))
    if not result["synth_ok"]:
        return result

    # Stage 4: FPGA P&R
    cfg_path = os.path.join(work, "design.cfg")
    report_path = os.path.join(work, "report.json")
    rc, out, err = run_cmd([NEXTPNR, "--85k", "--package", "CABGA381",
        "--json", json_path, "--textcfg", cfg_path,
        "--report", report_path, "--detailed-timing-report"], timeout=300)
    log = out + "\n" + err
    result["fpga_ok"] = "Program finished normally" in log or rc == 0

    # Parse Fmax
    fm = re.search(r'Max frequency for clock.*?:\s*([\d.]+)\s*MHz', log)
    if fm:
        result["fmax_mhz"] = float(fm.group(1))

    # Parse LUTs
    lm = re.search(r'TRELLIS_COMB:\s*(\d+)', log)
    if lm:
        result["lc_used"] = int(lm.group(1))

    # Parse timing report
    if os.path.isfile(report_path):
        try:
            with open(report_path) as f:
                rpt = json.load(f)
            for cp in rpt.get("critical_paths", []):
                pf, pt = cp.get("from", ""), cp.get("to", "")
                delay = sum(h.get("delay", 0) for h in cp.get("path", []))
                if "posedge" in pf and "posedge" in pt and "reg2reg_ns" not in result:
                    result["reg2reg_ns"] = round(delay, 3)
                elif "<async>" in pf and "posedge" in pt and "input_setup_ns" not in result:
                    result["input_setup_ns"] = round(delay, 3)
                elif "posedge" in pf and "<async>" in pt and "clk_to_output_ns" not in result:
                    result["clk_to_output_ns"] = round(delay, 3)
                elif "<async>" in pf and "<async>" in pt and "async_path_ns" not in result:
                    result["async_path_ns"] = round(delay, 3)
        except Exception:
            pass

    return result


# ---------------------------------------------------------------------------
# Worker
# ---------------------------------------------------------------------------
def process_one(api_key):
    """Claim one job, generate code, evaluate, save."""
    job = claim_job()
    if job is None:
        return None
    model_id, model_tag, task_id, trial = job

    # Read spec
    spec_path = BENCH_DIR / task_id / "design_description.txt"
    with open(str(spec_path)) as f:
        spec = f.read()

    prompt = "Implement the following hardware design in Verilog:\n\n" + spec

    # Generate
    t0 = time.time()
    response = call_llm(model_id, prompt, api_key)
    gen_sec = time.time() - t0

    code = extract_verilog(response) if response else None

    if not code:
        save_result(model_id, task_id, trial, {
            "status": "done", "error": "no code generated",
            "llm_response": (response or "")[:2000], "gen_sec": gen_sec,
        })
        print("  {:<15} {:<20} t={}: NO CODE".format(model_tag, task_id, trial))
        return True

    # Evaluate
    t1 = time.time()
    result = evaluate_code(code, task_id)
    eval_sec = time.time() - t1

    result["status"] = "done"
    result["generated_code"] = code
    result["llm_response"] = (response or "")[:2000]
    result["gen_sec"] = gen_sec
    result["eval_sec"] = eval_sec

    save_result(model_id, task_id, trial, result)

    syn = "✓" if result["syntax_ok"] else "✗"
    sim = "✓" if result["sim_pass"] else "✗"
    fpga = "✓" if result["fpga_ok"] else "✗"
    fmax = "{:.0f}MHz".format(result["fmax_mhz"]) if result.get("fmax_mhz") else "-"

    print("  {:<15} {:<20} t={}: syn={} sim={} fpga={} fmax={}".format(
        model_tag, task_id, trial, syn, sim, fpga, fmax))
    return True


def worker_loop(api_key):
    while process_one(api_key) is not None:
        pass


# ---------------------------------------------------------------------------
# Setup & Status
# ---------------------------------------------------------------------------
def setup(n_trials=3):
    init_db()
    conn = sqlite3.connect(DB_PATH, timeout=30)
    count = 0
    for model_id, model_tag in MODELS:
        for task_id in TASKS:
            for trial in range(n_trials):
                conn.execute("""
                    INSERT OR IGNORE INTO jobs (model_id, model_tag, task_id, trial, status)
                    VALUES (?, ?, ?, ?, 'pending')
                """, (model_id, model_tag, task_id, trial))
                count += 1
    conn.commit()
    conn.close()
    print("Created {} jobs ({} models × {} tasks × {} trials)".format(
        count, len(MODELS), len(TASKS), n_trials))


def status():
    init_db()
    conn = sqlite3.connect(DB_PATH)
    conn.row_factory = sqlite3.Row

    # Per-model summary
    rows = conn.execute("""
        SELECT model_tag,
               COUNT(*) as total,
               SUM(CASE WHEN status='done' THEN 1 ELSE 0 END) as done,
               SUM(CASE WHEN syntax_ok=1 THEN 1 ELSE 0 END) as syn_ok,
               SUM(CASE WHEN sim_pass=1 THEN 1 ELSE 0 END) as sim_ok,
               SUM(CASE WHEN synth_ok=1 THEN 1 ELSE 0 END) as synth_ok,
               SUM(CASE WHEN fpga_ok=1 THEN 1 ELSE 0 END) as fpga_ok,
               AVG(fmax_mhz) as avg_fmax,
               AVG(lc_used) as avg_luts
        FROM jobs GROUP BY model_tag ORDER BY model_tag
    """).fetchall()

    print("{:<18} {:>6} {:>6} {:>6} {:>6} {:>6} {:>6} {:>10} {:>8}".format(
        "Model", "Total", "Done", "Syn%", "Sim%", "Synth%", "FPGA%", "AvgFmax", "AvgLUT"))
    print("-" * 85)
    for r in rows:
        done = r["done"] or 0
        print("{:<18} {:>6} {:>6} {:>5.0f}% {:>5.0f}% {:>5.0f}% {:>5.0f}% {:>9} {:>8}".format(
            r["model_tag"], r["total"], done,
            100*(r["syn_ok"] or 0)/max(done,1),
            100*(r["sim_ok"] or 0)/max(done,1),
            100*(r["synth_ok"] or 0)/max(done,1),
            100*(r["fpga_ok"] or 0)/max(done,1),
            "{:.1f}".format(r["avg_fmax"]) if r["avg_fmax"] else "-",
            "{:.0f}".format(r["avg_luts"]) if r["avg_luts"] else "-",
        ))

    # Overall
    total = conn.execute("SELECT COUNT(*) FROM jobs").fetchone()[0]
    done = conn.execute("SELECT COUNT(*) FROM jobs WHERE status='done'").fetchone()[0]
    pending = conn.execute("SELECT COUNT(*) FROM jobs WHERE status='pending'").fetchone()[0]
    running = conn.execute("SELECT COUNT(*) FROM jobs WHERE status='running'").fetchone()[0]
    print("\nTotal: {} | Done: {} | Running: {} | Pending: {}".format(total, done, running, pending))
    conn.close()


# ---------------------------------------------------------------------------
# CLI
# ---------------------------------------------------------------------------
def main():
    parser = argparse.ArgumentParser(description="FinHardBench Exp1: Code Generation")
    sub = parser.add_subparsers(dest="cmd")

    p_setup = sub.add_parser("setup")
    p_setup.add_argument("--trials", type=int, default=3)

    p_run = sub.add_parser("run")
    p_run.add_argument("--jobs", type=int, default=1)
    p_run.add_argument("--api-key", type=str, default=None)

    sub.add_parser("status")

    args = parser.parse_args()
    api_key = getattr(args, "api_key", None) or os.environ.get("OPENROUTER_API_KEY", "")

    if args.cmd == "setup":
        setup(n_trials=args.trials)
    elif args.cmd == "run":
        init_db()
        if args.jobs > 1:
            with ThreadPoolExecutor(max_workers=args.jobs) as pool:
                futures = [pool.submit(worker_loop, api_key) for _ in range(args.jobs)]
                for f in as_completed(futures):
                    try:
                        f.result()
                    except Exception as e:
                        print("Worker error: {}".format(e))
        else:
            worker_loop(api_key)
    elif args.cmd == "status":
        status()
    else:
        parser.print_help()


if __name__ == "__main__":
    main()
