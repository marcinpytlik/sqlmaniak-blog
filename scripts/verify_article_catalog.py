"""Reject ambiguous published article URLs and accidental Markdown copies."""
import csv
import hashlib
import io
import re
import subprocess
from collections import defaultdict
from pathlib import Path

root = Path(__file__).resolve().parents[1]
manifest = subprocess.check_output(
    ["hugo", "list", "published"], cwd=root
).decode("utf-8-sig", errors="strict")
rows = csv.DictReader(io.StringIO(manifest))
if not rows.fieldnames or not {"path", "permalink"} <= set(rows.fieldnames):
    raise SystemExit("Unexpected Hugo manifest header")
urls = defaultdict(list)
hashes = defaultdict(list)
errors = []
def validate_markdown(path, rel):
    lines = path.read_text(encoding="utf-8-sig").splitlines()
    if lines and lines[0].strip() == "---":
        end = next((i for i in range(1, len(lines)) if lines[i].strip() in ("---", "...")), None)
        if end is None:
            errors.append(f"Unclosed YAML front matter: {rel}:1")
            return
        start = end + 1
    else:
        start = 0
    fence = None
    for i, line in enumerate(lines[start:], start + 1):
        marker = re.match(r"^ {0,3}(`{3,}|~{3,})(.*)$", line)
        if not marker:
            continue
        token, rest = marker.groups()
        if fence is None:
            fence = (token, i)
        elif token[0] == fence[0][0] and len(token) >= len(fence[0]) and not rest.strip():
            fence = None
    if fence is not None:
        errors.append(f"Unclosed Markdown code fence: {rel}:{fence[1]}")

for path in sorted((root / "content" / "posts").rglob("*.md")):
    rel = path.relative_to(root).as_posix()
    if re.search(r"#U[0-9a-f]{4}", rel, re.I):
        errors.append(f"Suspicious Unicode escape: {rel}")
    if not path.name.lower().startswith("_index.") and path.name.lower() not in ("readme.md", "readme.pl.md", "readme.en.md", "readme.de.md"):
        validate_markdown(path, rel)
    if not path.name.startswith("_index."):
        hashes[hashlib.sha256(path.read_bytes()).hexdigest()].append(rel)
for row in rows:
    path = row["path"].replace("\\", "/")
    if path.startswith("content/posts/") and path.endswith(".md") and not Path(path).name.startswith("_index."):
        urls[row["permalink"]].append(path)
for url, paths in urls.items():
    if len(paths) > 1:
        errors.append(f"Duplicate published URL {url}: {paths}")
for paths in hashes.values():
    if len(paths) > 1:
        errors.append(f"Byte-identical Markdown files: {paths}")
if not urls:
    errors.append("No published posts found")
for error in errors:
    print(error)
if errors:
    raise SystemExit(1)
print(f"Article catalog PASS: {len(urls)} unique published URLs")
