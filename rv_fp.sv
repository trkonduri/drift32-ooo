// Binary32/binary64 arithmetic using integer datapaths. Normalized operands
// have a leading bit at 52. Accumulation keeps the full product until round.
module rv_fp(input wire [31:0] i,x,
  input wire [63:0] fa,fb,fc,input wire [2:0] frm,
  output logic [63:0] result,output logic [4:0] flags,
  output logic to_int,output wire ready,output logic illegal);
  assign ready=1;
  typedef struct packed {
    logic sign,nan,snan,inf,zero;
    logic signed [15:0] e;
    logic [52:0] m;
  } num;
  function automatic num unpack_fp(input [63:0] raw,input logic dbl);
    num n;
    logic [63:0] u;
    logic [10:0] exp;
    logic [51:0] frac;
    begin
      u=(!dbl && !(&raw[63:32])) ? 64'hffffffff7fc00000:raw;
      n='0;
      n.sign=dbl ? u[63]:u[31];
      exp=dbl ? u[62:52]:{3'b0,u[30:23]};
      frac=dbl ? u[51:0]:{u[22:0],29'b0};
      n.nan=exp==(dbl ? 2047:255) && frac!=0;
      n.snan=n.nan && !frac[51];
      n.inf=exp==(dbl ? 2047:255) && frac==0;
      n.zero=exp==0 && frac==0;
      n.e=(exp==0 ? 16'd1:{5'b0,exp})-(dbl ? 16'd1023:16'd127);
      n.m={exp!=0,frac};
      for(int k=0;k<52;k++) if(!n.zero && !n.m[52]) begin
        n.m=n.m<<1; n.e=n.e-1'b1;
      end
      unpack_fp=n;
    end
  endfunction
  function automatic [111:0] jam(input [111:0] v,input integer shift);
    logic [111:0] y;
    begin
      y=shift>=112 ? 0:v>>shift;
      y[0]=y[0] || (v!=(y<<shift));
      jam=y;
    end
  endfunction
  function automatic inc(input logic sign,input [2:0] rm,input [3:0] bits);
    case(rm)
      0:inc=bits[2] && (bits[3] || |bits[1:0]);
      2:inc=sign && |bits[2:0];
      3:inc=!sign && |bits[2:0];
      4:inc=bits[2];
      default:inc=0;
    endcase
  endfunction
  function automatic [63:0] encode(input logic dbl,sign,input [10:0] exp,input [51:0] frac);
    encode=dbl ? {sign,exp,frac}:{32'hffffffff,sign,exp[7:0],frac[22:0]};
  endfunction
  // mag * 2^(e-108). Result layout is NV,DZ,OF,UF,NX followed by data.
  function automatic [68:0] pack_fp(input logic dbl,sign,input integer e,
                                    input [111:0] mag,input [2:0] rm);
    integer bias,top,be;
    logic [111:0] v;
    logic [53:0] q;
    logic nx,sat;
    begin
      bias=dbl ? 1023:127; top=dbl ? 52:23;
      v=mag;
      for(int k=0;k<3;k++) if(|v[111:109]) begin v=jam(v,1); e=e+1; end
      for(int k=0;k<108;k++) if(!v[108]) begin v=v<<1; e=e-1; end
      if(e<1-bias) begin v=jam(v,1-bias-e); e=1-bias; end
      v=jam(v,105-top);
      nx=|v[2:0];
      q={1'b0,v[55:3]}+54'(inc(sign,rm,v[3:0]));
      if(q[top+1]) begin q=q>>1; e=e+1; end
      be=q[top] ? e+bias:0;
      sat=rm==1 || (rm==2 && !sign) || (rm==3 && sign);
      if(mag==0) pack_fp={5'b0,encode(dbl,sign,0,0)};
      else if(e>bias) pack_fp={5'b00101,encode(dbl,sign,
             (dbl ? 11'd2047:11'd255)-11'(sat),{52{sat}})};
      else pack_fp={3'b0,nx && be==0,nx,encode(dbl,sign,be[10:0],q[51:0])};
    end
  endfunction
  // Integer square root, consuming two radicand bits per step.
  function automatic [55:0] root(input [111:0] n);
    logic [57:0] remn,trial;
    logic [55:0] r;
    begin
      r=0; remn=0;
      for(int j=55;j>=0;j--) begin
        remn={remn[55:0],n[j*2+:2]};
        trial={r,2'b01};
        r=r<<1;
        if(remn>=trial) begin remn=remn-trial; r[0]=1; end
      end
      r[0]=r[0] || |remn;
      root=r;
    end
  endfunction
  wire [4:0] fn=i[31:27],rs2=i[24:20];
  wire [2:0] f=i[14:12], rm=f==7 ? frm:f;
  wire fused=i[6:0]!=7'h53;
  wire dbl=i[25],src_d=(!fused && fn==8) ? !dbl:dbl;
  num a,b,c;
  logic [111:0] u,v,m,den;
  logic [105:0] prod;
  logic [63:0] nanval,aa,bb;
  logic az,bz,eq,lt,sm,sn,badmul,invalid,uses_rm,neg;
  logic [32:0] integer_mag;
  integer ea,eb,ec,ex,ey;
  always_comb begin
    a=unpack_fp(fa,src_d); b=unpack_fp(fb,dbl); c=unpack_fp(fc,dbl);
    ea=32'($signed(a.e)); eb=32'($signed(b.e)); ec=32'($signed(c.e));
    nanval=dbl ? 64'h7ff8000000000000:64'hffffffff7fc00000;
    aa=dbl ? fa:(&fa[63:32] ? fa:nanval);
    bb=dbl ? fb:(&fb[63:32] ? fb:nanval);
    eq=(aa==bb || (a.zero && b.zero)) && !a.nan && !b.nan;
    lt=!eq && !a.nan && !b.nan && (a.sign!=b.sign ? a.sign:(a.sign ? aa>bb:aa<bb));
    to_int=0; illegal=i[26]; flags=0; result=0; uses_rm=1;
    u=0; v=0; m=0; den=0; ex=0; ey=0; neg=0; integer_mag=0;
    prod=a.m*b.m; sm=a.sign^b.sign; sn=0;
    badmul=(a.zero && b.inf)||(a.inf && b.zero);
    invalid=a.snan || b.snan;
    az=a.zero; bz=b.zero;
    if(fused || fn<=2) begin
      // ADD, SUB, MUL and four signed fused forms share an aligned adder.
      if(fused || fn==2) begin
        sm=sm^(fused && i[3]); sn=c.sign^i[2];
        u={2'b0,prod,4'b0}; ex=ea+eb;
        v=fused ? {3'b0,c.m,56'b0}:0; ey=ec;
        az=a.zero || b.zero; bz=!fused || c.zero;
        invalid=invalid || badmul || (fused && c.snan) ||
          (fused && (a.inf || b.inf) && !a.nan && !b.nan && c.inf && sm!=sn);
      end else begin
        sm=a.sign; sn=b.sign^fn[0];
        u={3'b0,a.m,56'b0}; v={3'b0,b.m,56'b0}; ex=ea; ey=eb;
        invalid=invalid || (a.inf && b.inf && sm!=sn);
      end
      if(az) ex=ey;
      if(bz) ey=ex;
      if(ex>ey) v=jam(v,ex-ey);
      else begin u=jam(u,ey-ex); ex=ey; end
      if(sm==sn) begin m=u+v; neg=sm; end
      else if(u>v) begin m=u-v; neg=sm; end
      else begin m=v-u; neg=u==v ? rm==2:sn; end
      if(!fused && fn==2) neg=sm;
      if(invalid || a.nan || b.nan || (fused && c.nan)) begin
        result=nanval; flags[4]=invalid;
      end else if(a.inf || b.inf || (fused && c.inf)) begin
        if(fused || fn==2) neg=(a.inf || b.inf) ? sm:sn;
        else neg=a.inf ? sm:sn;
        result=encode(dbl,neg,11'h7ff,0);
      end else {flags,result}=pack_fp(dbl,neg,ex,m,rm);
    end else case(fn)
      3:begin // divide
        invalid=invalid || (a.inf && b.inf) || (az && bz);
        if(invalid || a.nan || b.nan) begin result=nanval; flags[4]=invalid; end
        else if(a.inf || bz) begin result=encode(dbl,sm,11'h7ff,0); flags[3]=!a.inf; end
        else if(az || b.inf) result=encode(dbl,sm,0,0);
        else begin
          u={3'b0,a.m,56'b0}; den={59'b0,b.m};
          v=u/den; v[0]=v[0] || |(u%den);
          {flags,result}=pack_fp(dbl,sm,ea-eb,v<<52,rm);
        end
      end
      11:begin // sqrt
        illegal=illegal || rs2!=0;
        if(a.nan || (a.sign && !az)) begin result=nanval; flags[4]=a.snan || !a.nan; end
        else if(a.inf || az) result=aa;
        else begin
          u={1'b0,a.m,58'b0}<<ea[0];
          {flags,result}=pack_fp(dbl,0,ea>>>1,{3'b0,root(u),53'b0},rm);
        end
      end
      4:begin
        uses_rm=0; illegal=illegal || f>2;
        neg=f==0 ? b.sign:f==1 ? !b.sign:a.sign^b.sign;
        result=aa; if(dbl) result[63]=neg; else result[31]=neg;
      end
      5:begin
        uses_rm=0; illegal=illegal || f>1; flags[4]=invalid;
        if(a.nan && b.nan) result=nanval;
        else if(a.nan) result=bb;
        else if(b.nan) result=aa;
        else result=((lt || (eq && a.sign))^f[0]) ? aa:bb;
      end
      8:begin
        illegal=illegal || rs2!=(dbl ? 0:1);
        if(a.nan) begin flags[4]=a.snan; result=nanval; end
        else if(a.inf) result=encode(dbl,a.sign,11'h7ff,0);
        else {flags,result}=pack_fp(dbl,a.sign,ea,{3'b0,a.m,56'b0},rm);
      end
      20:begin
        uses_rm=0; to_int=1; illegal=illegal || f>2;
        flags[4]=invalid || (f!=2 && (a.nan || b.nan));
        result[0]=f==2 ? eq:f==1 ? lt:lt || eq;
      end
      24:begin // FCVT.W[U].S/D
        to_int=1; illegal=illegal || rs2>1;
        u=jam({3'b0,a.m,56'b0},105-((ea>32) ? 32:ea));
        integer_mag=u[35:3]+33'(inc(a.sign,rm,u[3:0]));
        if(a.nan || a.inf || ea>31 ||
            (rs2[0] ? (a.sign && integer_mag!=0) || integer_mag[32] :
            integer_mag>(a.sign ? 33'h080000000:33'h07fffffff))) begin
          flags[4]=1;
          if(rs2[0]) result[31:0]=a.sign && !a.nan ? 0:32'hffffffff;
          else result[31:0]=a.sign && !a.nan ? 32'h80000000:32'h7fffffff;
        end else begin
          flags[0]=|u[2:0]; result[31:0]=a.sign ? -integer_mag[31:0]:integer_mag[31:0];
        end
      end
      26:begin
        illegal=illegal || rs2>1;
        neg=!rs2[0] && x[31];
        u={4'b0,(neg ? -x:x),76'b0};
        {flags,result}=pack_fp(dbl,neg,32,u,rm);
      end
      28:begin
        uses_rm=0; to_int=1; illegal=illegal || rs2!=0 || f>1 || (dbl && f==0);
        if(f==0) result[31:0]=fa[31:0];
        else if(a.nan) result[a.snan ? 8:9]=1;
        else if(a.inf) result[a.sign ? 0:7]=1;
        else if(az) result[a.sign ? 3:4]=1;
        else if(ea<(dbl ? -1022:-126)) result[a.sign ? 2:5]=1;
        else result[a.sign ? 1:6]=1;
      end
      30:begin
        uses_rm=0; illegal=illegal || dbl || f!=0 || rs2!=0;
        result={32'hffffffff,x};
      end
      default:illegal=1;
    endcase
    if(uses_rm && rm>4) illegal=1;
  end
endmodule
