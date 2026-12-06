#!/usr/bin/env python3
"""mkviz.py: builds the interactive visualizer from recordings of the hardware.

`make viz` runs each demo program on the CPU with --json, which records every
datapath signal on every clock cycle. This script packs those recordings
(plus each program's source code and memory contents) into viz/index.html.

    python3 tools/mkviz.py --template viz/index.html --out build/viz/index.html \\
        programs/hello.s:build/viz/hello.json:build/programs/hello.hex.map.json ...

    --external DIR   write each program's data to DIR/<name>.json and have the
                     page fetch them, instead of embedding them in the page
    --fragment       don't wrap the page in <!doctype html><head>...; for hosts
                     that add their own document skeleton

Nothing here computes CPU behavior: every value comes from the recordings.
The data is only reorganized to be small: things that depend only on the
instruction (its text, immediate, control signals) are stored once per
address, and per-cycle values are stored as flat number arrays.
"""

import argparse
import json
import os
import re

# What each demo is, in plain words, and which part of memory to show live.
PROGRAMS = {
    "hello": {
        "title": "Hello",
        "blurb": "Prints a message one character at a time by writing each letter to the console.",
        "memory": {"label": "message", "kind": "chars", "count": 45},
    },
    "sum": {
        "title": "Sum 1 to 10",
        "blurb": "A loop that adds 1 + 2 + ... + 10 and prints the answer.",
        "memory": None,
    },
    "fib": {
        "title": "Fibonacci",
        "blurb": "Each number is the sum of the two before it. Saves 20 of them in memory as it prints.",
        "memory": {"label": "fibs", "kind": "words", "count": 20},
    },
    "sort": {
        "title": "Bubble sort",
        "blurb": "Sorts 10 numbers in memory by swapping neighbors that are out of order.",
        "memory": {"label": "list", "kind": "bars", "count": 10},
    },
    "primes": {
        "title": "Primes",
        "blurb": "The Sieve of Eratosthenes: crosses out multiples to find every prime below 100.",
        "memory": {"label": "sieve", "kind": "sieve", "count": 100},
    },
    "factorial": {
        "title": "Factorial",
        "blurb": "This CPU has no multiply instruction, so it multiplies in software with shifts and adds.",
        "memory": None,
    },
}

CONSOLE_ADDR = 0x10000000


def load_hex_bytes(hex_path):
    out = bytearray()
    with open(hex_path) as f:
        for line in f:
            line = line.strip()
            if line:
                out += int(line, 16).to_bytes(4, "little")
    return out


def find_source(name, main_src):
    """Library files are referenced by basename; look next to the program and in lib/."""
    base = os.path.dirname(main_src)
    for d in (base, os.path.join(base, "lib")):
        p = os.path.join(d, name)
        if os.path.exists(p):
            return p
    return None


def pack(src_path, json_path, map_path):
    name = os.path.splitext(os.path.basename(src_path))[0]
    info = PROGRAMS.get(name, {"title": name, "blurb": "", "memory": None})
    with open(json_path) as f:
        rec = json.load(f)
    with open(map_path) as f:
        amap = json.load(f)
    hex_path = map_path[: -len(".map.json")]
    image = load_hex_bytes(hex_path)

    # Source files: the program and any library it includes.
    main_file = os.path.basename(src_path)
    files = {main_file: amap["source"]}
    lines = {}
    for addr, e in amap["lines"].items():
        fname = e.get("file", main_file)
        if fname not in files:
            p = find_source(fname, src_path)
            if p:
                with open(p) as f:
                    files[fname] = f.read()
        lines[int(addr)] = [fname, e["line"], 1 if e["cont"] else 0]

    # Per-address facts (identical every time that instruction runs).
    static = {}
    cyc = []
    for c in rec["cycles"]:
        ctrl = (c["rw"] | (c["asa"] << 1) | (c["asb"] << 3) | (c["mw"] << 4) | (c["rs"] << 5)
                | (c["br"] << 7) | (c["j"] << 8) | (c["jr"] << 9))
        s = [c["ins"], c["asm"], c["imm"], ctrl, c["op"]]
        prev = static.setdefault(c["pc"], s)
        if prev != s:
            raise SystemExit(f"{name}: instruction at {c['pc']:#x} changed between cycles")
        # Sanity: values the page derives must match what the hardware recorded.
        a = [c["rd1"], c["pc"], 0][c["asa"]]
        b = c["imm"] if c["asb"] else c["rd2"]
        if a != c["a"] or b != c["b"] or c["maddr"] != c["res"] or c["mwd"] != c["rd2"]:
            raise SystemExit(f"{name}: unexpected datapath values at cycle {c['c']}")
        flags = c["take"] | (c["wbe"] << 1) | (c["mwe"] << 2) | (c["halt"] << 3) | (c["zero"] << 4)
        cyc += [c["pc"], c["rd1"], c["rd2"], c["res"], c["mrd"], c["wbd"], c["pcn"], flags]

    mem = None
    if info["memory"]:
        m = dict(info["memory"])
        addr = amap["labels"][m["label"]]
        size = {"chars": 1, "sieve": 1}.get(m["kind"], 4)
        init = []
        for i in range(m["count"]):
            a = addr + i * size
            init.append(int.from_bytes(image[a:a + size], "little"))
        m.update({"addr": addr, "size": size, "init": init})
        mem = m

    return {
        "id": name,
        "title": info["title"],
        "blurb": info["blurb"],
        "main": main_file,
        "files": files,
        "lines": lines,
        "labels": amap["labels"],
        "static": static,
        "cyc": cyc,
        "total": rec["total_cycles"],
        "truncated": rec["truncated"],
        "exit": rec["exit"],
        "output": rec["output"],
        "mem": mem,
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--template", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--external", help="write per-program JSON files into this directory")
    ap.add_argument("--fragment", action="store_true")
    ap.add_argument("programs", nargs="+", help="source.s:recording.json:program.hex.map.json")
    args = ap.parse_args()

    packed = []
    for spec in args.programs:
        src, js, mp = spec.split(":")
        packed.append(pack(src, js, mp))

    with open(args.template) as f:
        page = f.read()

    if args.external:
        os.makedirs(args.external, exist_ok=True)
        for p in packed:
            with open(os.path.join(args.external, p["id"] + ".json"), "w") as f:
                json.dump(p, f, separators=(",", ":"))
        rel = os.path.relpath(args.external, os.path.dirname(args.out) or ".")
        index = [{"id": p["id"], "title": p["title"], "file": f"{rel}/{p['id']}.json"} for p in packed]
        data = "window.TRACE_INDEX = " + json.dumps(index) + ";"
    else:
        data = "window.TRACES = " + json.dumps(packed, separators=(",", ":")) + ";"

    data = data.replace("</", "<\\/")  # never end the <script> early
    marker = "/*__TRACE_DATA__*/"
    if marker not in page:
        raise SystemExit(f"{args.template}: missing {marker}")
    page = page.replace(marker, data)

    if not args.fragment:
        page = ('<!doctype html>\n<html lang="en">\n<head>\n<meta charset="utf-8">\n'
                '<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">\n'
                + page + "\n</html>\n")

    os.makedirs(os.path.dirname(args.out) or ".", exist_ok=True)
    with open(args.out, "w") as f:
        f.write(page)


if __name__ == "__main__":
    main()
