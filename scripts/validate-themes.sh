#!/usr/bin/env bash
# Validate Chroma theme documents against schema/theme.schema.json.
# Examples and tests/fixtures/valid must pass. tests/fixtures/invalid must fail.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

if ! python3 -c 'import check_jsonschema' 2>/dev/null; then
  echo "check-jsonschema is not installed. Run: pip install check-jsonschema==0.38.2" >&2
  exit 1
fi

python3 - <<'PY'
import json
import pathlib
import sys

root = pathlib.Path(".")
errors = []

def load(path: pathlib.Path):
    def hook(pairs):
        obj = {}
        for key, value in pairs:
            if key in obj:
                raise ValueError(f"duplicate key {key!r} in {path}")
            obj[key] = value
        return obj

    text = path.read_text(encoding="utf-8")
    if text.startswith("\ufeff"):
        raise ValueError(f"{path} starts with a UTF-8 BOM")
    return json.loads(text, object_pairs_hook=hook)

examples = sorted(root.glob("examples/*.tctheme.json"))
if len(examples) < 2:
    errors.append("expected at least two examples/*.tctheme.json files")

for path in examples:
    try:
        doc = load(path)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        errors.append(str(exc))
        continue
    slug = doc.get("metadata", {}).get("slug")
    stem = path.name.removesuffix(".tctheme.json")
    if stem != slug:
        errors.append(f"{path} filename stem {stem!r} does not match metadata.slug {slug!r}")
    image = (doc.get("appearance") or {}).get("backgroundImage")
    if image:
        asset = (path.parent / image).resolve()
        root_resolved = path.parent.resolve()
        if not asset.is_file() or root_resolved not in asset.parents:
            errors.append(f"{path} backgroundImage {image!r} is not a file inside the theme directory")

valid = sorted((root / "tests" / "fixtures" / "valid").glob("*.json"))
if not valid:
    errors.append("expected at least one tests/fixtures/valid/*.json file")
for path in valid:
    try:
        load(path)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        errors.append(str(exc))

invalid = sorted((root / "tests" / "fixtures" / "invalid").glob("*.json"))
if len(invalid) < 3:
    errors.append("expected several tests/fixtures/invalid/*.json files")
for path in invalid:
    if path.suffixes[-2:] == [".tctheme", ".json"] or path.name.endswith(".tctheme.json"):
        errors.append(f"{path} must not use the .tctheme.json extension")
    try:
        load(path)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        errors.append(str(exc))

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)

print(f"parsed {len(examples)} examples, {len(valid)} valid fixtures, {len(invalid)} invalid fixtures")
PY

echo "Checking schema/theme.schema.json against the draft 2020-12 metaschema"
python3 -m check_jsonschema --check-metaschema schema/theme.schema.json

echo "Validating examples and valid fixtures"
python3 -m check_jsonschema --schemafile schema/theme.schema.json \
  examples/*.tctheme.json \
  tests/fixtures/valid/*.json

echo "Invalid fixtures must be rejected"
status=0
for file in tests/fixtures/invalid/*.json; do
  set +e
  python3 -m check_jsonschema --schemafile schema/theme.schema.json "$file" >/tmp/chroma-schema-out.txt 2>/tmp/chroma-schema-err.txt
  code=$?
  set -e
  if [[ "$code" -eq 0 ]]; then
    echo "ERROR: $file validated and should have failed" >&2
    status=1
  elif [[ "$code" -ne 1 ]]; then
    echo "ERROR: validator exited $code for $file" >&2
    cat /tmp/chroma-schema-err.txt >&2
    status=1
  else
    echo "rejected $(basename "$file")"
  fi
done

exit "$status"
