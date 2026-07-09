#!/usr/bin/env python3
"""
DSE Baselines for the 6-stage pipeline configuration space (432 combinations):
Random / Simulated Annealing / Bayesian Optimization (TPE).

Configuration:
  - 24 trials per seed, 5 seeds (independent), to match the LLM budget
  - Random:    numpy default_rng, uniform without replacement
  - SA:        single-knob-flip neighborhood; T0=2.0, Tmin=0.01;
               exponential cooling alpha = (Tmin/T0)^(1/(N-1));
               Metropolis acceptance
  - BO (TPE):  Optuna TPESampler with default settings
               (n_startup_trials=10, n_ei_candidates=24, multivariate=False)
  - No baseline hyperparameters were tuned.

Evaluation uses the cached per-stage P&R metrics from `dse.db.fpga_cache`,
identical to the cache the LLM experiments draw from. No yosys/nextpnr is
invoked.
"""

import argparse
import itertools
import json
import math
import os
import sqlite3
import sys
from pathlib import Path
from typing import Any, Dict, List, Optional, Tuple

import numpy as np

# Search space (kept consistent with run_dse.STAGE_CONFIGS)
PIPELINE_STAGES = ["S0_UDP_RX", "S1_FAST_DEC", "S2_ORDER_BOOK",
                   "S3_STRATEGY", "S4_RISK_CHK", "S5_MATCH"]

STAGE_OPTIONS = {
    "S0_UDP_RX":     ["narrow", "medium", "wide"],
    "S1_FAST_DEC":   ["comb", "pipelined"],
    "S2_ORDER_BOOK": ["seq_4", "seq_8", "seq_16", "par_4", "par_8", "par_16"],
    "S3_STRATEGY":   ["ema_lut", "ema_dsp", "sma"],
    "S4_RISK_CHK":   ["separate", "fused"],
    "S5_MATCH":      ["comb", "reg"],
}

SYSTEM_DIR = Path(__file__).resolve().parent
DSE_DB = str(SYSTEM_DIR / "dse.db")

ALL_CONFIGS: List[Dict[str, str]] = [
    dict(zip(PIPELINE_STAGES, combo))
    for combo in itertools.product(*[STAGE_OPTIONS[s] for s in PIPELINE_STAGES])
]
assert len(ALL_CONFIGS) == 432, "search space size mismatch"


def _cfg_key(cfg: Dict[str, str]) -> Tuple[Tuple[str, str], ...]:
    return tuple(sorted(cfg.items()))


# ---------------------------------------------------------------------------
# Evaluator: pure lookup against fpga_cache
# ---------------------------------------------------------------------------
class CachedEvaluator:
    """Computes system E2E latency by joining per-stage fpga_cache rows."""

    def __init__(self, db_path: str = DSE_DB):
        conn = sqlite3.connect(db_path, timeout=30)
        conn.row_factory = sqlite3.Row
        rows = conn.execute(
            "SELECT stage, config, fmax_mhz, lc_used, pipeline_depth FROM fpga_cache"
        ).fetchall()
        conn.close()

        self._cache: Dict[Tuple[str, str], Dict[str, Any]] = {}
        for r in rows:
            self._cache[(r["stage"], r["config"])] = {
                "fmax_mhz": r["fmax_mhz"],
                "lc_used": r["lc_used"] or 0,
                "pipeline_depth": r["pipeline_depth"] or 0,
            }
        missing = [
            (stage, cfg)
            for stage in PIPELINE_STAGES
            for cfg in STAGE_OPTIONS[stage]
            if (stage, cfg) not in self._cache
        ]
        if missing:
            raise RuntimeError(
                "fpga_cache missing stage configs: {}".format(missing)
            )

    def evaluate(self, choices: Dict[str, str]) -> Dict[str, Any]:
        """Mirror of run_dse.eval_system, but against the cache only."""
        fmax_list: List[Tuple[str, float]] = []
        total_luts = 0
        total_cycles = 0
        for stage in PIPELINE_STAGES:
            r = self._cache[(stage, choices[stage])]
            if r["fmax_mhz"] is not None:
                fmax_list.append((stage, r["fmax_mhz"]))
            total_luts += r["lc_used"]
            total_cycles += r["pipeline_depth"]

        if not fmax_list:
            return {"ok": False, "error": "no Fmax data"}

        bottleneck, global_fmax = min(fmax_list, key=lambda x: x[1])
        e2e_ns = (
            round(total_cycles * 1000.0 / global_fmax, 2)
            if global_fmax > 0 else None
        )
        return {
            "ok": True,
            "global_fmax_mhz": round(global_fmax, 2),
            "bottleneck": bottleneck,
            "total_luts": total_luts,
            "e2e_cycles": total_cycles,
            "e2e_latency_ns": e2e_ns,
        }


# ---------------------------------------------------------------------------
# Method 1: Random — uniform without replacement
# ---------------------------------------------------------------------------
def sample_random(
    n_trials: int, evalr: CachedEvaluator, rng: np.random.Generator,
) -> List[Tuple[Dict[str, str], Dict[str, Any]]]:
    n = min(n_trials, len(ALL_CONFIGS))
    indices = rng.choice(len(ALL_CONFIGS), size=n, replace=False)
    out = []
    for i in indices:
        cfg = ALL_CONFIGS[int(i)]
        out.append((cfg, evalr.evaluate(cfg)))
    return out


# ---------------------------------------------------------------------------
# Method 2: Simulated Annealing — RVLLM defaults
# ---------------------------------------------------------------------------
def sample_sa(
    n_trials: int, evalr: CachedEvaluator, rng: np.random.Generator,
    t_init: float = 2.0, t_min: float = 0.01,
) -> List[Tuple[Dict[str, str], Dict[str, Any]]]:
    evaluated: List[Tuple[Dict[str, str], Dict[str, Any]]] = []
    cache: Dict[tuple, float] = {}

    def evaluate(cfg: Dict[str, str]) -> float:
        key = _cfg_key(cfg)
        if key in cache:
            return cache[key]
        m = evalr.evaluate(cfg)
        score = m["e2e_latency_ns"] if m["ok"] and m["e2e_latency_ns"] else 1e6
        cache[key] = score
        evaluated.append((cfg, m))
        return score

    def neighbor(cfg: Dict[str, str]) -> Dict[str, str]:
        new = dict(cfg)
        dim = int(rng.integers(0, len(PIPELINE_STAGES)))
        stage = PIPELINE_STAGES[dim]
        cur = new[stage]
        others = [v for v in STAGE_OPTIONS[stage] if v != cur]
        new[stage] = others[int(rng.integers(0, len(others)))]
        return new

    current = ALL_CONFIGS[int(rng.integers(0, len(ALL_CONFIGS)))]
    current_score = evaluate(current)
    best_score = current_score

    alpha = (t_min / t_init) ** (1.0 / max(1, n_trials - 1))
    temp = t_init

    for step in range(1, n_trials):
        if len(evaluated) >= n_trials:
            break
        candidate = neighbor(current)
        cand_score = evaluate(candidate)
        delta = cand_score - current_score
        if delta < 0 or rng.random() < math.exp(-delta / max(temp, 1e-10)):
            current = candidate
            current_score = cand_score
        if cand_score < best_score:
            best_score = cand_score
        temp *= alpha

    return evaluated[:n_trials]


# ---------------------------------------------------------------------------
# Method 3: BO (TPE) — Optuna defaults, no tuning
# ---------------------------------------------------------------------------
def sample_tpe(
    n_trials: int, evalr: CachedEvaluator, seed: int,
) -> List[Tuple[Dict[str, str], Dict[str, Any]]]:
    import optuna
    optuna.logging.set_verbosity(optuna.logging.WARNING)

    evaluated: List[Tuple[Dict[str, str], Dict[str, Any]]] = []

    def objective(trial: "optuna.Trial") -> float:
        cfg = {
            stage: trial.suggest_categorical(stage, STAGE_OPTIONS[stage])
            for stage in PIPELINE_STAGES
        }
        m = evalr.evaluate(cfg)
        score = m["e2e_latency_ns"] if m["ok"] and m["e2e_latency_ns"] else 1e6
        evaluated.append((cfg, m))
        return score

    sampler = optuna.samplers.TPESampler(seed=seed)
    study = optuna.create_study(direction="minimize", sampler=sampler)
    study.optimize(objective, n_trials=n_trials, show_progress_bar=False)
    return evaluated[:n_trials]


# ---------------------------------------------------------------------------
# Convenience: run one (method, seed, n_trials) and return rows
# ---------------------------------------------------------------------------
def run_baseline(
    method: str, n_trials: int, seed: int, evalr: CachedEvaluator,
) -> List[Dict[str, Any]]:
    rng = np.random.default_rng(seed)
    if method == "random":
        trials = sample_random(n_trials, evalr, rng)
    elif method == "sa":
        trials = sample_sa(n_trials, evalr, rng)
    elif method == "bo":
        trials = sample_tpe(n_trials, evalr, seed)
    else:
        raise ValueError("unknown method: " + method)

    rows = []
    best = float("inf")
    for rnd_idx, (cfg, m) in enumerate(trials, start=1):
        e2e = m.get("e2e_latency_ns") if m.get("ok") else None
        if e2e and e2e < best:
            best = e2e
        rows.append({
            "round_num": rnd_idx,
            "choices": cfg,
            "metrics": m,
            "best_so_far": best if best < float("inf") else None,
        })
    return rows


# ---------------------------------------------------------------------------
# CLI: smoke-test
# ---------------------------------------------------------------------------
def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--method", choices=["random", "sa", "bo", "all"], default="all")
    ap.add_argument("--trials", type=int, default=24)
    ap.add_argument("--seed", type=int, default=0)
    args = ap.parse_args()

    evalr = CachedEvaluator()
    methods = [args.method] if args.method != "all" else ["random", "sa", "bo"]

    for method in methods:
        rows = run_baseline(method, args.trials, args.seed, evalr)
        finals = [r for r in rows if r["metrics"].get("ok") and r["metrics"].get("e2e_latency_ns")]
        best = min((r["metrics"]["e2e_latency_ns"] for r in finals), default=None)
        first_opt_round = next(
            (r["round_num"] for r in rows
             if r["metrics"].get("e2e_latency_ns") and abs(r["metrics"]["e2e_latency_ns"] - 107.5) < 0.1),
            None,
        )
        print("{:8s} seed={} trials={}: best={:.2f}ns, first 107.5 at R{}, valid={}/{}".format(
            method, args.seed, args.trials,
            best if best is not None else float("nan"),
            first_opt_round if first_opt_round is not None else "—",
            len(finals), len(rows),
        ))


if __name__ == "__main__":
    main()
