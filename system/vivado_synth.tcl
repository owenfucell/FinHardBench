#
# Generic Vivado synthesis + implementation flow for cross-toolchain
# validation against the ECP5+NextPNR results in gen_exp.db / dse.db.
#
# Invocation:
#   vivado -mode batch -source vivado_synth.tcl \
#       -tclargs <design.v> <top_module> <part> <work_dir> [clock_period_ns]
#
# Outputs (under work_dir/):
#   timing.rpt    - full timing summary (parseable critical path + slack)
#   utilization.rpt - LUT/FF/DSP/BRAM counts
#   timing_paths.rpt - detailed worst-case path reports (clk-to-clk, in-to-clk, etc.)
#   metrics.json  - parsed key numbers for downstream tooling
#
# The script tolerates designs with no clock (purely combinational) by
# skipping create_clock when the top module has no input named "clk".

# ---------------------------------------------------------------------------
# Parse args
# ---------------------------------------------------------------------------
if {$argc < 4} {
    puts "ERROR: usage: vivado -mode batch -source vivado_synth.tcl \\"
    puts "       -tclargs <design.v> <top_module> <part> <work_dir> \[clock_period_ns]"
    exit 1
}

set design_file [lindex $argv 0]
set top_module  [lindex $argv 1]
set target_part [lindex $argv 2]
set work_dir    [lindex $argv 3]
set clk_period  5.0
if {$argc >= 5} { set clk_period [lindex $argv 4] }

file mkdir $work_dir

set timing_rpt        [file join $work_dir "timing.rpt"]
set util_rpt          [file join $work_dir "utilization.rpt"]
set timing_paths_rpt  [file join $work_dir "timing_paths.rpt"]
set metrics_json      [file join $work_dir "metrics.json"]

puts "VIVADO_RUN: design=$design_file top=$top_module part=$target_part"
puts "VIVADO_RUN: work_dir=$work_dir clk_period=${clk_period}ns"

# ---------------------------------------------------------------------------
# In-memory project (no on-disk .xpr)
# ---------------------------------------------------------------------------
create_project -in_memory -part $target_part

# ---------------------------------------------------------------------------
# Read source
# ---------------------------------------------------------------------------
if {[catch {read_verilog -sv $design_file} err]} {
    puts "VIVADO_RUN: read_verilog failed: $err"
    exit 2
}

# ---------------------------------------------------------------------------
# Synthesis
# ---------------------------------------------------------------------------
if {[catch {synth_design -top $top_module -part $target_part} err]} {
    puts "VIVADO_RUN: synth_design failed: $err"
    exit 3
}

# ---------------------------------------------------------------------------
# Constraint creation. Detect whether the top module has a clk port.
# If yes, drive it at the requested period; otherwise treat as combinational.
# ---------------------------------------------------------------------------
set has_clk 0
if {[llength [get_ports -quiet clk]] > 0} {
    set has_clk 1
    create_clock -name clk -period $clk_period [get_ports clk]
    puts "VIVADO_RUN: clock created on 'clk' at period ${clk_period}ns"
} else {
    puts "VIVADO_RUN: no 'clk' port detected, treating as combinational"
}

# Intentionally do NOT add set_input_delay / set_output_delay constraints.
# Without them, Vivado focuses timing analysis on register-to-register paths,
# which is the metric NextPNR reports as Fmax on the ECP5 side. Adding I/O
# delays would pull combinational clk-to-output paths into the WNS report,
# which on multi-cycle FSM designs (e.g., the VWAP restoring divider) breaks
# the cross-toolchain comparison.

# ---------------------------------------------------------------------------
# Implementation
# ---------------------------------------------------------------------------
opt_design
if {[catch {place_design} err]} {
    puts "VIVADO_RUN: place_design failed: $err"
    exit 4
}
phys_opt_design
if {[catch {route_design} err]} {
    puts "VIVADO_RUN: route_design failed: $err"
    exit 5
}

# ---------------------------------------------------------------------------
# Reports
# ---------------------------------------------------------------------------
catch {report_timing_summary -no_header -file $timing_rpt}
catch {report_utilization -file $util_rpt}
catch {report_timing -nworst 8 -path_type full -delay_type min_max -file $timing_paths_rpt}

# ---------------------------------------------------------------------------
# Extract key metrics into metrics.json (parsed by run_vivado.py)
# ---------------------------------------------------------------------------
set fmax_mhz   ""
set wns_ns     ""
set crit_ns    ""
set tns_ns     ""
set lut_used   ""
set ff_used    ""
set dsp_used   ""
set bram_used  ""

if {$has_clk} {
    # Filter to register-to-register paths only, matching what
    # NextPNR / Yosys reports as Fmax on the ECP5 side. Without this filter
    # Vivado includes clk-to-output and input-to-clk paths, which on
    # iterative-FSM designs (e.g., VWAP's restoring division) blow up to
    # hundreds of logic levels and produce numbers that are not comparable
    # to NextPNR's per-cycle Fmax.
    set ff_pins [get_pins -quiet -of [get_cells -hierarchical -filter {IS_SEQUENTIAL}] -filter {DIRECTION == OUT}]
    set ff_endpoints [get_pins -quiet -of [get_cells -hierarchical -filter {IS_SEQUENTIAL}] -filter {DIRECTION == IN && IS_CLOCK == 0}]
    set p [get_timing_paths -setup -max_paths 1 -nworst 1 -quiet \
                            -from $ff_pins -to $ff_endpoints]
    if {[llength $p] > 0} {
        set wns [get_property SLACK $p]
        if {$wns != ""} {
            set wns_ns $wns
            # Achieved period = requested - WNS; Fmax = 1000 / period
            set achieved [expr {$clk_period - $wns}]
            if {$achieved > 0} {
                set fmax_mhz [format "%.2f" [expr {1000.0 / $achieved}]]
            }
            set crit_ns [format "%.3f" $achieved]
        }
    }
} else {
    # For combinational, take the worst data-path delay among ports
    set p [get_timing_paths -max_paths 1 -nworst 1 -setup]
    if {$p != ""} {
        set crit_ns [format "%.3f" [get_property DATAPATH_DELAY $p]]
    }
}

# Utilization counts. Vivado property names depend on family; query
# get_cells with type filter for portability.
set lut_used  [llength [get_cells -hierarchical -filter {REF_NAME =~ LUT*}]]
set ff_used   [llength [get_cells -hierarchical -filter {REF_NAME =~ FD*}]]
set dsp_used  [llength [get_cells -hierarchical -filter {REF_NAME =~ DSP*}]]
set bram_used [llength [get_cells -hierarchical -filter {REF_NAME =~ RAMB*}]]

# Write metrics.json
set fh [open $metrics_json w]
puts $fh "{"
puts $fh "  \"ok\": true,"
puts $fh "  \"top_module\": \"$top_module\","
puts $fh "  \"part\": \"$target_part\","
puts $fh "  \"clk_period_ns\": $clk_period,"
puts $fh "  \"has_clk\": $has_clk,"
puts $fh "  \"fmax_mhz\": \"$fmax_mhz\","
puts $fh "  \"wns_ns\": \"$wns_ns\","
puts $fh "  \"crit_path_ns\": \"$crit_ns\","
puts $fh "  \"lut_used\": $lut_used,"
puts $fh "  \"ff_used\": $ff_used,"
puts $fh "  \"dsp_used\": $dsp_used,"
puts $fh "  \"bram_used\": $bram_used"
puts $fh "}"
close $fh

puts "VIVADO_RUN: OK fmax_mhz=$fmax_mhz crit_ns=$crit_ns lut=$lut_used ff=$ff_used dsp=$dsp_used"
exit 0
