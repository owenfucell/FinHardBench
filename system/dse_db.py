"""
SQLite-based experiment database for FinHardBench DSE.

Tables:
  fpga_cache   — (stage, config) → FPGA P&R results (shared across all runs)
  experiments  — (model, seed) → experiment metadata & status
  rounds       — per-round results (choices, metrics, LLM response)

Thread-safe: uses WAL mode + per-call connections.
"""

import sqlite3
import json
import os
import time
from pathlib import Path

DEFAULT_DB_PATH = str(Path(__file__).resolve().parent / "dse.db")


def _connect(db_path=None):
    db_path = db_path or DEFAULT_DB_PATH
    conn = sqlite3.connect(db_path, timeout=30)
    conn.execute("PRAGMA journal_mode=WAL")
    conn.execute("PRAGMA busy_timeout=10000")
    conn.row_factory = sqlite3.Row
    return conn


def init_db(db_path=None):
    """Create tables if they don't exist."""
    conn = _connect(db_path)
    conn.executescript("""
        CREATE TABLE IF NOT EXISTS fpga_cache (
            stage       TEXT NOT NULL,
            config      TEXT NOT NULL,
            ok          INTEGER,
            fmax_mhz    REAL,
            lc_used     INTEGER,
            pipeline_depth INTEGER,
            timing_json TEXT,
            error       TEXT,
            eval_sec    REAL,
            created_at  REAL,
            PRIMARY KEY (stage, config)
        );

        CREATE TABLE IF NOT EXISTS experiments (
            model_id    TEXT NOT NULL,
            model_tag   TEXT,
            seed        INTEGER NOT NULL,
            n_rounds    INTEGER NOT NULL DEFAULT 5,
            status      TEXT NOT NULL DEFAULT 'pending',
            started_at  REAL,
            finished_at REAL,
            PRIMARY KEY (model_id, seed)
        );

        CREATE TABLE IF NOT EXISTS rounds (
            model_id    TEXT NOT NULL,
            seed        INTEGER NOT NULL,
            round_num   INTEGER NOT NULL,
            choices_json TEXT,
            metrics_json TEXT,
            llm_response TEXT,
            usage_json   TEXT,
            config_key   TEXT,
            e2e_latency_ns REAL,
            global_fmax_mhz REAL,
            total_luts   INTEGER,
            bottleneck   TEXT,
            created_at   REAL,
            PRIMARY KEY (model_id, seed, round_num)
        );
    """)
    conn.commit()
    conn.close()


# ---------------------------------------------------------------------------
# FPGA cache operations
# ---------------------------------------------------------------------------
def get_fpga_cache(stage, config, db_path=None):
    """Get cached FPGA result. Returns dict or None."""
    conn = _connect(db_path)
    row = conn.execute(
        "SELECT * FROM fpga_cache WHERE stage=? AND config=?",
        (stage, config)).fetchone()
    conn.close()
    if row is None:
        return None
    return {
        "ok": bool(row["ok"]),
        "fmax_mhz": row["fmax_mhz"],
        "lc_used": row["lc_used"],
        "pipeline_depth": row["pipeline_depth"],
        "timing": json.loads(row["timing_json"]) if row["timing_json"] else {},
        "error": row["error"],
    }


def put_fpga_cache(stage, config, result, eval_sec=0, db_path=None):
    """Store FPGA result in cache."""
    conn = _connect(db_path)
    conn.execute("""
        INSERT OR REPLACE INTO fpga_cache
        (stage, config, ok, fmax_mhz, lc_used, pipeline_depth, timing_json, error, eval_sec, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    """, (
        stage, config,
        int(result.get("ok", False)),
        result.get("fmax_mhz"),
        result.get("lc_used", 0),
        result.get("pipeline_depth", 0),
        json.dumps(result.get("timing", {})),
        result.get("error", ""),
        eval_sec,
        time.time(),
    ))
    conn.commit()
    conn.close()


# ---------------------------------------------------------------------------
# Experiment operations
# ---------------------------------------------------------------------------
def create_experiment(model_id, model_tag, seed, n_rounds=5, db_path=None):
    """Create or reset an experiment entry."""
    conn = _connect(db_path)
    conn.execute("""
        INSERT OR REPLACE INTO experiments
        (model_id, model_tag, seed, n_rounds, status, started_at)
        VALUES (?, ?, ?, ?, 'pending', ?)
    """, (model_id, model_tag, seed, n_rounds, time.time()))
    conn.commit()
    conn.close()


def claim_experiment(db_path=None):
    """Atomically claim the next pending experiment. Returns (model_id, seed) or None."""
    conn = _connect(db_path)
    row = conn.execute(
        "SELECT model_id, seed FROM experiments WHERE status='pending' LIMIT 1"
    ).fetchone()
    if row is None:
        conn.close()
        return None
    model_id, seed = row["model_id"], row["seed"]
    conn.execute(
        "UPDATE experiments SET status='running', started_at=? WHERE model_id=? AND seed=?",
        (time.time(), model_id, seed))
    conn.commit()
    conn.close()
    return model_id, seed


def finish_experiment(model_id, seed, status="done", db_path=None):
    """Mark experiment as finished."""
    conn = _connect(db_path)
    conn.execute(
        "UPDATE experiments SET status=?, finished_at=? WHERE model_id=? AND seed=?",
        (status, time.time(), model_id, seed))
    conn.commit()
    conn.close()


def get_experiment_status(db_path=None):
    """Get status summary of all experiments."""
    conn = _connect(db_path)
    rows = conn.execute(
        "SELECT model_id, model_tag, seed, status, n_rounds FROM experiments ORDER BY model_id, seed"
    ).fetchall()
    conn.close()
    return [dict(r) for r in rows]


# ---------------------------------------------------------------------------
# Round operations
# ---------------------------------------------------------------------------
def get_round_count(model_id, seed, db_path=None):
    """How many rounds completed for this experiment."""
    conn = _connect(db_path)
    row = conn.execute(
        "SELECT COUNT(*) as cnt FROM rounds WHERE model_id=? AND seed=?",
        (model_id, seed)).fetchone()
    conn.close()
    return row["cnt"]


def get_rounds(model_id, seed, db_path=None):
    """Get all completed rounds for an experiment."""
    conn = _connect(db_path)
    rows = conn.execute(
        "SELECT * FROM rounds WHERE model_id=? AND seed=? ORDER BY round_num",
        (model_id, seed)).fetchall()
    conn.close()
    results = []
    for r in rows:
        results.append({
            "round": r["round_num"],
            "choices": json.loads(r["choices_json"]) if r["choices_json"] else {},
            "metrics": json.loads(r["metrics_json"]) if r["metrics_json"] else {},
            "llm_response": r["llm_response"],
            "config_key": r["config_key"],
            "e2e_latency_ns": r["e2e_latency_ns"],
            "global_fmax_mhz": r["global_fmax_mhz"],
            "total_luts": r["total_luts"],
            "bottleneck": r["bottleneck"],
        })
    return results


def save_round(model_id, seed, round_num, choices, metrics, llm_response, usage, db_path=None):
    """Save a completed round."""
    config_key = "|".join("{}={}".format(k, v) for k, v in sorted(choices.items()))
    conn = _connect(db_path)
    conn.execute("""
        INSERT OR REPLACE INTO rounds
        (model_id, seed, round_num, choices_json, metrics_json, llm_response,
         usage_json, config_key, e2e_latency_ns, global_fmax_mhz, total_luts,
         bottleneck, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
    """, (
        model_id, seed, round_num,
        json.dumps(choices),
        json.dumps(metrics),
        llm_response[:2000] if llm_response else None,
        json.dumps(usage) if usage else None,
        config_key,
        metrics.get("e2e_latency_ns"),
        metrics.get("global_fmax_mhz"),
        metrics.get("total_luts"),
        metrics.get("bottleneck"),
        time.time(),
    ))
    conn.commit()
    conn.close()


def get_tried_configs(model_id, seed, db_path=None):
    """Get set of config keys already tried in this experiment."""
    conn = _connect(db_path)
    rows = conn.execute(
        "SELECT config_key FROM rounds WHERE model_id=? AND seed=?",
        (model_id, seed)).fetchall()
    conn.close()
    return set(r["config_key"] for r in rows if r["config_key"])


# ---------------------------------------------------------------------------
# Export
# ---------------------------------------------------------------------------
def export_all_results(db_path=None):
    """Export all round results as a list of dicts for analysis."""
    conn = _connect(db_path)
    rows = conn.execute("""
        SELECT r.*, e.model_tag
        FROM rounds r JOIN experiments e ON r.model_id=e.model_id AND r.seed=e.seed
        ORDER BY r.model_id, r.seed, r.round_num
    """).fetchall()
    conn.close()
    return [dict(r) for r in rows]
