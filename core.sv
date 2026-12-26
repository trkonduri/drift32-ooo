// Drift32-OOO: RV32I, dual rename/commit, two integer banks and one LSU.
// The two fetch words are always pc and pc+4. Data reads are combinational.
// External effects (stores and MMIO reads) are restricted to the ROB head.
module core(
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
  output logic [3:0] count
);
  // Circular ROB. Its eight result slots also hold renamed register versions.
  logic [2:0] head, tail;
  wire [2:0] h1=head+3'd1, t1=tail+3'd1;
  logic [7:0] valid, done, fault, sent;
  logic [31:0] inst[0:7], rpc[0:7], value[0:7], predicted[0:7], actual[0:7];
  logic [4:0] dst[0:7];
  logic [3:0] src_a[0:7], src_b[0:7]; // bit 3: read a ROB tag, else committed RF
  logic [31:0] rf[0:31];
  logic [3:0] map_tag[0:31];
  // A single held store is sufficient: it blocks the memory picker until commit.
  logic [31:0] store_addr, store_data;
  logic [3:0] store_mask;

  function automatic [4:0] dest(input [31:0] i);
    case(i[6:0])
      7'h37,7'h17,7'h13,7'h33,7'h03,7'h6f,7'h67: dest=i[11:7];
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
    is_mem=i[6:0]==3 || i[6:0]==7'h23 || i[6:0]==7'h0f;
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
  assign retire=first && !fault[head];
  wire miss0=retire && actual[head]!=predicted[head];
  // A store may only commit in slot zero.
  assign retire1=retire && !miss0 && valid[h1] && done[h1] &&
                 !fault[h1] && wb_ins1[6:0]!=7'h23;
  wire miss1=retire1 && actual[h1]!=predicted[h1];
  assign redirect=miss0 || miss1;
  wire [1:0] pops=retire1 ? 2 : retire ? 1 : 0;
  wire run=!reset && !trap && !redirect;

  // A tagged indirect target cache, direct JAL targets and bimodal branches.
  logic [1:0] bht[0:31];
  logic [7:0] indirect_valid;
  logic [26:0] indirect_tag[0:7];
  logic [31:0] indirect_pc[0:7];
  function automatic [31:0] predict(input [31:0] p, input [31:0] i);
    begin
      predict=p+4;
      case(i[6:0])
        7'h6f: predict=p+{{12{i[31]}},i[19:12],i[20],i[30:21],1'b0};
        7'h63: if(bht[p[6:2]][1])
          predict=p+{{20{i[31]}},i[7],i[30:25],i[11:8],1'b0};
        7'h67: if(indirect_valid[p[4:2]] && indirect_tag[p[4:2]]==p[31:5])
          predict=indirect_pc[p[4:2]];
        default: ;
      endcase
    end
  endfunction
  function automatic [1:0] train(input [1:0] state_in, input taken);
    if(taken) train=state_in==3 ? 2'd3 : state_in+2'd1;
    else train=state_in==0 ? 2'd0 : state_in-2'd1;
  endfunction
  wire [31:0] next0=predict(pc,ins), next1=predict(pc+4,ins1);
  wire push0=run && count<8;
  wire push1=push0 && count<7 && next0==pc+4;
  wire [1:0] pushes=push1 ? 2 : push0 ? 1 : 0;

  // A producer retiring this cycle becomes an RF source on the next edge.
  // In-order commit prevents a younger writer clobbering this version before use.
  function automatic [3:0] release_tag(input [3:0] t);
    if((retire && t[2:0]==head) || (retire1 && t[2:0]==h1)) release_tag=0;
    else release_tag=t;
  endfunction
  function automatic [3:0] rename_src(input [4:0] r, input second);
    if(r==0) rename_src=0;
    else if(second && dest(ins)==r) rename_src={1'b1,tail};
    else rename_src=release_tag(map_tag[r]);
  endfunction
  function automatic ready(input [3:0] t);
    ready=!t[3] || done[t[2:0]];
  endfunction
  function automatic [31:0] operand(input [3:0] t, input [4:0] r);
    if(r==0) operand=0;
    else if(t[3]) operand=value[t[2:0]];
    else operand=rf[r];
  endfunction

  // Distributed selects over ROB-resident reservation entries. Scan by age,
  // not numerical tag order. Only the oldest memory operation can claim LSU.
  logic [2:0] e0,e1,m;
  logic v0,v1,vm;
  wire [7:0] awake, memory, store;
  for(genvar j=0;j<8;j++) begin : wakeup
    assign awake[j]=ready(src_a[j]) && ready(src_b[j]);
    assign memory[j]=is_mem(inst[j]);
    assign store[j]=inst[j][6:0]==7'h23;
  end
  always_comb begin : schedule
    logic [2:0] k;
    v0=0; v1=0; vm=0; e0=0; e1=1; m=0;
    for(int age=0; age<8; age++) begin
      k=head+age[2:0];
      if(valid[k]) begin
        if(memory[k]) begin
          if(!vm && (!sent[k] || store[k])) begin m=k; vm=1; end
        end else if(!done[k] && awake[k]) begin
          if(!k[0] && !v0) begin e0=k; v0=1; end
          if( k[0] && !v1) begin e1=k; v1=1; end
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
  assign issue[2]=run && vm && !sent[m] && awake[m] &&
                  ((!fence && (!load || ram)) || m==head);
  wire draining=retire && wb_ins[6:0]==7'h23;
  assign mem_read=issue[2] && load && !mbad;
  assign addr=draining ? store_addr : ea;
  assign wd=store_data;
  assign we=draining ? store_mask : 0;
  wire [4:0] shift={ea[1:0],3'b0};
  wire [31:0] lane=data>>shift;
  logic [31:0] extended;
  always_comb case(f)
    0: extended={{24{lane[7]}},lane[7:0]};
    1: extended={{16{lane[15]}},lane[15:0]};
    4: extended={24'b0,lane[7:0]};
    5: extended={16'b0,lane[15:0]};
    default: extended=data;
  endcase
  logic pending;
  logic [2:0] load_tag;
  logic [31:0] load_value;

  always_ff @(posedge clk) begin
    if(reset) begin
      pc<=0; head<=0; tail<=0; count<=0; valid<=0; pending<=0;
      done<=0; sent<=0; fault<=0; indirect_valid<=0;
      for(int j=0;j<32;j++) begin
        map_tag[j]<=0; bht[j]<=2'b01; rf[j]<=0;
      end
    end else if(!trap) begin
      // Write older slot first so a same-bundle WAW commits the younger value.
      if(retire && wb_rd!=0) rf[wb_rd]<=wb_val;
      if(retire1 && wb_rd1!=0) rf[wb_rd1]<=wb_val1;
      for(int s=0;s<2;s++) begin : training
        if(s==0 ? retire : retire1) begin
          if(inst[head+s[2:0]][6:0]==7'h63)
            bht[rpc[head+s[2:0]][6:2]]<=train(bht[rpc[head+s[2:0]][6:2]],
                     actual[head+s[2:0]]!=rpc[head+s[2:0]]+4);
          if(inst[head+s[2:0]][6:0]==7'h67) begin
            indirect_valid[rpc[head+s[2:0]][4:2]]<=1;
            indirect_tag[rpc[head+s[2:0]][4:2]]<=rpc[head+s[2:0]][31:5];
            indirect_pc[rpc[head+s[2:0]][4:2]]<=actual[head+s[2:0]];
          end
        end
      end
      if(redirect) begin
        pc<=miss0 ? actual[head] : actual[h1];
        head<=0; tail<=0; count<=0; valid<=0; pending<=0;
        for(int j=0;j<32;j++) map_tag[j]<=0;
      end else begin
        count<=count+{2'b0,pushes}-{2'b0,pops};
        head<=head+{1'b0,pops};
        tail<=tail+{1'b0,pushes};
        if(retire) valid[head]<=0;
        if(retire1) valid[h1]<=0;
        for(int j=0;j<32;j++) map_tag[j]<=release_tag(map_tag[j]);
        for(int j=0;j<8;j++) begin
          src_a[j]<=release_tag(src_a[j]);
          src_b[j]<=release_tag(src_b[j]);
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
        pending<=mem_read;
        if(mem_read) begin load_tag<=m; load_value<=extended; end
        if(issue[2]) begin
          sent[m]<=1; done[m]<=!mem_read; fault[m]<=mbad;
          actual[m]<=ipm+4;
          if(store[m]) begin
            store_addr<=ea; store_data<=payload<<shift;
            store_mask<=(f==0 ? 4'h1 : f==1 ? 4'h3 : 4'hf)<<ea[1:0];
          end
        end

        // Do not reuse retiring slots until the following cycle. The two
        // dispatch lanes see the same pre-edge map plus lane 0's new version.
        if(push0) begin
          pc<=next0;
          valid[tail]<=1; sent[tail]<=0; done[tail]<=0; fault[tail]<=0;
          rpc[tail]<=pc; inst[tail]<=ins; predicted[tail]<=next0;
          dst[tail]<=dest(ins);
          src_a[tail]<=rename_src(rs1(ins),0);
          src_b[tail]<=rename_src(rs2(ins),0);
          if(dest(ins)!=0) map_tag[dest(ins)]<={1'b1,tail};
        end
        if(push1) begin
          pc<=next1;
          valid[t1]<=1; sent[t1]<=0; done[t1]<=0; fault[t1]<=0;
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
  always @(posedge clk) if(!reset) begin
    assert(count==$countones(valid) && count<=8);
    assert(tail==head+count[2:0]);
    assert(!retire1 || retire);
    assert(!(mem_read && |we));
    assert(!pending || (valid[load_tag] && !done[load_tag]));
    assert(!mem_read || ram || m==head);
    assert(!redirect || issue==0);
    for(int j=1;j<32;j++)
      if(map_tag[j][3]) assert(valid[map_tag[j][2:0]] && dst[map_tag[j][2:0]]==j[4:0]);
    for(int j=0;j<8;j++) if(valid[j]) begin
      if(src_a[j][3]) assert(valid[src_a[j][2:0]] && dst[src_a[j][2:0]]==rs1(inst[j]));
      if(src_b[j][3]) assert(valid[src_b[j][2:0]] && dst[src_b[j][2:0]]==rs2(inst[j]));
    end
  end
`endif
endmodule
