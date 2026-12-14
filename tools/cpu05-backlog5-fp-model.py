#!/usr/bin/env python3
"""Exact integer/rational witness generator, independent of the SV reference/DUT.

This model selects coverage witnesses and separately checks the pinned external
SoftFloat corpus. Active numerical checking in simulation is SystemVerilog.
"""
from __future__ import annotations
import itertools,json,math,random
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
OUT=ROOT/'cores/cpu05/verification/backlog5'
MASK=(1<<64)-1
NAMES=['add','sub','mul','div','sqrt','fmadd','fmsub','fnmsub','fnmadd','min','max','eq','lt','le','class','sgnj','sgnjn','sgnjx','to_w','to_wu','to_l','to_lu','from_w','from_wu','from_l','from_lu','cross','move_to_int','move_from_int']
BINARY={0,1,2,3,9,10,11,12,13,15,16,17};FMA={5,6,7,8};INT={22,23,24,25,28}
# These are semantic IEEE operand classes, including sign where sign changes
# whether overflow/cancellation can occur. Unused operands are explicitly '-'.
CLASSES=['negative_infinity','negative_normal','negative_subnormal','negative_zero','positive_zero','positive_subnormal','positive_normal','positive_infinity','signaling_nan','quiet_nan']
def pack(d,s,e,f):
 return ((int(s)<<(63 if d else 31))|(int(e)<<(52 if d else 23))|(f&((1<<(52 if d else 23))-1))|(0 if d else 0xffffffff00000000))&MASK
def nan(d):return pack(d,0,2047 if d else 255,1<<(51 if d else 22))
def dec(raw,d):
 if not d and raw>>32!=0xffffffff:raw=nan(d)
 p=52 if d else 23;ef=(raw>>p)&((1<<(11 if d else 8))-1);s=(raw>>(63 if d else 31))&1;sig=raw&((1<<p)-1)
 exponent=(ef or 1)-(1023 if d else 127)-p
 if ef==(2047 if d else 255):c=(0 if s else 7) if sig==0 else (9 if sig>>(p-1) else 8)
 elif ef==0:c=(3 if s else 4) if sig==0 else (2 if s else 5)
 else:c=1 if s else 6;sig|=1<<p
 return dict(s=s,c=c,m=sig,e=exponent,raw=raw)
def inc(mode,sign,q,rem,den):
 if not rem:return 0
 return int((mode==0 and (2*rem>den or (2*rem==den and q&1)))or(mode==2 and sign)or(mode==3 and not sign)or(mode==4 and 2*rem>=den))
def finalize(q,unit,sign,d,mode,rem=0,den=1):
 q+=inc(mode,sign,q,rem,den);p=53 if d else 24;h=q.bit_length()-1
 if h+unit>(1023 if d else 127):
  infinite=mode in (0,4)or(mode==2 and sign)or(mode==3 and not sign)
  return(pack(d,sign,(2047 if d else 255) if infinite else (2046 if d else 254),0 if infinite else MASK),5,0,0)
 if h>=p:q>>=h-p+1;unit+=h-p+1;h=p-1
 ef=unit+(p-1)+(1023 if d else 127) if h==p-1 else 0
 return(pack(d,sign,ef,q),int(bool(rem))|(2 if rem and ef==0 else 0),0,0)
def scale_round(m,e,s,d,rm):
 if not m:return(pack(d,s,0,0),0,0,0)
 unit=max(m.bit_length()-1+e-(52 if d else 23),-1074 if d else -149);shift=unit-e
 if shift<=0:q,rem,den=m<<(-shift),0,1
 else:den=1<<shift;q,rem=divmod(m,den)
 return finalize(q,unit,s,d,rm,rem,den)
def add(a,ae,asign,b,be,bsign,d,rm):
 e=min(ae,be);v=(-1 if asign else 1)*(a<<(ae-e))+(-1 if bsign else 1)*(b<<(be-e))
 s=int(v<0) if v else(asign if asign==bsign else int(rm==2))
 return scale_round(abs(v),e,s,d,rm)
def encode(op,d,rm):
 if op in FMA:return (d<<25)|(rm<<12)|(67+4*(op-5))
 group={0:0,1:1,2:2,3:3,4:11,9:5,10:5,11:20,12:20,13:20,14:28,15:4,16:4,17:4,18:24,19:24,20:24,21:24,22:26,23:26,24:26,25:26,26:8,27:28,28:30}[op]
 rs2=2
 if op==4 or op in(14,27,28):rs2=0
 if 18<=op<=21:rs2=op-18
 if 22<=op<=25:rs2=op-22
 if op==26:rs2=0 if d else 1
 f=rm
 if op in(9,10):f=op-9
 if op in(11,12,13):f=13-op
 if op==14:f=1
 if op in(15,16,17):f=op-15
 if op in(27,28):f=0
 return(group<<27)|(d<<25)|(rs2<<20)|(f<<12)|83
def op_from_encoding(i):
 code=i&127;g=i>>27;f=(i>>12)&7;k=(i>>20)&31
 if code in(67,71,75,79):return 5+(code-67)//4
 if code!=83:return None
 if g in(0,1,2,3):return g
 if g==11:return 4
 if g==4:return 15+f
 if g==5:return 9+f
 if g==20:return 13-f
 if g==28:return 14 if f else 27
 if g==30:return 28
 if g==24:return 18+k
 if g==26:return 22+k
 if g==8:return 26
 return None
def evaluate(op,d,rm,av,bv=0,cv=0,iv=0):
 a,b,c=(dec(v,d)for v in(av,bv,cv));A=a['c'];B=b['c'];C=c['c'];sign=a['s']^b['s']
 z=lambda n:n['c']in(3,4);inf=lambda n:n['c']in(0,7);isnan=lambda n:n['c']>=8
 nz=lambda s:(pack(d,s,0,0),0,0,0)
 ni=lambda s:(pack(d,s,2047 if d else 255,0),0,0,0)
 nn=lambda invalid:(nan(d),16 if invalid else 0,0,0)
 less=lambda x,y:False if z(x)and z(y) else(bool(x['s']) if x['s']!=y['s'] else (x['raw']>y['raw'] if x['s'] else x['raw']<y['raw']))
 if op in FMA:
  sign^=op in(7,8);cs=c['s']^(op in(6,8))
  if (inf(a)and z(b))or(inf(b)and z(a)):return nn(True)
  if isnan(a)or isnan(b)or isnan(c):return nn(8 in(A,B,C))
  if(inf(a)or inf(b))and inf(c)and sign!=cs:return nn(True)
  if inf(a)or inf(b):return ni(sign)
  if inf(c):return ni(cs)
  return add(a['m']*b['m'],a['e']+b['e'],sign,c['m'],c['e'],cs,d,rm)
 if op in(15,16,17):
  s=b['s'] if op==15 else(1-b['s'] if op==16 else sign)
  return((a['raw']&~(1<<(63 if d else 31)))|(s<<(63 if d else 31)),0,0,0)
 if op in(9,10):
  fl=16 if 8 in(A,B)else 0
  if isnan(a)and isnan(b):v=nan(d)
  elif isnan(a):v=b['raw']
  elif isnan(b):v=a['raw']
  elif z(a)and z(b):v=pack(d,a['s']&b['s'] if op==10 else a['s']|b['s'],0,0)
  elif op==9:v=a['raw'] if less(a,b)else b['raw']
  else:v=b['raw'] if less(a,b)else a['raw']
  return(v,fl,0,0)
 if op in(11,12,13):
  if isnan(a)or isnan(b):return(0,16 if op!=11 or 8 in(A,B)else 0,1,0)
  return(int((not less(a,b)and not less(b,a))if op==11 else less(a,b)if op==12 else not less(b,a)),0,1,0)
 if op==14:return(1<<A,0,1,0)
 if op==27:return((av if d else (av&0xffffffff)| (0xffffffff00000000 if av&(1<<31)else 0)),0,1,0)
 if op==28:return(iv if d else 0xffffffff00000000|(iv&0xffffffff),0,0,0)
 if op in(18,19,20,21):
  kind=op-18;w=64 if kind>=2 else 32;unsigned=bool(kind&1)
  if a['e']>=0:q,rem,den=a['m']<<a['e'],0,1
  else:den=1<<(-a['e']);q,rem=divmod(a['m'],den)
  q+=inc(rm,a['s'],q,rem,den);limit=(1<<(w if unsigned else w-1))-(1 if unsigned or not a['s']else 0)
  invalid=isnan(a)or inf(a)or q>limit or(unsigned and a['s']and q!=0)
  if invalid:
   if unsigned:v=0 if a['s']and not isnan(a)else(1<<w)-1
   else:v=1<<(w-1)if a['s']and not isnan(a)else(1<<(w-1))-1
  else:v=(-q if a['s']else q)&MASK
  if w==32:v=(v&0xffffffff)|(0xffffffff00000000 if v&(1<<31)else 0)
  return(v,16 if invalid else int(bool(rem)),1,0)
 if op in(22,23,24,25):
  kind=op-22;w=64 if kind>=2 else 32;v=iv&((1<<w)-1)
  if not kind&1 and v&(1<<(w-1)):v-=1<<w
  return scale_round(abs(v),0,int(v<0),d,rm)
 if op==26:
  a=dec(av,not d)
  if isnan(a):return nn(a['c']==8)
  if inf(a):return ni(a['s'])
  return scale_round(a['m'],a['e'],a['s'],d,rm)
 if isnan(a)or(op!=4 and isnan(b)):return nn(A==8 or(op!=4 and B==8))
 if op in(0,1):
  bs=b['s']^(op==1)
  if inf(a)and inf(b)and a['s']!=bs:return nn(True)
  if inf(a):return ni(a['s'])
  if inf(b):return ni(bs)
  return add(a['m'],a['e'],a['s'],b['m'],b['e'],bs,d,rm)
 if op==2:
  if (inf(a)and z(b))or(inf(b)and z(a)):return nn(True)
  if inf(a)or inf(b):return ni(sign)
  return scale_round(a['m']*b['m'],a['e']+b['e'],sign,d,rm)
 if op==3:
  if(inf(a)and inf(b))or(z(a)and z(b)):return nn(True)
  if inf(a):return ni(sign)
  if inf(b)or z(a):return nz(sign)
  if z(b):v=ni(sign);return(v[0],8,0,0)
  h=a['m'].bit_length()-b['m'].bit_length()
  if (a['m']<(b['m']<<h))if h>=0 else((a['m']<<(-h))<b['m']):h-=1
  unit=max(h+a['e']-b['e']-(52 if d else 23),-1074 if d else-149);shift=a['e']-b['e']-unit
  n,de=(a['m']<<shift,b['m'])if shift>=0 else(a['m'],b['m']<<(-shift));q,rem=divmod(n,de)
  return finalize(q,unit,sign,d,rm,rem,de)
 if op==4:
  if a['s']and not z(a):return nn(True)
  if inf(a):return ni(0)
  if z(a):return nz(a['s'])
  h=(a['m'].bit_length()-1+a['e'])//2;unit=h-(52 if d else 23);n=a['m']<<(a['e']-2*unit)
  q=math.isqrt(n);exact=q*q==n;comparison=(n<<2)-(2*q+1)**2
  # Rational surrogate preserves the exact midpoint relation and inexactness.
  return finalize(q,unit,0,d,rm,0 if exact else(1 if comparison<0 else 2 if comparison==0 else 3),4)
 raise ValueError(op)
def validate_corpus():
 count=0
 for p in sorted((ROOT/'cores/cpu05/verification/vectors/fp').glob('*.hex')):
  for line in p.read_text().splitlines():
   i,a,b,c,x,frm,v,f,inte,bad=(int(k,16)for k in line.split());op=op_from_encoding(i);d=(i>>25)&1;rm=frm if(i>>12)&7==7 else(i>>12)&7
   actual=evaluate(op,d,rm,a,b,c,x)
   if actual!=(v,f,inte,bad):raise ValueError(f'Python/external mismatch {p.name} row={count} {i:x} got={actual} expected={(v,f,inte,bad)}')
   count+=1
 if count!=17856:raise ValueError('incomplete independent corpus')
 return count

def classes_for(op):
 if op in INT:return list(itertools.product(range(10),[-1],[-1]))
 return list(itertools.product(range(10),range(10)if op in BINARY or op in FMA else[-1],range(10)if op in FMA else[-1]))
def allowed_flags(op,d,A,B=-1,C=-1):
 """Analytical reachability in coarse operand classes; no observed DUT inputs.

 The finite rules rely on exact representability, sign/magnitude bounds,
 Sterbenz cancellation, after-rounding tininess and exception precedence.
 All six legal flag outcomes are enumerated, and other combinations excluded.
 """
 inf=lambda k:k in(0,7);z=lambda k:k in(3,4);sub=lambda k:k in(2,5);normal=lambda k:k in(1,6);s=lambda k:k in(0,1,2,3)
 if op==28:return{0}
 if op in(22,23,24,25):
  # Integer classes are concrete distinct raw bit equivalence boundaries;
  # each is fully defined in integer_values(), independent of FP classes.
  return {evaluate(op,d,rm,0,iv=integer_values()[A])[1]for rm in range(5)}
 if op in(15,16,17,14,27):return{0}
 if op in(9,10):return{16 if 8 in(A,B)else 0}
 if op in(11,12,13):return{16 if 8 in(A,B)or(op!=11 and 9 in(A,B))else 0}
 if op in FMA:
  ps=s(A)^s(B)^(op in(7,8));cs=s(C)^(op in(6,8))
  if(inf(A)and z(B))or(inf(B)and z(A)):return{16}
  if max(A,B,C)>=8:return{16 if 8 in(A,B,C)else 0}
  if(inf(A)or inf(B))and inf(C)and ps!=cs:return{16}
  if inf(A)or inf(B)or inf(C)or z(A)or z(B):return{0}
  if z(C):
   if sub(A)and sub(B):return{3}
   return{0,1,3,5}if normal(A)and normal(B)else{0,1,3}
  if sub(A)and sub(B):
   if normal(C):return{1,5}if ps==cs else{1,3}
   return{1,3}if ps==cs else{3}
  if normal(A)and normal(B):return{0,1,5}if normal(C)and ps==cs else{0,1,3,5}
  if sub(C):return{0,1,3}
  return{0,1,5}if ps==cs else{0,1,3}
 if op==26:
  if A>=8:return{16 if A==8 else 0}
  if inf(A)or z(A)or d:return{0}
  if sub(A):return{3}
  return{0,1,3,5}
 if op in(18,19,20,21):
  if inf(A)or A>=8:return{16}
  if z(A):return{0}
  unsigned=op in(19,21)
  if sub(A):return{1,16}if unsigned and s(A)else{1}
  return{1,16}if unsigned and s(A)else{0,1,16}
 if A>=8 or(op!=4 and B>=8):return{16 if A==8 or(op!=4 and B==8)else 0}
 if op==4:
  if s(A)and not z(A):return{16}
  if inf(A)or z(A):return{0}
  return{0,1}
 if op in(0,1):
  bs=s(B)^(op==1)
  if inf(A)and inf(B)and s(A)!=bs:return{16}
  if inf(A)or inf(B)or z(A)or z(B)or(sub(A)and sub(B)):return{0}
  return{0,1,5}if s(A)==bs else{0,1}
 if op==2:
  if(inf(A)and z(B))or(inf(B)and z(A)):return{16}
  if inf(A)or inf(B)or z(A)or z(B):return{0}
  if sub(A)and sub(B):return{3}
  return{0,1,3,5}if normal(A)and normal(B)else{0,1,3}
 if op==3:
  if(inf(A)and inf(B))or(z(A)and z(B)):return{16}
  if inf(A)or inf(B)or z(A):return{0}
  if z(B):return{8}
  if sub(A)and sub(B):return{0,1}
  if sub(A):return{0,1,3}
  if sub(B):return{0,1,5}
  return{0,1,3,5}
 raise ValueError(op)

def integer_values():return[0,1,MASK,1<<31,(1<<31)-1,(1<<32)-1,1<<63,(1<<63)-1,(1<<53)+1,0x123456789abcdef1]
def representatives(d,c):
 frac=52 if d else 23;bias=1023 if d else 127;maxe=2047 if d else 255;mask=(1<<frac)-1
 s=c in(0,1,2,3)
 if c in(0,7):return[pack(d,s,maxe,0)]
 if c in(3,4):return[pack(d,s,0,0)]
 if c>=8:return[pack(d,0,maxe,1 if c==8 else 1<<(frac-1)),pack(d,1,maxe,mask if c==9 else (1<<(frac-1))-1)]
 if c in(2,5):return[pack(d,s,0,f)for f in dict.fromkeys([1,2,3,4,mask,mask-1,1<<(frac-1),(1<<(frac-1))+1])]
 fields=[(bias,0),(bias,1),(bias,1<<(frac-1)),(bias-1,mask),(bias+1,0),(bias-1,0),
         (1,0),(1,1),(1,mask),(2,0),(maxe-1,mask),(maxe-1,0),
         (bias+32,0),(bias+31,0),(bias+64,0),(bias+63,0),(bias-1,1),
         (bias-(bias//2),0),(bias-(bias//2),1),(bias-1,mask-1),(bias+2,1)]
 return[pack(d,s,e,f)for e,f in fields]
def witness_key(op,d,A,B,C,fl):return f'{NAMES[op]}/{d}/{A}/{B}/{C}/{fl}'
def create_witnesses():
 rng=random.Random(20261214);witnesses=[];contract={};missing=[]
 for op in range(29):
  for d in(0,1):
   for A,B,C in classes_for(op):
    flags=allowed_flags(op,d,A,B,C);key=f'{NAMES[op]}/{d}/{A}/{B}/{C}'
    contract[key]=sorted(flags);needed=set(flags)
    source_d=(not d)if op==26 else d
    av=representatives(source_d,A)if op not in INT else[0]
    bv=representatives(d,B)if B>=0 else[0];cv=representatives(d,C)if C>=0 else[0]
    x=integer_values()[A]if op in INT else 0
    values=itertools.product(av,bv,cv)
    # A small random prefix covers broad exponent arrangements early, followed
    # by a deterministic finite boundary product if any class/flag remains.
    prefix=[(rng.choice(av),rng.choice(bv),rng.choice(cv))for _ in range(24)]
    for a,b,c in itertools.chain(prefix,values):
     for rm in range(5):
      answer=evaluate(op,d,rm,a,b,c,x);fl=answer[1]
      if fl not in flags:raise ValueError(f'Analytical rule omitted reachable flag: {key} {fl} operands {a:x} {b:x} {c:x}')
      if fl in needed:
       witnesses.append({'key':witness_key(op,d,A,B,C,fl),'op':op,'precision':d,'classes':[A,B,C],'flags':fl,'rounding':rm,'instruction':encode(op,d,rm),'operands':[a,b,c,x],'answer':list(answer)})
       needed.remove(fl)
     if not needed:break
    if needed:missing.append({'key':key,'flags':sorted(needed)})
   print(f'Witness generation {NAMES[op]} precision={d}: {len(witnesses)} accepted; missing={len(missing)}',flush=True)
 return witnesses,contract,missing

def main():
 print('Independent Python/external corpus:',validate_corpus(),flush=True)
 witnesses,contract,missing=create_witnesses();OUT.mkdir(exist_ok=True,parents=True)
 (OUT/'fp-witnesses.json').write_text(json.dumps({'schema_version':1,'witnesses':witnesses,'contract':contract,'missing':missing},sort_keys=True,indent=2)+'\n')
 lines=[]
 for row in witnesses:
  fields=[row['instruction'],*row['operands'],row['rounding'],*row['answer']]
  lines.append(row['key']+' '+' '.join(f'{f:x}'for f in fields))
 (OUT/'fp-witnesses.hex').write_text('\n'.join(lines)+'\n')
 print('Witnesses',len(witnesses),'uncovered',len(missing))
 if missing:print(json.dumps(missing,indent=2));raise SystemExit(1)
if __name__=='__main__':main()
