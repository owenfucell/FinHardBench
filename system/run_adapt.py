#!/usr/bin/env python3
"""
Experiment 3: Specification Adaptation.
Run all spec changes × all models × multiple seeds.

Usage:
  python run_adapt.py setup --trials 3 --rounds 3
  python run_adapt.py run --jobs 10
  python run_adapt.py status
"""

import os, sys, json, time, sqlite3, argparse
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor, as_completed

SYSTEM_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(SYSTEM_DIR))

from experiment_driver import (
    SPEC_CHANGES, run_adapt_experiment, make_llm_fn,
    BENCH_DIR, SYSTEM_DIR as SYS_DIR
)

DB_PATH = str(SYSTEM_DIR / "adapt_exp.db")

MODELS = [
    ("anthropic/claude-sonnet-4.6", "claude-4.6"),
    ("openai/gpt-5.4", "gpt-5.4"),
    ("google/gemini-3.1-flash-lite-preview", "gemini-3.1"),
    ("deepseek/deepseek-v3.2", "deepseek-v3.2"),
    ("minimax/minimax-m2.7", "minimax-m2.7"),
    ("mistralai/mistral-large-2512", "mistral-large"),
]


def init_db():
    conn = sqlite3.connect(DB_PATH, timeout=30)
    conn.execute("PRAGMA journal_mode=WAL")
    conn.execute("PRAGMA busy_timeout=10000")
    conn.executescript("""
        CREATE TABLE IF NOT EXISTS adapt_jobs (
            model_id    TEXT NOT NULL,
            model_tag   TEXT,
            change_id   TEXT NOT NULL,
            category    TEXT,
            seed        INTEGER NOT NULL,
            n_rounds    INTEGER NOT NULL DEFAULT 3,
            status      TEXT NOT NULL DEFAULT 'pending',
            results_json TEXT,
            final_fmax   REAL,
            final_luts   INTEGER,
            final_sim_pass INTEGER,
            baseline_fmax REAL,
            baseline_luts INTEGER,
            started_at   REAL,
            finished_at  REAL,
            PRIMARY KEY (model_id, change_id, seed)
        );
    """)
    conn.commit()
    conn.close()


def setup(n_trials=3, n_rounds=3):
    init_db()
    conn = sqlite3.connect(DB_PATH, timeout=30)
    count = 0
    for model_id, model_tag in MODELS:
        for sc in SPEC_CHANGES:
            for seed in range(n_trials):
                conn.execute("""
                    INSERT OR IGNORE INTO adapt_jobs
                    (model_id, model_tag, change_id, category, seed, n_rounds, status)
                    VALUES (?, ?, ?, ?, ?, ?, 'pending')
                """, (model_id, model_tag, sc["id"], sc.get("category", ""), seed, n_rounds))
                count += 1
    conn.commit()
    conn.close()
    print("Created {} adapt jobs ({} models × {} changes × {} seeds)".format(
        count, len(MODELS), len(SPEC_CHANGES), n_trials))


def claim_job():
    conn = sqlite3.connect(DB_PATH, timeout=30)
    conn.execute("PRAGMA busy_timeout=10000")
    row = conn.execute(
        "SELECT model_id, model_tag, change_id, seed, n_rounds FROM adapt_jobs WHERE status='pending' LIMIT 1"
    ).fetchone()
    if row is None:
        conn.close()
        return None
    model_id, model_tag, change_id, seed, n_rounds = row
    conn.execute(
        "UPDATE adapt_jobs SET status='running', started_at=? WHERE model_id=? AND change_id=? AND seed=?",
        (time.time(), model_id, change_id, seed))
    conn.commit()
    conn.close()
    return model_id, model_tag, change_id, seed, n_rounds


def save_job(model_id, change_id, seed, history):
    conn = sqlite3.connect(DB_PATH, timeout=30)
    conn.execute("PRAGMA busy_timeout=10000")

    final = history[-1] if history else {}
    final_eval = final.get("eval", {})

    # Get baseline (round 1 = original code)
    baseline = history[0].get("eval", {}) if history else {}

    conn.execute("""
        UPDATE adapt_jobs SET
            status='done', finished_at=?,
            results_json=?,
            final_fmax=?, final_luts=?, final_sim_pass=?,
            baseline_fmax=?, baseline_luts=?
        WHERE model_id=? AND change_id=? AND seed=?
    """, (
        time.time(),
        json.dumps(history)[:50000],
        final_eval.get("fmax_mhz"),
        final_eval.get("lc_used"),
        1 if final_eval.get("sim_pass") else 0,
        baseline.get("fmax_mhz"),
        baseline.get("lc_used"),
        model_id, change_id, seed,
    ))
    conn.commit()
    conn.close()


def run_one(api_key):
    job = claim_job()
    if job is None:
        return None

    model_id, model_tag, change_id, seed, n_rounds = job
    print("\n>>> {} | {} | seed={} <<<".format(model_tag, change_id, seed))

    llm = make_llm_fn(model=model_id, api_key=api_key)

    try:
        history = run_adapt_experiment(llm, change_id, max_rounds=n_rounds, target_fmax=100)
        save_job(model_id, change_id, seed, history or [])
    except Exception as e:
        print("  ERROR: {}".format(e))
        conn = sqlite3.connect(DB_PATH, timeout=30)
        conn.execute(
            "UPDATE adapt_jobs SET status='error', finished_at=? WHERE model_id=? AND change_id=? AND seed=?",
            (time.time(), model_id, change_id, seed))
        conn.commit()
        conn.close()

    return True


def worker_loop(api_key):
    while run_one(api_key) is not None:
        pass


def status():
    init_db()
    conn = sqlite3.connect(DB_PATH)
    conn.row_factory = sqlite3.Row

    # Per-model × category summary
    rows = conn.execute("""
        SELECT model_tag, category,
               COUNT(*) as total,
               SUM(CASE WHEN status='done' THEN 1 ELSE 0 END) as done,
               SUM(CASE WHEN final_sim_pass=1 THEN 1 ELSE 0 END) as sim_pass,
               AVG(final_fmax) as avg_fmax,
               AVG(final_luts) as avg_luts
        FROM adapt_jobs
        GROUP BY model_tag, category
        ORDER BY model_tag, category
    """).fetchall()

    print("{:<18} {:<18} {:>5} {:>5} {:>6} {:>10} {:>8}".format(
        "Model", "Category", "Total", "Done", "Sim%", "AvgFmax", "AvgLUT"))
    print("-" * 75)
    for r in rows:
        done = r["done"] or 0
        sim_pct = 100 * (r["sim_pass"] or 0) / max(done, 1)
        print("{:<18} {:<18} {:>5} {:>5} {:>5.0f}% {:>9} {:>8}".format(
            r["model_tag"], r["category"], r["total"], done, sim_pct,
            "{:.1f}".format(r["avg_fmax"]) if r["avg_fmax"] else "-",
            "{:.0f}".format(r["avg_luts"]) if r["avg_luts"] else "-"))

    total = conn.execute("SELECT COUNT(*) FROM adapt_jobs").fetchone()[0]
    done = conn.execute("SELECT COUNT(*) FROM adapt_jobs WHERE status='done'").fetchone()[0]
    pending = conn.execute("SELECT COUNT(*) FROM adapt_jobs WHERE status='pending'").fetchone()[0]
    running = conn.execute("SELECT COUNT(*) FROM adapt_jobs WHERE status='running'").fetchone()[0]
    print("\nTotal: {} | Done: {} | Running: {} | Pending: {}".format(total, done, running, pending))
    conn.close()


def main():
    parser = argparse.ArgumentParser(description="FinHardBench Exp3: Spec Adaptation")
    sub = parser.add_subparsers(dest="cmd")

    p_setup = sub.add_parser("setup")
    p_setup.add_argument("--trials", type=int, default=3)
    p_setup.add_argument("--rounds", type=int, default=3)

    p_run = sub.add_parser("run")
    p_run.add_argument("--jobs", type=int, default=1)
    p_run.add_argument("--api-key", type=str, default=None)

    sub.add_parser("status")

    args = parser.parse_args()
    api_key = getattr(args, "api_key", None) or os.environ.get("OPENROUTER_API_KEY", "")

    if args.cmd == "setup":
        setup(n_trials=args.trials, n_rounds=args.rounds)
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
