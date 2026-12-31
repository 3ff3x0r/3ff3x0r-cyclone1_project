#!/usr/bin/env python3
"""Convert an Altera EPCS4 .POF file into a raw 512 KiB OCM-compatible .PLD file.

Matches NAKAYAMA Atsushi's pof2pld.cpp (vendor/ocm-pld-dev/esemsx3/pof2pld-src.zip):
extracts chunk 0x11 (minus its 12-byte content header) directly into the .PLD output.
"""
import struct
import sys
from pathlib import Path


def pof_to_pld(pof_path: Path, pld_path: Path) -> int:
    data = pof_path.read_bytes()
    if len(data) < 12 or data[:4] != b"POF\x00":
        raise SystemExit(f"{pof_path}: not a valid Altera POF file")
    nchunks = struct.unpack_from("<I", data, 8)[0]
    off = 12
    for _ in range(nchunks):
        if off + 6 > len(data):
            break
        tag, length = struct.unpack_from("<HI", data, off)
        off += 6
        if tag == 0x11:
            if length <= 12 or off + length > len(data):
                raise SystemExit(f"{pof_path}: malformed data chunk 0x11")
            payload = data[off + 12 : off + length]
            pld_path.write_bytes(payload)
            return len(payload)
        off += length
    raise SystemExit(f"{pof_path}: chunk 0x11 not found")


def main() -> None:
    if len(sys.argv) != 3:
        raise SystemExit("Usage: pof2pld.py <input.pof> <output.pld>")
    src, dst = Path(sys.argv[1]), Path(sys.argv[2])
    size = pof_to_pld(src, dst)
    print(f"Wrote {dst} ({size} bytes) from {src.name}")


if __name__ == "__main__":
    main()
