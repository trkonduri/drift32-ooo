// One combinational RV32I integer/branch pipe. The scheduler owns validity.
module int_pipe(
  input wire [31:0] ei, epc, a, b,
  output logic [31:0] result, npc,
  output logic bad
);
  wire [6:0] op=ei[6:0], hi=ei[31:25];
  wire [2:0] f=ei[14:12];
  wire [31:0] imm={{20{ei[31]}},ei[31:20]};
  wire [31:0] upper={ei[31:12],12'b0};
  wire [31:0] rhs=op==7'h33 ? b:imm;
  logic take;
  always_comb begin
    npc=epc+4;
    result=npc;
    bad=0;
    take=0;
    case(op)
      7'h37: result=upper;
      7'h17: result=epc+upper;
      7'h6f: npc=epc+{{12{ei[31]}},ei[19:12],ei[20],ei[30:21],1'b0};
      7'h67: begin npc=(a+imm) & ~32'd1; bad=f!=0; end
      7'h63: begin
        case(f)
          0: take=a==b;
          1: take=a!=b;
          4: take=$signed(a)<$signed(b);
          5: take=$signed(a)>=$signed(b);
          6: take=a<b;
          7: take=a>=b;
          default: bad=1;
        endcase
        if(take) npc=epc+{{20{ei[31]}},ei[7],ei[30:25],ei[11:8],1'b0};
      end
      7'h13,7'h33: begin
        if(op==7'h33 || f==1 || f==5)
          bad=hi!=0 && !(hi==7'h20 && (f==5 || (op==7'h33 && f==0)));
        case(f)
          0: result=(op==7'h33 && ei[30]) ? a-rhs:a+rhs;
          1: result=a<<rhs[4:0];
          2: result={31'b0,$signed(a)<$signed(rhs)};
          3: result={31'b0,a<rhs};
          4: result=a^rhs;
          5: if(ei[30]) result=$signed(a)>>>rhs[4:0]; else result=a>>rhs[4:0];
          6: result=a|rhs;
          7: result=a&rhs;
        endcase
      end
      default: bad=1; // illegal encoding, ECALL or EBREAK
    endcase
    if (|npc[1:0]) bad=1;
  end
endmodule
