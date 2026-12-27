#!/usr/bin/env python3
"""Which Rust crates are linked into an AccessKit library, for LICENSES/.

usage: linked-crates.py SYMBOLS STRINGS DEBUG_STRINGS CARGO_LOCK

SYMBOLS is the output of nm of the library linked without stripping, STRINGS that
of strings of the stripped library, DEBUG_STRINGS that of the one with symbols.
Printed for each crate of the lock file, tab-separated: name, version, and what
shows that it is there:

  symbols:N  N symbols name it
  path       the library itself has the path of one of its source files
  debug      only the debug information of the linked objects has such a path: code
             of it was compiled into another crate, and may be left out by the linker

The crates without any of them are named at the end, then what came with the Rust
standard library: its commit, and the crates of its own that symbols or paths show.
"""
import re
import sys


def read(name):
    with open(name, encoding="utf-8", errors="replace") as file:
        return file.read()


def crates_of_paths(text):
    return set(re.findall(r"registry/src/[^/\s]+/([A-Za-z0-9_-]+?)-(\d+\.\d+\.\d+[^/\s]*)", text))


def of_the_standard_library(library, debug, count):
    for commit in sorted(set(re.findall(r"/rustc/([0-9a-f]{40})", library + debug))):
        print(f"std commit\t{commit}\t{'path' if commit in library else 'debug'}")
    crate = r"/rust/deps/([A-Za-z0-9_-]+?)-(\d+\.\d+\.\d+[^/\s]*)"
    for name, version in sorted(set(re.findall(crate, library + debug))):
        place = "path" if f"/rust/deps/{name}-{version}" in library else "debug"
        print(f"std crate {name}\t{version}\tsymbols:{count.get(name.replace('-', '_'), 0)} {place}")


def main(symbols_file, strings_file, debug_file, lock_file):
    symbols = [line.split()[-1] for line in read(symbols_file).splitlines() if line.strip()]
    packages = re.findall(r'\[\[package\]\]\nname = "([^"]+)"\nversion = "([^"]+)"', read(lock_file))

    # The words that name a crate: the first one of a path. Legacy names are
    # _ZN<length><crate>..., and <crate>.. after $LT$, $u20$, $RF$ and the like
    # in the name of an impl; v0 names are Cs<hash>_<length><crate>.
    count = {}
    for symbol in symbols:
        words = set()
        start = re.match(r"_*ZN(\d+)", symbol)
        if start:
            words.add(symbol[start.end():start.end() + int(start.group(1))])
        for match in re.finditer(r"Cs[0-9A-Za-z]*_(\d+)", symbol):
            words.add(symbol[match.end():match.end() + int(match.group(1))].lstrip("_"))
        words.update(re.findall(r"(?:\$|\d_|_)([a-z][a-z0-9_]*?)\.\.", symbol))
        for word in words:
            count[word] = count.get(word, 0) + 1

    paths = crates_of_paths(read(strings_file))
    debug = crates_of_paths(read(debug_file))
    versions = {}
    for name, version in packages:
        versions.setdefault(name, []).append(version)

    absent = []
    for name, version in sorted(packages):
        crate = (name, version)
        evidence = []
        if count.get(name.replace("-", "_")):
            several = " (or another version)" if len(versions[name]) > 1 else ""
            evidence.append(f"symbols:{count[name.replace('-', '_')]}{several}")
        if crate in paths:
            evidence.append("path")
        elif crate in debug:
            evidence.append("debug")
        if evidence:
            print(f"{name}\t{version}\t{' '.join(evidence)}")
        else:
            absent.append(f"{name} {version}")
    print("no evidence:", ", ".join(absent))
    print("not in the lock file:", ", ".join(sorted(f"{n} {v}" for n, v in (paths | debug) - set(packages))) or "none")
    of_the_standard_library(read(strings_file), read(debug_file), count)

    # Crates of the standard library have no path in the lock file; their symbols are named.
    known = {name.replace('-', '_') for name, _ in packages}
    others = {n: c for n, c in count.items() if n not in known and re.fullmatch(r"[a-z][a-z0-9_]*", n)}
    names = "|".join(n.replace("_", "[-_]") for n in sorted(others) if n not in ("alloc", "core", "rust", "std"))
    shown = re.findall(rf"[!-~]*(?:{names})-?v?\d+\.\d+[!-~]*", read(debug_file)) if names else []
    print("paths of them:", ", ".join(sorted(set(shown))[:20]) or "none")
    print("other names in the symbols:", ", ".join(f"{n}:{c}" for n, c in sorted(others.items())))


main(*sys.argv[1:])