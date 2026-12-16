#!/usr/bin/env python3
"""Writes a .chimeraProject for the PCem package, so a gate can drive the core
through the ENGINE rather than through run-wbx.

run-gate.sh's engine leg hands chimera-run a bare rom and a settings blob,
which never exercises a slot: the driver resolves its floppies and hard disks
out of the project's "slots" mount, and that mount only exists for a project.
So the hard disk's whole route - project file -> slot -> mounted by path ->
seed for the overlay -> export through the save-data channel - is invisible to
every other leg. This writes the project that makes it visible.

usage: make-project.py <package> <out.chimeraProject> <frames>
                       [--setting k=v]... [--file slot=path]...
                       [--firmware id=path]... [--press frame=button]...

--press holds a button (its index in the declaration) for eight frames from
that frame, as run-wbx's --press does: the CD Swap leg's movie.
"""

import hashlib
import json
import os
import sys
import zipfile


def inputs_of(log):
    """A movie's text block ("[Input]", "LogKey:...", its entries, "[/Input]")
    as a project file's "inputs": the key's groups of column names, and one
    entry a frame. A group starts where a '#' begins a name; a name ends at
    '|' (as Chimera splits a key)."""
    lines = log.splitlines()
    out = {}
    key = next((l[len("LogKey:"):] for l in lines if l.startswith("LogKey:")), None)
    if key is not None:
        groups, at = [], 0
        while at < len(key):
            assert key[at] == "#", key
            groups.append([])
            at += 1
            while at < len(key) and key[at] != "#":
                bar = key.index("|", at)
                groups[-1].append(key[at:bar])
                at = bar + 1
        out["columns"] = groups
    out["entries"] = [l for l in lines if l.startswith("|")]
    return out


def main():
    args = sys.argv[1:]
    if len(args) < 3:
        print(__doc__, file=sys.stderr)
        return 2
    package, out, frames = args[0], args[1], int(args[2])
    over, files_in, firmware_in, presses = {}, [], [], []
    i = 3
    while i < len(args):
        if args[i] == "--setting":
            k, _, v = args[i + 1].partition("=")
            over[k] = v
            i += 2
        elif args[i] == "--file":
            slot, _, path = args[i + 1].partition("=")
            files_in.append((slot, path))
            i += 2
        elif args[i] == "--firmware":
            fid, _, path = args[i + 1].partition("=")
            firmware_in.append((fid, path))
            i += 2
        elif args[i] == "--press":
            at, _, button = args[i + 1].partition("=")
            presses.append((int(at), int(button)))
            i += 2
        else:
            print(f"unknown argument {args[i]!r}", file=sys.stderr)
            return 2

    blob = open(package, "rb").read()
    cfg = json.loads(zipfile.ZipFile(package).read("waterbox.config"))

    inputs = cfg.get("input") or {}
    buttons = inputs.get("buttons") or []
    axes = inputs.get("axes") or []

    # The mnemonic the engine parses: groups by player, axes first as a value
    # padded to five and closed with a comma, then one character per button.
    # Mirrored from EntryLayout::generate - see the ares core's copy, which
    # this is adapted from.
    def player_of(name):
        if len(name) > 2 and name[0] in "Pp" and name[1].isdigit():
            return int(name[1])
        return 0

    groups = max([player_of(a["name"]) for a in axes]
                 + [player_of(b) for b in buttons] + [0]) + 1
    row, key = "", ""
    for g in range(groups):
        row += "|"
        key += "#"
        for a in axes:
            if player_of(a["name"]) != g:
                continue
            row += "%5d," % a.get("neutral", 0)
            key += a["name"] + "|"
        for b in buttons:
            if player_of(b) != g:
                continue
            row += "."
            key += b + "|"
    row += "|"
    rows = [row] * frames
    if presses:
        # where each button's character is in a row: after the axes' columns
        # and the buttons before it (one group: this controller has no players)
        assert groups == 1
        first = 1 + 6 * len(axes)
        marks = inputs.get("mnemonics") or {}
        for at, button in presses:
            col = first + button
            for f in range(at, min(at + 8, frames)):
                r = rows[f]
                rows[f] = r[:col] + marks.get(buttons[button], "x") + r[col + 1:]
    log = "[Input]\nLogKey:" + key + "\n" + "\n".join(rows) + "\n[/Input]\n"

    def sha1(path):
        h = hashlib.sha1()
        with open(path, "rb") as f:
            for chunk in iter(lambda: f.read(1 << 20), b""):
                h.update(chunk)
        return h.hexdigest().upper()

    files = [{"name": os.path.basename(p), "sha1": sha1(p), "slot": s}
             for s, p in files_in]

    # Every declared setting gets a value, because that is what the frontend
    # does; a setting the project leaves out is a setting the core never sees.
    by_name = {d["name"]: d for d in cfg.get("settings", []) if "name" in d}
    settings = {}
    for decl in cfg.get("settings", []):
        name = decl["name"]
        if decl.get("default") is not None:
            settings[name] = decl["default"]
    for k, v in over.items():
        kind = (by_name.get(k) or {}).get("type", "")
        if kind in ("int", "uint", "long", "ulong", "datetime"):
            settings[k] = int(v)
        elif kind == "bool":
            settings[k] = v.lower() in ("true", "1", "yes")
        elif kind == "float":
            settings[k] = float(v)
        else:
            settings[k] = v

    project = {
        "id": "pcemhddgate00000"[:16],
        "title": "PCem hard disk, through Chimera",
        "core": {
            "name": cfg.get("coreName", "PCem"),
            "version": cfg["version"],
            "sha1": hashlib.sha1(blob).hexdigest().upper(),
        },
        "rerecords": 0,
        "files": files,
        "settings": settings,
        "firmware": [{"id": fid, "sha1": sha1(p)} for fid, p in firmware_in],
        "coreCache": [],
        "inputs": inputs_of(log),
        "markers": [],
        "branches": [],
        "headers": {
            "MovieVersion": "Chimera Project File v1.1",
            "Platform": "PC",
            "SHA1": files[0]["sha1"] if files else "",
            "LastInputFrame": "0",
            "VsyncNumerator": str(cfg.get("video", {}).get("vsyncNumerator", 100)),
            "VsyncDenominator": str(cfg.get("video", {}).get("vsyncDenominator", 1)),
        },
    }
    # a project is a zip (Chimera's since 2026-11-02): project.json, its
    # "inputs" the columns only, and the entries, a line each, in input.input
    entries = project["inputs"].pop("entries", [])
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("project.json", json.dumps(project, indent="\t"))
        z.writestr("input.input", "".join(e + "\n" for e in entries))
    return 0


if __name__ == "__main__":
    sys.exit(main())
