"""Derive candidates mechanically, then prove them against full original init/T.

The abstract evaluator is only a candidate generator. It is not trusted proof:
base, step, antecedent nonvacuity and a controlled concrete counterexample must
all pass the actual pinned solver before any fact is imported. Candidate facts
mention production DUT registers only, never assertion/cover expressions.
"""
from __future__ import annotations
from dataclasses import dataclass
import hashlib
import functools
import json
import re
import projection

TOP=projection.TOP
SORT='|'+TOP+'_s|'
PREDICATE='|cpu14_proved_register_invariant|'

@dataclass(frozen=True,slots=True)
class Bits:
    width:int
    mask:int
    value:int
    @property
    def full(self):return (1<<self.width)-1
    @property
    def complete(self):return self.mask==self.full
    def meet(self,other):
        if self.width!=other.width:raise ValueError('abstract type mismatch')
        mask=self.mask&other.mask&~(self.value^other.value)
        return Bits(self.width,mask,self.value&mask)


def known(width,value):
    mask=(1<<width)-1
    return Bits(width,mask,value&mask)
def unknown(width):return Bits(width,0,0)
def sort_width(sort):
    if sort=='Bool':return 1
    if isinstance(sort,list) and sort[:2]==['_','BitVec']:return int(sort[2])
    raise ValueError('unexpected candidate sort')
def literal(ast):
    if ast=='true':return known(1,1)
    if ast=='false':return known(1,0)
    if isinstance(ast,str) and ast.startswith('#b'):return known(len(ast)-2,int(ast[2:],2))
    if isinstance(ast,str) and ast.startswith('#x'):return known((len(ast)-2)*4,int(ast[2:],16))
    if isinstance(ast,list) and len(ast)==3 and ast[0]=='_' and ast[1].startswith('bv'):
        return known(int(ast[2]),int(ast[1][2:]))
    return None

def add(left,right,carry=0):
    if left.width!=right.width:raise ValueError('abstract add type mismatch')
    if left.complete and right.complete:return known(left.width,left.value+right.value+carry)
    mask=value=0;carries={carry}
    for bit in range(left.width):
        a={(left.value>>bit)&1} if left.mask&(1<<bit) else {0,1}
        b={(right.value>>bit)&1} if right.mask&(1<<bit) else {0,1}
        sums={x+y+c for x in a for y in b for c in carries}
        digits={x&1 for x in sums};carries={x>>1 for x in sums}
        if len(digits)==1:mask|=1<<bit;value|=next(iter(digits))<<bit
    return Bits(left.width,mask,value)

def interval(value,signed=False):
    low=value.value;high=value.value|(value.full^value.mask)
    if signed:
        sign=1<<(value.width-1)
        if value.mask&sign:
            if value.value&sign:low-=1<<value.width;high-=1<<value.width
        else:return -sign,sign-1
    return low,high

class Model:
    def __init__(self,text):
        self.forms=projection.parse(text);self.defs={}
        for form in self.forms:
            if form.ast[1] in self.defs:raise ValueError('duplicate full-model definition')
            self.defs[form.ast[1]]=form.ast
        for suffix in ('u','h'):
            if self.defs['|'+TOP+'_'+suffix+'|'][-1] not in ('true',['and']):
                raise ValueError('candidate derivation rejects assumptions/hierarchy constraints')
        self.next={};self.sorts={};self.witness={}
        for raw in re.findall(r'^; yosys-smt2-witness (.+)$',text,re.M):
            item=json.loads(raw)
            if item['type']=='reg':self.witness['|'+TOP+'#'+str(item['smtname'])+'|']=item
        for clause in projection.conjuncts(self.defs['|'+TOP+'_t|'][-1]):
            if not isinstance(clause,list) or len(clause)!=3 or clause[0]!='=':raise ValueError('unsupported full transition equation')
            lhs,rhs=clause[1:]
            if isinstance(lhs,list) and len(lhs)==2 and lhs[1]=='next_state':lhs,rhs=rhs,lhs
            if not isinstance(rhs,list) or len(rhs)!=2 or rhs[1]!='next_state':raise ValueError('partial/ambiguous full state update')
            register=rhs[0]
            if register in self.next:raise ValueError('multiple register next-state equations')
            if self.defs[register][0]!='declare-fun':raise ValueError('non-register next-state target')
            self.next[register]=lhs;self.sorts[register]=self.defs[register][-1]
        self.production={name for name in self.next if name in self.witness and '.'.join(self.witness[name]['path']).startswith('\\dut')}
        self.cycle=self.defs[projection.CYCLE][-1][0]
        if self.cycle not in self.next:raise ValueError('cycle is not a whole register')
        initial=projection.conjuncts(self.defs['|'+TOP+'_i|'][-1])
        if ['=',[self.cycle,'state'],'#b000000'] not in initial:
            raise ValueError('candidate seed requires exact original cycle-zero init')
        self.cache={};self.state={}

    def call(self,name):
        if name in self.cache:return self.cache[name]
        ast=self.defs[name]
        if ast[0]=='declare-fun':result=self.state.get(name,unknown(sort_width(ast[-1])))
        elif ast[0]=='define-fun':result=self.evaluate(ast[-1])
        else:raise ValueError('unexpected called definition')
        self.cache[name]=result;return result

    def evaluate(self,ast):
        value=literal(ast)
        if value is not None:return value
        if not isinstance(ast,list) or not ast:raise ValueError('unsupported candidate expression '+str(ast))
        op=ast[0]
        if isinstance(op,str) and op.startswith('|'):
            if ast[1:]!=['state']:raise ValueError('unexpected state argument')
            return self.call(op)
        if isinstance(op,list):
            value=self.evaluate(ast[1])
            if op[:2]==['_','extract']:
                high,low=map(int,op[2:]);mask=(1<<(high-low+1))-1
                return Bits(high-low+1,(value.mask>>low)&mask,(value.value>>low)&mask)
            if op[:2]==['_','zero_extend']:
                extra=int(op[2]);return Bits(value.width+extra,value.mask|(((1<<extra)-1)<<value.width),value.value)
            if op[:2]==['_','sign_extend']:
                extra=int(op[2]);mask=value.mask;bits=value.value
                if value.mask&(1<<(value.width-1)):
                    mask|=((1<<extra)-1)<<value.width
                    if value.value&(1<<(value.width-1)):bits|=((1<<extra)-1)<<value.width
                return Bits(value.width+extra,mask,bits)
            raise ValueError('unsupported indexed operation')
        if op=='ite':
            condition=self.evaluate(ast[1])
            if condition.complete:return self.evaluate(ast[2] if condition.value else ast[3])
            return self.evaluate(ast[2]).meet(self.evaluate(ast[3]))
        args=[self.evaluate(x) for x in ast[1:]]
        if op=='concat':
            result=known(0,0)
            for arg in args:result=Bits(result.width+arg.width,(result.mask<<arg.width)|arg.mask,(result.value<<arg.width)|arg.value)
            return result
        if op in ('and','or'):
            decisive=0 if op=='and' else 1
            if any(a.complete and a.value==decisive for a in args):return known(1,decisive)
            return known(1,1-decisive) if all(a.complete for a in args) else unknown(1)
        if op=='not':return Bits(1,args[0].mask,args[0].mask^args[0].value)
        if op in ('=','distinct'):
            a,b=args
            unequal=bool((a.value^b.value)&a.mask&b.mask)
            equal=(a.complete and b.complete and a.value==b.value) or ast[1]==ast[2]
            if unequal or equal:return known(1,int(unequal if op=='distinct' else equal))
            return unknown(1)
        if op=='bvnot':
            a=args[0];return Bits(a.width,a.mask,a.value^a.mask)
        if op in ('bvand','bvor','bvxor'):
            a,b=args
            if op=='bvand':
                zeros=(a.mask^a.value)|(b.mask^b.value);ones=a.value&b.value;return Bits(a.width,zeros|ones,ones)
            if op=='bvor':
                ones=a.value|b.value;zeros=(a.mask^a.value)&(b.mask^b.value);return Bits(a.width,ones|zeros,ones)
            mask=a.mask&b.mask;return Bits(a.width,mask,(a.value^b.value)&mask)
        if op=='bvadd':return add(*args)
        if op=='bvsub':
            a,b=args;return add(a,Bits(b.width,b.mask,b.value^b.mask),1)
        if op in ('bvult','bvule','bvugt','bvuge','bvslt','bvsle','bvsgt','bvsge'):
            a,b=args;lo,hi=interval(a,op[2]=='s');lo2,hi2=interval(b,op[2]=='s');kind=op[-2:]
            if kind=='lt':yes,no=hi<lo2,lo>=hi2
            elif kind=='le':yes,no=hi<=lo2,lo>hi2
            elif kind=='gt':yes,no=lo>hi2,hi<=lo2
            else:yes,no=lo>=hi2,hi<lo2
            return known(1,1) if yes else known(1,0) if no else unknown(1)
        if op in ('bvurem','bvsrem','bvudiv','bvsdiv'):
            a,b=args
            if not a.complete or not b.complete:
                if b.complete and b.value>0 and op.endswith('rem') and (op=='bvurem' or (not (b.value&(1<<(b.width-1))) and a.mask&(1<<(a.width-1)) and not a.value&(1<<(a.width-1)))):
                    low_bits=(b.value-1).bit_length();low_mask=(1<<low_bits)-1
                    high_mask=a.full^low_mask
                    if b.value&(b.value-1)==0:return Bits(a.width,high_mask|(a.mask&low_mask),a.value&low_mask)
                    return Bits(a.width,high_mask,0)
                return unknown(a.width)
            x,y=a.value,b.value
            if op[2]=='s':
                x=x-(1<<a.width) if x&(1<<(a.width-1)) else x
                y=y-(1<<b.width) if y&(1<<(b.width-1)) else y
            if y==0:return known(a.width,x if op.endswith('rem') else (1 if op[2]=='s' and x<0 else -1))
            quotient=(abs(x)//abs(y))*(-1 if (x<0)!=(y<0) else 1)
            return known(a.width,x-quotient*y if op.endswith('rem') else quotient)
        raise ValueError('unsupported candidate operation '+str(op))

    def transition(self,state):
        self.state=state;self.cache={}
        return {name:self.evaluate(self.next[name]) for name in self.production}

    def facts(self):
        state=self.transition({self.cycle:known(6,0)})
        reset=state.copy()
        iterations=0
        while True:
            following=self.transition(state)
            joined={name:state[name].meet(following[name]) for name in self.production}
            iterations+=1
            if joined==state:break
            if iterations>256:raise ValueError('candidate fixed point did not converge')
            state=joined
        facts=[]
        for name in sorted(self.production):
            bits=state[name]
            if bits.mask:
                facts.append({'symbol':name,'width':bits.width,'mask':bits.mask,'value':bits.value,
                              'sort':self.sorts[name],'path':self.witness[name]['path']})
        reset_facts=[{'symbol':name,'width':bits.width,'mask':bits.mask,'value':bits.value,'sort':self.sorts[name],'path':self.witness[name]['path']}
                     for name,bits in sorted(reset.items()) if bits.mask]
        return {'facts':facts,'reset_witness_facts':reset_facts,'iterations':iterations,'production_registers':len(self.production),
                'known_bits':sum(x['mask'].bit_count() for x in facts),
                'model_sha256':None,'derivation':'constant-bit abstract fixed point over original production-register T equations, seeded by exact original reset transition; candidates require separate solver proof'}


def term(fact,state='state',bad=False):
    expression='('+fact['symbol']+' '+state+')';value=fact['value']^(1 if bad else 0)
    if fact['sort']=='Bool':return '(= '+expression+' '+('true' if value else 'false')+')'
    width=str(fact['width']);mask=str(fact['mask'])
    if fact['mask']!=(1<<fact['width'])-1:expression='(bvand '+expression+' (_ bv'+mask+' '+width+'))'
    return '(= '+expression+' (_ bv'+str(value)+' '+width+'))'

def predicate(facts,bad_symbol=None,name=PREDICATE):
    body='(and '+' '.join(term(f,bad=f['symbol']==bad_symbol) for f in facts)+')'
    return '(define-fun '+name+' ((state '+SORT+')) Bool (or (= ('+projection.CYCLE+' state) (_ bv0 6)) '+body+'))'

def _derive(text):
    model=Model(text);audit=model.facts();audit['model_sha256']=hashlib.sha256(text.encode()).hexdigest()
    candidates=[f for f in audit['facts'] if 'value_q' in '.'.join(f['path']) and f['width']>=64 and f['mask']==(1<<f['width'])-1 and f['value']==0]
    if not candidates:raise ValueError('no complete zero-PRF candidate for exact negative control')
    audit['control_symbol']=candidates[0]['symbol'];audit['control_expected_value']=0;audit['control_bad_value']=1
    return audit

@functools.lru_cache(maxsize=8)
def _cached_derivation(text):
    return json.dumps(_derive(text),sort_keys=True)

def derive(text):
    return json.loads(_cached_derivation(text))


def query(text,audit):
    facts=audit['facts'];control=audit['control_symbol'];bad='|cpu14_bad_register_invariant|'
    lines=['(set-logic QF_UFBV)','(set-option :produce-models true)',text,predicate(facts),predicate(facts,control,bad),
           '(declare-fun cpu14_aux_s0 () '+SORT+')','(declare-fun cpu14_aux_s1 () '+SORT+')']
    init='(|'+TOP+'_i| cpu14_aux_s0)';transition='(|'+TOP+'_t| cpu14_aux_s0 cpu14_aux_s1)'
    current='('+PREDICATE+' cpu14_aux_s0)';following='('+PREDICATE+' cpu14_aux_s1)'
    checks=[('INIT_NONVACUOUS',[init]),('BASE',[init,'(not '+current+')']),
            ('STEP_NONVACUOUS',[init,current,transition]),('STEP_RESET',['(= ('+projection.CYCLE+' cpu14_aux_s0) (_ bv0 6))',current,transition,'(not '+following+')']),
            ('STEP_ACTIVE',['(distinct ('+projection.CYCLE+' cpu14_aux_s0) (_ bv0 6))',current,transition,'(not '+following+')']),
            ('ACTIVE_NONVACUOUS',[current,'(= ('+projection.CYCLE+' cpu14_aux_s0) (_ bv1 6))','(and '+' '.join(term(f,'cpu14_aux_s0') for f in audit['reset_witness_facts'])+')',transition]),
            ('CONTROL',[init,transition,'(not ('+bad+' cpu14_aux_s1))'])]
    for name,clauses in checks:
        lines+=['(echo "CPU14_INVARIANT_'+name+'")','(push 1)']+['(assert '+c+')' for c in clauses]+['(check-sat)']
        if name=='CONTROL':
            lines+=['(get-value ('+following+' ('+bad+' cpu14_aux_s1) ('+projection.CYCLE+' cpu14_aux_s1) ('+control+' cpu14_aux_s1)))']
        lines+=['(pop 1)']
    return '\n'.join(lines)+'\n'

def assumptions(audit):
    lines=['write '+predicate(audit['facts'])]
    for step in range(32):lines+=['state '+str(step),'assume ('+PREDICATE+' s'+str(step)+')']
    return '\n'.join(lines)+'\n'

def inspect_log(text,audit):
    if '(error' in text or 'unknown' in text:raise ValueError('invariant solver error or unknown')
    expected=['INIT_NONVACUOUS','BASE','STEP_NONVACUOUS','STEP_RESET','STEP_ACTIVE','ACTIVE_NONVACUOUS','CONTROL']
    answers=['sat','unsat','sat','unsat','unsat','sat','sat']
    lines=[line.strip() for line in text.splitlines() if line.strip()]
    if len(lines)<15:raise ValueError('incomplete invariant solver receipt')
    for index,(name,answer) in enumerate(zip(expected,answers)):
        if lines[2*index].strip('\"')!='CPU14_INVARIANT_'+name or lines[2*index+1]!=answer:
            raise ValueError('invariant base/step/nonvacuity/control result differs at '+name)
    tail='\n'.join(lines[14:])
    forms=projection.parse(tail)
    if len(forms)!=1 or len(forms[0].ast)!=4:raise ValueError('invariant control lacks exact witness values')
    values=forms[0].ast
    wanted=[[PREDICATE,'cpu14_aux_s1'],['|cpu14_bad_register_invariant|','cpu14_aux_s1'],[projection.CYCLE,'cpu14_aux_s1'],[audit['control_symbol'],'cpu14_aux_s1']]
    if [v[0] for v in values]!=wanted:raise ValueError('invariant witness expression inventory differs')
    actual=[literal(v[1]) for v in values]
    if any(v is None or not v.complete for v in actual) or [v.value for v in actual]!=[1,0,1,0]:
        raise ValueError('invariant negative lacks true original conjunction / false corrupted conjunction / cycle1 / actual zero value')
    return {'original_conjunction':True,'corrupted_conjunction':False,'cycle':1,'actual_value':0,'incorrect_value':1,'symbol':audit['control_symbol']}


def _unroll_query(source):
    """Exact finite-object expansion, like pinned SMTIO --unroll, with an audit.

    State objects appear only as function arguments; their values are never
    compared or otherwise inspected. Each original function application to s0
    or s1 is alpha-expanded once. No original equation or condition is changed.
    Global declarations precede push/pop so cached expansions never escape scope.
    """
    forms=projection.parse(source);definitions={};objects=set();queries=[];options=[]
    for form in forms:
        ast=form.ast;op=ast[0]
        if op=='set-logic':
            if ast[1]!='QF_UFBV':raise ValueError('unexpected source proof logic')
        elif op=='set-option':options.append(ast)
        elif op=='declare-sort':
            if ast!=['declare-sort',SORT,'0']:raise ValueError('unexpected source state sort')
        elif op in ('declare-fun','define-fun'):
            name=ast[1]
            if name in definitions or name in objects:raise ValueError('duplicate unroll symbol')
            if op=='declare-fun' and ast[2]==[] and ast[3]==SORT:objects.add(name)
            else:
                sorts=ast[2] if op=='declare-fun' else [a[1] for a in ast[2]]
                if not sorts or any(s!=SORT for s in sorts):raise ValueError('non-state source function argument')
                sort_width(ast[3]);definitions[name]=ast
        elif op in ('echo','push','pop','assert','check-sat','get-value'):queries.append(ast)
        else:raise ValueError('unsupported source proof command '+op)
    if objects!={'cpu14_aux_s0','cpu14_aux_s1'}:raise ValueError('unexpected proof object inventory')
    cache={};emitted=[];audit=[]
    def rewrite(ast,bindings=None):
        bindings=bindings or {}
        if not isinstance(ast,list):
            value=bindings.get(ast,ast)
            if value in objects or value in ('state','next_state'):raise ValueError('bare state object escapes function application')
            return value
        if ast and isinstance(ast[0],str) and ast[0] in definitions:
            arguments=tuple(bindings.get(a,a) if isinstance(a,str) else None for a in ast[1:])
            if any(a not in objects for a in arguments):raise ValueError('non-object function argument')
            key=(ast[0],arguments)
            if key in cache:return cache[key]
            original=definitions[ast[0]];name='|cpu14 invariant '+str(len(cache))+'|';cache[key]=name
            if len(arguments)!=len(original[2]):raise ValueError('unroll arity mismatch')
            if original[0]=='declare-fun':expanded=['declare-fun',name,[],original[3]]
            else:
                local={parameter[0]:argument for parameter,argument in zip(original[2],arguments)}
                expanded=['define-fun',name,[],original[3],rewrite(original[-1],local)]
            emitted.append(expanded)
            audit.append({'generated':name,'source_symbol':ast[0],'objects':list(arguments),
                          'source_ast_sha256':hashlib.sha256(projection.emit(original).encode()).hexdigest()})
            return name
        return [rewrite(item,bindings) for item in ast]
    rewritten=[];witness=None
    for ast in queries:
        if ast[0] in ('assert','get-value'):
            changed=rewrite(ast);rewritten.append(changed)
            if ast[0]=='get-value':
                if witness is not None:raise ValueError('unexpected additional witness request')
                witness=changed[1]
        else:rewritten.append(ast)
    if witness is None or len(witness)!=4:raise ValueError('missing controlled witness request')
    output=[['set-logic','QF_BV']]+options+emitted+rewritten
    return '\n'.join(projection.emit(item) for item in output)+'\n',{
        'source_query_sha256':hashlib.sha256(source.encode()).hexdigest(),'expansions':audit,'witness_expressions':witness,
        'method':'exact finite-object alpha expansion; only state-function arguments are specialized; all original equation ASTs preserved'}


@functools.lru_cache(maxsize=8)
def _cached_unrolling(source):
    text,audit=_unroll_query(source)
    return text,json.dumps(audit,sort_keys=True)

def unroll_query(source):
    text,audit=_cached_unrolling(source)
    return text,json.loads(audit)


def inspect_unrolled_log(text,audit,unrolling):
    if '(error' in text or 'unknown' in text:raise ValueError('invariant solver error or unknown')
    expected=['INIT_NONVACUOUS','BASE','STEP_NONVACUOUS','STEP_RESET','STEP_ACTIVE','ACTIVE_NONVACUOUS','CONTROL']
    answers=['sat','unsat','sat','unsat','unsat','sat','sat']
    lines=[line.strip() for line in text.splitlines() if line.strip()]
    if len(lines)<15:raise ValueError('incomplete invariant solver receipt')
    for index,(name,answer) in enumerate(zip(expected,answers)):
        if lines[2*index].strip('\"')!='CPU14_INVARIANT_'+name or lines[2*index+1]!=answer:
            raise ValueError('invariant base/step/nonvacuity/control result differs at '+name)
    tail='\n'.join(lines[14:])
    forms=projection.parse(tail)
    if len(forms)!=1 or len(forms[0].ast)!=4:raise ValueError('invariant control lacks exact witness values')
    values=forms[0].ast
    if [v[0] for v in values]!=unrolling['witness_expressions']:raise ValueError('invariant witness expression inventory differs')
    actual=[literal(v[1]) for v in values]
    if any(v is None or not v.complete for v in actual) or [v.value for v in actual]!=[1,0,1,0]:
        raise ValueError('invariant control lacks original true / corrupted false / cycle1 / PRF zero witness')
    return {'original_conjunction':True,'corrupted_conjunction':False,'cycle':1,'actual_value':0,'incorrect_value':1,'symbol':audit['control_symbol']}
