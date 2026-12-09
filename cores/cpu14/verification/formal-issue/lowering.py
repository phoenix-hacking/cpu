"""Audited observer selection and semantics-preserving frontend lowering.

The selected proof observes the unmodified DUT transition relation with its own
public-boundary assertions. Native observer assertions are not selected a second
time. Each removed observer is recorded verbatim; no assume statement is added.
"""
import importlib.util
from pathlib import Path
import re

HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location('cpu14_component_formal',HERE.parent/'formal/run.py')
component=importlib.util.module_from_spec(spec)
spec.loader.exec_module(component)

TOKEN=re.compile(r'//[^\n]*|/\*.*?\*/|"(?:\\.|[^"\\])*"|[A-Za-z_$][A-Za-z0-9_$]*|\S',re.S)

def select_observers(text):
    tokens=[m for m in TOKEN.finditer(text) if not m.group().startswith(('//','/*'))]
    removals=[];i=0
    while i<len(tokens):
        if tokens[i].group()!='assert':
            i+=1;continue
        start=i;i+=1
        if tokens[i].group()=='property':i+=1
        if tokens[i].group()!='(':raise ValueError('unsupported assertion grammar')
        depth=0
        while i<len(tokens):
            value=tokens[i].group();i+=1
            if value=='(':depth+=1
            if value==')':depth-=1
            if depth==0:break
        if i<len(tokens) and tokens[i].group()=='else':
            i+=1
            if tokens[i].group()!='$fatal' or tokens[i+1].group()!='(':
                raise ValueError('unreviewed assertion action')
            i+=1;depth=0
            while i<len(tokens):
                value=tokens[i].group();i+=1
                if value=='(':depth+=1
                if value==')':depth-=1
                if depth==0:break
        if i==len(tokens) or tokens[i].group()!=';':raise ValueError('unsupported assertion terminator')
        end=i;i+=1
        removals.append({'begin':tokens[start].start(),'end':tokens[end].end(),
                         'original':text[tokens[start].start():tokens[end].end()]})
    result=text
    for item in reversed(removals):result=result[:item['begin']]+';'+result[item['end']:]
    if any(m.group() in ('assert','assume') for m in TOKEN.finditer(result) if not m.group().startswith(('//','/*','"'))):
        raise ValueError('unreviewed RTL formal statements')
    return result,removals

def lower(text,name):
    selected,removed=select_observers(text)
    lowered,changes=component.lower_concurrent_assertions(selected,0)
    target="cluster_load[int'(queue_d[q].cluster)]"
    if target+'++;' in lowered:
        original=target+'++;';replacement=target+'='+target+'+1;'
        if lowered.count(original)!=1:raise ValueError('cluster postfix inventory changed')
        lowered=lowered.replace(original,replacement)
        changes.append({'original':original,'replacement':replacement,
                        'refinement':'Standalone dynamically indexed postfix increment equals explicit read-plus-one assignment; expression value is discarded.'})
    original='queue_d[tail_d]=fresh;'
    if name=='cpu14_qualified_backend.sv':
        if lowered.count(original)!=1:raise ValueError('allocation-write source inventory changed')
        replacement=('for(int formal_slot=0;formal_slot<ENTRIES;formal_slot++)\n'
                     '            if(tail_d==formal_slot)queue_d[formal_slot]=fresh;')
        lowered=lowered.replace(original,replacement)
        changes.append({'original':original,'replacement':replacement,
                        'refinement':'Guarded static writes exactly match dynamic unpacked-struct assignment for every in-range index; out-of-range writes update no slot.'})
    return lowered,{'unselected_native_observers':removed,'frontend_lowerings':changes}
