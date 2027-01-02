#!/usr/bin/env python3
"""Generate an Intel HEX (0x07F000) and Quartus .cof for quartus_cpf -c.

Produces an official Altera EPCS4 .POF containing both the FPGA bitstream
(Page_0 at 0x000000) and the 4 KiB Stage-1 boot loader (absolute address
0x07F000-0x07FFFF) so quartus_pgm erases, programs, and verifies both.
"""
import argparse
from pathlib import Path


def ihex_record(addr: int, rtype: int, data: bytes) -> str:
    rec = bytes([len(data), (addr >> 8) & 0xFF, addr & 0xFF, rtype]) + data
    csum = (-sum(rec)) & 0xFF
    return ":" + (rec + bytes([csum])).hex().upper()


def write_stage1_hex(stage1_bin: Path, out_hex: Path, base_addr: int = 0x7F000) -> None:
    raw = stage1_bin.read_bytes()
    if len(raw) > 4096:
        raise SystemExit(f"{stage1_bin}: {len(raw)} bytes exceeds 4096")
    data = raw.ljust(4096, b"\x76")
    hi = (base_addr >> 16) & 0xFFFF
    lo = base_addr & 0xFFFF
    lines = [ihex_record(0, 4, bytes([(hi >> 8) & 0xFF, hi & 0xFF]))]
    for off in range(0, len(data), 16):
        lines.append(ihex_record((lo + off) & 0xFFFF, 0, data[off : off + 16]))
    lines.append(":00000001FF")
    out_hex.write_text("\r\n".join(lines) + "\r\n", encoding="ascii")


def write_cof(sof_name: str, hex_name: str, out_pof_name: str, out_cof: Path) -> None:
    cof = f"""<?xml version="1.0" encoding="US-ASCII" standalone="yes"?>
<cof>
\t<eprom_name>EPCS4</eprom_name>
\t<output_filename>{out_pof_name}</output_filename>
\t<n_pages>1</n_pages>
\t<width>1</width>
\t<mode>7</mode>
\t<hex_block>
\t\t<hex_filename>{hex_name}</hex_filename>
\t\t<hex_addressing>absolute</hex_addressing>
\t\t<hex_offset>0</hex_offset>
\t</hex_block>
\t<sof_data>
\t\t<start_address>00000000</start_address>
\t\t<user_name>Page_0</user_name>
\t\t<page_flags>1</page_flags>
\t\t<bit0>
\t\t\t<sof_filename>{sof_name}</sof_filename>
\t\t</bit0>
\t</sof_data>
\t<version>5</version>
\t<create_cvp_file>0</create_cvp_file>
\t<options>
\t\t<map_file>1</map_file>
\t</options>
</cof>
"""
    out_cof.write_text(cof, encoding="ascii")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("stage1_bin", type=Path)
    ap.add_argument("out_dir", type=Path)
    ap.add_argument("--sof", default="trhmsx_spectrum.sof")
    ap.add_argument("--out-pof", default="trhmsx_spectrum_s1.pof")
    ap.add_argument("--base-addr", type=lambda s: int(s, 0), default=0x7F000)
    args = ap.parse_args()

    args.out_dir.mkdir(parents=True, exist_ok=True)
    hex_path = args.out_dir / "stage1_07f000.hex"
    cof_path = args.out_dir / "stage1.cof"
    write_stage1_hex(args.stage1_bin, hex_path, args.base_addr)
    write_cof(args.sof, hex_path.name, args.out_pof, cof_path)
    print(f"Wrote {hex_path} and {cof_path} (run: quartus_cpf -c {cof_path.name})")


if __name__ == "__main__":
    main()
