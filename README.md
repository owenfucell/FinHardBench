# FinHardBench

**Can LLMs Generate Latency-Aware Hardware for Financial Computing?**

FinHardBench is a benchmark of 33 financial FPGA tasks, together with three experiments that mirror the real-world financial FPGA iteration cycle: generating new modules from specifications, tuning system-level configurations across a 6-stage trading pipeline, and adapting existing modules to specification changes. Designs are evaluated through a timing-aware flow — syntax check, functional simulation, synthesis, and place-and-route — measuring Fmax, domain-specific critical-path delay, LUT count, and end-to-end latency.

Published as a conference paper at **COLM 2026**.

## Three layers

| Layer | Scale | LLM capability tested |
|---|---|---|
| **Bench** | 33 module-level tasks, 5 task layers | Module generation (spec → Verilog) with post-P&R timing |
| **System** | 6-stage HFT pipeline, 432 configurations | System-level design space exploration from timing feedback |
| **Adapt** | 15 specification changes, 5 categories | Targeted code modification (protocol / strategy / risk / market structure / performance) |

The 33 Bench tasks span five layers of a production tick-to-trade pipeline: financial arithmetic (L1), trading indicators (L2), protocol & hashing (L3), order book & matching (L4), and options & risk (L5).

## Repository layout

```
bench/           33 task directories + task_catalog.csv
  <TASK>/          design_description.txt   natural-language specification
                   golden.v                 golden reference implementation(s)
                   testbench.v              self-checking testbench (ALL TESTS PASSED verdict)
                   critical_io.json         domain-specific critical timing path
                   knobs.json               parameterized design options
scripts/         Experiment 1 (module generation)
  run_gen.py       generation driver (OpenRouter API)
  eval_pipeline.py 4-stage evaluation: iverilog -> sim -> yosys -> nextpnr
  golden_results.csv
system/          Experiments 2 (DSE) and 3 (adaptation)
  experiment_driver.py, run_dse.py, run_adapt.py
  baselines.py     Random / Simulated Annealing / BO (TPE) baselines (library defaults)
  stages/          22 Verilog per-stage variants of the 6-stage pipeline
  pipeline_knobs.json, models.json
  run_vivado.py, vivado_synth.tcl, vivado_results.csv,
  compare_ecp5_vivado.py, cross_toolchain_report.md
                   Vivado / Kintex UltraScale+ cross-toolchain validation
  agent_results/   agentic pilot artifacts (Claude Code / Codex on SMA, VWAP, RSI)
data/            experiment results (SQLite)
  gen_exp.db       594 generation evaluations (6 models x 33 tasks x 3 trials)
  dse.db           DSE rounds incl. 48-round budget extension (6 models x 5 seeds)
  adapt_exp.db     270 adaptation evaluations (6 models x 15 changes x 3 seeds)
```

## Toolchain

All evaluation uses open-source tools for reproducibility:

- [Icarus Verilog](https://github.com/steveicarus/iverilog) 12.0 — simulation
- [Yosys](https://github.com/YosysHQ/yosys) 0.57 — synthesis (`synth_ecp5`)
- [nextpnr-ecp5](https://github.com/YosysHQ/nextpnr) — place-and-route, Lattice ECP5-85K

The cross-toolchain validation additionally used Vivado 2025.2 on Kintex UltraScale+ (`xcku5p-ffvb676-2-e`); ECP5 and Vivado Fmax rank-correlate at ρ = 0.982 on the validated subset (see `system/cross_toolchain_report.md`).

## Quickstart

Measure the golden references, or evaluate generated designs from a CSV (columns: `task_id, generated_code`):

```bash
python3 scripts/eval_pipeline.py --golden-only --jobs 4
python3 scripts/eval_pipeline.py --input-csv my_designs.csv --output-csv eval_results.csv
```

Run module generation, Experiment 1 (models are configured in `system/models.json`):

```bash
export OPENROUTER_API_KEY=...   # never hardcode keys
python3 scripts/run_gen.py setup --trials 3   # create the job table
python3 scripts/run_gen.py run --jobs 4       # generate + evaluate
python3 scripts/run_gen.py status
```

Run system DSE, Experiment 2, with LLMs and classical baselines:

```bash
python3 system/run_dse.py setup --trials 5 --rounds 24
python3 system/run_dse.py run --jobs 4
python3 system/baselines.py --method all --trials 24 --seed 0
```

Run specification adaptation, Experiment 3:

```bash
python3 system/run_adapt.py setup --trials 3 --rounds 3
python3 system/run_adapt.py run --jobs 4
```

LLM calls go through the [OpenRouter](https://openrouter.ai) API; model identifiers and temperature (0.7) are specified in `system/models.json`. All experiment drivers use fixed seeds and cache FPGA results in SQLite, so identical configurations are never re-evaluated.

## Results data

The `data/*.db` SQLite databases contain the full per-design results reported in the paper, including generated code, simulation verdicts, and post-P&R timing. Example:

```bash
sqlite3 data/gen_exp.db "SELECT model_tag, task_id, sim_pass, fmax_mhz FROM jobs LIMIT 5;"
```

## Citation

```bibtex
@inproceedings{fu2026finhardbench,
  title     = {FinHardBench: Can LLMs Generate Latency-Aware Hardware for Financial Computing?},
  author    = {Weimin Fu and Hejia Zhang and Minghao Shao and Zeng Wang and Johann Knechtel and
               Ozgur Sinanoglu and Muhammad Shafique and Ramesh Karri and Xiaolong Guo},
  booktitle = {Conference on Language Modeling (COLM)},
  year      = {2026}
}
```

## License

[BSD-3-Clause](LICENSE)
