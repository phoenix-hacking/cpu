"""Prove what bytes the exact runahead engine can request in admitted RAM."""
from hashlib import sha256
from pathlib import Path
import json,re,subprocess,sys
root,z3,out=map(Path,sys.argv[1:]);out.mkdir(exist_ok=True,parents=True)
p='cores/cpu15/rtl/runahead_integrated/cpu15_runahead_engine.sv'
def norm(x):return re.sub(r'\s+','',re.sub(r'//[^\n]*','',x))
s=norm((root/p).read_text())
for x in [
 "return (address & 64'hffff_ffff_8000_0000)==64'h8000_0000;",
 "memory_mask=8'hff>>(8-(1<<instruction_q[13:12]));",
 "address_allowed=cacheable(address_q);",
 "for(int b=0;b<8;b++)if(memory_mask[b]&&!cacheable(address_q+64'(b)))address_allowed=0;",
 "fetch_allowed=pc_q[1:0]==0&&cacheable(pc_q)&&cacheable(pc_q+64'd3);",
 "request_valid_o=rst_ni&&active_i&&!clear_i&& ((state_q==FETCH&&fetch_allowed)||(state_q==PREFETCH&&address_allowed&&!address_poison_q));",
 "request_address_o=(state_q==FETCH?pc_q:address_q)&~64'd7;",
 "temporary_store_valid=state_q==STORE_FINISH&&active_i&&pseudo_ready_i&&rst_ni&&!clear_i&&address_allowed;"
 ]:assert s.count(norm(x))==1,x
body='''(set-logic QF_BV)
(declare-const a (_ BitVec 64))
(declare-const pc (_ BitVec 64))
(declare-const byte (_ BitVec 3))
(declare-const size (_ BitVec 2))
(declare-const poisoned Bool)
(define-fun admitted ((x (_ BitVec 64))) Bool
    (= (bvand x #xffffffff80000000) #x0000000080000000))
(define-fun amount () (_ BitVec 8) (bvshl #x01 ((_ zero_extend 6) size)))
(define-fun phase-mask () (_ BitVec 8) (bvlshr #xff (bvsub #x08 amount)))
(define-fun enabled ((b (_ BitVec 3))) Bool
    (= ((_ extract 0 0) (bvlshr phase-mask ((_ zero_extend 5) b))) #b1))
(define-fun byte-at ((b (_ BitVec 3))) (_ BitVec 64) (bvadd a ((_ zero_extend 61) b)))
(define-fun word ((x (_ BitVec 64))) (_ BitVec 64) (bvand x #xfffffffffffffff8))
(define-fun word-byte ((x (_ BitVec 64)) (b (_ BitVec 3))) (_ BitVec 64)
    (bvadd (word x) ((_ zero_extend 61) b)))
(define-fun valid-fetch () Bool (and (= ((_ extract 1 0) pc) #b00) (admitted pc) (admitted (bvadd pc (_ bv3 64)))))
'''
terms=' '.join(f'(=> (enabled (_ bv{i} 3)) (admitted (byte-at (_ bv{i} 3))))' for i in range(8))
body+=f'(define-fun valid-address () Bool (and (admitted a) {terms}))\n'
body+='(define-fun physical-data-offer () Bool (and valid-address (not poisoned)))\n'
checks={
 'mask-selects-exactly-contiguous-length':('(assert (not (= (enabled byte) (bvult ((_ zero_extend 5) byte) amount))))','unsat'),
 'admitted-any-enabled-local-byte-is-in-window':('(assert (and valid-address (enabled byte) (not (admitted (byte-at byte)))))','unsat'),
 'admitted-address-plus-lane-does-not-wrap':('(assert (and valid-address (enabled byte) (bvult (byte-at byte) a)))','unsat'),
 'every-byte-of-physical-aligned-data-word-stays-in-window':('(assert (and physical-data-offer (not (admitted (word-byte a byte)))))','unsat'),
 'every-byte-of-physical-aligned-fetch-word-stays-in-window':('(assert (and valid-fetch (not (admitted (word-byte pc byte)))))','unsat'),
 'poisoned-data-address-cannot-offer-physical-read':('(assert (and physical-data-offer poisoned))','unsat'),
 'start-only-permission-would-miss-upper-boundary-crossing':('(assert (and (admitted a) (enabled byte) (not (admitted (byte-at byte)))))','sat'),
 'valid-physical-request-is-reachable':('(assert physical-data-offer)','sat'),
 'aligned-instruction-at-end-of-window-can-fetch':('(assert (and (= pc #x00000000fffffffc) valid-fetch))','sat')
}
r={}
for name,(q,want) in checks.items():
 f=out/(name+'.smt2');f.write_text(body+q+'\n(check-sat)\n')
 got=subprocess.check_output([str(z3),str(f)],text=True).strip();assert got==want,(name,got,want)
 r[name]=got
res={'candidate':'6468285166334f80b05d4eead917baf05ac46f52',
 'scope':'Exact-source bit-vector projection of speculative load/fetch aligned physical word, temporary store enabled byte masks and address window. It does not assert permission for every mapping or replace PMP/translation policy and coherent-provider verification.',
 'source_sha256':{p:sha256((root/p).read_bytes()).hexdigest()},'solver':subprocess.check_output([str(z3),'-version'],text=True).strip(),'results':r}
(out/'receipt.json').write_text(json.dumps(res,indent=2)+'\n')
print(r)
