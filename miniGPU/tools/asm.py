#!/usr/bin/env python3
"""miniGPU assembler.

Converts a small line-oriented assembly syntax into the 32-bit hex program
format consumed by Verilog $readmemh.
"""

from __future__ import annotations

import argparse
import re
import sys
from dataclasses import dataclass
from pathlib import Path


OPCODES: dict[str, int] = {
    "NOP": 0x0,
    "ADD": 0x1,
    "SUB": 0x2,
    "MUL": 0x3,
    "ADDI": 0x4,
    "LD": 0x5,
    "ST": 0x6,
    "MOVLID": 0x7,
    "BEQ": 0x8,
    "BNE": 0x9,
    "JAL": 0xA,
    "JALR": 0xB,
    "SHFL": 0xC,
    "HALT": 0xF,
}

LABEL_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
REG_RE = re.compile(r"^R([0-7])$", re.IGNORECASE)


class AsmError(Exception):
    pass


@dataclass(frozen=True)
class SourceLine:
    lineno: int
    text: str


@dataclass(frozen=True)
class Instruction:
    lineno: int
    pc: int
    mnemonic: str
    operands: list[str]
    comment: str
    source: str


def split_comment(line: str) -> tuple[str, str]:
    """Split ';' or '//' comments, preserving the comment text without marker."""
    semi = line.find(";")
    slash = line.find("//")
    positions = [p for p in (semi, slash) if p != -1]
    if not positions:
        return line, ""
    pos = min(positions)
    marker_len = 2 if line.startswith("//", pos) else 1
    return line[:pos], line[pos + marker_len :].strip()


def parse_register(token: str, lineno: int) -> int:
    match = REG_RE.match(token.strip())
    if not match:
        raise AsmError(f"line {lineno}: expected register R0..R7, got {token!r}")
    return int(match.group(1))


def parse_int(token: str, lineno: int) -> int:
    try:
        return int(token.replace("_", ""), 0)
    except ValueError as exc:
        raise AsmError(f"line {lineno}: bad integer {token!r}") from exc


def require_imm16(value: int, lineno: int) -> int:
    if not -32768 <= value <= 65535:
        raise AsmError(f"line {lineno}: immediate {value} out of 16-bit range")
    return value & 0xFFFF


def require_pc(value: int, lineno: int) -> int:
    if not 0 <= value <= 255:
        raise AsmError(f"line {lineno}: program counter {value} out of range 0..255")
    return value


def parse_source(text: str) -> tuple[list[SourceLine], dict[str, int], list[Instruction]]:
    source_lines: list[SourceLine] = []
    labels: dict[str, int] = {}
    instructions: list[Instruction] = []
    pc = 0

    for lineno, raw in enumerate(text.splitlines(), start=1):
        code, comment = split_comment(raw)
        source_lines.append(SourceLine(lineno, raw.rstrip()))
        rest = code.strip()

        while rest:
            if ":" in rest:
                label_part, after = rest.split(":", 1)
                label = label_part.strip()
                if not label:
                    raise AsmError(f"line {lineno}: empty label")
                if not LABEL_RE.match(label):
                    raise AsmError(f"line {lineno}: bad label {label!r}")
                if label in labels:
                    raise AsmError(f"line {lineno}: duplicate label {label!r}")
                labels[label] = pc
                rest = after.strip()
                continue

            parts = rest.split(None, 1)
            mnemonic = parts[0].upper()
            operand_text = parts[1] if len(parts) == 2 else ""
            operands = [op.strip() for op in operand_text.split(",") if op.strip()]
            if mnemonic not in OPCODES:
                raise AsmError(f"line {lineno}: unknown mnemonic {mnemonic!r}")
            require_pc(pc, lineno)
            instructions.append(Instruction(lineno, pc, mnemonic, operands, comment, rest))
            pc += 1
            rest = ""

    return source_lines, labels, instructions


def label_or_imm(token: str, labels: dict[str, int], pc: int, lineno: int) -> int:
    if LABEL_RE.match(token) and token not in labels:
        raise AsmError(f"line {lineno}: undefined label {token!r}")
    if token in labels:
        return labels[token] - pc
    return parse_int(token, lineno)


def expect_operands(inst: Instruction, count: int) -> None:
    if len(inst.operands) != count:
        raise AsmError(
            f"line {inst.lineno}: {inst.mnemonic} expects {count} operand(s), "
            f"got {len(inst.operands)}"
        )


def pack(opcode: int, rd: int = 0, rs1: int = 0, rs2: int = 0, imm: int = 0) -> int:
    return (
        ((opcode & 0xF) << 28)
        | ((rd & 0xF) << 24)
        | ((rs1 & 0xF) << 20)
        | ((rs2 & 0xF) << 16)
        | (imm & 0xFFFF)
    )


def encode(inst: Instruction, labels: dict[str, int]) -> int:
    op = OPCODES[inst.mnemonic]
    m = inst.mnemonic

    if m in {"NOP", "HALT"}:
        expect_operands(inst, 0)
        return pack(op)

    if m in {"ADD", "SUB", "MUL"}:
        expect_operands(inst, 3)
        rd = parse_register(inst.operands[0], inst.lineno)
        rs1 = parse_register(inst.operands[1], inst.lineno)
        rs2 = parse_register(inst.operands[2], inst.lineno)
        return pack(op, rd=rd, rs1=rs1, rs2=rs2)

    if m == "ADDI":
        expect_operands(inst, 3)
        rd = parse_register(inst.operands[0], inst.lineno)
        rs1 = parse_register(inst.operands[1], inst.lineno)
        imm = require_imm16(parse_int(inst.operands[2], inst.lineno), inst.lineno)
        return pack(op, rd=rd, rs1=rs1, imm=imm)

    if m == "LD":
        expect_operands(inst, 3)
        rd = parse_register(inst.operands[0], inst.lineno)
        rs1 = parse_register(inst.operands[1], inst.lineno)
        imm = require_imm16(parse_int(inst.operands[2], inst.lineno), inst.lineno)
        return pack(op, rd=rd, rs1=rs1, imm=imm)

    if m == "ST":
        expect_operands(inst, 3)
        rs2 = parse_register(inst.operands[0], inst.lineno)
        rs1 = parse_register(inst.operands[1], inst.lineno)
        imm = require_imm16(parse_int(inst.operands[2], inst.lineno), inst.lineno)
        return pack(op, rd=0, rs1=rs1, rs2=rs2, imm=imm)

    if m == "MOVLID":
        expect_operands(inst, 1)
        rd = parse_register(inst.operands[0], inst.lineno)
        return pack(op, rd=rd)

    if m in {"BEQ", "BNE"}:
        expect_operands(inst, 3)
        rs1 = parse_register(inst.operands[0], inst.lineno)
        rs2 = parse_register(inst.operands[1], inst.lineno)
        imm = require_imm16(label_or_imm(inst.operands[2], labels, inst.pc, inst.lineno), inst.lineno)
        return pack(op, rd=0, rs1=rs1, rs2=rs2, imm=imm)

    if m == "JAL":
        expect_operands(inst, 2)
        rd = parse_register(inst.operands[0], inst.lineno)
        imm = require_imm16(label_or_imm(inst.operands[1], labels, inst.pc, inst.lineno), inst.lineno)
        return pack(op, rd=rd, imm=imm)

    if m == "JALR":
        expect_operands(inst, 3)
        rd = parse_register(inst.operands[0], inst.lineno)
        rs1 = parse_register(inst.operands[1], inst.lineno)
        imm = require_imm16(parse_int(inst.operands[2], inst.lineno), inst.lineno)
        return pack(op, rd=rd, rs1=rs1, imm=imm)

    if m == "SHFL":
        expect_operands(inst, 3)
        rd = parse_register(inst.operands[0], inst.lineno)
        rs1 = parse_register(inst.operands[1], inst.lineno)
        imm = require_imm16(parse_int(inst.operands[2], inst.lineno), inst.lineno)
        return pack(op, rd=rd, rs1=rs1, imm=imm)

    raise AsmError(f"line {inst.lineno}: unsupported mnemonic {m!r}")


def assemble(text: str) -> str:
    _source_lines, labels, instructions = parse_source(text)
    lines = [
        "// Generated by tools/asm.py",
        "// Format: one 32-bit instruction word per line for $readmemh",
    ]
    for inst in instructions:
        word = encode(inst, labels)
        comment = inst.comment or inst.source
        lines.append(f"{word:08X} // PC={inst.pc}: {comment}")
    return "\n".join(lines) + "\n"


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="Assemble miniGPU assembly into .hex")
    parser.add_argument("input", type=Path, help="input .s file")
    parser.add_argument("-o", "--output", type=Path, required=True, help="output .hex file")
    args = parser.parse_args(argv)

    try:
        output = assemble(args.input.read_text())
        args.output.write_text(output)
    except OSError as exc:
        print(f"asm.py: I/O error: {exc}", file=sys.stderr)
        return 1
    except AsmError as exc:
        print(f"asm.py: {exc}", file=sys.stderr)
        return 1

    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
