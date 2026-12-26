// Simulation model for the latch-low Nangate integrated gate.
// The physical flow reads the characterized CLKGATE_X8 from Liberty.
module CLKGATE_X8(input wire CK, E, output wire GCK);
  logic open;
  always_latch if(!CK) open=E;
  assign GCK=CK && open;
endmodule
