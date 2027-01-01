read_liberty ng.lib
set netlist mapped.v
if {[info exists ::env(NETLIST)]} {
  set netlist $::env(NETLIST)
}
read_verilog $netlist
link_design core
create_clock -name cpu -period [expr {1000.0/$::env(MHZ)}] [get_ports clk]
set io [get_ports {reset ins[*] ins1[*] ins2[*] ins3[*] ins4[*] data[*]}]
puts "input count [llength $io]"
set_input_delay -clock cpu 0.2 $io
set_output_delay -clock cpu 0.2 [all_outputs]
set_input_transition 0.05 $io
set_clock_transition 0.05 [get_clocks cpu]
set_load 5 [all_outputs]
set_clock_uncertainty -setup 0.1 [get_clocks cpu]
check_setup -verbose
report_checks -to [get_ports mem_read] -format end -digits 6
report_checks -digits 5 -fields {slew capacitance}
report_worst_slack -digits 6
report_checks -path_delay min -format end -digits 6
report_check_types -max_transition -all_violators
# Prefer activity from a gate-level VCD. The old input-only activity file is
# retained as a fallback for users running this script by hand. In particular,
# read_vcd is what lets OpenSTA see that a generated GCK net is quiet while its
# parent CK still toggles; input-port propagation alone cannot model that.
if {[info exists ::env(ACTIVITY_VCD)] && [file exists $::env(ACTIVITY_VCD)]} {
  set vcd_scope core
  if {[info exists ::env(VCD_SCOPE)]} {
    set vcd_scope $::env(VCD_SCOPE)
  }
  puts "reading power activity VCD $::env(ACTIVITY_VCD) (scope $vcd_scope)"
  read_vcd -scope $vcd_scope $::env(ACTIVITY_VCD)
} else {
  puts "warning: ACTIVITY_VCD is not set; using input-port activity.tcl fallback"
  source activity.tcl
}
set_power_activity -input_ports [get_ports reset] -activity 0 -duty 0
# Apply measured or full-rate activity only after loading the shared data VCD.
if {[info exists ::env(CLOCK_ACTIVITY)]} {
  set groups 0
  set sinks 0
  proc apply_clock {gate loads edges duty} {
    global groups sinks
    set names [linsert $loads 0 $gate/GCK]
    set pins [get_pins $names]
    if {[llength $pins] != [llength $names]} {error "Unresolved clock pins on $gate"}
    set_power_activity -pins $pins -activity $edges -duty $duty
    incr groups
    incr sinks [llength $loads]
  }
  source $::env(CLOCK_ACTIVITY)
  if {!$groups || !$sinks} {error "No clock gates annotated"}
  puts "Clock annotation $::env(CLOCK_ACTIVITY) gates=$groups sinks=$sinks"
}
if {[llength [info commands report_activity_annotation]]} {
  report_activity_annotation
}
report_power -digits 6
exit
