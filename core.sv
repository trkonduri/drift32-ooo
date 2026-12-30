// RUSH32-OOO: RV32I, dual rename/commit, two integer banks and one LSU.
// The two fetch words are always pc and pc+4. Data reads are combinational.
// External effects (stores and MMIO reads) are restricted to retirement or head reads.
module core #(
  parameter integer ROB_BITS=4, BHT_BITS=7, BTB_BITS=6,
  parameter integer LEVELS=2, L1_BITS=7, L2_BITS=8, MEM_CYCLES=1
)(
  input wire clk, reset,
  output logic [31:0] pc,
  input wire [31:0] ins, ins1,
  output wire [31:0] addr, wd, output wire [3:0] we,
  input wire [31:0] data, output wire mem_read,
  output wire trap, redirect, retire, retire1,
  output wire [31:0] wb_pc, wb_ins, wb_val, wb_pc1, wb_ins1, wb_val1,
  output wire [4:0] wb_rd, wb_rd1,
  output wire [2:0] issue,
  output wire [31:0] ip0, ip1, ipm,
  output wire l1_hit, l2_hit, miss, full,
  output logic [ROB_BITS:0] count
);
  localparam T=ROB_BITS, N=1<<T;
  assign full=count==N[T:0];
  // Circular ROB. Its result slots also hold renamed register versions.
  logic [T-1:0] head, tail;
  wire [T-1:0] h1=head+1'b1, t1=tail+1'b1;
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
  // entry retires, including across a two-beat double store or atomic RMW.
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

  // Retirement checks the oldest two results, in program order. If a prediction
  // fails, all remaining entries are younger. Clearing the RAT restores the RF.
  assign wb_pc=rpc[head];
  assign wb_ins=inst[head];
  assign wb_val=value[head];
  assign wb_rd=dst[head];
  assign wb_pc1=rpc[h1];
  assign wb_ins1=inst[h1];
  assign wb_val1=value[h1];
  assign wb_rd1=dst[h1];
  wire first=!reset && valid[head] && done[head];
  assign trap=first && fault[head];
  // Do not retire a store while a younger load still owns the blocking cache.
  // This preserves the external store-at-commit contract after independent
  // loads are allowed to pass an older held store.
  wire store_wait=load_overlap && first && wb_ins[6:0]==7'h23;
  assign retire=first && !fault[head] && !store_wait;
  wire miss0=retire && actual[head]!=predicted[head];
  // One buffered store may drain in either retiring slot.
  assign retire1=retire && !miss0 && valid[h1] && done[h1] &&
                 !fault[h1] && !(load_overlap && wb_ins1[6:0]==7'h23);
  wire miss1=retire1 && actual[h1]!=predicted[h1];
  assign redirect=miss0 || miss1;
  wire [1:0] pops=retire1 ? 2 : retire ? 1 : 0;
  wire run=!reset && !trap && !redirect;

  // A tagged indirect target cache, direct JAL targets and bimodal branches.
  logic [1:0] bht[0:(1<<BHT_BITS)-1];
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
        7'h63: if(bht[p[BHT_BITS+1:2]][1])
          predict=p+{{20{i[31]}},i[7],i[30:25],i[11:8],1'b0};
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
  wire [31:0] next0=predict(pc,ins), next1=predict(pc+4,ins1);
  wire [T:0] remaining=count-{{(T-1){1'b0}},pops};
  wire serial=valid[head] && is_g(wb_ins);
  wire push0=run && !serial && (!is_g(ins) || count==0) && remaining<N[T:0];
  wire push1=push0 && !is_g(ins) && !is_g(ins1) && remaining<N[T:0]-1'b1 && next0==pc+4;
  // If a pair contains two hints, apply the younger one.
  wire hint1=push1 && (call_x1(ins1) || ins1==32'h8067);
  always_ff @(posedge clk) begin
    if(reset || redirect) depth<=0;
    else if(push0) begin
      if(call_x1(hint1 ? ins1 : ins)) begin
        if(depth<4) depth<=depth+1;
        ras[0]<=pc+(hint1 ? 8 : 4);
        for(int j=1;j<4;j++) ras[j]<=ras[j-1];
      end else if((hint1 ? ins1 : ins)==32'h8067 && depth!=0) begin
        depth<=depth-1;
        for(int j=0;j<3;j++) ras[j]<=ras[j+1];
      end
    end
  end
  wire [1:0] pushes=push1 ? 2 : push0 ? 1 : 0;

  // A producer retiring this cycle becomes an RF source on the next edge.
  // In-order commit prevents a younger writer clobbering this version before use.
  function automatic [T:0] release_tag(input [T:0] t);
    if((retire && t[T-1:0]==head) || (retire1 && t[T-1:0]==h1)) release_tag=0;
    else release_tag=t;
  endfunction
  function automatic [T:0] rename_src(input [4:0] r, input second);
    if(r==0) rename_src=0;
    else if(second && dest(ins)==r) rename_src={1'b1,tail};
    else rename_src=release_tag(map_tag[r]);
  endfunction
  logic pending;
  logic [T-1:0] load_tag;
  logic [31:0] load_value;
  logic load_overlap;

  // Forward the registered LSU response during its ROB writeback cycle.
  function automatic returning(input [T:0] t);
    returning=pending && t=={1'b1,load_tag};
  endfunction
  function automatic ready(input [T:0] t);
    ready=returning(t) || !t[T] || done[t[T-1:0]];
  endfunction
  function automatic [31:0] operand(input [T:0] t, input [4:0] r);
    if(r==0) operand=0;
    else if(returning(t)) operand=load_value;
    else if(t[T]) operand=value[t[T-1:0]];
    else operand=rf[r];
  endfunction

  // A draining store owns the external port. A younger store may
  // calculate its address and replace the old buffer at the same edge.
  wire draining=(retire && wb_ins[6:0]==7'h23) ||
                (retire1 && wb_ins1[6:0]==7'h23);
  // Distributed selects over ROB-resident reservation entries. Scan by age,
  // not numerical tag order. The two identical integer pipes use an
  // age-ordered select, rather than steering by ROB-tag parity. Parity
  // steering made two ready ALU operations contend whenever their circular
  // tags matched, which is an avoidable scheduler bubble. This is the small
  // version of BOOM's age-ordered issue policy: choose the oldest two ready
  // operations and leave the memory queue as a separate class.
  logic [T-1:0] e0,e1,m,mpos;
  logic v0,v1,vm;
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
  wire enq0=push0 && is_mem(ins), enq1=push1 && is_mem(ins1);
  wire [T:0] kept=used-{{T{1'b0}},issue[2]};
  function automatic [31:0] memory_ea(input [T-1:0] k);
    memory_ea=operand(src_a[k],rs1(inst[k])) +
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
               ((!store_addr_valid[k] && ready(src_a[k])) ||
                (store_addr_valid[k] && awake[k]))) begin
              m=k; mpos=T'(q); found=1;
            end
          end else if(inst[k][6:0]==7'h0f) begin
            if(q==0 && awake[k]) begin m=k; mpos=T'(q); found=1; end
          end else if(inst[k][6:0]==3 && awake[k] && !conflict &&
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
      used<=kept+{{T{1'b0}},enq0}+{{T{1'b0}},enq1};
      if(issue[2]) for(int j=0;j<N-1;j++)
        if(j>=mpos) mq[j]<=mq[j+1];
      if(enq0) mq[kept[T-1:0]]<=tail;
      if(enq1) mq[kept[T-1:0]+T'(enq0)]<=t1;
    end
  end
  always_comb begin : schedule
    logic [T-1:0] k;
    v0=0; v1=0; e0=0; e1=1;
    for(int age=0; age<N; age++) begin
      k=head+age[T-1:0];
      if(valid[k]) begin
        if(!serial && !memory[k] && !done[k] && awake[k]) begin
          if(!v0) begin e0=k; v0=1; end
          else if(!v1) begin e1=k; v1=1; end
        end
      end
    end
  end
  assign issue[0]=run && v0;
  assign issue[1]=run && v1;
  assign ip0=rpc[e0];
  assign ip1=rpc[e1];
  assign ipm=rpc[m];
  wire [31:0] r0,r1,n0,n1;
  wire bad0,bad1;
  int_pipe even_pipe(inst[e0],ip0,operand(src_a[e0],rs1(inst[e0])),
                     operand(src_b[e0],rs2(inst[e0])),r0,n0,bad0);
  int_pipe odd_pipe(inst[e1],ip1,operand(src_a[e1],rs1(inst[e1])),
                    operand(src_b[e1],rs2(inst[e1])),r1,n1,bad1);

  // LSU. Only the 64 KiB RAM is safe for speculative reads. An input read
  // must be oldest, and a pending store retains the port until retirement.
  wire [31:0] mi=inst[m], base=operand(src_a[m],rs1(mi)), payload=operand(src_b[m],rs2(mi));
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
  assign issue[2]=run && !busy && (!draining || store[m]) &&
                  (!held || (draining && store[m]) || (load && !store_conflict)) &&
                  vm && !sent[m] && awake[m] &&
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
  always_ff @(posedge clk) begin
    if(reset) begin
      pc<=0; head<=0; tail<=0; count<=0; valid<=0; pending<=0;
      load_overlap<=0;
      for(int j=0;j<(1<<BHT_BITS);j++) bht[j]<=2'b01;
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
      if(retire && wb_rd!=0) rf[wb_rd]<=wb_val;
      if(retire1 && wb_rd1!=0) rf[wb_rd1]<=wb_val1;
      for(int s=0;s<2;s++) begin : training
        if(s==0 ? retire : retire1) begin
          if(inst[head+s[T-1:0]][6:0]==7'h63)
            bht[rpc[head+s[T-1:0]][BHT_BITS+1:2]]<=train(bht[rpc[head+s[T-1:0]][BHT_BITS+1:2]],
                     actual[head+s[T-1:0]]!=rpc[head+s[T-1:0]]+4);
          if(inst[head+s[T-1:0]][6:0]==7'h67) begin
            indirect_valid[idx(rpc[head+s[T-1:0]])]<=1;
            indirect_tag[idx(rpc[head+s[T-1:0]])]<=rpc[head+s[T-1:0]][15:2];
            indirect_pc[idx(rpc[head+s[T-1:0]])]<=actual[head+s[T-1:0]][15:2];
          end
        end
      end
      if(redirect) begin
        pc<=miss0 ? actual[head] : actual[h1];
        head<=0; tail<=0; count<=0; valid<=0; pending<=0; store_addr_valid<=0;
        for(int j=0;j<32;j++) map_tag[j]<=0;
      end else begin
        count<=remaining+{{(T-1){1'b0}},pushes};
        head<=head+T'(pops);
        tail<=tail+T'(pushes);
        if(retire) valid[head]<=0;
        if(retire1) valid[h1]<=0;
        if(retire) store_addr_valid[head]<=0;
        if(retire1) store_addr_valid[h1]<=0;
        for(int j=0;j<32;j++) map_tag[j]<=release_tag(map_tag[j]);
        for(int j=0;j<N;j++) begin
          src_a[j]<=release_tag(src_a[j]);
          src_b[j]<=release_tag(src_b[j]);
        end

        if(serial && !done[head] && g_finish) begin
          done[head]<=1; value[head]<=g_val;
          fault[head]<=g_bad; actual[head]<=wb_pc+4;
        end
        // Up to two integer results and a pipelined load return per cycle.
        if(issue[0]) begin
          done[e0]<=1; value[e0]<=r0; actual[e0]<=n0; fault[e0]<=bad0;
        end
        if(issue[1]) begin
          done[e1]<=1; value[e1]<=r1; actual[e1]<=n1; fault[e1]<=bad1;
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

        // Refill retiring slots after clearing old tags. The two
        // dispatch lanes see the same pre-edge map plus lane 0's new version.
        if(push0) begin
          pc<=next0;
          valid[tail]<=1; sent[tail]<=0; done[tail]<=0; fault[tail]<=0;
          store_addr_valid[tail]<=0;
          rpc[tail]<=pc; inst[tail]<=ins; predicted[tail]<=next0;
          dst[tail]<=dest(ins);
          src_a[tail]<=rename_src(rs1(ins),0);
          src_b[tail]<=rename_src(rs2(ins),0);
          if(dest(ins)!=0) map_tag[dest(ins)]<={1'b1,tail};
        end
        if(push1) begin
          pc<=next1;
          valid[t1]<=1; sent[t1]<=0; done[t1]<=0; fault[t1]<=0;
          store_addr_valid[t1]<=0;
          rpc[t1]<=pc+4; inst[t1]<=ins1; predicted[t1]<=next1;
          dst[t1]<=dest(ins1);
          src_a[t1]<=rename_src(rs1(ins1),1);
          src_b[t1]<=rename_src(rs2(ins1),1);
          if(dest(ins1)!=0) map_tag[dest(ins1)]<={1'b1,t1};
        end
      end
    end
  end

`ifndef SYNTHESIS
  initial assert(ROB_BITS>=2 && ROB_BITS<=4 && BHT_BITS>=2 && BHT_BITS<=10 &&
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
