// Blocking data hierarchy. The request register isolates address generation
// from the tag arrays and external read enable. One word per line.
// Full stores write through and allocate. Partial stores invalidate both copies.
module data_cache #(
  parameter integer LEVELS=2, L1_BITS=7, L2_BITS=8, MEM_CYCLES=1
)(
  input wire clk, reset, flush, request,
  input wire [31:0] ea, data, store_addr,
  input wire store, input wire [31:0] store_data, input wire [3:0] mask,
  output wire busy, response, mem_read,
  output wire [31:0] read_addr, result,
  output wire l1_hit, l2_hit, miss
);
  localparam N1=1<<L1_BITS, N2=1<<L2_BITS, W=$clog2(MEM_CYCLES+1);
  localparam [1:0] IDLE=0, FIRST=1, SECOND=2, REFILL=3;
  logic [1:0] state;
  logic [W-1:0] delay_left;
  logic [16:0] address;
  logic [N1-1:0] valid1;
  logic [N2-1:0] valid2;
  logic [15:L1_BITS+2] tag1[0:N1-1];
  logic [15:L2_BITS+2] tag2[0:N2-1];
  logic [31:0] line1[0:N1-1], line2[0:N2-1];
  wire [L1_BITS-1:0] i=address[L1_BITS+1:2], si=store_addr[L1_BITS+1:2];
  wire [L2_BITS-1:0] j=address[L2_BITS+1:2], sj=store_addr[L2_BITS+1:2];
  wire io=address[16];
  wire [31:0] store_byte_mask={{8{mask[3]}},{8{mask[2]}},
                               {8{mask[1]}},{8{mask[0]}}};
  // A hit response is consumed at this edge, so a new load request may be
  // accepted in the same cycle. Misses, MMIO and stores remain blocking.
  assign busy=state!=IDLE && !l1_hit;
  assign read_addr={15'b0,address};
  assign l1_hit=LEVELS>=1 && state==FIRST && !flush && !io &&
                valid1[i] && tag1[i]==address[15:L1_BITS+2];
  // Probe the last-level tags in parallel with the L1 lookup.  This removes
  // the otherwise unconditional SECOND cycle on an L1 miss while retaining
  // the L2 array and its hit/refill behavior.
  wire l2_probe=LEVELS==2 && !flush && !io &&
                valid2[j] && tag2[j]==address[15:L2_BITS+2];
  assign l2_hit=LEVELS==2 && !flush && !io &&
                (state==SECOND || (state==FIRST && !l1_hit)) && l2_probe;
  assign miss=!flush && ((state==SECOND && LEVELS==2 && !l2_hit) ||
              (state==FIRST && !io && !l1_hit && (LEVELS<2 || !l2_probe)));
  // With the checked-in one-cycle refill model, a cold miss can launch the
  // RAM read as soon as the parallel L2 probe fails.  The harness supplies
  // `data` in the same evaluation tick, so this avoids an otherwise empty
  // REFILL state cycle.  Longer refill models retain the explicit REFILL
  // countdown below.
  wire fast_miss_read=(MEM_CYCLES==1 && state==FIRST && !io && !l1_hit &&
                       (LEVELS<2 || !l2_probe));
  assign mem_read=!flush && !reset && ((state==REFILL && delay_left==1) ||
                  (state==FIRST && io) || fast_miss_read);
  assign response=mem_read || l1_hit || l2_hit;
  assign result=l1_hit ? line1[i] : l2_hit ? line2[j] : data;
  always_ff @(posedge clk) begin
    if(reset) begin
      state<=IDLE; valid1<=0; valid2<=0;
    end else begin
      if(flush) state<=IDLE;
      else if(response) begin
        if(!io && !l1_hit && LEVELS>=1) begin
          valid1[i]<=1; tag1[i]<=address[15:L1_BITS+2]; line1[i]<=result;
        end
        if(!io && mem_read && LEVELS==2) begin
          valid2[j]<=1; tag2[j]<=address[15:L2_BITS+2]; line2[j]<=data;
        end
        if(request && l1_hit) begin
          address<=ea[16:0]; state<=FIRST;
        end else state<=IDLE;
      end else if(request) begin
        address<=ea[16:0]; state<=FIRST;
      end else if(miss) begin
        state<=REFILL; delay_left<=W'(MEM_CYCLES);
      end else if(state==FIRST) state<=SECOND;
      else if(state==REFILL) delay_left<=delay_left-1'b1;
      // Process retired stores even on a redirect if an older store is retiring.
      if(store && store_addr<65536) begin
        if(&mask) begin
          if(LEVELS>=1) begin
            valid1[si]<=1; tag1[si]<=store_addr[15:L1_BITS+2]; line1[si]<=store_data;
          end
          if(LEVELS==2) begin
            valid2[sj]<=1; tag2[sj]<=store_addr[15:L2_BITS+2]; line2[sj]<=store_data;
          end
        end else begin
          // Merge byte/halfword stores into matching valid lines.  Keeping
          // the line avoids an external refill for repeated string stores;
          // non-resident partial stores remain write-through without
          // allocating unknown bytes.
          if(valid1[si] && tag1[si]==store_addr[15:L1_BITS+2])
            line1[si]<=(line1[si] & ~store_byte_mask) |
                      (store_data & store_byte_mask);
          if(valid2[sj] && tag2[sj]==store_addr[15:L2_BITS+2])
            line2[sj]<=(line2[sj] & ~store_byte_mask) |
                      (store_data & store_byte_mask);
        end
      end
    end
  end
`ifndef SYNTHESIS
  initial begin
    assert(LEVELS>=0 && LEVELS<=2 && MEM_CYCLES>=1);
    assert(L1_BITS>=1 && L2_BITS>L1_BITS && L2_BITS<=13);
  end
  always @(posedge clk) if(!reset) begin
    assert(!(request && busy));
    assert(!(store && busy));
    assert(!mem_read || response);
  end
`endif
endmodule
