"""Generate the four-node CPU22 device tree, one SMT pair per physical core."""
import sys
from pathlib import Path

tiles = int(sys.argv[1])
assert tiles in (4, 8, 16, 32, 64)
tree = ["""/dts-v1/;
/ {
    #address-cells = <2>;
    #size-cells = <2>;
    compatible = "lab,cpu22";
    model = "CPU22 coherent NUMA";
    chosen { bootargs = "no4lvl no5lvl"; };"""]
for node in range(4):
    base = 0x80000000 + node * 0x400000
    tree.append(f"""    memory@{base:x} {{
        device_type = "memory";
        reg = <0 0x{base:x} 0 0x400000>;
        numa-node-id = <{node}>;
    }};""")
tree += ['    distance-map {', '        compatible = "numa-distance-map-v1";',
         '        distance-matrix = <']
for i in range(4):
    tree += [f'            {i} {j} {10 if i == j else 20}' for j in range(4)]
tree += ['        >;', '    };', '    cpus {', '        #address-cells = <1>;',
         '        #size-cells = <0>;', '        timebase-frequency = <10000000>;']
for h in range(tiles*2):
    tree.append(f"""        h{h}: cpu@{h:x} {{
            device_type = "cpu";
            reg = <{h}>;
            compatible = "riscv";
            riscv,isa = "rv64imafdcv";
            mmu-type = "riscv,sv39";
            numa-node-id = <{h*2//tiles}>;
            status = "okay";
            interrupt-controller {{
                compatible = "riscv,cpu-intc";
                #interrupt-cells = <1>;
                #address-cells = <0>;
                interrupt-controller;
            }};
        }};""")
tree.append('        cpu-map {')
for n in range(4):
    tree.append(f'            cluster{n} {{')
    for t in range(tiles//4):
        h = n * (tiles//2) + 2*t
        tree.append(f"""                core{t} {{
                    thread0 {{ cpu = <&h{h}>; }};
                    thread1 {{ cpu = <&h{h+1}>; }};
                }};""")
    tree.append('            };')
tree += ['        };', '    };', '};']
Path(sys.argv[2]).write_text('\n'.join(tree)+'\n')
