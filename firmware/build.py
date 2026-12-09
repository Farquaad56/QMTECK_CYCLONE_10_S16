#!/usr/bin/env python3
"""Compile le firmware du menu et fabrique firmware/fw0.hex ... fw3.hex (repris de FPGA_SNES).

Compilateur : clang + ld.lld (LLVM) s'ils sont dans le PATH, sinon Zig installe par pip
(aucun autre outil RISC-V n'est utile) :

    python -m pip install --user ziglang
    python firmware/build.py

Les 4 fichiers .hex (un par octet des mots de 32 bits) initialisent la RAM du processeur
dans rtl/menu/menu_system.sv. Ils sont deja fournis : ne recompilez que si vous modifiez
le C. Ensuite, dans Quartus : Processing > Update Memory Initialization File, puis
Start Assembler (ou une compilation complete).
"""
import importlib.util
import os
import shutil
import subprocess
import sys

here = os.path.dirname(os.path.abspath(__file__))
src = os.path.join(here, "src")
out = os.path.join(here, "build")
RAM_BYTES = 32 * 1024
COMMON = ["-Os", "-fno-unwind-tables", "-fno-asynchronous-unwind-tables", "-ffreestanding", "-fno-builtin", "-nostdlib", "-Wall", "-Wextra",
          "-Wno-unused-parameter", "-ffunction-sections", "-fdata-sections",
          "-T", os.path.join(src, "link.ld"), "-Wl,--gc-sections"]


def toolchain():
    clang = shutil.which("clang")
    objcopy = next((shutil.which(n) for n in ("llvm-objcopy", "llvm-objcopy-18", "llvm-objcopy-19")
                    if shutil.which(n)), None)
    if clang and objcopy:
        return ([clang, "--target=riscv32-unknown-elf", "-march=rv32imc", "-mabi=ilp32",
                 "-fuse-ld=lld", "-mno-relax"], [objcopy])
    if importlib.util.find_spec("ziglang"):
        zig = [sys.executable, "-m", "ziglang"]
        return (zig + ["cc", "-target", "riscv32-freestanding-none", "-mcpu=generic_rv32+m+c",
                       "-mno-relax"], zig + ["objcopy"])
    sys.exit("Ni clang/llvm-objcopy ni Zig : installez LLVM ou 'python -m pip install --user ziglang'")


def main():
    os.makedirs(out, exist_ok=True)
    cc, objcopy = toolchain()
    elf = os.path.join(out, "firmware.elf")
    binf = os.path.join(out, "firmware.bin")
    sources = [os.path.join(src, f) for f in ("start.S", "main.c", "sd.c", "fat.c")]
    subprocess.run(cc + COMMON + ["-o", elf] + sources, check=True)
    subprocess.run(objcopy + ["-O", "binary", elf, binf], check=True)
    data = open(binf, "rb").read()
    if len(data) > RAM_BYTES:
        sys.exit("Firmware trop gros")
    data = data + bytes(RAM_BYTES - len(data))
    for lane in range(4):
        with open(os.path.join(here, f"fw{lane}.hex"), "w", newline="\n") as f:
            for i in range(lane, RAM_BYTES, 4):
                f.write(f"{data[i]:02x}\n")
    print(f"Firmware : {os.path.getsize(binf)} octets sur {RAM_BYTES} (+ variables et pile)")


if __name__ == "__main__":
    main()
