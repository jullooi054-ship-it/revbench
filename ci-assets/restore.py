#!/usr/bin/env python3
"""Restore binary files stored as base64 text under ci-assets/.

The GitHub connector used to push this repo only accepts UTF-8 text in
bounded batches, so binary assets travel as base64 (split into .partNNN
chunks when large) and are decoded back before the build. App icons are
regenerated from assets/icon/app_icon.png by flutter_launcher_icons.
"""
import base64
import pathlib
import re
from collections import defaultdict

root = pathlib.Path(__file__).resolve().parent.parent
assets = root / "ci-assets"
groups = defaultdict(list)
for f in sorted(assets.rglob("*")):
    if not f.is_file():
        continue
    m = re.match(r"^(.*\.b64)(?:\.part(\d+))?$", f.name)
    if m:
        groups[(f.parent, m.group(1))].append((int(m.group(2) or 0), f))
count = 0
for (parent, base), parts in sorted(groups.items()):
    data = b"".join(p.read_bytes() for _, p in sorted(parts))
    rel = (parent / base).relative_to(assets)
    target = root / str(rel)[: -len(".b64")]
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(base64.b64decode(data))
    print("restored", target.relative_to(root))
    count += 1
print(f"restored {count} binary files")
