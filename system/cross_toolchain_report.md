# ECP5 vs Vivado UltraScale+ Cross-toolchain Validation

Source data: `system/vivado_results.csv` (n=13 designs).
## Per-design Fmax: ECP5 vs Vivado UltraScale+

| Design | Task | Tag | ECP5 Fmax (MHz) | Vivado Fmax (MHz) | Ratio (Viv/ECP5) | LUT (Vivado) |
|---|---|---|---:|---:|---:|---:|
| VWAP_golden | VWAP | golden | 215.94 | 981.35 | 4.54 | 2504 |
| VWAP_gpt54_t2 | VWAP | gpt-5.4 t=2 (uses '/' operator) | 2.95 | 22.11 | 7.49 | 2952 |
| SMA_golden | SMA | golden | 131.77 | 482.63 | 3.66 | 115 |
| EMA_golden | EMA | golden | 76.68 | 383.14 | 5.00 | 33 |
| RSI_golden | RSI | golden | 10.39 | 170.39 | 16.40 | 2776 |
| ORDER_BOOK_SIDE_golden | ORDER_BOOK_SIDE | golden | 33.32 | 217.06 | 6.51 | 1185 |
| RSI_claude46_t1 | RSI | claude-4.6 t=1 (sim fail, routed) | 3.88 | 31.61 | 8.15 | 4708 |
| BS_CALL_PRICE_golden | BS_CALL_PRICE | golden | - | - | - | - |
| BS_CALL_PRICE_gemini_t1 | BS_CALL_PRICE | gemini-3.1 t=1 (sigmoid for N(x)) | 3.29 | - | - | - |
| S2_ORDER_BOOK_seq_4 | DSE-S2 | seq_4 (the DSE-optimal choice) | 46.52 | 231.75 | 4.98 | 649 |
| S2_ORDER_BOOK_par_8 | DSE-S2 | par_8 (LLMs tend to pick this initially) | 34.73 | 215.70 | 6.21 | 1219 |
| S1_FAST_DEC_comb | DSE-S1 | comb (the DSE-optimal choice) | 713.78 | 1222.49 | 1.71 | 32 |
| S1_FAST_DEC_pipelined | DSE-S1 | pipelined (alternative) | 640.61 | 1447.18 | 2.26 | 32 |

## Diagnostic pair-rankings (does ranking transfer?)

| Pair | Expected order | ECP5 Fmax | Vivado Fmax | ECP5 agrees? | Vivado agrees? |
|---|---|---|---|:---:|:---:|
| VWAP `/` operator collapse | golden much faster | 215.9 ↔ 3.0 | 981.4 ↔ 22.1 | ✓ | ✓ |
| Cross-task: SMA vs EMA (golden) | SMA faster (simpler logic) | 131.8 ↔ 76.7 | 482.6 ↔ 383.1 | ✓ | ✓ |
| DSE-S2: seq_4 vs par_8 | seq_4 faster (the counterintuitive DSE finding) | 46.5 ↔ 34.7 | 231.8 ↔ 215.7 | ✓ | ✓ |
| DSE-S1: comb vs pipelined | comb faster | 713.8 ↔ 640.6 | 1222.5 ↔ 1447.2 | ✓ | ✗ |

## VWAP case study (the rebuttal's main ammunition)

| | ECP5 + NextPNR | Vivado + UltraScale+ |
|---|---:|---:|
| Golden (iterative division)            | 215.94 MHz | 981.35 MHz |
| GPT-5.4 trial 2 (combinational `/`)    | 2.95 MHz | 22.11 MHz |
| **Ratio (golden / LLM)**               | **73.2×**  | **44.4×**  |

The `/` operator on 48-bit operands collapses Fmax on Vivado UltraScale+ by the same order of magnitude as on ECP5+NextPNR, supporting the claim that the VWAP degradation finding transfers across FPGA toolchains.

## Spearman rank correlation between ECP5 Fmax and Vivado Fmax

n = 11 designs with paired Fmax
Spearman ρ = 0.982

Strong agreement: the same designs rank in the same order on both toolchains.