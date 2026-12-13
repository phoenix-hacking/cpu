"""Enumerate the finite resource graph for deterministic XY forwarding."""
from collections import Counter
from graphlib import TopologicalSorter


def graph():
    # Injection and ejection are distinct per class. Directed links stand
    # for downstream input FIFOs, with the in-flight slot charged to them.
    nodes = {}
    distances = Counter()
    for vc in range(4):
        for src in range(16):
            for dst in range(16):
                current = src
                path = [(vc,"in",src)]
                for delta in (1,4):
                    count = dst%4-current%4 if delta==1 else dst//4-current//4
                    for _ in range(abs(count)):
                        step = current + (delta if count>0 else -delta)
                        path.append((vc,current,step))
                        current = step
                if current!=dst:
                    raise ValueError("invalid destination")
                distances[len(path)-1]+=1
                path.append((vc,dst,"out"))
                for parent,child in zip(path,path[1:]):
                    nodes.setdefault(parent,set())
                    nodes.setdefault(child,set()).add(parent)
    # Cyclic dependencies raise CycleError. This check models resource
    # nesting, not arbitration fairness or endpoint service.
    order = list(TopologicalSorter(nodes).static_order())
    if len(order)!=4*(16+48+16) or sum(distances.values())!=1024:
        raise ValueError("incomplete resource graph")
    return {"resources":len(order),"edges":sum(map(len,nodes.values())),
            "routes_by_hops":[distances[i] for i in range(7)],"acyclic":True}
