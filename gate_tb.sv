// Low-phase enable is captured. A change during high must not truncate
// the current pulse or create a new rising edge.
module gate_tb;
  timeunit 1ns; timeprecision 1ps;
  bit clk, enable;
  wire gated;
  int edges;
  CLKGATE_X8 dut(clk,enable,gated);
  always @(posedge gated) edges++;
  initial begin
    $dumpfile("clock.vcd");
    $dumpvars(0,gate_tb);
    #5 clk=1; #2 enable=1; #2 assert(!gated);
    #1 clk=0; #5 clk=1; #2 enable=0; #2 assert(gated);
    #1 clk=0; #5 clk=1; #4 assert(!gated);
    #1 clk=0; #2 enable=1; #3 clk=1; #4 assert(gated && edges==2);
    #1 clk=0; #1 $finish;
  end
endmodule
