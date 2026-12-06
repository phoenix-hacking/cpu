#!/usr/bin/env python3
"""Emit the fixed CPU4 demonstration without requiring a cross toolchain.

This small encoder is workload construction, not an architectural oracle. The
SystemVerilog core/reference suites check execution separately. The generated
assembly records every instruction so a RISC-V assembler can replace this tool.
"""
from pathlib import Path
import hashlib
import json

HERE = Path(__file__).resolve().parent
words = {}
labels = {}
fixups = []
source = []
pc = 0


def origin(address):
    global pc
    pc = address
    source.append(f".org 0x{address:x}")


def label(name):
    labels[name] = pc
    source.append(name + ":")


def emit(word, assembly):
    global pc
    if pc in words:
        raise ValueError(f"instruction overlap at {pc:x}")
    words[pc] = word & 0xFFFFFFFF
    source.append("    " + assembly)
    pc += 4


def addi(rd, rs, immediate):
    if not -2048 <= immediate <= 2047:
        raise ValueError("ADDI range")
    emit(((immediate & 4095) << 20) | (rs << 15) | (rd << 7) | 0x13,
         f"addi x{rd}, x{rs}, {immediate}")


def li(rd, value):
    value &= 0xFFFFFFFF
    low = value & 4095
    if low >= 2048:
        low -= 4096
    high = ((value - low) >> 12) & 0xFFFFF
    if high:
        emit((high << 12) | (rd << 7) | 0x37, f"lui x{rd}, 0x{high:x}")
        if low:
            addi(rd, rd, low)
    else:
        addi(rd, 0, low)


def load_address(rd, name):
    fixups.append((pc, "addi_label", rd, 0, name))
    emit(0, f"addi x{rd}, x0, {name}")


def lw(rd, rs, offset=0):
    emit(((offset & 4095) << 20) | (rs << 15) | (2 << 12) | (rd << 7) | 3,
         f"lw x{rd}, {offset}(x{rs})")


def sw(rs, base, offset=0):
    imm = offset & 4095
    emit(((imm >> 5) << 25) | (rs << 20) | (base << 15) | (2 << 12) |
         ((imm & 31) << 7) | 0x23, f"sw x{rs}, {offset}(x{base})")


def andi(rd, rs, immediate):
    emit(((immediate & 4095) << 20) | (rs << 15) | (7 << 12) | (rd << 7) | 0x13,
         f"andi x{rd}, x{rs}, {immediate}")


def csr(op, rd, address, rs):
    emit((address << 20) | (rs << 15) | (op << 12) | (rd << 7) | 0x73,
         f"{ {1:'csrrw',2:'csrrs',3:'csrrc'}[op] } x{rd}, 0x{address:03x}, x{rs}")


def branch(op, rs1, rs2, name):
    fixups.append((pc, "branch", op, (rs1, rs2), name))
    emit(0, f"{ {0:'beq',1:'bne',4:'blt'}[op] } x{rs1}, x{rs2}, {name}")


def jump(name):
    fixups.append((pc, "jump", 0, 0, name))
    emit(0, f"jal x0, {name}")


def system(word, name):
    emit(word, name)


origin(0)
label("_start")
li(2, 0xFFF0)
li(3, 0x10000000)  # FIFO console
li(4, 0x10001000)  # timer
li(5, 0x10002000)  # GPIO
li(6, 0x10003000)  # DMA
li(7, 0x20000000)  # permanently uncached shared region
for register in (20, 21, 22, 23):
    li(register, 0)
li(8, 0x400)
csr(1, 0, 0x305, 8)
li(8, 0xA5)
sw(8, 5)
li(8, ord("B"))
sw(8, 3)
li(8, 0x44332211)
sw(8, 7)
li(8, 0x88776655)
sw(8, 7, 4)
sw(7, 6)
addi(8, 7, 0x100)
sw(8, 6, 4)
li(8, 8)
sw(8, 6, 8)
li(8, 1)
sw(8, 6, 12)
label("wait_dma")
lw(8, 6, 16)
andi(9, 8, 2)
branch(0, 9, 0, "wait_dma")
andi(9, 8, 4)
branch(1, 9, 0, "failure")
lw(8, 7, 0x100)
li(9, 0x44332211)
branch(1, 8, 9, "failure")

# OFF entry 0 supplies TOR lower bound. Entry 1 permits only U code. Entry 2
# permits uncached shared RAM; no entry grants U access to any MMIO device.
li(8, 0x180)
csr(1, 0, 0x3B0, 8)
li(8, 0x1C0)
csr(1, 0, 0x3B1, 8)
li(8, 0x080007FF)
csr(1, 0, 0x3B2, 8)
li(8, 0x001B0D00)
csr(1, 0, 0x3A0, 8)
li(8, 0x600)
csr(1, 0, 0x341, 8)
csr(1, 0, 0x300, 0)  # MPP=U; MRET also clears MPRV when dropping privilege.
system(0x30200073, "mret")

label("after_user")
li(8, 1)
branch(1, 21, 8, "failure")
branch(1, 22, 8, "failure")
branch(1, 23, 0, "failure")
lw(8, 7, 0x20)
li(9, 0x44332212)
branch(1, 8, 9, "failure")
lw(8, 4)
addi(8, 8, 2000)
li(9, 0xFFFFFFFF)
sw(9, 4, 8)
sw(0, 4, 12)
sw(8, 4, 8)
li(8, 0x80)
csr(1, 0, 0x304, 8)
li(8, 8)
csr(2, 0, 0x300, 8)
label("wait_tick")
system(0x10500073, "wfi")
branch(0, 20, 0, "wait_tick")
for character in "OK\n":
    li(8, ord(character))
    sw(8, 3)
li(8, 0xC0040004)
li(9, 0x20003FF0)
sw(8, 9)
label("finished")
jump("finished")
label("failure")
li(8, ord("F"))
sw(8, 3)
li(8, 0xBAD00004)
li(9, 0x20003FF0)
sw(8, 9)
jump("finished")

origin(0x400)
label("trap_handler")
csr(2, 25, 0x342, 0)
branch(4, 25, 0, "timer_handler")
li(26, 7)
branch(0, 25, 26, "denied_store")
li(26, 8)
branch(0, 25, 26, "user_ecall")
li(23, 1)
jump("user_ecall")
label("denied_store")
addi(21, 21, 1)
csr(2, 26, 0x341, 0)
addi(26, 26, 4)
csr(1, 0, 0x341, 26)
system(0x30200073, "mret")
label("user_ecall")
li(22, 1)
load_address(26, "after_user")
csr(1, 0, 0x341, 26)
li(27, 0x1800)
csr(2, 0, 0x300, 27)
system(0x30200073, "mret")
label("timer_handler")
li(26, 0xFFFFFFFF)
sw(26, 4, 8)
sw(26, 4, 12)
addi(20, 20, 1)
system(0x30200073, "mret")

origin(0x600)
label("user_entry")
li(8, 0x10002000)
li(9, 0x55)
label("user_denied_store")
sw(9, 8)  # Must fault BEFORE a device request; GPIO stays at M's 0xA5.
lw(10, 7)
addi(10, 10, 1)
sw(10, 7, 0x20)
label("user_ecall_instruction")
system(0x00000073, "ecall")
jump("user_entry")

for address, kind, a, b, target in fixups:
    destination = labels[target]
    delta = destination - address
    if kind == "addi_label":
        if not 0 <= destination <= 2047:
            raise ValueError("label cannot fit ADDI")
        words[address] = (destination << 20) | (a << 7) | 0x13
    elif kind == "branch":
        if delta & 1 or not -4096 <= delta <= 4094:
            raise ValueError("branch out of range")
        imm = delta & 0x1FFF
        rs1, rs2 = b
        words[address] = ((imm >> 12) << 31) | (((imm >> 5) & 63) << 25) | (rs2 << 20) | (rs1 << 15) | (a << 12) | (((imm >> 1) & 15) << 8) | (((imm >> 11) & 1) << 7) | 0x63
    else:
        if delta & 1 or not -1048576 <= delta <= 1048574:
            raise ValueError("jump out of range")
        imm = delta & 0x1FFFFF
        words[address] = ((imm >> 20) << 31) | (((imm >> 1) & 1023) << 21) | (((imm >> 11) & 1) << 20) | (((imm >> 12) & 255) << 12) | 0x6F

image = bytearray(0x700)
for address, word in words.items():
    image[address:address+4] = word.to_bytes(4, "little")
(HERE / "protected_demo.hex").write_text("".join(f"{byte:02x}\n" for byte in image))
(HERE / "protected_demo.S").write_text("# Generated by build_image.py; fixed RAM load address 0.\n.option norvc\n.section .text\n.global _start\n" + "\n".join(source) + "\n")
(HERE / "protected_demo.json").write_text(json.dumps({
    "isa": "rv32imc_zicsr_zifencei", "load_address": 0, "entry": 0,
    "image_bytes": len(image), "instruction_count": len(words),
    "image_sha256": hashlib.sha256(image).hexdigest(),
    "labels": labels, "completion_address": "0x20003ff0",
    "success_value": "0xc0040004", "console": "BOK\\n",
    "workload": "bare-metal protected MCU demonstration; no RTOS"
}, indent=2) + "\n")
print(f"CPU4 firmware: {len(words)} instructions, {len(image)} bytes")
