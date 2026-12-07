#!/usr/bin/env python3
"""Rewrites `@State var x = v` into an explicit State<T> stored property.

The Command Line Tools ship without the SwiftUIMacros plugin, and in this SDK
`@State` is a macro, so it can't be used directly. `State(initialValue:)` as a
plain stored property is what the macro expands to anyway.
"""
import re, sys

pat = re.compile(r'^(\s*)@State\s+(private\s+)?var\s+(\w+)(\s*:\s*([^=]+?))?\s*(?:=\s*(.+))?$')

def convert(src):
    names = []
    out = []
    for line in src.split("\n"):
        m = pat.match(line)
        if not m:
            out.append(line); continue
        ind, priv, name, _, typ, val = m.groups()
        if val is None:
            val = "nil"
        names.append(name)
        p = "private " if priv else ""
        t = f"<{typ.strip()}>" if typ else ""
        out.append(f"{ind}{p}let {name}State = State{t}(initialValue: {val.strip()})")
        tt = typ.strip() if typ else None
        v = val.strip()
        if tt is None:
            if re.fullmatch(r"-?\d+", v): tt = "Int"
            elif v in ("true", "false"): tt = "Bool"
            elif v.startswith('"'): tt = "String"
            elif re.fullmatch(r"(\w+)\(\)", v): tt = v[:-2]
            if tt: out[-1] = f"{ind}{p}let {name}State = State<{tt}>(initialValue: {v})"
        if tt:
            out.append(f"{ind}{p}var {name}: {tt} {{ get {{ {name}State.wrappedValue }} nonmutating set {{ {name}State.wrappedValue = newValue }} }}")
        else:
            out.append(f"{ind}{p}var {name} {{ get {{ {name}State.wrappedValue }} nonmutating set {{ {name}State.wrappedValue = newValue }} }}")
    s = "\n".join(out)
    for n in names:
        s = re.sub(r'\$' + n + r'\b', f"{n}State.projectedValue", s)
    return s, names

for path in sys.argv[1:]:
    s = open(path).read()
    new, names = convert(s)
    if names:
        open(path, "w").write(new)
        print(path, names)
