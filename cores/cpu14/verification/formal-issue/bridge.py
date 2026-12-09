#!/usr/bin/env python3
"""Pinned SMTBMC launcher with proved full-width state encoding and trace capture.

All original functions are expanded by unchanged pinned SMTIO. This bridge only
encodes separately proved register bits and inserts a read-only get-value trace
capture before the original trace writer. Every emitted source-function AST and
every byte sent to Z3 is archived for independent replayable validation.
"""
from __future__ import annotations
import gzip
import hashlib
import json
from pathlib import Path
import re
import sys
import encoding
import projection

HERE=Path(__file__).resolve().parent
ROOT=HERE.parents[3]

def main():
    if len(sys.argv)<4 or sys.argv[1]!='--plan':raise ValueError('expected exact --plan launcher argument')
    plan_path=Path(sys.argv[2]);arguments=sys.argv[3:];plan=json.loads(plan_path.read_text())
    model_path=Path(arguments[-1]);text=model_path.read_text()
    if encoding.digest(text)!=plan['model_sha256']:raise ValueError('bridge source model differs')
    if plan['active_states']!=list(range(1,32)) or plan['unmodified_state']!=0:raise ValueError('bridge activation bound differs')
    directory=model_path.parent;kind='cover' if '-c' in arguments else 'safety'
    if arguments.count('--unroll')!=1 or arguments.count('--presat')!=1 or arguments[arguments.index('-t')+1]!=('32' if kind=='cover' else '0:4:32'):raise ValueError('bridge requires exact original primary gates')
    tool_root=ROOT/'.tools/formal/yowasp_yosys';sources={'smtbmc.py':tool_root/'smtbmc.py','smtio.py':tool_root/'share/python3/smtio.py'}
    for name,path in sources.items():
        if encoding.digest(path.read_bytes())!=encoding.PINNED[name] or plan['tool_sources']!=encoding.PINNED:raise ValueError('bridge tool source is not pinned')
    source=sources['smtbmc.py'].read_text();tree,instrumentation=encoding.instrument(source)
    sys.path.insert(0,str(tool_root/'share/python3'))
    import smtio
    definitions=encoding.definitions(text,plan['facts']);facts={f['symbol']:f for f in plan['facts']}
    if set(definitions)!=set(plan['source_ast_hashes']):raise ValueError('bridge source inventory differs')
    for name,node in definitions.items():
        if encoding.digest(projection.emit(node))!=plan['source_ast_hashes'][name]:raise ValueError('bridge source AST differs')
    if {n:a[3] for n,a in definitions.items() if a[0]=='declare-fun'}!=plan['declarations']:raise ValueError('bridge state inventory differs')
    old_unroll=smtio.SmtIo._unroll_stmt_into;old_write=smtio.SmtIo.write;old_pwrite=smtio.SmtIo.p_write
    source_hashes=dict(plan['source_ast_hashes']);helpers=[]
    pending={};seen=set();raw_id=0;state_ids=[];traces=[];ordered=hashlib.sha256();stream_hash=hashlib.sha256();stream_bytes=0;count=0;encoded=0;per_state={}
    audit_path=directory/(kind+'-expansions.jsonl.gz');stream_path=directory/(kind+'-solver-input.smt2.gz')
    audit_file=audit_path.open('wb');stream_file=stream_path.open('wb')
    audit=gzip.GzipFile(filename='',fileobj=audit_file,mode='wb',mtime=0,compresslevel=6)
    stream=gzip.GzipFile(filename='',fileobj=stream_file,mode='wb',mtime=0,compresslevel=6)
    def unroll(self,stmt,output,depth=128):
        nonlocal raw_id,count,encoded
        application=isinstance(stmt,list) and stmt and isinstance(stmt[0],str) and stmt[0] in self.unroll_decls
        original=None;objects=None;raw=None
        if application:
            symbol=stmt[0]
            if symbol not in definitions:raise ValueError('unknown source function lowering')
            original=definitions[symbol];objects=stmt[1:]
            if encoding.parsed_ast(self.unroll_decls[symbol])!=original or len(objects)!=len(original[2]) or any(not isinstance(o,str) or not re.fullmatch(r's(?:[0-9]|[12][0-9]|3[01])',o) for o in objects):
                (directory/'bridge-source-mismatch.json').write_text(json.dumps({'symbol':symbol,'objects':objects,'expected':original,'actual':self.unroll_decls[symbol]},indent=2)+'\n')
                raise ValueError('unexpected source function/state application '+encoding.jsontext({'symbol':symbol,'objects':objects,'expected_arity':len(original[2]),'actual_ast_sha256':encoding.digest(projection.emit(self.unroll_decls[symbol])),'expected_ast_sha256':encoding.digest(projection.emit(original))}))
            key=tuple(stmt)
            if symbol in facts and objects!=['s0'] and key not in self.unroll_cache:
                if original[0]!='declare-fun' or len(objects)!=1:raise ValueError('non-register encoding')
                name='|UNROLL#'+str(self.unroll_idcnt)+'|';self.unroll_idcnt+=1
                raw='|CPU14 RAW#'+str(raw_id)+'|';raw_id+=1
                self.unroll_cache[key]=name;self.unroll_objs.add(raw);self.unroll_objs.add(name)
                self.write(projection.emit(['declare-fun',raw,[],original[3]]),unroll=False)
                self.write(projection.emit(['define-fun',name,[],original[3],encoding.replacement(facts[symbol],raw)]),unroll=False)
                output.append(name)
            else:yield from old_unroll(self,stmt,output,depth)
            name=output[-1]
            if name not in seen:
                statements=([pending.pop(raw)] if raw else [])+[pending.pop(name)]
                row={'generated':name,'source_symbol':symbol,'objects':objects}
                if raw:
                    row['raw']=raw;encoded+=1;per_state[objects[0]]=per_state.get(objects[0],0)+1
                for statement in statements:ordered.update((statement+'\n').encode())
                audit.write((encoding.jsontext(row)+'\n').encode());seen.add(name);count+=1
        else:yield from old_unroll(self,stmt,output,depth)
    def write(self,stmt,unroll=True):
        if unroll and stmt.startswith('(define-fun covers_'):
            forms=projection.parse(stmt)
            if len(forms)!=1:raise ValueError('multiple cover helper statements')
            helper=forms[0].ast;encoding.accept_cover_helper(helper,plan,helpers)
            helpers.append(helper);definitions[helper[1]]=helper;source_hashes[helper[1]]=encoding.digest(projection.emit(helper))
        if not unroll:
            match=re.match(r'\((?:declare|define)-fun (\|(?:UNROLL#|CPU14 RAW#)\d+\|) ',stmt)
            if match:
                if match[1] in pending or match[1] in seen:raise ValueError('duplicate emitted unroll definition')
                pending[match[1]]=stmt
        old_write(self,stmt,unroll)
        match=re.fullmatch(r'\(declare-fun (s\d+) \(\) '+re.escape(encoding.SORT)+r'\)',stmt)
        if unroll and match:
            state=match[1];number=int(state[1:])
            if not 0<=number<32 or state in state_ids:raise ValueError('state object changed or repeated')
            state_ids.append(state)
            # Complete original fields are declared before check-sat. Trace
            # get-value calls never introduce new unconstrained model symbols.
            for name in plan['declarations']:self.unroll_stmt([name,state])
            for name in plan['predicates']:self.unroll_stmt([name,state])
    def pwrite(self,data,flush):
        nonlocal stream_bytes
        payload=data.encode();stream.write(payload);stream_hash.update(payload);stream_bytes+=len(payload)
        old_pwrite(self,data,flush)
    def capture(namespace,start,stop,index):
        if start!=0 or stop is None or not 1<=stop<=32 or namespace['vcdfile'] is None:raise ValueError('unsupported trace range/output')
        solver=namespace['smt'];states=[];expressions=[]
        names=list(plan['declarations'])+list(plan['predicates'])
        for step in range(start,stop):
            expressions.extend('('+name+' s'+str(step)+')' for name in names)
        # One read-only query captures the complete trace in one solver model.
        # Check returned expression identities as well as count, order and type.
        before=solver.unroll_idcnt
        expected=[solver.unroll_stmt(solver.parse(expression)) for expression in expressions]
        if solver.unroll_idcnt!=before:raise ValueError('state capture introduced a new solver declaration')
        solver.write('(get-value ('+' '.join(expressions)+'))')
        pairs=encoding.parsed_ast(solver.parse(solver.read()))
        if len(pairs)!=len(expressions) or any(not isinstance(pair,list) or len(pair)!=2 for pair in pairs):
            raise ValueError('incomplete solver state capture')
        if [pair[0] for pair in pairs]!=expected:raise ValueError('solver state capture expression order differs')
        values=[pair[1] for pair in pairs];width=len(names);cut=len(plan['declarations'])
        for step in range(start,stop):
            row=values[step*width:(step+1)*width]
            states.append({'step':step,'values':dict(zip(plan['declarations'],row[:cut])),
                           'properties':dict(zip(plan['predicates'],row[cut:]))})
        result={'schema_version':1,'model_sha256':plan['model_sha256'],'declarations':plan['declarations'],
                'predicates':plan['predicates'],'states':states}
        encoding.check_capture(result,plan)
        path=Path(namespace['vcdfile'].replace('%',str(index))).with_suffix('.states.json')
        path.write_text(json.dumps(result,indent=2,sort_keys=True)+'\n');traces.append(path.as_posix())
        print('CPU14_ORIGINAL_STATE_CAPTURE '+path.as_posix(),flush=True)
    smtio.SmtIo._unroll_stmt_into=unroll;smtio.SmtIo.write=write;smtio.SmtIo.p_write=pwrite
    code=1
    try:
        sys.argv=[str(sources['smtbmc.py'])]+arguments
        namespace={'__name__':'__main__','__file__':str(sources['smtbmc.py']),'cpu14_capture_trace':capture}
        try:exec(compile(tree,str(sources['smtbmc.py']),'exec'),namespace,namespace);code=0
        except SystemExit as error:
            code=error.code if isinstance(error.code,int) else (0 if error.code is None else 1)
    finally:
        audit.close();stream.close();audit_file.close();stream_file.close()
        result={'schema_version':1,'exit_code':code,'plan_sha256':encoding.digest(plan_path.read_bytes()),
                'model_sha256':plan['model_sha256'],'wrapper_sha256':encoding.digest(Path(__file__).read_bytes()),
                'tool_sources':encoding.PINNED,'instrumentation':instrumentation,'states':state_ids,'captures':traces,'cover_helpers':helpers,
                'expansions':count,'encoded_accessors':encoded,'encoding_by_state':per_state,
                'generated_statements_sha256':ordered.hexdigest(),'solver_input_sha256':stream_hash.hexdigest(),
                'solver_input_bytes':stream_bytes,'unmatched_expansions':len(pending)}
        (directory/(kind+'-encoding.json')).write_text(json.dumps(result,indent=2,sort_keys=True)+'\n')
        smtio.SmtIo._unroll_stmt_into=old_unroll;smtio.SmtIo.write=old_write;smtio.SmtIo.p_write=old_pwrite
    return code

if __name__=='__main__':raise SystemExit(main())
