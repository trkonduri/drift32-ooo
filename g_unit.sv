// Isolated extension instruction at the head of an otherwise drained ROB.
// RAM is single-hart, single-master. No other port can modify reservations.
module g_unit(input wire clk,reset,active,invalidate,
  input wire [31:0] i,a,b,data,
  output logic [31:0] addr,out_data,val,
  output logic rd,wr,finish,bad);
  wire [6:0] op=i[6:0];
  wire [4:0] fn=i[31:27], s=i[19:15], t=i[24:20], d=i[11:7];
  wire [2:0] f=i[14:12];
  logic [63:0] fp[0:31];
  logic [7:0] fcsr;
  logic second,reserved;
  logic [31:0] low,reservation;
  wire sc_ok=reserved && reservation==a;
  wire fp_op=op==7'h53 || op==7'h43 || op==7'h47 || op==7'h4b || op==7'h4f;
  wire [63:0] fp_result;
  wire [4:0] flags;
  wire fp_bad,fp_int,fp_ready;
  rv_fp arithmetic(i,a,fp[s],fp[t],fp[i[31:27]],
                   fcsr[7:5],fp_result,flags,fp_int,fp_ready,fp_bad);

  // Multiply with independently sign-extended operands for MULHSU.
  wire signed [32:0] mx={a[31] && f!=3,a}, my={b[31] && f<2,b};
  wire signed [65:0] product=mx*my;
  wire overflow=a==32'h80000000 && b==32'hffffffff;
  wire [31:0] offset={{20{i[31]}},i[31:25],op==7'h27 ? d:t};
  wire [31:0] base=a+offset;
  wire [7:0] csr_src=f[2] ? {3'b0,s}:a[7:0];
  logic [7:0] old,new_csr;
  always_comb begin
    case(i[31:20])
      1:old={3'b0,fcsr[4:0]};
      2:old={5'b0,fcsr[7:5]};
      default:old=fcsr;
    endcase
    case(f[1:0])
      1:new_csr=csr_src;
      2:new_csr=old|csr_src;
      default:new_csr=old&~csr_src;
    endcase
  end
  always_comb begin
    finish=1; bad=0; val=0; addr=0; out_data=0; rd=0; wr=0;
    case(op)
      7'h33: case(f)
        0:val=product[31:0];
        1,2,3:val=product[63:32];
        4:val=b==0 ? '1 : overflow ? a : $unsigned($signed(a)/$signed(b));
        5:val=b==0 ? '1 : a/b;
        6:val=b==0 ? a : overflow ? 0 : $unsigned($signed(a)%$signed(b));
        7:val=b==0 ? a : a%b;
      endcase
      7'h0f: ; // No I-cache. Dispatch stopped before FENCE.I.
      7'h73: begin
        bad=f[1:0]==0 || i[31:20]<1 || i[31:20]>3;
        val={24'b0,old};
      end
      7'h07,7'h27: begin
        bad=(f!=2 && f!=3) || base>=65536 || |base[1:0] || (f==3 && base[2]);
        addr=base+(second ? 4:0);
        finish=bad || second || f==2;
        rd=active && !bad && op==7'h07;
        wr=active && !bad && op==7'h27;
        out_data=second ? fp[t][63:32] : fp[t][31:0];
      end
      7'h2f: begin
        addr=a;
        bad=f!=2 || |a[1:0] || a>=65536;
        val=low;
        case(fn)
          2:begin bad=bad || t!=0; val=data; end // LR.W
          3:begin val={31'b0,!sc_ok}; out_data=b; end
          1:out_data=b;
          0:out_data=low+b;
          4:out_data=low^b;
          12:out_data=low&b;
          8:out_data=low|b;
          16:out_data=$signed(low)<$signed(b) ? low:b;
          20:out_data=$signed(low)>$signed(b) ? low:b;
          24:out_data=low<b ? low:b;
          28:out_data=low>b ? low:b;
          default:bad=1;
        endcase
        rd=active && !bad && !second && fn!=3;
        wr=active && !bad && (second || (fn==3 && sc_ok));
        finish=bad || second || fn==2 || fn==3;
      end
      default:begin
        bad=!fp_op || fp_bad; finish=bad || fp_ready;
        val=fp_result[31:0];
      end
    endcase
  end
  always_ff @(posedge clk) begin
    if(reset) begin
      second<=0; reserved<=0; fcsr<=0;
    end else begin
      if(invalidate) reserved<=0;
      if(active) begin
        if(!finish && (op==7'h07 || op==7'h27 || op==7'h2f)) begin
          second<=1; low<=data;
        end
        if(finish) begin
          second<=0;
          if(!bad) begin
            if(op==7'h2f) begin reserved<=fn==2; reservation<=a; end
            if(op==7'h27) reserved<=0;
            if(op==7'h07) fp[d]<=second ? {data,low}:{32'hffffffff,data};
            if(fp_op) begin
              if(!fp_int) fp[d]<=fp_result;
              fcsr[4:0]<=fcsr[4:0]|flags;
            end
            if(op==7'h73) case(i[31:20])
              1:fcsr[4:0]<=new_csr[4:0];
              2:fcsr[7:5]<=new_csr[2:0];
              default:fcsr<=new_csr;
            endcase
          end
        end
      end
    end
  end
endmodule
