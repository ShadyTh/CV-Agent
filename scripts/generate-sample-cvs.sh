#!/usr/bin/env bash
# Generates the synthetic sample CVs in data/sample-cvs/ from the Markdown sources in data/sample-cvs/src/.
# All people and companies are fictional. See data/sample-cvs/README.md for what each CV exercises.
#
# Requires (macOS): pandoc, Google Chrome (headless PDF rendering), textutil (legacy .doc), python3.
# Usage: scripts/generate-sample-cvs.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/data/sample-cvs/src"
OUT="$ROOT/data/sample-cvs"
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

for tool in pandoc textutil python3; do
  command -v "$tool" >/dev/null || { echo "Missing required tool: $tool" >&2; exit 1; }
done
[[ -x "$CHROME" ]] || { echo "Google Chrome not found at: $CHROME (set CHROME=...)" >&2; exit 1; }

# Markdown -> standalone HTML (shared print CSS) -> PDF via headless Chrome.
to_pdf() {
  local name="$1"
  pandoc "$SRC/$name.md" --from markdown --to html5 --standalone --embed-resources \
    --css "$SRC/cv.css" --metadata pagetitle="$name" --output "$TMP/$name.html"
  "$CHROME" --headless=new --disable-gpu --no-pdf-header-footer \
    --user-data-dir="$TMP/chrome-profile" \
    --print-to-pdf="$OUT/$name.pdf" "file://$TMP/$name.html" >/dev/null 2>&1
  echo "  $name.pdf"
}

# Markdown -> DOCX, optionally moving contact details into a real Word header part.
to_docx() {
  local name="$1" header="${2:-}"
  pandoc "$SRC/$name.md" --from markdown --output "$TMP/$name.docx"
  if [[ -n "$header" ]]; then
    python3 "$ROOT/scripts/lib/add_docx_header.py" "$TMP/$name.docx" "$OUT/$name.docx" "$header"
  else
    cp "$TMP/$name.docx" "$OUT/$name.docx"
  fi
  echo "  $name.docx"
}

# DOCX -> legacy binary Word 97-2003 .doc (exercises the unsupported/legacy-format path).
to_doc() {
  local name="$1"
  textutil -convert doc "$OUT/$name.docx" -output "$OUT/$name.doc"
  echo "  $name.doc"
}

echo "Generating sample CVs into $OUT"
to_pdf sara-haddad
to_docx daniel-okafor "Daniel Okafor · daniel.okafor@example.com · Manchester, United Kingdom"
to_doc daniel-okafor
to_pdf mei-lin-chen
to_pdf laura-bianchi
to_pdf hannah-schmidt

# Byte-identical copy under another name: duplicate detection must use content (checksum), not file names.
cp "$OUT/sara-haddad.pdf" "$OUT/sara-haddad-duplicate.pdf"
echo "  sara-haddad-duplicate.pdf (byte-identical copy)"
