#!/usr/bin/env python3
"""Inject Stage-1 boot binary into the unused tail of an Altera EPCS4 .POF file.

Writes the bit-reversed 4 KiB Stage-1 image into chunk 0x0011 at EPCS4 byte
offset 0x07F000 (verifying the target range is all 0xFF first), then updates
chunk 0x0008 (CRC-16/X-25: reflected poly 0x8408, init 0xFFFF, xorout 0xFFFF,
stored little-endian at the end of the file).
"""
import argparse
import struct
from pathlib import Path

DEFAULT_OFFSET = 0x7F000
STAGE1_MAX_SIZE = 4096

_REV8 = bytes(int(f"{i:08b}"[::-1], 2) for i in range(256))

_CRC_TBL = []
for _i in range(256):
    _c = _i
    for _ in range(8):
        _c = (_c >> 1) ^ 0x8408 if (_c & 1) else (_c >> 1)
    _CRC_TBL.append(_c)


def pof_crc16(data: bytes) -> int:
    crc = 0xFFFF
    tbl = _CRC_TBL
    for b in data:
        crc = tbl[(crc ^ b) & 0xFF] ^ (crc >> 8)
    return crc ^ 0xFFFF


def inject_stage1(pof_path: Path, stage1_path: Path, out_path: Path,
                  offset: int = DEFAULT_OFFSET) -> None:
    pof = bytearray(pof_path.read_bytes())
    if len(pof) < 12 or pof[:4] != b"POF\x00":
        raise SystemExit(f"{pof_path}: not a valid Altera POF file")

    raw_s1 = stage1_path.read_bytes()
    if len(raw_s1) > STAGE1_MAX_SIZE:
        raise SystemExit(f"{stage1_path}: size {len(raw_s1)} exceeds {STAGE1_MAX_SIZE} bytes")
    padded = raw_s1.ljust(STAGE1_MAX_SIZE, b"\x76")
    rev_s1 = padded.translate(_REV8)

    nchunks = struct.unpack_from("<I", pof, 8)[0]
    off = 12
    c11_off = None
    c08_off = None
    for _ in range(nchunks):
        if off + 6 > len(pof):
            break
        tag, length = struct.unpack_from("<HI", pof, off)
        off += 6
        if tag == 0x11:
            c11_off = off + 12  # skip 12-byte content header
            c11_len = length - 12
        elif tag == 0x08 and length == 2:
            c08_off = off
        off += length

    if c11_off is None:
        raise SystemExit(f"{pof_path}: chunk 0x11 not found")
    if c08_off is None or c08_off + 2 != len(pof):
        raise SystemExit(f"{pof_path}: trailing CRC chunk 0x08 not found")
    if offset + STAGE1_MAX_SIZE > c11_len:
        raise SystemExit(f"Offset 0x{offset:x} + {STAGE1_MAX_SIZE} exceeds EPCS4 size {c11_len}")

    dst = c11_off + offset
    existing = pof[dst : dst + STAGE1_MAX_SIZE]
    if any(b != 0xFF for b in existing):
        raise SystemExit(f"{pof_path}: target EPCS4 range 0x{offset:x}..0x{offset+STAGE1_MAX_SIZE-1:x} is not blank (0xFF)")

    old_crc = struct.unpack_from("<H", pof, c08_off)[0]
    calc_old = pof_crc16(bytes(pof[:-2]))
    if old_crc != calc_old:
        raise SystemExit(f"{pof_path}: input CRC mismatch (stored=0x{old_crc:04x}, calc=0x{calc_old:04x})")

    pof[dst : dst + STAGE1_MAX_SIZE] = rev_s1
    new_crc = pof_crc16(bytes(pof[:-2]))
    struct.pack_into("<H", pof, c08_off, new_crc)
    out_path.write_bytes(pof)
    print(f"Injected {len(raw_s1)} B Stage-1 at EPCS4 0x{offset:06x} -> {out_path} (POF CRC 0x{new_crc:04x})")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("input_pof", type=Path)
    ap.add_argument("stage1_bin", type=Path)
    ap.add_argument("output_pof", type=Path)
    ap.add_argument("--offset", type=lambda s: int(s, 0), default=DEFAULT_OFFSET)
    args = ap.parse_args()
    inject_stage1(args.input_pof, args.stage1_bin, args.output_pof, args.offset)


if __name__ == "__main__":
    main()
