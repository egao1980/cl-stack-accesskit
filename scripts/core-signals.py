"""Print, for each thread of a Linux x86-64 core file, the signal it got and its mask.

Usage: core-signals.py CORE. Reads the ELF notes only."""
import struct
import sys

with open(sys.argv[1], "rb") as core:
    header = core.read(64)
    offset, = struct.unpack_from("<Q", header, 32)
    size, count = struct.unpack_from("<HH", header, 54)
    core.seek(offset)
    table = core.read(size * count)
    for i in range(count):
        kind, _, start, _, _, length = struct.unpack_from("<IIQQQQ", table, i * size)
        if kind != 4:  # PT_NOTE
            continue
        core.seek(start)
        notes = core.read(length)
        at = 0
        while at + 12 <= len(notes):
            names, data, note = struct.unpack_from("<III", notes, at)
            at += 12 + (names + 3 & ~3)
            body = notes[at:at + data]
            at += data + 3 & ~3
            if note == 1:  # NT_PRSTATUS
                signal, code = struct.unpack_from("<i4xi", body, 0)[0], struct.unpack_from("<i", body, 4)[0]
                pending, held = struct.unpack_from("<QQ", body, 16)
                thread, = struct.unpack_from("<i", body, 32)
                blocked = [n for n in range(1, 65) if held >> n - 1 & 1]
                print(f"thread {thread} signal {signal} code {code} pending {pending:#x} blocked {blocked}")
            elif note == 0x53494749:  # NT_SIGINFO
                number, error, code = struct.unpack_from("<iii", body, 0)
                address, = struct.unpack_from("<Q", body, 16)
                print(f"siginfo: signal {number} code {code} address {address:#x}")