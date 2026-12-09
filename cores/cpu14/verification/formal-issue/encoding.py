"""Checked full-width state encoding and exact original-model witness lifting.

Only separately proved production-register bits may be fixed. The actual Z3
encoding checks prove range, unknown-bit preservation and surjectivity onto the
proved invariant. The expansion certificate then checks every original pure
function AST by congruence, including init, transition and all properties.
"""
from __future__ import annotations
import ast
import gzip
import hashlib
import json
import re
from pathlib import Path
import invariant
import projection

TOP=projection.TOP
SORT=invariant.SORT
PINNED={'smtbmc.py':'5509a929b1cee195e0fe3eb1c740632b3e734c0628565e7968e4df69cdff199f',
        'smtio.py':'3ab59d7fa9808e8f529870868dca27477b5d61f727508c94310e4c19cb59f75e'}

def digest(value):return hashlib.sha256(value.encode() if isinstance(value,str) else value).hexdigest()
def jsontext(value):return json.dumps(value,sort_keys=True,separators=(',',':'))
def bv(value,width):return ['_','bv'+str(value),str(width)]

def parsed_ast(node):
    # Pinned SMTIO.parse retains an empty atom for whitespace before ')'. Its
    # unparser emits that atom as whitespace again. This is not an SMT symbol.
    # Quoted empty strings (the token '""') are deliberately not normalized.
    return [parsed_ast(x) for x in node if x!=''] if isinstance(node,list) else node

def accept_cover_helper(node,plan,previous):
    """Verify exactly the pinned SMTBMC cover-vector bookkeeping lowering."""
    index=len(previous);name='covers_'+str(index);covers=plan['cover_symbols'];width=len(covers)
    if index>width or node[:4]!=['define-fun',name,[['state',SORT]],['_','BitVec',str(width)]] or len(node)!=5:
        raise ValueError('unexpected generated cover helper declaration')
    if index==0:
        expected=['concat']+[['ite',[symbol,'state'],'#b1','#b0'] for symbol in covers]
        if node[4]!=expected:raise ValueError('generated cover vector changed source goals or order')
    else:
        body=node[4]
        if not isinstance(body,list) or len(body)!=3 or body[:2]!=['bvand',['covers_'+str(index-1),'state']] or not isinstance(body[2],str) or not re.fullmatch('#b[01]{'+str(width)+'}',body[2]):
            raise ValueError('unexpected generated cover mask')
        old=(1<<width)-1 if index==1 else int(previous[-1][4][2][2:],2);new=int(body[2][2:],2)
        if new==old or new&~old:raise ValueError('generated cover mask does not strictly remove reached goals')
    return node

def replacement(fact,raw,bad=False):
    if fact['sort']=='Bool':
        if fact['mask']!=1:raise ValueError('partial Boolean encoding')
        return 'true' if fact['value'] else 'false'
    unknown=((1<<fact['width'])-1)^fact['mask']
    if bad:unknown^=1
    return ['bvor',['bvand',raw,bv(unknown,fact['width'])],bv(fact['value'],fact['width'])]

def fact_expression(fact,expression):
    if fact['sort']=='Bool':return ['=',expression,'true' if fact['value'] else 'false']
    return ['=',['bvand',expression,bv(fact['mask'],fact['width'])],bv(fact['value'],fact['width'])]

def definitions(text,facts=None):
    result={}
    extra='' if facts is None else '\n'+invariant.predicate(facts)
    for form in projection.parse(text+extra):
        node=form.ast
        if node[0]=='declare-sort':
            if node!=['declare-sort',SORT,'0']:raise ValueError('unsupported encoding state sort')
            continue
        if node[0] not in ('declare-fun','define-fun'):raise ValueError('unexpected source-model command')
        if node[1] in result:raise ValueError('duplicate encoding source symbol')
        arguments=node[2] if node[0]=='declare-fun' else [a[1] for a in node[2]]
        if not arguments or any(x!=SORT for x in arguments):raise ValueError('unsupported source function argument')
        invariant.sort_width(node[3]);result[node[1]]=node
    return result

def make_plan(text,candidates):
    model=invariant.Model(text);facts=candidates['facts'];seen=set()
    for fact in facts:
        name=fact['symbol'];width=fact['width'];mask=fact['mask'];value=fact['value']
        if name in seen or name not in model.production:raise ValueError('encoding fact lacks unique production-register provenance')
        seen.add(name)
        if fact['sort']!=model.sorts[name] or width!=invariant.sort_width(fact['sort']):raise ValueError('encoding fact width/sort changed')
        if fact['path']!=model.witness[name]['path']:raise ValueError('encoding fact register path changed')
        if not 0<mask<(1<<width) or not 0<=value<(1<<width) or value&~mask:raise ValueError('invalid encoding bit mask')
    if candidates['model_sha256']!=digest(text):raise ValueError('encoding candidates belong to another model')
    defs=definitions(text,facts)
    declarations={name:node[3] for name,node in defs.items() if node[0]=='declare-fun'}
    predicates={name:node[3] for name,node in defs.items() if re.fullmatch(r'\|'+TOP+r'_[ac] \d+\|',name)}
    if not predicates or not declarations:raise ValueError('empty encoding source inventory')
    return {'schema_version':1,'model_sha256':digest(text),'candidate_sha256':digest(jsontext(candidates)),
            'active_states':list(range(1,32)),'unmodified_state':0,'facts':facts,
            'declarations':declarations,'predicates':predicates,
            'cover_symbols':['|'+TOP+'_c '+name+'|' for name in re.findall(r'^; yosys-smt2-cover (\S+) ',text,re.M)],
            'source_ast_hashes':{name:digest(projection.emit(node)) for name,node in defs.items()},
            'control_symbol':candidates['control_symbol'],'tool_sources':PINNED,
            'method':'full-width raw state; proved known-bit replacement; all unknown bits preserved; exact source-function congruence'}

def query(plan):
    lines=[['set-logic','QF_BV'],['set-option',':produce-models','true']]
    equalities=[];ranges=[];unknowns=[];conditions=[];names={}
    for index,fact in enumerate(plan['facts']):
        raw='|cpu14 encoding raw '+str(index)+'|';names[fact['symbol']]=raw
        encoded=replacement(fact,raw);condition=fact_expression(fact,raw)
        lines.append(['declare-fun',raw,[],fact['sort']]);conditions.append(condition)
        equalities.append(['=>',condition,['=',encoded,raw]])
        ranges.append(fact_expression(fact,encoded))
        if fact['sort']!='Bool':
            mask=bv(((1<<fact['width'])-1)^fact['mask'],fact['width'])
            unknowns.append(['=',['bvand',encoded,mask],['bvand',raw,mask]])
    checks=[('NONVACUOUS',['and']+conditions,'sat'),('SURJECTIVE',['not',['and']+equalities],'unsat'),
            ('RANGE',['not',['and']+ranges],'unsat'),('UNKNOWN_BITS',['not',['and']+unknowns],'unsat')]
    for name,expression,_ in checks:
        lines += [['echo','"CPU14_ENCODING_'+name+'"'],['push','1'],['assert',expression],['check-sat'],['pop','1']]
    fact=next(f for f in plan['facts'] if f['symbol']==plan['control_symbol'])
    if fact['sort']=='Bool' or fact['mask']!=(1<<fact['width'])-1 or fact['value']!=0:raise ValueError('encoding control requires complete zero PRF')
    raw=names[fact['symbol']];good=replacement(fact,raw);bad=replacement(fact,raw,True)
    lines += [['echo','"CPU14_ENCODING_CONTROL"'],['assert',['=',raw,bv(1,fact['width'])]],
              ['assert',['distinct',good,bad]],['check-sat'],
              ['get-value',[raw,good,bad,fact_expression(fact,good),fact_expression(fact,bad)]]]
    return '\n'.join(projection.emit(line) for line in lines)+'\n'

def inspect_log(text,plan):
    lines=[x.strip() for x in text.splitlines() if x.strip()]
    names=['NONVACUOUS','SURJECTIVE','RANGE','UNKNOWN_BITS','CONTROL'];answers=['sat','unsat','unsat','unsat','sat']
    if len(lines)<11 or '(error' in text or 'unknown' in text:raise ValueError('incomplete encoding proof/control')
    for index,(name,answer) in enumerate(zip(names,answers)):
        if lines[2*index].strip('"')!='CPU14_ENCODING_'+name or lines[2*index+1]!=answer:raise ValueError('encoding check differs at '+name)
    forms=projection.parse('\n'.join(lines[10:]));expected=projection.parse(query(plan))[-1].ast[1]
    if len(forms)!=1 or len(forms[0].ast)!=5 or [x[0] for x in forms[0].ast]!=expected:raise ValueError('encoding control witness expressions differ')
    actual=[invariant.literal(x[1]) for x in forms[0].ast]
    if any(x is None or not x.complete for x in actual) or [x.value for x in actual]!=[1,0,1,1,0]:raise ValueError('encoding bad-mask control lacks exact raw1/good0/bad1 witness')
    return {'symbol':plan['control_symbol'],'raw':1,'correct':0,'corrupted':1,'correct_fact':True,'corrupted_fact':False}

def instrument(source):
    if digest(source)!=PINNED['smtbmc.py']:raise ValueError('unpinned SMTBMC source')
    tree=ast.parse(source);functions=[n for n in tree.body if isinstance(n,ast.FunctionDef) and n.name=='write_trace']
    if len(functions)!=1:raise ValueError('missing unique trace entry point')
    target=functions[0]
    if [x.arg for x in target.args.args]!=['steps_start','steps_stop','index','allregs'] or len(target.args.defaults)!=1 or ast.literal_eval(target.args.defaults[0]) is not False:
        raise ValueError('trace entry point signature changed')
    inserted=ast.parse('cpu14_capture_trace(globals(), steps_start, steps_stop, index)').body[0]
    target.body.insert(0,inserted);ast.fix_missing_locations(tree)
    return tree,{'source_sha256':digest(source),'instrumented_ast_sha256':digest(ast.dump(tree,include_attributes=False)),
                 'only_insertion':'cpu14_capture_trace(globals(), steps_start, steps_stop, index) at write_trace entry'}

def concrete(value,sort):
    parsed=invariant.literal(value)
    if parsed is None or not parsed.complete or parsed.width!=invariant.sort_width(sort):raise ValueError('trace contains incomplete or wrong-width value')
    if sort=='Bool':
        if value not in ('true','false'):raise ValueError('Boolean state value has non-Boolean type')
        return value
    if value in ('true','false'):raise ValueError('bit-vector state value has Boolean type')
    return bv(parsed.value,parsed.width)

def check_capture(capture,plan):
    if capture['schema_version']!=1 or capture['model_sha256']!=plan['model_sha256']:raise ValueError('state capture belongs to another model')
    if capture['declarations']!=plan['declarations'] or capture['predicates']!=plan['predicates']:raise ValueError('incomplete original state/predicate capture inventory')
    states=capture['states']
    if not states or [s['step'] for s in states]!=list(range(len(states))) or len(states)>32:raise ValueError('state capture is not a complete bounded prefix')
    for state in states:
        if set(state['values'])!=set(plan['declarations']) or set(state['properties'])!=set(plan['predicates']):raise ValueError('state capture omitted original fields')
        for name,sort in plan['declarations'].items():concrete(state['values'][name],sort)
        for name,sort in plan['predicates'].items():concrete(state['properties'][name],sort)
    return len(states)

def lift_query(text,plan,capture,targets):
    """Ground the untouched AST using every concrete solver-captured source field.

    No candidate, mask, cursor equality, assumption, Python arithmetic evaluator
    or optimized model is used here. Syntactic common subexpressions share only
    identical ASTs; the actual solver evaluates every original operation.
    """
    count=check_capture(capture,plan);defs=definitions(text);cache={};emitted=[];shared={};applications=0
    def rewrite(node,bindings):
        nonlocal applications
        if not isinstance(node,list):
            if node in bindings or node in ('state','next_state'):raise ValueError('bare state object in witness lift')
            return node
        if node and isinstance(node[0],str) and node[0] in defs:
            arguments=tuple(bindings.get(a) for a in node[1:] if isinstance(a,str))
            if len(arguments)!=len(node)-1 or any(a is None or not 0<=a<count for a in arguments):raise ValueError('unsupported lift function argument')
            key=(node[0],arguments)
            if key in cache:return cache[key]
            original=defs[node[0]]
            if len(arguments)!=len(original[2]):raise ValueError('lift function arity differs')
            applications+=1
            if original[0]=='declare-fun':
                if len(arguments)!=1:raise ValueError('non-unary source field')
                result=concrete(capture['states'][arguments[0]]['values'][node[0]],original[3])
            else:
                local={p[0]:a for p,a in zip(original[2],arguments)};body=rewrite(original[-1],local)
                if invariant.literal(body) is not None or isinstance(body,str):result=body
                else:
                    canonical=projection.emit([original[3],body])
                    if canonical in shared:result=shared[canonical]
                    else:
                        result='|cpu14 lift '+str(len(emitted))+'|';shared[canonical]=result
                        emitted.append(['define-fun',result,[],original[3],body])
            cache[key]=result;return result
        return [rewrite(item,bindings) for item in node]
    assertions=[rewrite(['|'+TOP+'_i|','s'],{'s':0})]
    for step in range(count):
        # SMTBMC's source-state initialization predicate is also preserved.
        is_init=rewrite(['|'+TOP+'_is|','s'],{'s':step})
        assertions.append(is_init if step==0 else ['not',is_init])
        for suffix in ('h','u'):assertions.append(rewrite(['|'+TOP+'_'+suffix+'|','s'],{'s':step}))
        for name,value in capture['states'][step]['properties'].items():
            assertions.append(['=',rewrite([name,'s'],{'s':step}),value])
        if step+1<count:assertions.append(rewrite(['|'+TOP+'_t|','s','n'],{'s':step,'n':step+1}))
    target_terms=[]
    for target in targets:
        if set(target)!={'step','symbol','value'} or target['symbol'] not in plan['predicates'] or not 0<=target['step']<count or type(target['value']) is not bool:raise ValueError('invalid lift target')
        literal='true' if target['value'] else 'false'
        if capture['states'][target['step']]['properties'][target['symbol']]!=literal:raise ValueError('captured original property misses lift target')
        expression=rewrite([target['symbol'],'s'],{'s':target['step']})
        target_terms.append(['=',expression,literal])
    if not target_terms:raise ValueError('lift without a primary target')
    lines=[['set-logic','QF_BV'],['set-option',':produce-models','true']]+emitted
    lines += [['assert',x] for x in assertions+target_terms]
    lines += [['echo','"CPU14_ORIGINAL_TRACE_LIFT"'],['check-sat'],['get-value',target_terms]]
    return '\n'.join(projection.emit(x) for x in lines)+'\n',{
        'model_sha256':digest(text),'capture_sha256':digest(jsontext(capture)),
        'states':count,'state_fields':len(plan['declarations']),'predicate_values':count*len(plan['predicates']),
        'targets':targets,'source_applications':applications,'ground_definitions':len(emitted),
        'method':'untouched original init/T and properties; exact complete concrete state substitution; purely syntactic DAG sharing'}

def inspect_lift(text,query_text):
    lines=[x.strip() for x in text.splitlines() if x.strip()]
    if len(lines)<3 or lines[:2]!=['CPU14_ORIGINAL_TRACE_LIFT','sat'] or '(error' in text or 'unknown' in text:raise ValueError('original-model trace lift is not SAT')
    wanted=projection.parse(query_text)[-1].ast[1];forms=projection.parse('\n'.join(lines[2:]))
    if len(forms)!=1 or [v[0] for v in forms[0].ast]!=wanted or any(v[1]!='true' for v in forms[0].ast):raise ValueError('original-model lift target not true')
    return {'status':'sat','target_count':len(wanted),'all_target_equalities':True}

def validate_expansions(plan,text,audit_path,stream_path,meta):
    defs=definitions(text,plan['facts']);facts={f['symbol']:f for f in plan['facts']};names={};seen_raw=set();ordered=hashlib.sha256();count=0;encoded=0;per_state={}
    helpers=[];fields={}
    for helper in meta.get('cover_helpers',[]):
        accept_cover_helper(helper,plan,helpers);helpers.append(helper);defs[helper[1]]=helper
    actual_stream=hashlib.sha256();bytes_read=0;generated_count=0
    def actual_definitions():
        nonlocal bytes_read,generated_count
        with gzip.open(stream_path,'rb') as saved:
            for line in saved:
                actual_stream.update(line);bytes_read+=len(line)
                if re.match(rb'\((?:declare|define)-fun \|(?:UNROLL#|CPU14 RAW#)',line):
                    generated_count+=1
                    if not line.endswith(b'\n'):raise ValueError('unterminated actual solver definition')
                    yield line[:-1].decode()
    actual=iter(actual_definitions())
    def corresponding(source,actual,bindings):
        if isinstance(source,str):
            if source in bindings or source in ('state','next_state'):raise ValueError('bare state object in expansion')
            if source!=actual:raise ValueError('source operator/literal changed in expansion')
            return
        if source and isinstance(source[0],str) and source[0] in defs:
            arguments=[bindings.get(x) for x in source[1:] if isinstance(x,str)]
            if len(arguments)!=len(source)-1 or any(x is None for x in arguments):raise ValueError('unsupported expansion application')
            if not isinstance(actual,str) or actual not in names or names[actual]!=(source[0],arguments):raise ValueError('source application identity changed')
            return
        if not isinstance(actual,list) or len(actual)!=len(source):raise ValueError('source expression shape changed')
        for left,right in zip(source,actual):corresponding(left,right,bindings)
    with gzip.open(audit_path,'rt') as saved:
        for line in saved:
            row=json.loads(line);source=row['source_symbol'];name=row['generated'];objects=row['objects']
            if set(row)!=({'source_symbol','generated','objects','raw'} if 'raw' in row else {'source_symbol','generated','objects'}):raise ValueError('unexpected expansion identity fields')
            if name in names or source not in defs or not re.fullmatch(r'\|UNROLL#\d+\|',name):raise ValueError('unexpected/duplicate expanded symbol')
            node=defs[source]
            if node[0]=='declare-fun':
                field=(source,tuple(objects))
                if field in fields:raise ValueError('original field/state application has multiple generated declarations')
                fields[field]=name
            if len(objects)!=len(node[2]) or any(not re.fullmatch(r's(?:[0-9]|[12][0-9]|3[01])',o) for o in objects):raise ValueError('expanded source or state binding differs')
            try:statements=[next(actual) for _ in range(2 if 'raw' in row else 1)]
            except StopIteration:raise ValueError('actual solver definition is missing from expansion certificate') from None
            asts=[projection.parse(s)[0].ast for s in statements]
            if any(len(projection.parse(s))!=1 for s in statements):raise ValueError('multiple commands in expansion statement')
            for statement in statements:ordered.update((statement+'\n').encode())
            active=source in facts and len(objects)==1 and objects[0]!='s0'
            if active:
                fact=facts[source];raw=row.get('raw')
                if raw in seen_raw or not re.fullmatch(r'\|CPU14 RAW#\d+\|',raw or ''):raise ValueError('encoded raw state is aliased')
                seen_raw.add(raw)
                expected=[['declare-fun',raw,[],node[3]],['define-fun',name,[],node[3],replacement(fact,raw)]]
                if asts!=expected:raise ValueError('actual encoding differs from proved full-width replacement')
                encoded+=1;per_state[objects[0]]=per_state.get(objects[0],0)+1
            elif node[0]=='declare-fun':
                if 'raw' in row or asts!=[['declare-fun',name,[],node[3]]]:raise ValueError('unmodified field/state0 changed')
            else:
                if 'raw' in row or len(asts)!=1 or asts[0][:-1]!=['define-fun',name,[],node[3]]:raise ValueError('source function declaration changed')
                bindings={p[0]:a for p,a in zip(node[2],objects)};corresponding(node[-1],asts[0][-1],bindings)
            names[name]=(source,objects);count+=1
    if next(actual,None) is not None or generated_count!=count+encoded:raise ValueError('expansion audit does not exactly cover actual solver definitions')
    expected={'expansions':count,'encoded_accessors':encoded,'encoding_by_state':per_state,
              'generated_statements_sha256':ordered.hexdigest(),'solver_input_sha256':actual_stream.hexdigest(),'solver_input_bytes':bytes_read}
    if any(meta.get(key)!=value for key,value in expected.items()):raise ValueError('actual expansion/input receipt differs')
    return expected
