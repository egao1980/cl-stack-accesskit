#!/usr/bin/env python3
"""Which Rust crates are linked into an AccessKit library, for LICENSES/.

usage: linked-crates.py SYMBOLS STRINGS CARGO_LOCK

SYMBOLS is the output of nm of the library linked without stripping, STRINGS
that of strings of the stripped one, where only code that is there names a file.
Printed for each crate of the lock file, tab-separated: name, version, how many
symbols name it, and the versions that the paths of its source files in the
library give ("-" for none). A generic function or a constant of a
crate can be compiled into another one and leave neither: the crates without
evidence are printed as well, on lines that start with "?".
"""
import re
import sys


def main(symbols_file, strings_file, lock_file):
    with open(symbols_file, encoding="utf-8", errors="replace") as file:
        symbols = [line.split()[-1] for line in file if line.strip()]
    with open(strings_file, encoding="utf-8", errors="replace") as file:
        text = file.read()
    with open(lock_file, encoding="utf-8") as file:
        packages = re.findall(r'\[\[package\]\]\nname = "([^"]+)"\nversion = "([^"]+)"', file.read())

    # The words that name a crate: the first one of a path. Legacy names are
    # _ZN<length><crate>..., and <crate>.. after $LT$, $u20$, $RF$ and the like
    # in the name of an impl; v0 names are Cs<hash>_<length><crate>.
    count = {}
    for symbol in symbols:
        words = set()
        start = re.match(r"_*ZN(\d+)", symbol)
        if start:
            length = int(start.group(1))
            words.add(symbol[start.end():start.end() + length])
        for match in re.finditer(r"Cs[0-9A-Za-z]*_(\d+)", symbol):
            length = int(match.group(1))
            words.add(symbol[match.end():match.end() + length].lstrip("_"))
        words.update(re.findall(r"(?:\$|\d_|_)([a-z][a-z0-9_]*?)\.\.", symbol))
        for word in words:
            count[word] = count.get(word, 0) + 1

    paths = {}
    for name, version in re.findall(r"registry/src/[^/\s]+/([A-Za-z0-9_-]+?)-(\d+\.\d+\.\d+[^/\s]*)/", text):
        paths.setdefault(name, set()).add(version)

    for name, version in sorted(packages):
        symbols_of = count.get(name.replace("-", "_"), 0)
        found = version in paths.get(name, set())
        mark = "" if symbols_of or found else "? "
        print(f"{mark}{name}\t{version}\t{symbols_of}\t{','.join(sorted(paths.get(name, set()))) or '-'}")
    unknown = sorted(set(paths) - {name for name, _ in packages})
    print("paths of crates that are not in the lock file:", ", ".join(
        f"{name} {'/'.join(sorted(paths[name]))}" for name in unknown) or "none")


main(*sys.argv[1:])
