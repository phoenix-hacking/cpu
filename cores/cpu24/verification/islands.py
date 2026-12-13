"""Elaborate the actual design, walk clock pins and inventory asynchronous resets."""
import re
from collections import Counter
import pyslang as sv

def check(tiles):
    driver=sv.driver.Driver()
    driver.addStandardArgs()
    args=f'slang --threads 1 -DSYNTHESIS --allow-use-before-declare --timescale 1ns/1ps --top cpu24_system -GT={tiles} -f rtl.f'
    if not (driver.parseCommandLine(args) and driver.processOptions() and driver.parseAllSources()):
        raise ValueError('elaboration setup failed')
    design=driver.createCompilation()
    driver.reportCompilation(design,True)
    if not driver.reportDiagnostics(True):
        raise ValueError('elaboration failed')
    top=design.getRoot().topInstances[0]
    clocks=Counter()
    async_reset=Counter()
    modules=Counter()
    pins=Counter()
    def instance(cell):
        modules[cell.definition.name]+=1
        for conn in cell.portConnections:
            if conn.port.name not in ('clk','clk_i'): continue
            expr=conn.expression
            if expr.kind!=sv.ast.ExpressionKind.NamedValue or expr.symbol.name not in ('clk','clk_i'):
                raise ValueError('derived clock '+cell.hierarchicalPath)
            pins[expr.symbol.name]+=1
    def process(block):
        if block.procedureKind in (sv.ast.ProceduralBlockKind.AlwaysComb,
           sv.ast.ProceduralBlockKind.Initial,sv.ast.ProceduralBlockKind.Final):
            return sv.ast.VisitAction.Skip
        if block.procedureKind!=sv.ast.ProceduralBlockKind.AlwaysFF:
            raise ValueError('unclassified process '+block.hierarchicalPath)
        sensitivity=' '.join(str(block.body.timing.syntax).split())
        match=re.fullmatch(r'@\(posedge (clk_i|clk)( or negedge (rst_ni|rst_n))?\)',sensitivity)
        if not match:
            raise ValueError('unexpected event '+sensitivity)
        clocks[match[1]]+=1
        if match[2]:
            path=str(driver.sourceManager.getFileName(block.location))
            async_reset[path.split('/')[-1]]+=1
        return sv.ast.VisitAction.Skip
    top.visit(lookup_table={sv.ast.SymbolKind.Instance:instance,sv.ast.SymbolKind.ProceduralBlock:process})
    if modules['cpu21_smp_processor']!=tiles or modules['cpu24_matrix']!=1:
        raise ValueError('incomplete instance walk')
    approved={'cpu15_'+name+'.sv' for name in ('policy_adapter','runahead_controller',
             'runahead_credits','runahead_engine','runahead_operand_map',
             'runahead_temp_store','value_tracker')}
    if set(async_reset)!=approved or sum(async_reset.values())!=14*tiles:
        raise ValueError(f'unreviewed async reset {async_reset}')
    print(f'CLOCK_AUDIT tiles={tiles} pins={sum(pins.values())} processes={sum(clocks.values())} '
          f'inherited_async={sum(async_reset.values())} new_async=0',flush=True)
    for path,n in sorted(async_reset.items()):
        print(f'RESET_SOURCE tiles={tiles} path={path} count={n}')

if __name__=='__main__':
    for size in (4,64):
        check(size)
