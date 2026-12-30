#!/usr/bin/env python3
"""Assemble the Z80 instruction subset used by the raw TK90X boot ROM."""

import re
from pathlib import Path


ROM_SIZE = 4096
HALT = 0x76
SOURCE = Path(__file__).with_name("boot_raw_tk90x.asm")

# Operand forms use n for a byte, nn for a little-endian word, and rel for
# a signed displacement from the end of the instruction.
OPCODES = {
    "di": (0xF3,),
    "ld a,n": (0x3E,),
    "ld b,n": (0x06,),
    "ld c,n": (0x0E,),
    "ld d,n": (0x16,),
    "ld d,a": (0x57,),
    "ld e,n": (0x1E,),
    "ld a,d": (0x7A,),
    "ld a,e": (0x7B,),
    "ld (hl),n": (0x36,),
    "ld bc,nn": (0x01,),
    "ld de,nn": (0x11,),
    "ld hl,nn": (0x21,),
    "ld sp,nn": (0x31,),
    "out (n),a": (0xD3,),
    "out (c),d": (0xED, 0x51),
    "out (c),e": (0xED, 0x59),
    "in a,(n)": (0xDB,),
    "xor a": (0xAF,),
    "or a": (0xB7,),
    "and n": (0xE6,),
    "cp n": (0xFE,),
    "bit 0,a": (0xCB, 0x47),
    "bit 5,a": (0xCB, 0x6F),
    "bit 6,a": (0xCB, 0x77),
    "bit 7,a": (0xCB, 0x7F),
    "jr rel": (0x18,),
    "jr nz,rel": (0x20,),
    "jr z,rel": (0x28,),
    "djnz rel": (0x10,),
    "jp nn": (0xC3,),
    "jp nz,nn": (0xC2,),
    "jp z,nn": (0xCA,),
    "inc a": (0x3C,),
    "inc e": (0x1C,),
    "inc de": (0x13,),
    "dec b": (0x05,),
    "dec c": (0x0D,),
    "dec d": (0x15,),
    "dec e": (0x1D,),
    "ini": (0xED, 0xA2),
    "inir": (0xED, 0xB2),
    "ldir": (0xED, 0xB0),
    "otir": (0xED, 0xB3),
    "push de": (0xD5,),
    "pop de": (0xD1,),
    "call nn": (0xCD,),
    "ret": (0xC9,),
    "halt": (HALT,),
}

SYMBOL = r"[a-z_][a-z0-9_]*"
VALUE = rf"(?:[0-9][0-9a-f]*h|[0-9]+|{SYMBOL})"
OPERAND_WIDTH = {"n": 1, "nn": 2, "rel": 1}
IMMEDIATE = re.compile(r"\b(?:n|nn|rel)\b")


def instruction_forms():
    forms = []
    for form, opcode in OPCODES.items():
        operand = IMMEDIATE.search(form)
        pattern = IMMEDIATE.sub(f"({VALUE})", re.escape(form))
        forms.append((re.compile(pattern), bytes(opcode), operand[0] if operand else None))
    # Try literal operands first, so LD A,E resolves to the register form.
    return sorted(forms, key=lambda form: form[2] is not None)


def resolve(token, symbols):
    if token[0].isdigit():
        return int(token[:-1], 16) if token.endswith("h") else int(token, 10)
    if token not in symbols:
        raise ValueError(f"undefined symbol {token}")
    return symbols[token]


def assemble(source):
    symbols = {}
    instructions = []
    forms = instruction_forms()
    pc = 0

    for line_number, line in enumerate(source.splitlines(), 1):
        line = " ".join(line.partition(";")[0].lower().split())
        if not line:
            continue
        try:
            label = re.fullmatch(rf"({SYMBOL}):", line)
            constant = re.fullmatch(rf"({SYMBOL}) equ ({VALUE})", line)
            if label or constant:
                name = (label or constant)[1]
                if name in symbols:
                    raise ValueError(f"duplicate symbol {name}")
                symbols[name] = pc if label else resolve(constant[2], symbols)
                continue
            if line.startswith("org "):
                if pc != 0 or resolve(line[4:], symbols) != 0:
                    raise ValueError("boot ROM must start at address zero")
                continue

            line = re.sub(r"\s*,\s*", ",", line)
            for pattern, opcode, operand in forms:
                match = pattern.fullmatch(line)
                if match:
                    pc += len(opcode) + OPERAND_WIDTH.get(operand, 0)
                    instructions.append((line_number, pc, opcode, operand,
                                         match[1] if operand else None))
                    break
            else:
                raise ValueError(f"unsupported instruction {line!r}")
        except ValueError as error:
            raise ValueError(f"line {line_number}: {error}") from error

    if pc > ROM_SIZE:
        raise ValueError(f"boot ROM is {pc} bytes, exceeds {ROM_SIZE} bytes")

    image = bytearray()
    for line_number, next_pc, opcode, operand, token in instructions:
        image.extend(opcode)
        if operand is None:
            continue
        width = OPERAND_WIDTH[operand]
        try:
            value = resolve(token, symbols)
            if operand == "rel":
                value -= next_pc
            image.extend(value.to_bytes(width, "little", signed=operand == "rel"))
        except (ValueError, OverflowError) as error:
            raise ValueError(f"line {line_number}: invalid {operand} operand {token}: {error}") from error
    return bytes(image)


def main():
    try:
        program = assemble(SOURCE.read_text(encoding="ascii"))
    except ValueError as error:
        raise SystemExit(f"{SOURCE.name}: {error}") from error
    image = program.ljust(ROM_SIZE, bytes([HALT]))
    output = SOURCE.with_suffix(".hex")
    output.write_bytes("".join(f"{byte:02X}\n" for byte in image).encode("ascii"))
    print(f"{output.name}: {len(program)} bytes assembled, {ROM_SIZE} bytes with HALT padding")


if __name__ == "__main__":
    main()
