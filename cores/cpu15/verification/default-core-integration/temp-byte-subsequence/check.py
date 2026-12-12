"""Arbitrary address/mask/byte direct-map projection of the actual temporary store."""
from pathlib import Path
from hashlib import sha256
import json,re,subprocess,sys
root,z3,out=map(Path,sys.argv[1:]);out.mkdir(exist_ok=True,parents=True)
p='cores/cpu15/rtl/runahead/cpu15_runahead_temp_store.sv'
def norm(s):return re.sub(r'\s+','',re.sub(r'//[^\n]*','',s))
src=norm((root/p).read_text())
def one(s):assert src.count(norm(s))==1,s
one("store_accepted_o=store_valid_i && store_ready_o && store_mask_i!='0 && !store_address_poison_i && !store_overflow;")
one("load_invalid_o=load_valid_i && (load_address_poison_i || load_overflow || load_mask_i=='0);")
one("if (tag_d[index]!=(byte_address>>OFFSET_W) || context_d[index]!=context_i) begin if (valid_d[index]!='0) eviction_o=1; valid_d[index]='0; poison_d[index]='0; data_d[index]='0; tag_d[index]=byte_address>>OFFSET_W; context_d[index]=context_i; end")
one('valid_d[index][offset]=1; poison_d[index][offset]=store_poison_i[b]; data_d[index][offset*8+:8]=store_data_i[b*8+:8];')
one('if (tag_q[index]==(byte_address>>OFFSET_W) && context_q[index]==context_i && valid_q[index][offset]) begin if (poison_q[index][offset]) poison_mask_o[b]=1; else begin forward_mask_o[b]=1; load_data_o[b*8+:8]=data_q[index][offset*8+:8]; end end else miss_mask_o[b]=1;')
assert src.count(norm("index=INDEX_W'(byte_address>>OFFSET_W)&INDEX_W'(WORDS-1); offset=int'(byte_address)&(BYTES-1);"))==2
one("end else if (clear_i) begin for (int w=0;w<WORDS;w++) begin valid_q[w]<='0; poison_q[w]<='0; data_q[w]<='0; tag_q[w]<='0; context_q[w]<='0; end")
def formula(words):
 rows=['(set-logic QF_BV)']
 def decl(n,t):rows.append(f'(declare-const {n} {t})')
 def define(n,t,x):rows.append(f'(define-fun {n} () {t} {x})')
 bv=lambda w:f'(_ BitVec {w})'
 c=lambda n,w:f'(_ bv{n} {w})'
 for n,w in [('sbase',64),('lb',64),('sctx',280),('lctx',280),('old-tag',64),('old-ctx',280),('st-mask',8),('ld-mask',8),('st-poison',8),('st-data',64),('old-data',8),('ld-lane',3)]:
  decl(n,bv(w))
 for n in ('operate','clear','sp','lp','offer-st','offer-ld','old-valid','old-poison'):decl(n,'Bool')
 bit=lambda signal,b:f'(= ((_ extract {b} {b}) {signal}) #b1)'
 tag=lambda a:f'(bvlshr {a} {c(3,64)})'
 idx=lambda a:f'(bvand {tag(a)} {c(words-1,64)})'
 off=lambda a:f'((_ extract 2 0) {a})'
 add=lambda a,b:f'(bvadd {a} {c(b,64)})'
 overflow=lambda a,mask:'(or '+' '.join(f'(and {bit(mask,b)} (= ((_ extract 64 64) (bvadd ((_ zero_extend 1) {a}) {c(b,65)})) #b1))' for b in range(8))+')'
 define('s-overflow','Bool',overflow('sbase','st-mask'));define('l-overflow','Bool',overflow('lb','ld-mask'))
 define('st','Bool','(and operate (not clear) offer-st (not sp) (not s-overflow) (not (= st-mask #x00)))')
 define('scan','Bool','(and operate (not clear) offer-ld (not lp) (not l-overflow) (not (= ld-mask #x00)))')
 define('read-address',bv(64),'(bvadd lb ((_ zero_extend 61) ld-lane))')
 define('lane-read','Bool','(and scan (= ((_ extract 0 0) (bvlshr ld-mask ((_ zero_extend 5) ld-lane))) #b1))')
 for l in ('tag','ctx','valid','poison','data'):
  define(l+'0',{'tag':bv(64),'ctx':bv(280),'valid':'Bool','poison':'Bool','data':bv(8)}[l],'old-'+l)
 def classify(n,t,ctx,valid,poison):
  define(n+'present','Bool',f'(and (= {t} {tag("read-address")}) (= {ctx} lctx) {valid})')
  define(n+'known','Bool',f'(and lane-read {n}present (not {poison}))')
  define(n+'bad','Bool',f'(and lane-read {n}present {poison})')
  define(n+'miss','Bool',f'(and lane-read (not {n}present))')
 classify('before-','tag0','ctx0','valid0','poison0')
 for b in range(8):
  i=b+1;a=f'a{b}'
  define(a,bv(64),add('sbase',b))
  define(f'touch{b}','Bool',f'(and st {bit("st-mask",b)} (= {idx(a)} {idx("read-address")}))')
  define(f'replace{b}','Bool',f'(and touch{b} (or (not (= tag{b} {tag(a)})) (not (= ctx{b} sctx))))')
  define(f'write{b}','Bool',f'(and touch{b} (= {off(a)} {off("read-address")}))')
  define(f'tag{i}',bv(64),f'(ite replace{b} {tag(a)} tag{b})')
  define(f'ctx{i}',bv(280),f'(ite replace{b} sctx ctx{b})')
  define(f'valid{i}','Bool',f'(or write{b} (and (not replace{b}) valid{b}))')
  define(f'poison{i}','Bool',f'(ite write{b} {bit("st-poison",b)} (and (not replace{b}) poison{b}))')
  define(f'data{i}',bv(8),f'(ite write{b} ((_ extract {8*b+7} {8*b}) st-data) (ite replace{b} #x00 data{b}))')
 define('tag-new',bv(64),'(ite clear (_ bv0 64) tag8)')
 define('ctx-new',bv(280),'(ite clear (_ bv0 280) ctx8)')
 define('valid-new','Bool','(and (not clear) valid8)')
 define('poison-new','Bool','(and (not clear) poison8)')
 classify('after-','tag-new','ctx-new','valid-new','poison-new')
 return '\n'.join(rows)+'\n'
r={}
for words in (1,2,4):
 queries={
  'read-byte-three-way-partition':('(assert (and lane-read (or (not (or before-known before-bad before-miss)) (and before-known before-bad) (and before-known before-miss) (and before-bad before-miss))))','unsat'),
  'different-context-or-full-tag-cannot-forward':('(assert (and before-known (or (not (= old-ctx lctx)) (not (= old-tag (bvlshr read-address (_ bv3 64)))))))','unsat'),
  'clear-invalidates-sample-and-local-next-byte':('(assert (and clear (or before-known before-bad after-known after-bad valid-new)))','unsat'),
  'invalid-address-or-zero-mask-cannot-store':('(assert (and st (or sp s-overflow (= st-mask #x00))))','unsat'),
  'no-store-preserves-byte-state':('(assert (and (not st) (not clear) (or (not (= valid-new old-valid)) (not (= poison-new old-poison)) (not (= data8 old-data)))))','unsat'),
  'same-edge-read-sees-old-logged-byte':('(assert (and lane-read (not old-valid) (or before-known before-bad)))','unsat'),
  'same-edge-store-new-byte-while-current-read-misses':('(assert (and (= read-address sbase) (= sctx lctx) (not old-valid) write0 (not replace1) (not replace2) (not replace3) (not replace4) (not replace5) (not replace6) (not replace7) before-miss after-known))','sat'),
 }
 for i in range(8):
  constraints=' '.join(f'(not replace{j})' for j in range(i+1,8))
  b=f'(= ((_ extract {i} {i}) st-poison) #b1)'
  queries[f'poisoned-lane-{i}-does-not-forward-after-non-evicted-overwrite']=(
    f'(assert (and lane-read write{i} (= read-address a{i}) (= sctx lctx) {b} {constraints} (not after-bad)))','unsat')
 for name,(tail,want) in queries.items():
  f=out/f'w{words}-{name}.smt2';f.write_text(formula(words)+tail+'\n(check-sat)\n')
  got=subprocess.check_output([str(z3),str(f)],text=True).strip();assert got==want,(words,name,want,got)
  r[f'{words}:{name}']=got
receipt={'candidate':'6468285166334f80b05d4eead917baf05ac46f52',
 'scope':'One observed byte slot, arbitrary store lanes, masks, 64-bit addresses and context at the 8-byte leaf, direct-mapped geometries 1/2/4. Physical integration and simultaneous multi-byte load completeness separate.',
 'source_sha256':{p:sha256((root/p).read_bytes()).hexdigest()},'solver':subprocess.check_output([str(z3),'-version'],text=True).strip(),'results':r}
(out/'receipt.json').write_text(json.dumps(receipt,indent=2)+'\n')
print({q:list(r.values()).count(q) for q in ('unsat','sat')})
