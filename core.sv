// RUSH32-OOO: parameterized-width RV32I/RV32G out-of-order core.
// The default is five-wide rename/commit with five integer pipes and one LSU.
// External effects (stores and MMIO reads) are restricted to retirement or head reads.
module core #(
  parameter integer ROB_BITS=5, BHT_BITS=7, BTB_BITS=6,
  parameter integer LEVELS=2, L1_BITS=8, L2_BITS=10, MEM_CYCLES=1,
  parameter integer WIDTH=5, BYPASS_DEPTH=5
)(
  input wire clk, reset,
  output logic [31:0] pc,
  input wire [31:0] ins, ins1, ins2, ins3, ins4,
  output wire [31:0] addr, wd, output wire [3:0] we,
  input wire [31:0] data, output wire mem_read,
  output wire trap, redirect, retire, retire1, retire2, retire3, retire4,
  output wire [31:0] wb_pc, wb_ins, wb_val, wb_pc1, wb_ins1, wb_val1,
  output wire [31:0] wb_pc2, wb_ins2, wb_val2, wb_pc3, wb_ins3, wb_val3,
  output wire [31:0] wb_pc4, wb_ins4, wb_val4,
  output wire [4:0] wb_rd, wb_rd1, wb_rd2, wb_rd3, wb_rd4,
  // issue[2] remains the LSU bit for waveform compatibility. Integer pipes
  // use bits 0,1,3,4,5 respectively.
  output wire [5:0] issue,
  output wire [31:0] ip0, ip1, ip2, ip3, ip4, ipm,
  output wire l1_hit, l2_hit, miss, full,
  output logic [ROB_BITS:0] count
);
  localparam T=ROB_BITS, N=1<<T, W=WIDTH, CW=T+1;
  assign full=count==N[T:0];
  // Circular ROB. Its result slots also hold renamed register versions.
  logic [T-1:0] head, tail;
  wire [T-1:0] h1=head+1'b1, t1=tail+1'b1;
  wire [T-1:0] h2=head+2, t2=tail+2;
  wire [T-1:0] h3=head+3, t3=tail+3;
  wire [T-1:0] h4=head+4, t4=tail+4;
  logic [N-1:0] valid, done, fault, sent;
  logic [N-1:0] store_addr_valid;
  logic [31:0] inst[0:N-1], rpc[0:N-1], value[0:N-1], predicted[0:N-1], actual[0:N-1];
  logic [31:0] store_ea[0:N-1];
  logic [4:0] dst[0:N-1];
  logic [T:0] src_a[0:N-1], src_b[0:N-1]; // bit T: read a ROB tag, else committed RF
  logic [31:0] rf[0:31];
  logic [T:0] map_tag[0:31];
  // A single held store is sufficient: it blocks the memory picker until commit.
  logic [31:0] store_addr, store_data;
  logic [3:0] store_mask;
  // Track the occupied write buffer separately so the picker and address
  // adder can run in parallel with retirement and store-drain decisions.
  logic held;

  // Serialize extension operations. Fetch stops until the isolated ROB
  // entry retires, including across a double-word store or atomic RMW.
  function automatic is_g(input [31:0] i);
    is_g=0;
`ifdef RV32G
    case(i[6:0])
      7'h33: is_g=i[31:25]==1;
      7'h73: is_g=i[14:12]!=0;
      7'h0f: is_g=i[14:12]==1;
      7'h07,7'h27,7'h2f,7'h43,7'h47,7'h4b,7'h4f,7'h53: is_g=1;
      default: ;
    endcase
`endif
  endfunction
  function automatic [4:0] dest(input [31:0] i);
    case(i[6:0])
      7'h37,7'h17,7'h13,7'h33,7'h03,7'h6f,7'h67: dest=i[11:7];
      7'h73,7'h2f: dest=is_g(i) ? i[11:7] : 0;
      7'h53: dest=is_g(i) && (i[31:27]==20 || i[31:27]==24 || i[31:27]==28) ? i[11:7] : 0;
      default: dest=0;
    endcase
  endfunction
  function automatic [4:0] rs1(input [31:0] i);
    case(i[6:0])
      7'h33,7'h13,7'h03,7'h23,7'h63,7'h67: rs1=i[19:15];
      default: rs1=0;
    endcase
  endfunction
  function automatic [4:0] rs2(input [31:0] i);
    case(i[6:0])
      7'h33,7'h23,7'h63: rs2=i[24:20];
      default: rs2=0;
    endcase
  endfunction
  function automatic is_mem(input [31:0] i);
    is_mem=i[6:0]==3 || i[6:0]==7'h23 || (i[6:0]==7'h0f && !is_g(i));
  endfunction

  // Retirement checks a contiguous ready window in program order. If a
  // prediction fails, all remaining entries are younger. Clearing the RAT
  // restores the RF. A store stops the bundle because the external write port
  // is intentionally single-entry.
  assign wb_pc=rpc[head];
  assign wb_ins=inst[head];
  // A cache response is available for forwarding in the cycle before the
  // ROB done bit is clocked.  Expose that value to retirement as well so a
  // load at the head need not wait an additional commit cycle.
  logic early_response;
  logic [T-1:0] early_tag;
  logic [31:0] early_value;
  function automatic [31:0] result_now(input [T-1:0] k);
    result_now=(pending && load_tag==k) ? load_value : value[k];
  endfunction
  function automatic done_now(input [T-1:0] k);
    done_now=done[k] || (pending && load_tag==k);
  endfunction
  assign wb_val=result_now(head);
  assign wb_rd=dst[head];
  assign wb_pc1=rpc[h1];
  assign wb_ins1=inst[h1];
  assign wb_val1=result_now(h1);
  assign wb_rd1=dst[h1];
  assign wb_pc2=rpc[h2];
  assign wb_ins2=inst[h2];
  assign wb_val2=result_now(h2);
  assign wb_rd2=dst[h2];
  assign wb_pc3=rpc[h3];
  assign wb_ins3=inst[h3];
  assign wb_val3=result_now(h3);
  assign wb_rd3=dst[h3];
  assign wb_pc4=rpc[h4];
  assign wb_ins4=inst[h4];
  assign wb_val4=result_now(h4);
  assign wb_rd4=dst[h4];
  wire first=!reset && valid[head] && done_now(head);
  assign trap=first && fault[head];
  logic [W-1:0] retire_vec;
  logic [T:0] pops;
  logic [31:0] redirect_pc;
  logic redirect_hit;
  always_comb begin : retirement_window
    logic blocked, store_seen;
    logic [T-1:0] k; logic aok,bok; logic [W-1:0] free_one;
    retire_vec='0; pops=0; redirect_pc=actual[head]; redirect_hit=0; k='0;
    blocked=0; store_seen=0;
    if(first && !fault[head]) begin
      for(int q=0;q<W;q++) begin
        k=head+T'(q);
        if(!blocked && valid[k] && done_now(k) && !fault[k] &&
           !(load_overlap && inst[k][6:0]==7'h23) &&
           !(store_seen && inst[k][6:0]==7'h23)) begin
          retire_vec[q]=1; pops=pops+1'b1;
          if(actual[k]!=predicted[k]) begin
            redirect_pc=actual[k]; redirect_hit=1; blocked=1;
          end
          if(inst[k][6:0]==7'h23) store_seen=1;
        end else blocked=1;
      end
    end
  end
  assign retire=retire_vec[0];
  assign retire1=W>1 ? retire_vec[1] : 0;
  assign retire2=W>2 ? retire_vec[2] : 0;
  assign retire3=W>3 ? retire_vec[3] : 0;
  assign retire4=W>4 ? retire_vec[4] : 0;
  assign redirect=redirect_hit;
  wire run=!reset && !trap && !redirect;

  // A tagged indirect target cache, direct JAL targets and bimodal branches.
  logic [1:0] bht[0:(1<<BHT_BITS)-1];
  // Small loop predictor for backward conditional branches.  Once a stable
  // trip count is learned, predict the final iteration as not-taken rather
  // than paying the usual bimodal exit redirect.
  localparam integer LOOP_BITS=6, LOOP_N=1<<LOOP_BITS;
  logic [LOOP_N-1:0] loop_valid;
  logic [13:0] loop_tag[0:LOOP_N-1];
  logic [15:0] loop_trip[0:LOOP_N-1], loop_run[0:LOOP_N-1];
  logic [1:0] loop_conf[0:LOOP_N-1];
  function automatic [LOOP_BITS-1:0] loop_idx(input [31:0] p);
    loop_idx=p[LOOP_BITS+1:2];
  endfunction
  function automatic loop_hit(input [31:0] p);
    loop_hit=loop_valid[loop_idx(p)] && loop_tag[loop_idx(p)]==p[15:2];
  endfunction
  logic [(1<<BTB_BITS)-1:0] indirect_valid;
  logic [13:0] indirect_tag[0:(1<<BTB_BITS)-1];
  logic [13:0] indirect_pc[0:(1<<BTB_BITS)-1];
  function automatic [BTB_BITS-1:0] idx(input [31:0] p);
    // Keep the default five-bit mapping identical to the original BTB while
    // widening the second slice for larger experiments.
    idx=p[BTB_BITS+1:2]^p[BTB_BITS+6:7];
  endfunction
  // Fetch-side return stack for conventional x1 calls and RET. It is only
  // speculative predictor state. On any redirect discard it and use the BTB.
  logic [31:0] ras[0:3];
  logic [2:0] depth;
  function automatic call_x1(input [31:0] i);
    call_x1=(i[6:0]==7'h6f || i[6:0]==7'h67) && i[11:7]==1;
  endfunction
  function automatic [31:0] predict(input [31:0] p, input [31:0] i);
    begin
      predict=p+4;
      case(i[6:0])
        7'h6f: predict=p+{{12{i[31]}},i[19:12],i[20],i[30:21],1'b0};
        7'h63: begin
          if(i[31] && loop_hit(p) && loop_conf[loop_idx(p)]>=2 &&
             loop_run[loop_idx(p)]+16'd1>=loop_trip[loop_idx(p)]) begin
            predict=p+4;
          end else if(bht[p[BHT_BITS+1:2]][1]) begin
            predict=p+{{20{i[31]}},i[7],i[30:25],i[11:8],1'b0};
          end
        end
        7'h67: if(i==32'h8067 && depth!=0) predict=ras[0];
        else if(indirect_valid[idx(p)] && indirect_tag[idx(p)]==p[15:2])
          predict={16'b0,indirect_pc[idx(p)],2'b0};
        default: ;
      endcase
    end
  endfunction
  function automatic [1:0] train(input [1:0] state_in, input taken);
    if(taken) train=state_in==3 ? 2'd3 : state_in+2'd1;
    else train=state_in==0 ? 2'd0 : state_in-2'd1;
  endfunction
  wire [31:0] fetch_ins[0:W-1];
  wire [31:0] fetch_next[0:W-1];
  assign fetch_ins[0]=ins;
  assign fetch_next[0]=predict(pc,ins);
  if (W>1) begin : fetch_lane1
    assign fetch_ins[1]=ins1;
    assign fetch_next[1]=predict(pc+4,ins1);
  end
  if (W>2) begin : fetch_lane2
    assign fetch_ins[2]=ins2;
    assign fetch_next[2]=predict(pc+8,ins2);
  end
  if (W>3) begin : fetch_lane3
    assign fetch_ins[3]=ins3;
    assign fetch_next[3]=predict(pc+12,ins3);
  end
  if (W>4) begin : fetch_lane4
    assign fetch_ins[4]=ins4;
    assign fetch_next[4]=predict(pc+16,ins4);
  end
  wire [T:0] remaining=count-pops;
  wire serial=valid[head] && is_g(wb_ins);
  logic [W-1:0] push_vec;
  logic [T:0] pushes;
  always_comb begin : dispatch_window
    push_vec='0; pushes=0;
    if(run && !serial && remaining<N[T:0] &&
       (!is_g(fetch_ins[0]) || count==0)) begin
      push_vec[0]=1; pushes=1;
      for(int q=1;q<W;q++) begin
        if(push_vec[q-1] && !is_g(fetch_ins[q-1]) &&
           fetch_next[q-1]==pc+4*q && !is_g(fetch_ins[q]) &&
           remaining+CW'(q)<N) begin
          push_vec[q]=1; pushes=pushes+1'b1;
        end
      end
    end
  end
  wire push0=push_vec[0];
  wire push1=W>1 ? push_vec[1] : 0;
  wire [31:0] next0=fetch_next[0], next1=W>1 ? fetch_next[1] : pc+4;
  logic hint_valid, hint_call;
  logic [31:0] hint_return;
  always_comb begin
    hint_valid=0; hint_call=0; hint_return=0;
    for(int q=0;q<W;q++) if(push_vec[q] &&
       (call_x1(fetch_ins[q]) || fetch_ins[q]==32'h8067)) begin
      hint_valid=1;
      hint_call=call_x1(fetch_ins[q]);
      hint_return=pc+4*(q+1);
    end
  end
  always_ff @(posedge clk) begin
    if(reset || redirect) depth<=0;
    else if(hint_valid) begin
      if(hint_call) begin
        if(depth<4) depth<=depth+1;
        ras[0]<=hint_return;
        for(int j=1;j<4;j++) ras[j]<=ras[j-1];
      end else if(depth!=0) begin
        depth<=depth-1;
        for(int j=0;j<3;j++) ras[j]<=ras[j+1];
      end
    end
  end

  // A producer retiring this cycle becomes an RF source on the next edge.
  // In-order commit prevents a younger writer clobbering this version before use.
  function automatic [T:0] release_tag(input [T:0] t);
    release_tag=t;
    for(int q=0;q<W;q++)
      if(retire_vec[q] && t[T-1:0]==head+T'(q)) release_tag=0;
  endfunction
  function automatic [T:0] rename_src(input [4:0] r, input integer lane);
    rename_src=0;
    if(r!=0) begin
      rename_src=release_tag(map_tag[r]);
      for(int q=0;q<W;q++)
        if(q<lane && push_vec[q] && dest(fetch_ins[q])==r)
          rename_src={1'b1,tail+T'(q)};
    end
  endfunction
  logic pending;
  logic [T-1:0] load_tag;
  logic [31:0] load_value;
  logic load_overlap;

  // Forward the registered LSU response during its ROB writeback cycle.
  function automatic returning(input [T:0] t);
    returning=pending && t=={1'b1,load_tag};
  endfunction
  // Also expose the cache's combinational response in this cycle.  The
  // blocking cache has one outstanding request tag, so this cannot alias a
  // different load.
  function automatic returning_now(input [T:0] t);
    returning_now=early_response && t=={1'b1,early_tag};
  endfunction
  function automatic ready(input [T:0] t);
    ready=returning_now(t) || returning(t) || !t[T] || done[t[T-1:0]];
  endfunction
  function automatic [31:0] operand(input [T:0] t, input [4:0] r);
    if(r==0) operand=0;
    else if(returning_now(t)) operand=early_value;
    else if(returning(t)) operand=load_value;
    else if(t[T]) operand=value[t[T-1:0]];
    else operand=rf[r];
  endfunction

  // A draining store owns the external port. A younger store may
  // calculate its address and replace the old buffer at the same edge.
  wire draining=(retire && wb_ins[6:0]==7'h23) ||
                (retire1 && wb_ins1[6:0]==7'h23) ||
                (retire2 && wb_ins2[6:0]==7'h23) ||
                (retire3 && wb_ins3[6:0]==7'h23) ||
                (retire4 && wb_ins4[6:0]==7'h23);
  // Distributed selects over ROB-resident reservation entries. Scan by age,
  // not numerical tag order. The identical integer pipes use an age-ordered
  // select, rather than steering by ROB-tag parity. Parity steering made
  // ready ALU operations contend whenever their circular tags matched, which
  // is an avoidable scheduler bubble. This is the small version of BOOM's
  // age-ordered issue policy: choose the oldest ready operations and leave
  // the memory queue as a separate class.
  logic [T-1:0] e[0:W-1],m,mpos;
  logic [W-1:0] v;
  logic vm;
  wire [N-1:0] awake, memory, store;
  for(genvar j=0;j<N;j++) begin : wakeup
    assign awake[j]=ready(src_a[j]) && ready(src_b[j]);
    assign memory[j]=is_mem(inst[j]);
    assign store[j]=inst[j][6:0]==7'h23;
  end
  // Dispatch writes memory tags in program order. The oldest tag is
  // always at index zero, independent of the ROB head and integer selectors.
  logic [T-1:0] mq[0:N-1];
  logic [T:0] used;
  logic [W-1:0] enq_vec;
  logic [T:0] enq_count;
  always_comb begin
    enq_vec='0; enq_count=0;
    for(int q=0;q<W;q++) if(push_vec[q] && is_mem(fetch_ins[q])) begin
      enq_vec[q]=1; enq_count=enq_count+1'b1;
    end
  end
  wire [T:0] kept=used-{{T{1'b0}},issue[2]};
  function automatic [31:0] memory_ea(input [T-1:0] k);
    memory_ea=mem_operand(src_a[k],rs1(inst[k])) +
      {{20{inst[k][31]}},inst[k][31:25],
       inst[k][6:0]==7'h23 ? inst[k][11:7] : inst[k][24:20]};
  endfunction
  // The bounded LSQ lets a store capture its address before its data. A
  // younger load may pass only known, non-conflicting older stores. Stores and
  // fences remain ordered because this design still has one external buffer.
  always_comb begin : memory_select
    logic blocked,found,older_store,conflict;
    logic [T-1:0] k,older;
    logic [31:0] candidate_ea;
    m=mq[0]; mpos=0; blocked=0; found=0; older_store=0;
    k=0; older=0; candidate_ea=0; conflict=0;
    for(int q=0;q<N;q++) begin
      if(q<used) begin
        k=mq[q]; candidate_ea=memory_ea(k); conflict=0;
        for(int p=0;p<N;p++) begin
          if(p<q) begin
            older=mq[p];
            if(store[older] &&
               (!store_addr_valid[older] || store_ea[older]>=65536 ||
                candidate_ea[16:2]==store_ea[older][16:2])) conflict=1;
          end
        end
        if(!found && !blocked && valid[k] && memory[k] && !sent[k]) begin
          if(store[k]) begin
            if(!older_store &&
               ((!store_addr_valid[k] && mem_ready(src_a[k])) ||
                (store_addr_valid[k] && mem_awake(k)))) begin
              m=k; mpos=T'(q); found=1;
            end
          end else if(inst[k][6:0]==7'h0f) begin
            if(q==0 && awake[k]) begin m=k; mpos=T'(q); found=1; end
          end else if(inst[k][6:0]==3 && mem_awake(k) && !conflict &&
                      (candidate_ea<65536 || k==head)) begin
            m=k; mpos=T'(q); found=1;
          end
        end
        if(store[k]) begin
          older_store=1;
          if(!store_addr_valid[k]) blocked=1;
        end else if(inst[k][6:0]==7'h0f) blocked=1;
      end
    end
  end
  assign vm=used!=0;
  always_ff @(posedge clk) begin
    if(reset || redirect) used<=0;
    else begin
      used<=kept+enq_count;
      if(issue[2]) for(int j=0;j<N-1;j++)
        if(j>=mpos) mq[j]<=mq[j+1];
      begin : enqueue_memory
        int seen;
        seen=0;
        for(int q=0;q<W;q++) if(enq_vec[q]) begin
          mq[kept[T-1:0]+T'(seen)]<=tail+T'(q);
          seen=seen+1;
        end
      end
    end
  end
  // With no same-cycle ALU bypass, eligibility is independent of earlier
  // grants. Rotate once into ROB age order and rank ready entries in parallel.
  // The original path remains available for dependent issue experiments.
  if (BYPASS_DEPTH == 0) begin : parallel_issue
    wire [N-1:0] eligible = valid & awake & ~memory & ~done;
    wire [N-1:0] ordered = (eligible >> head) | (eligible << T'(-head));
    wire [T:0] rank_before [0:N-1];
    assign rank_before[0]='0;
    for (genvar a=1; a<N; a++) begin : ranks
      assign rank_before[a]=CW'($countones(ordered[a-1:0]));
    end
    always_comb begin : grant
      v='0;
      for (int lane=0; lane<W; lane++) begin
        e[lane]='0;
        for (int a=0; a<N; a++) begin
          if (!serial && ordered[a] && rank_before[a]==CW'(lane)) begin
            v[lane]=1'b1;
            e[lane]=e[lane] | (head + T'(a));
          end
        end
      end
    end
  end else begin : chained_issue
  always_comb begin : schedule
    logic [T-1:0] k; logic aok,bok; logic [W-1:0] free_one;
    
    v='0;
    aok=0; bok=0;
    for(int q=0;q<W;q++) e[q]=0;
    for(int age=0; age<N; age++) begin
      k=head+age[T-1:0]; free_one=(~v)&(v+1'b1);
      if(valid[k]) begin
        aok=ready(src_a[k]); bok=ready(src_b[k]);
        // Allow a younger ALU in the same issue bundle to consume the
        // combinational result of an older selected ALU.  This is a bounded
        // one-cycle bypass across the five identical pipes; loads remain on
        // the registered LSU forwarding path.
        for(int q=0;q<W;q++) if(v[q]) begin
          if(q<BYPASS_DEPTH && src_a[k][T] && e[q]==src_a[k][T-1:0]) aok=1;
          if(q<BYPASS_DEPTH && src_b[k][T] && e[q]==src_b[k][T-1:0]) bok=1;
        end
        if(!serial && !memory[k] && !done[k] && aok && bok) begin
          for(int q=0;q<W;q++) if(free_one[q]) begin
            e[q]=k; v[q]=1;
          end
        end
      end
    end
  end
  end
  assign issue[0]=run && v[0];
  assign issue[1]=W>1 ? run && v[1] : 0;
  assign issue[3]=W>2 ? run && v[2] : 0;
  assign issue[4]=W>3 ? run && v[3] : 0;
  assign issue[5]=W>4 ? run && v[4] : 0;
  wire [W-1:0] exec_issue;
  assign exec_issue[0]=issue[0];
  if (W>1) assign exec_issue[1]=issue[1];
  if (W>2) assign exec_issue[2]=issue[3];
  if (W>3) assign exec_issue[3]=issue[4];
  if (W>4) assign exec_issue[4]=issue[5];
  assign ip0=rpc[e[0]];
  assign ip1=W>1 ? rpc[e[1]] : 0;
  assign ip2=W>2 ? rpc[e[2]] : 0;
  assign ip3=W>3 ? rpc[e[3]] : 0;
  assign ip4=W>4 ? rpc[e[4]] : 0;
  assign ipm=rpc[m];
  wire [31:0] exec_r[0:W-1], exec_n[0:W-1];
  wire [W-1:0] exec_bad;
  function automatic [31:0] issue_operand(input [T:0] t, input [4:0] r,
                                          input integer lane);
    begin
      issue_operand=operand(t,r);
      if(t[T]) for(int q=0;q<W;q++)
        if(q<lane && q<BYPASS_DEPTH && v[q] && e[q]==t[T-1:0]) issue_operand=exec_r[q];
    end
  endfunction
  for(genvar p=0;p<W;p++) begin : integer_pipes
    int_pipe pipe(inst[e[p]],rpc[e[p]],issue_operand(src_a[e[p]],rs1(inst[e[p]]),p),
                  issue_operand(src_b[e[p]],rs2(inst[e[p]]),p),exec_r[p],exec_n[p],exec_bad[p]);
  end

  // Extend the bounded same-cycle ALU bypass to the separate LSU.  An
  // address or store payload can consume an older selected ALU result in the
  // same cycle, removing an otherwise mandatory address/data wait. Loads
  // still use the registered cache response and preserve age/conflict checks.
  function automatic mem_ready(input [T:0] t);
    mem_ready=ready(t);
    if(t[T]) for(int q=0;q<W;q++)
      if(q<BYPASS_DEPTH && v[q] && e[q]==t[T-1:0]) mem_ready=1;
  endfunction
  function automatic mem_awake(input [T-1:0] k);
    mem_awake=mem_ready(src_a[k]) && mem_ready(src_b[k]);
  endfunction
  function automatic [31:0] mem_operand(input [T:0] t, input [4:0] r);
    mem_operand=operand(t,r);
    if(t[T]) for(int q=0;q<W;q++)
      if(q<BYPASS_DEPTH && v[q] && e[q]==t[T-1:0]) mem_operand=exec_r[q];
  endfunction

  // LSU. Only the 64 KiB RAM is safe for speculative reads. An input read
  // must be oldest, and a pending store retains the port until retirement.
  wire [31:0] mi=inst[m], base=mem_operand(src_a[m],rs1(mi)), payload=mem_operand(src_b[m],rs2(mi));
  wire [2:0] f=mi[14:12];
  wire load=mi[6:0]==3, fence=mi[6:0]==7'h0f;
  wire [31:0] ea=base+{{20{mi[31]}},mi[31:25],store[m] ? mi[11:7] : mi[24:20]};
  wire ram=ea<65536;
  wire port_ok=(load ? ea==65540 : ea==65536) && f==2;
  wire misaligned=(f[1:0]==1 && ea[0]) || (f[1:0]==2 && |ea[1:0]);
  wire mbad=fence ? f!=0 :
            ((!ram && !port_ok) || misaligned || (load ? (f==3 || f>5) : f>2));
  // A committed store is kept in a one-entry store queue. Let independent
  // younger RAM loads pass it, while any same-word or MMIO access remains
  // ordered. This is the conservative, dependency-safe form of a store-set
  // predictor and avoids speculative load values escaping the checker.
  wire store_conflict=held && load &&
                      (store_addr>=65536 || ea[16:2]==store_addr[16:2]);
  wire busy, response;
  wire [31:0] read_addr, result;
  logic [2:0] load_f;
  logic [T-1:0] request_tag;
  // A retiring store owns the external bus for this cycle, but a younger
  // RAM load can still enter the cache request register alongside it.  The
  // request has no external side effect until a later refill cycle, and the
  // same-word case is already rejected by store_conflict.  This removes the
  // otherwise unconditional one-cycle LSU bubble after every store.
  assign issue[2]=run && !busy &&
                  (!draining || store[m] || (load && ram && !mbad)) &&
                  (!held || (draining && store[m]) || (load && !store_conflict)) &&
                  vm && !sent[m] && mem_awake(m) &&
                  ((!fence && (!load || ram)) || m==head);
  wire store_addr_issue=run && vm && store[m] && !sent[m] &&
                        !store_addr_valid[m] && ready(src_a[m]);
  wire request=issue[2] && load && !mbad;
  wire cache_read;
  wire [31:0] g_addr,g_data,g_val;
  wire g_rd,g_wr,g_finish,g_bad;
`ifdef RV32G
  g_unit extension(.clk(clk),.reset(reset),.active(serial && !done[head] && !reset),
    .i(wb_ins),.a(rf[wb_ins[19:15]]),.b(rf[wb_ins[24:20]]),.data(data),
    .invalidate(draining),.addr(g_addr),.out_data(g_data),.rd(g_rd),.wr(g_wr),
    .finish(g_finish),.bad(g_bad),.val(g_val));
`else
  assign {g_addr,g_data,g_val,g_rd,g_wr,g_finish,g_bad}='0;
`endif
  assign addr=serial ? g_addr : draining ? store_addr : read_addr;
  assign wd=serial ? g_data : store_data;
  assign we=g_wr ? 4'hf : draining ? store_mask : 0;
  assign mem_read=g_rd || cache_read;
  data_cache #(LEVELS,L1_BITS,L2_BITS,MEM_CYCLES) hierarchy(
    clk,reset,redirect || trap,request,ea,data,addr,draining || g_wr,wd,we,
    busy,response,cache_read,read_addr,result,l1_hit,l2_hit,miss);
  always_ff @(posedge clk) begin
    if(reset || redirect) held<=0;
    else if(issue[2] && store[m]) held<=1;
    else if(draining) held<=0;
  end
  wire [31:0] selected_store_addr=store_addr_valid[m] ? store_ea[m] : ea;
  wire [4:0] shift={selected_store_addr[1:0],3'b0};
  wire [31:0] lane=result>>{read_addr[1:0],3'b0};
  logic [31:0] extended;
  always_comb case(load_f)
    0: extended={{24{lane[7]}},lane[7:0]};
    1: extended={{16{lane[15]}},lane[15:0]};
    4: extended={24'b0,lane[7:0]};
    5: extended={16'b0,lane[15:0]};
    default: extended=result;
  endcase
  assign early_response=response;
  assign early_tag=request_tag;
  assign early_value=extended;
  always_ff @(posedge clk) begin
    if(reset) begin
      pc<=0; head<=0; tail<=0; count<=0; valid<=0; pending<=0;
      load_overlap<=0;
      for(int j=0;j<(1<<BHT_BITS);j++) bht[j]<=2'b01;
      loop_valid<=0;
      for(int j=0;j<LOOP_N;j++) begin
        loop_tag[j]<=0; loop_trip[j]<=0; loop_run[j]<=0; loop_conf[j]<=0;
      end
      done<=0; sent<=0; fault<=0; store_addr_valid<=0; indirect_valid<=0;
      for(int j=0;j<32;j++) begin
        map_tag[j]<=0; rf[j]<=0;
      end
    end else if(!trap) begin
      if(redirect) load_overlap<=0;
      else if(response) load_overlap<=0;
      if(!redirect && issue[2] && held && load && !store_conflict)
        load_overlap<=1;
      // Write older slot first so a same-bundle WAW commits the younger value.
      for(int s=0;s<W;s++) begin : retirement_effects
        if(retire_vec[s]) begin
          if(dst[head+s[T-1:0]]!=0) rf[dst[head+s[T-1:0]]]<=result_now(head+s[T-1:0]);
          if(inst[head+s[T-1:0]][6:0]==7'h63)
            bht[rpc[head+s[T-1:0]][BHT_BITS+1:2]]<=train(bht[rpc[head+s[T-1:0]][BHT_BITS+1:2]],
                     actual[head+s[T-1:0]]!=rpc[head+s[T-1:0]]+4);
          if(inst[head+s[T-1:0]][6:0]==7'h63 && inst[head+s[T-1:0]][31]) begin
            logic [LOOP_BITS-1:0] li;
            li=loop_idx(rpc[head+s[T-1:0]]);
            if(!loop_hit(rpc[head+s[T-1:0]])) begin
              loop_valid[li]<=1;
              loop_tag[li]<=rpc[head+s[T-1:0]][15:2];
              loop_trip[li]<=0;
              loop_run[li]<=0;
              loop_conf[li]<=0;
            end else if(actual[head+s[T-1:0]]!=rpc[head+s[T-1:0]]+4) begin
              if(loop_run[li]!=16'hffff) loop_run[li]<=loop_run[li]+1'b1;
            end else begin
              if(loop_run[li]!=0) begin
                if(loop_trip[li]==loop_run[li]) begin
                  if(loop_conf[li]!=3) loop_conf[li]<=loop_conf[li]+1'b1;
                end else begin
                  loop_trip[li]<=loop_run[li];
                  loop_conf[li]<=0;
                end
              end
              loop_run[li]<=0;
            end
          end
          if(inst[head+s[T-1:0]][6:0]==7'h67) begin
            indirect_valid[idx(rpc[head+s[T-1:0]])]<=1;
            indirect_tag[idx(rpc[head+s[T-1:0]])]<=rpc[head+s[T-1:0]][15:2];
            indirect_pc[idx(rpc[head+s[T-1:0]])]<=actual[head+s[T-1:0]][15:2];
          end
        end
      end
      if(redirect) begin
        pc<=redirect_pc;
        head<=0; tail<=0; count<=0; valid<=0; pending<=0; store_addr_valid<=0;
        for(int j=0;j<32;j++) map_tag[j]<=0;
      end else begin
        count<=remaining+pushes;
        head<=head+T'(pops);
        tail<=tail+T'(pushes);
        for(int s=0;s<W;s++) if(retire_vec[s]) begin
          valid[head+T'(s)]<=0;
          store_addr_valid[head+T'(s)]<=0;
        end
        for(int j=0;j<32;j++) map_tag[j]<=release_tag(map_tag[j]);
        for(int j=0;j<N;j++) begin
          src_a[j]<=release_tag(src_a[j]);
          src_b[j]<=release_tag(src_b[j]);
        end

        if(serial && !done[head] && g_finish) begin
          done[head]<=1; value[head]<=g_val;
          fault[head]<=g_bad; actual[head]<=wb_pc+4;
        end
        // Up to WIDTH integer results and a pipelined load return per cycle.
        for(int s=0;s<W;s++) if(exec_issue[s]) begin
          done[e[s]]<=1; value[e[s]]<=exec_r[s]; actual[e[s]]<=exec_n[s]; fault[e[s]]<=exec_bad[s];
        end
        if(pending) begin
          done[load_tag]<=1; value[load_tag]<=load_value;
        end
        pending<=response;
        if(request) begin request_tag<=m; load_f<=f; end
        if(response) begin load_tag<=request_tag; load_value<=extended; end
        if(store_addr_issue) begin
          store_addr_valid[m]<=1;
          store_ea[m]<=ea;
        end
        if(issue[2]) begin
          sent[m]<=1; done[m]<=!request; fault[m]<=mbad;
          actual[m]<=ipm+4;
          if(store[m]) begin
            store_addr<=selected_store_addr; store_data<=payload<<shift;
            store_mask<=(f==0 ? 4'h1 : f==1 ? 4'h3 : 4'hf)<<selected_store_addr[1:0];
          end
        end

        // Refill retiring slots after clearing old tags. Each dispatch lane
        // sees the prior map plus all older lanes in the same bundle.
        for(int q=0;q<W;q++) if(push_vec[q]) begin
          valid[tail+T'(q)]<=1; sent[tail+T'(q)]<=0; done[tail+T'(q)]<=0; fault[tail+T'(q)]<=0;
          store_addr_valid[tail+T'(q)]<=0;
          rpc[tail+T'(q)]<=pc+4*q; inst[tail+T'(q)]<=fetch_ins[q]; predicted[tail+T'(q)]<=fetch_next[q];
          dst[tail+T'(q)]<=dest(fetch_ins[q]);
          src_a[tail+T'(q)]<=rename_src(rs1(fetch_ins[q]),q);
          src_b[tail+T'(q)]<=rename_src(rs2(fetch_ins[q]),q);
          if(dest(fetch_ins[q])!=0) map_tag[dest(fetch_ins[q])]<={1'b1,tail+T'(q)};
          pc<=fetch_next[q];
        end
      end
    end
  end

`ifndef SYNTHESIS
  initial assert(ROB_BITS>=2 && ROB_BITS<=6 && WIDTH>=1 && WIDTH<=5 &&
                 BYPASS_DEPTH>=0 && BYPASS_DEPTH<=WIDTH &&
                 BHT_BITS>=2 && BHT_BITS<=10 &&
                 BTB_BITS>=2 && BTB_BITS<=10);
  always @(posedge clk) if(!reset) begin
    assert(count==$countones(valid) && count<=N[T:0]);
    assert(tail==head+count[T-1:0]);
    assert(!retire1 || retire);
    assert(!(mem_read && |we));
    assert(!draining || held);
    assert(!held || !issue[2] || load || (draining && store[m]));
    assert(!pending || (valid[load_tag] && !done[load_tag]));
    assert(!mem_read || addr<65536 || request_tag==head);
    assert(used<=count);
    assert(!serial || (count==1 && !busy && !held && !pending));
    assert(!vm || (valid[m] && memory[m] && !sent[m]));
    assert(!busy || (valid[request_tag] && !done[request_tag]));
    assert(!redirect || issue==0);
    for(int j=1;j<32;j++)
      if(map_tag[j][T]) assert(valid[map_tag[j][T-1:0]] && dst[map_tag[j][T-1:0]]==j[4:0]);
    for(int j=0;j<N;j++) if(valid[j]) begin
      if(src_a[j][T]) assert(valid[src_a[j][T-1:0]] && dst[src_a[j][T-1:0]]==rs1(inst[j]));
      if(src_b[j][T]) assert(valid[src_b[j][T-1:0]] && dst[src_b[j][T-1:0]]==rs2(inst[j]));
    end
  end
`endif
endmodule
