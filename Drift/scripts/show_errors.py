#!/usr/bin/env python3
"""Keep GitHub job summaries readable while retaining full logs as artifacts."""
import sys
from pathlib import Path

lines = Path(sys.argv[1]).read_text(errors="replace").splitlines()
hits = set()
for index, line in enumerate(lines):
    if any(token in line.lower() for token in ("error:", "failed", "fatal", "warning:")):
        hits.update(range(max(0, index - 1), min(len(lines), index + 4)))
if not hits:
    hits.update(range(max(0, len(lines) - 100), len(lines)))
for index in sorted(hits)[-240:]:
    print(lines[index])
