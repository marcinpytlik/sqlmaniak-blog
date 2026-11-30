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
for path in sorted((root / "content" / "posts").rglob("*.md")):
    rel = path.relative_to(root).as_posix()
    if re.search(r"#U[0-9a-f]{4}", rel, re.I):
        errors.append(f"Suspicious Unicode escape: {rel}")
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
