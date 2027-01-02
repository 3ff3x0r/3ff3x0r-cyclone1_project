"""Bundle the committed Quartus project for the XP build machine.

From the repository root, after committing the board sources and boot.hex:

    python3 boards/trhmsx_v151/package_menu.py ../xp-quartus-reports

Place the ZIP in Shared Documents on XP. Extract into a fresh directory,
then run build-xp.cmd. It also accepts the full path to quartus_sh.exe.
Copy SD/MENU.BIN, when included, to the root of the FAT16/32 card.
"""

import argparse
import binascii
import hashlib
from pathlib import Path
import re
import subprocess
import tempfile
import zipfile

BOARD = Path(__file__).resolve().parent
ROOT = BOARD.parents[1]
T80 = ROOT / "vendor/ZX_Spectrum-128K_MIST/T80"
T80_REV = "0e89c1826cf750630ff6bddd26b833882eb9823b"
FIRMWARE = ROOT / "firmware/menu"

BUILD = r"""@echo off
setlocal
set "NAME=@NAME@"
set "REPORTS=%ALLUSERSPROFILE%\Documents"
set "SH=quartus_sh.exe"
if exist "C:\altera\11.0\quartus\bin\quartus_sh.exe" set "SH=C:\altera\11.0\quartus\bin\quartus_sh.exe"
if exist "C:\altera\11.0sp1\quartus\bin\quartus_sh.exe" set "SH=C:\altera\11.0sp1\quartus\bin\quartus_sh.exe"
if not "%~1"=="" set "SH=%~1"
set "STA=quartus_sta.exe"
for %%Q in ("%SH%") do if exist "%%~dpQquartus_sta.exe" set "STA=%%~dpQquartus_sta.exe"

cd /d "%~dp0boards\trhmsx_v151" || goto bad_directory
if exist build.log goto used_directory
if exist trhmsx_spectrum.pof goto used_directory
if exist trhmsx_spectrum.sta.rpt goto used_directory
set "STATUS=1"
"%SH%" -v >build.log 2>&1
if errorlevel 1 goto bad_quartus
type build.log
echo Compiling %NAME%. Follow progress in build.log.
"%SH%" --flow compile trhmsx_spectrum >>build.log 2>&1
if errorlevel 1 goto archive
if not exist trhmsx_spectrum.pof goto archive
echo Checking TimeQuest reports...
"%STA%" -t "%~dp0timing-detail.tcl" >>build.log 2>&1
if errorlevel 1 goto archive
if not exist timing.pass goto archive
set "STATUS=0"

:archive
if not exist "%REPORTS%\." goto copy_error
copy /y build.log "%REPORTS%\%NAME%.build.log" || goto copy_error
copy /y "%~dp0SOURCE_REVISION.txt" "%REPORTS%\%NAME%.source.txt" || goto copy_error
for %%R in (flow.rpt map.rpt fit.rpt asm.rpt sta.rpt pin) do (
    if exist trhmsx_spectrum.%%R copy /y trhmsx_spectrum.%%R "%REPORTS%\%NAME%.%%R" || goto copy_error
)
if exist setup-paths.rpt copy /y setup-paths.rpt "%REPORTS%\%NAME%.paths.rpt" || goto copy_error
if exist unconstrained.rpt copy /y unconstrained.rpt "%REPORTS%\%NAME%.unconstrained.rpt" || goto copy_error
if "%STATUS%"=="1" goto failed
copy /y trhmsx_spectrum.pof "%REPORTS%\%NAME%.pof" || goto copy_error
echo PASS. Review the reports and %NAME%.pof in Shared Documents.
pause
exit /b 0

:bad_quartus
type build.log
echo Run build-xp.cmd with the full path to quartus_sh.exe.
goto failed
:bad_directory
echo Extract the complete ZIP and try again.
goto failed
:used_directory
echo For a repeat build, extract to a fresh directory.
goto failed
:copy_error
echo Could not copy all outputs to "%REPORTS%".
:failed
echo FAIL. Check the log and reports in %CD%.
pause
exit /b 1
"""

# Quartus can complete compilation even when TimeQuest reports a violation.
TIMING = r"""package require ::quartus::project
package require ::quartus::sta

set f [open trhmsx_spectrum.sta.rpt r]
set report [read $f]
close $f
project_open -revision trhmsx_spectrum trhmsx_spectrum
create_timing_netlist
read_sdc
update_timing_netlist
report_timing -setup -npaths 30 -detail full_path -file setup-paths.rpt
report_ucp -file unconstrained.rpt
project_close

if {[string first "Timing requirements not met" $report] >= 0 ||
    ![regexp {Unconstrained Clocks\s*;\s*0\s*;\s*0\s*;} $report]} {
    error "TimeQuest reported timing failures or missing clock constraints"
}
foreach test {setup hold recovery removal {minimum pulse width}} {
    set pattern [format {Worst-case %s slack is ([-+]?[0-9]+\.[0-9]+)\s} $test]
    if {![regexp $pattern $report match slack] || $slack < 0} {
        error "Missing or failing $test slack"
    }
    puts "$test slack $slack ns"
}
close [open timing.pass w]
"""


def git(directory, *args):
    return subprocess.check_output(["git", "-C", directory, *args])


def windows(text):
    return text.replace("\n", "\r\n").encode("ascii")


def sources(revision):
    # Only packaged files have to be clean. Other work in the checkout is ignored.
    files = {}

    def include(path):
        path = path.resolve()
        origin, commit = (T80, T80_REV) if T80 in path.parents else (ROOT, revision)
        data = git(origin, "show", f"{commit}:{path.relative_to(origin)}")
        if data != path.read_bytes():
            raise SystemExit(f"Commit changes or restore the pinned version of {path}")
        files[path.relative_to(ROOT).as_posix()] = data
        return data

    include(BOARD / "trhmsx_spectrum.qpf")
    qsf = include(BOARD / "trhmsx_spectrum.qsf")
    for line in qsf.decode().splitlines():
        assignment = re.match(r"set_global_assignment\s+-name\s+\w+_FILE\s+(.+)", line)
        if assignment:
            include(BOARD / assignment[1].strip('"'))
    wrapper = files["boards/trhmsx_v151/trhmsx_spectrum_top.v"]
    if b'BOOT_ROM_FILE = "../../firmware/menu/stage0.hex"' not in wrapper:
        raise SystemExit("The board wrapper must select firmware/menu/stage0.hex")
    stage0 = include(FIRMWARE / "stage0.hex")
    if not re.fullmatch(rb"(?:[0-9a-fA-F]{2}\s+){512}", stage0):
        raise SystemExit("Expected 512 hex bytes in stage0.hex")
    boot = include(FIRMWARE / "boot.hex")
    if not re.fullmatch(rb"(?:[0-9a-fA-F]{2}\s+){4096}", boot):
        raise SystemExit("Expected 4096 hex bytes in boot.hex")
    include(T80 / "README")
    include(ROOT / "docs/THIRD_PARTY_NOTICES.txt")

    # Inject the 7-char Git short hash (28-bit integer) into the packaged QSF
    # so the fitted .pof exposes its exact commit ID on port FDh.
    hash_int = int(revision[:7], 16)
    qsf_key = "boards/trhmsx_v151/trhmsx_spectrum.qsf"
    files[qsf_key] = files[qsf_key] + (
        f"\n# Embedded build commit hash ({revision[:7]})\n"
        f"set_parameter -name CORE_GIT_HASH {hash_int}\n"
    ).encode("ascii")

    menu = FIRMWARE / "MENU.BIN"
    if menu.exists():
        data = menu.read_bytes()
        if not (3 <= len(data) <= 0x9000 and
                binascii.crc_hqx(data[:-2], 0xffff) == int.from_bytes(data[-2:], "little")):
            raise SystemExit("Check MENU.BIN size and trailing CRC16")
        files["SD/MENU.BIN"] = data
    apps_root = ROOT / "firmware/apps"
    for app_name in ("flash/FLASH.BIN", "savemgr/SAVEMGR.BIN", "wificfg/WIFICFG.BIN"):
        app = apps_root / app_name
        if app.exists():
            data = app.read_bytes()
            if not (3 <= len(data) <= 0x9000 and
                    binascii.crc_hqx(data[:-2], 0xffff) == int.from_bytes(data[-2:], "little")):
                raise SystemExit(f"Check {app.name} size and trailing CRC16")
            files[f"SD/APPS/{app.name}"] = data
    return files


def main():
    parser = argparse.ArgumentParser(description=__doc__,
                                     formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("destination", type=Path, help="Directory for the XP ZIP")
    output = parser.parse_args().destination
    revision = git(ROOT, "rev-parse", "HEAD").decode().strip()
    name = "ep1c12-menu-" + revision[:7]
    files = sources(revision)
    files["build-xp.cmd"] = windows(BUILD.replace("@NAME@", name))
    files["timing-detail.tcl"] = windows(TIMING)
    manifest = [
        f"Project revision {revision}",
        f"T80 donor revision {T80_REV}",
        "Target EP1C12Q240C8, Quartus II 11.0 SP1 Web Edition",
        "Extract the ZIP into a fresh local folder and run build-xp.cmd.",
        "Copy SD/MENU.BIN to the card root." if "SD/MENU.BIN" in files
        else "Build MENU.BIN separately for the SD card.",
        "",
        "SHA-256",
    ]
    for path, data in sorted(files.items()):
        manifest.append(f"{hashlib.sha256(data).hexdigest()}  {path}")
    files["SOURCE_REVISION.txt"] = windows("\n".join(manifest) + "\n")

    output.mkdir(parents=True, exist_ok=True)
    archive = output / (name + ".zip")
    with tempfile.TemporaryDirectory(dir=output) as temp:
        candidate = Path(temp) / archive.name
        with zipfile.ZipFile(candidate, "w") as bundle:
            for path, data in sorted(files.items()):
                entry = zipfile.ZipInfo(f"{name}/{path}")
                bundle.writestr(entry, data, compress_type=zipfile.ZIP_DEFLATED)
        with zipfile.ZipFile(candidate) as bundle:
            for path, data in files.items():
                if bundle.read(f"{name}/{path}") != data:
                    raise SystemExit(f"ZIP verification failed for {path}")
        candidate.replace(archive)
    print(f"{archive} ({len(files)} verified files)")
    print(manifest[4])


if __name__ == "__main__":
    main()
