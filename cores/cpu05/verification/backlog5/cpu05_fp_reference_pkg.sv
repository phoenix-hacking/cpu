`timescale 1ns/1ps
// Independent verification arithmetic. Finite values use a 256-bit sliding
// significand and explicit binary exponent, never the DUT's fixed accumulator.
// Division is rounded from a rational remainder; square root compares candidate
// squares. There is no DPI, real/shortreal, DUT-package import or table lookup.
package cpu05_fp_reference_pkg;
  typedef bit [255:0] nat_t;
  typedef struct packed {bit [63:0] value; bit [4:0] flags; bit integer_result,illegal;} answer_t;
  typedef struct packed {bit sign; int cls; int exponent; bit [63:0] mantissa,encoding;} decoded_t;
  function automatic int highest(input nat_t n);
    for(int j=255;j>=0;j--) if(n[j]) return j;
    return -1;
  endfunction
  function automatic bit [63:0] packed_float(input bit d,s,input int e,input bit [63:0] f);
    if(d)return (64'(s)<<63)|(64'(e)<<52)|(f&64'h000fffffffffffff);
    return 64'hffffffff00000000|(64'(s)<<31)|(64'(e)<<23)|(f&64'h7fffff);
  endfunction
  function automatic bit [63:0] nan_value(input bit d);
    return d?64'h7ff8000000000000:64'hffffffff7fc00000;
  endfunction
  function automatic decoded_t decode_number(input bit [63:0] operand,input bit d);
    decoded_t a;
    int exponent_field,frac;
    a='0;a.encoding=operand;
    if(!d&&operand[63:32]!=32'hffffffff)a.encoding=64'hffffffff7fc00000;
    frac=d?52:23;
    a.sign=d?a.encoding[63]:a.encoding[31];
    exponent_field=d?int'(a.encoding[62:52]):int'(a.encoding[30:23]);
    a.mantissa=d?{12'b0,a.encoding[51:0]}:{41'b0,a.encoding[22:0]};
    a.exponent=(exponent_field!=0?exponent_field:1)-(d?1023:127)-frac;
    if(exponent_field==(d?2047:255))begin
      if(a.mantissa==0)a.cls=a.sign?0:7;
      else a.cls=a.mantissa[frac-1]?9:8;
    end else if(exponent_field==0)begin
      if(a.mantissa==0)a.cls=a.sign?3:4;
      else a.cls=a.sign?2:5;
    end else begin a.mantissa[frac]=1;a.cls=a.sign?1:6;end
    return a;
  endfunction
  function automatic bit is_nan(input decoded_t a);return a.cls>=8;endfunction
  function automatic bit is_inf(input decoded_t a);return a.cls==0||a.cls==7;endfunction
  function automatic bit is_zero(input decoded_t a);return a.cls==3||a.cls==4;endfunction
  function automatic bit increase(input int mode,input bit sign,input int half_order,input bit odd,exact);
    if(exact)return 0;
    case(mode)
      0:return half_order>0||(half_order==0&&odd);
      1:return 0;
      2:return sign;
      3:return !sign;
      4:return half_order>=0;
      default:return 0;
    endcase
  endfunction
  function automatic answer_t finish_round(input nat_t integer_part,input int low_exponent,
      input bit sign,d,input int mode,input int half_order,input bit exact);
    answer_t out;
    nat_t q;
    int p,top,ex,encoded;
    out='0;p=d?53:24;q=integer_part;
    if(increase(mode,sign,half_order,q[0],exact))q++;
    top=highest(q);ex=top+low_exponent;
    if(top>=p)begin q>>=top-p+1;low_exponent+=top-p+1;top=p-1;end
    if(ex>(d?1023:127))begin
      out.flags=5;
      if(mode==0||mode==4||(mode==2&&sign)||(mode==3&&!sign))
        out.value=packed_float(d,sign,d?2047:255,0);
      else out.value=packed_float(d,sign,d?2046:254,64'hffffffffffffffff);
      return out;
    end
    encoded=(top==p-1)?low_exponent+(p-1)+(d?1023:127):0;
    out.value=packed_float(d,sign,encoded,64'(q));
    if(!exact)begin out.flags[0]=1;out.flags[1]=encoded==0;end
    return out;
  endfunction
  function automatic answer_t round_scaled(input nat_t significand,input int exponent,
      input bit sign,d,input int mode);
    nat_t q,discarded,half;
    int p,top,cut,low,relation;
    bit exact;
    top=highest(significand);p=d?53:24;
    if(top<0)return finish_round(0,d?-1074:-149,sign,d,mode,-1,1);
    low=top+exponent-(p-1);
    if(low<(d?-1074:-149))low=d?-1074:-149;
    cut=low-exponent;q=0;discarded=0;half=0;relation=-1;exact=1;
    if(cut<=0)q=significand<<(-cut);
    else if(cut>256)begin q=0;exact=0;end
    else begin
      q=(cut==256)?nat_t'(0):(significand>>cut);
      discarded=significand-(q<<cut);exact=discarded==0;
      half=nat_t'(1)<<(cut-1);
      relation=discarded<half?-1:(discarded>half?1:0);
    end
    return finish_round(q,low,sign,d,mode,relation,exact);
  endfunction
  function automatic nat_t shift_sticky(input nat_t n,input int count);
    nat_t q;
    if(count<=0)return n<<(-count);
    if(count>=256)return nat_t'(n!=0);
    q=n>>count;
    if((q<<count)!=n)q[0]=1;
    return q;
  endfunction
  function automatic answer_t add_scaled(input nat_t aa,input int ae,input bit as,
      input nat_t bb,input int be,input bit bs,input bit d,input int mode);
    int ah,bh,unit;
    nat_t a,b,sum;
    bit sign;
    ah=highest(aa);bh=highest(bb);
    if(ah<0&&bh<0)return round_scaled(0,0,as==bs?as:(mode==2),d,mode);
    unit=((ah<0)?bh+be:((bh<0||ah+ae>bh+be)?ah+ae:bh+be))-240;
    a=shift_sticky(aa,unit-ae);b=shift_sticky(bb,unit-be);
    if(as==bs)begin sum=a+b;sign=as;end
    else if(a>b)begin sum=a-b;sign=as;end
    else if(b>a)begin sum=b-a;sign=bs;end
    else begin sum=0;sign=mode==2;end
    return round_scaled(sum,unit,sign,d,mode);
  endfunction
  function automatic answer_t ratio(input decoded_t a,b,input bit d,input int mode);
    nat_t numerator,denominator,q,remainder;
    int h,low,delta,relation;
    h=highest(nat_t'(a.mantissa))-highest(nat_t'(b.mantissa));
    if(h>=0)begin if(nat_t'(a.mantissa)<(nat_t'(b.mantissa)<<h))h--;end
    else if((nat_t'(a.mantissa)<<(-h))<nat_t'(b.mantissa))h--;
    h+=a.exponent-b.exponent;
    low=h-(d?52:23);if(low<(d?-1074:-149))low=d?-1074:-149;
    delta=a.exponent-b.exponent-low;
    numerator=nat_t'(a.mantissa);denominator=nat_t'(b.mantissa);
    if(delta< -200)return finish_round(0,low,a.sign^b.sign,d,mode,-1,0);
    if(delta>=0)numerator<<=delta;else denominator<<=(-delta);
    q=numerator/denominator;remainder=numerator-q*denominator;
    relation=(remainder<<1)<denominator?-1:((remainder<<1)>denominator?1:0);
    return finish_round(q,low,a.sign^b.sign,d,mode,relation,remainder==0);
  endfunction
  function automatic answer_t square_root(input decoded_t a,input bit d,input int mode);
    nat_t radicand,root,trial,middle;
    int h,low,shift,relation;
    h=highest(nat_t'(a.mantissa))+a.exponent;
    h=(h>=0)?h/2:-((-h+1)/2);
    low=h-(d?52:23);shift=a.exponent-2*low;
    radicand=nat_t'(a.mantissa)<<shift;root=0;
    for(int k=53;k>=0;k--)begin
      trial=root|(nat_t'(1)<<k);
      if(trial*trial<=radicand)root=trial;
    end
    middle=(2*root+1)*(2*root+1);
    relation=(radicand<<2)<middle?-1:((radicand<<2)>middle?1:0);
    return finish_round(root,low,0,d,mode,relation,root*root==radicand);
  endfunction
  function automatic answer_t to_integer(input decoded_t a,input int kind,mode);
    answer_t out;
    nat_t magnitude,whole,remainder,half,limit;
    int width,cut,relation;
    bit exact,invalid;
    out='0;out.integer_result=1;width=kind>=2?64:32;
    magnitude=nat_t'(a.mantissa);whole=0;remainder=0;half=0;relation=-1;exact=1;
    if(a.exponent>=0)whole=a.exponent>128?(nat_t'(1)<<200):(magnitude<<a.exponent);
    else begin
      cut=-a.exponent;
      whole=cut>=256?nat_t'(0):(magnitude>>cut);
      remainder=magnitude-(whole<<cut);exact=remainder==0;
      if(cut<=256)begin half=nat_t'(1)<<(cut-1);relation=remainder<half?-1:(remainder>half?1:0);end
    end
    if(increase(mode,a.sign,relation,whole[0],exact))whole++;
    limit=(nat_t'(1)<<(kind%2!=0?width:width-1))-(kind%2!=0||!a.sign?1:0);
    invalid=is_nan(a)||is_inf(a)||whole>limit||(kind%2!=0&&a.sign&&whole!=0);
    if(invalid)begin
      out.flags=16;
      if(kind%2!=0)out.value=(a.sign&&!is_nan(a))?64'b0:(width==64?64'hffffffffffffffff:64'hffffffff);
      else out.value=(a.sign&&!is_nan(a))?(64'd1<<(width-1)):((64'd1<<(width-1))-1);
    end else begin out.value=a.sign?-64'(whole):64'(whole);out.flags[0]=!exact;end
    if(width==32)out.value={{32{out.value[31]}},out.value[31:0]};
    return out;
  endfunction
  function automatic bit precedes(input decoded_t a,b);
    bit [63:0] am,bm;
    if(is_zero(a)&&is_zero(b))return 0;
    if(a.sign!=b.sign)return a.sign;
    am=a.encoding&64'h7fffffffffffffff;bm=b.encoding&64'h7fffffffffffffff;
    return a.sign?am>bm:am<bm;
  endfunction
  function automatic answer_t reference(input bit [31:0] instruction,input bit [63:0] aa,bb,cc,integer_input,input bit[2:0] dynamic_mode);
    answer_t out;
    decoded_t a,b,c;
    bit d,product_sign,addend_sign,sign;
    bit [63:0] integer_magnitude;
    nat_t product;
    int mode,operation,opcode,subkind;
    out='0;d=instruction[25];opcode=int'(instruction[6:0]);operation=int'(instruction[31:27]);
    mode=instruction[14:12]==7?int'(dynamic_mode):int'(instruction[14:12]);subkind=int'(instruction[24:20]);
    a=decode_number(aa,d);b=decode_number(bb,d);c=decode_number(cc,d);
    if(instruction[26])begin out.illegal=1;return out;end
    if(opcode==67||opcode==71||opcode==75||opcode==79)begin
      if(mode>4)begin out.illegal=1;return out;end
      product_sign=a.sign^b.sign^(opcode==75||opcode==79);
      addend_sign=c.sign^(opcode==71||opcode==79);
      out.value=nan_value(d);
      if((is_inf(a)&&is_zero(b))||(is_inf(b)&&is_zero(a)))begin out.flags=16;return out;end
      if(is_nan(a)||is_nan(b)||is_nan(c))begin out.flags[4]=a.cls==8||b.cls==8||c.cls==8;return out;end
      if((is_inf(a)||is_inf(b))&&is_inf(c)&&product_sign!=addend_sign)begin out.flags=16;return out;end
      if(is_inf(a)||is_inf(b))begin out.value=packed_float(d,product_sign,d?2047:255,0);return out;end
      if(is_inf(c))begin out.value=packed_float(d,addend_sign,d?2047:255,0);return out;end
      product=nat_t'(a.mantissa)*nat_t'(b.mantissa);
      return add_scaled(product,a.exponent+b.exponent,product_sign,nat_t'(c.mantissa),c.exponent,addend_sign,d,mode);
    end
    if(opcode!=83)begin out.illegal=1;return out;end
    case(operation)
      4:begin
        if(instruction[14:12]>2)begin out.illegal=1;return out;end
        sign=instruction[14:12]==0?b.sign:(instruction[14:12]==1?!b.sign:a.sign^b.sign);
        out.value=d?((a.encoding&64'h7fffffffffffffff)|(64'(sign)<<63)):
          (64'hffffffff00000000|(a.encoding&64'h7fffffff)|(64'(sign)<<31));return out;
      end
      5:begin
        if(instruction[14:12]>1)begin out.illegal=1;return out;end
        out.flags[4]=a.cls==8||b.cls==8;
        if(is_nan(a)&&is_nan(b))out.value=nan_value(d);
        else if(is_nan(a))out.value=b.encoding;
        else if(is_nan(b))out.value=a.encoding;
        else if(is_zero(a)&&is_zero(b))out.value=packed_float(d,instruction[12]?(a.sign&&b.sign):(a.sign||b.sign),0,0);
        else if(instruction[12])out.value=precedes(a,b)?b.encoding:a.encoding;
        else out.value=precedes(a,b)?a.encoding:b.encoding;
        return out;
      end
      20:begin
        out.integer_result=1;
        if(instruction[14:12]>2)begin out.illegal=1;return out;end
        if(is_nan(a)||is_nan(b))begin out.flags[4]=instruction[14:12]!=2||a.cls==8||b.cls==8;return out;end
        case(instruction[14:12])
          0:out.value=64'(!precedes(b,a));
          1:out.value=64'(precedes(a,b));
          2:out.value=64'(!precedes(a,b)&&!precedes(b,a));
          default:;
        endcase
        return out;
      end
      28:begin
        out.integer_result=1;
        if(subkind!=0||instruction[14:12]>1)begin out.illegal=1;return out;end
        if(instruction[12])out.value=64'd1<<a.cls;
        else out.value=d?aa:{{32{aa[31]}},aa[31:0]};return out;
      end
      30:begin
        if(subkind!=0||instruction[14:12]!=0)begin out.illegal=1;return out;end
        out.value=d?integer_input:(64'hffffffff00000000|{32'b0,integer_input[31:0]});return out;
      end
      default:;
    endcase
    if(mode>4)begin out.illegal=1;return out;end
    if(operation==24)begin
      if(subkind>3)begin out.illegal=1;return out;end
      return to_integer(a,subkind,mode);
    end
    if(operation==26)begin
      if(subkind>3)begin out.illegal=1;return out;end
      integer_magnitude=integer_input;
      if(subkind==0)integer_magnitude={{32{integer_input[31]}},integer_input[31:0]};
      if(subkind==1)integer_magnitude={32'b0,integer_input[31:0]};
      sign=subkind%2==0&&integer_magnitude[63];if(sign)integer_magnitude=-integer_magnitude;
      return round_scaled(nat_t'(integer_magnitude),0,sign,d,mode);
    end
    if(operation==8)begin
      if(subkind!=(d?0:1))begin out.illegal=1;return out;end
      a=decode_number(aa,!d);
      if(is_nan(a))begin out.value=nan_value(d);out.flags[4]=a.cls==8;return out;end
      if(is_inf(a))begin out.value=packed_float(d,a.sign,d?2047:255,0);return out;end
      return round_scaled(nat_t'(a.mantissa),a.exponent,a.sign,d,mode);
    end
    if(!(operation inside {0,1,2,3,11})||(operation==11&&subkind!=0))begin out.illegal=1;return out;end
    if(is_nan(a)||(operation!=11&&is_nan(b)))begin
      out.value=nan_value(d);out.flags[4]=a.cls==8||(operation!=11&&b.cls==8);return out;
    end
    if(operation==0||operation==1)begin
      sign=b.sign^(operation==1);
      if(is_inf(a)&&is_inf(b)&&a.sign!=sign)begin out.value=nan_value(d);out.flags=16;return out;end
      if(is_inf(a)||is_inf(b))begin out.value=packed_float(d,is_inf(a)?a.sign:sign,d?2047:255,0);return out;end
      return add_scaled(nat_t'(a.mantissa),a.exponent,a.sign,nat_t'(b.mantissa),b.exponent,sign,d,mode);
    end
    if(operation==2)begin
      sign=a.sign^b.sign;
      if((is_inf(a)&&is_zero(b))||(is_inf(b)&&is_zero(a)))begin out.value=nan_value(d);out.flags=16;return out;end
      if(is_inf(a)||is_inf(b))begin out.value=packed_float(d,sign,d?2047:255,0);return out;end
      return round_scaled(nat_t'(a.mantissa)*nat_t'(b.mantissa),a.exponent+b.exponent,sign,d,mode);
    end
    if(operation==3)begin
      sign=a.sign^b.sign;
      if((is_inf(a)&&is_inf(b))||(is_zero(a)&&is_zero(b)))begin out.value=nan_value(d);out.flags=16;return out;end
      if(is_inf(a)||is_zero(b))begin out.value=packed_float(d,sign,d?2047:255,0);out.flags[3]=!is_inf(a);return out;end
      if(is_inf(b)||is_zero(a))begin out.value=packed_float(d,sign,0,0);return out;end
      return ratio(a,b,d,mode);
    end
    if(a.sign&&!is_zero(a))begin out.value=nan_value(d);out.flags=16;return out;end
    if(is_inf(a)||is_zero(a))begin out.value=packed_float(d,a.sign,is_inf(a)?(d?2047:255):0,0);return out;end
    return square_root(a,d,mode);
  endfunction
endpackage
