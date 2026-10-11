#!/usr/bin/env bash
# Validate Chroma theme documents against schema/theme.schema.json.
# Bundled themes, examples, and tests/fixtures/valid must pass.
# tests/fixtures/invalid must fail.
# Bundled themes and examples must also pass the contrast bars in tools/design/check.py.
# Bundled themes must keep appearance.opacity at 100 unless useAcrylic is true.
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

bundled = sorted(root.glob("themes/*/*.tctheme.json"))
if len(bundled) < 1:
    errors.append("expected at least one themes/<slug>/<slug>.tctheme.json file")

def check_theme(path: pathlib.Path, *, nested: bool) -> None:
    try:
        doc = load(path)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        errors.append(str(exc))
        return
    slug = doc.get("metadata", {}).get("slug")
    stem = path.name.removesuffix(".tctheme.json")
    if stem != slug:
        errors.append(f"{path} filename stem {stem!r} does not match metadata.slug {slug!r}")
    if nested and path.parent.name != slug:
        errors.append(f"{path} directory {path.parent.name!r} does not match metadata.slug {slug!r}")
    appearance = doc.get("appearance") or {}
    image = appearance.get("backgroundImage") if isinstance(appearance, dict) else None
    if image:
        asset = (path.parent / image).resolve()
        root_resolved = path.parent.resolve()
        if not asset.is_file() or root_resolved not in asset.parents:
            errors.append(f"{path} backgroundImage {image!r} is not a file inside the theme directory")
    # Unblurred opacity below 100 shows the desktop sharply through the text.
    # Acrylic may stay translucent. Examples are not held to this bar.
    if nested and isinstance(appearance, dict):
        opacity = appearance.get("opacity")
        acrylic = appearance.get("useAcrylic") is True
        if (
            isinstance(opacity, (int, float))
            and not isinstance(opacity, bool)
            and opacity < 100
            and not acrylic
        ):
            errors.append(
                f"{path} appearance.opacity {opacity} is below 100 without useAcrylic true"
            )

for path in examples:
    check_theme(path, nested=False)

for path in bundled:
    check_theme(path, nested=True)

valid = sorted((root / "tests" / "fixtures" / "valid").glob("*.json"))
if not valid:
    errors.append("expected at least one tests/fixtures/valid/*.json file")
for path in valid:
    try:
        doc = load(path)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        errors.append(str(exc))
        continue
    image = (doc.get("appearance") or {}).get("backgroundImage")
    if image:
        asset = (path.parent / image).resolve()
        if not asset.is_file() or path.parent.resolve() not in asset.parents:
            errors.append(f"{path} backgroundImage {image!r} is not a file inside the theme directory")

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

print(f"parsed {len(bundled)} bundled themes, {len(examples)} examples, {len(valid)} valid fixtures, {len(invalid)} invalid fixtures")
PY

echo "Checking schema/theme.schema.json against the draft 2020-12 metaschema"
python3 -m check_jsonschema --check-metaschema schema/theme.schema.json

echo "Validating bundled themes, examples, and valid fixtures"
python3 -m check_jsonschema --schemafile schema/theme.schema.json \
  themes/*/*.tctheme.json \
  examples/*.tctheme.json \
  tests/fixtures/valid/*.json

echo "Invalid fixtures must fail for the expected reason"
python3 - <<'PY'
import json
import pathlib
import sys

from check_jsonschema.formats import FormatOptions
from check_jsonschema.regex_variants import RegexImplementation, RegexVariantName
from check_jsonschema.schema_loader import SchemaLoader

root = pathlib.Path(".")
expected_path = root / "tests" / "fixtures" / "expected-failures.json"
expected = json.loads(expected_path.read_text(encoding="utf-8"))
invalid_dir = root / "tests" / "fixtures" / "invalid"
files = {path.name: path for path in sorted(invalid_dir.glob("*.json"))}

missing = sorted(set(files) - set(expected))
extra = sorted(set(expected) - set(files))
if missing or extra:
    if missing:
        print("invalid fixtures without an expected failure: " + ", ".join(missing), file=sys.stderr)
    if extra:
        print("expected failures with no fixture: " + ", ".join(extra), file=sys.stderr)
    sys.exit(1)

regex_impl = RegexImplementation(RegexVariantName.default)
loader = SchemaLoader("schema/theme.schema.json")
validator = loader.get_validator(
    path="schema/theme.schema.json",
    instance_doc={},
    format_opts=FormatOptions(regex_impl=regex_impl),
    regex_impl=regex_impl,
    fill_defaults=False,
)

failed = False
for name in sorted(files):
    doc = json.loads(files[name].read_text(encoding="utf-8"))
    spec = expected[name]
    errors = list(validator.iter_errors(doc))
    needle = spec.get("messageIncludes")
    matched = [
        err
        for err in errors
        if err.json_path == spec["path"]
        and err.validator == spec["keyword"]
        and (needle is None or needle in err.message)
    ]
    off_path = [err for err in errors if err.json_path != spec["path"]]
    if not errors:
        print(f"ERROR: {name} validated and should have failed", file=sys.stderr)
        failed = True
        continue
    if not matched or off_path:
        print(f"ERROR: {name} did not fail as expected ({spec['keyword']} at {spec['path']})", file=sys.stderr)
        for err in errors:
            print(f"  keyword={err.validator} path={err.json_path} message={err.message}", file=sys.stderr)
        failed = True
        continue
    print(f"rejected {name}: {spec['keyword']} at {spec['path']}")

if failed:
    sys.exit(1)
PY

echo "Checking contrast bars for bundled themes and examples"
python3 tools/design/check.py themes/*/*.tctheme.json examples/*.tctheme.json
