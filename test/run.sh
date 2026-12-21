#!/usr/bin/env bash
# Renders every test/cases/<name>/main.ct with the library copied next to it
# (ct confines imports to the project) and compares with expected.yaml.
# UPDATE=1 rewrites the expected files. Needs ct on PATH and network for the
# first fetch of cloudticon/k8s and cloudticon/crds (cached afterwards).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
command -v ct >/dev/null || { echo "ct not found on PATH" >&2; exit 1; }
fail=0
for dir in "$root"/test/cases/*/; do
  name="$(basename "$dir")"
  tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
  cp "$dir"/main.ct "$dir"/values.json "$tmp"/
  mkdir "$tmp/lib" && cp "$root"/*.ct "$tmp/lib/" && cp -r "$root/adapters" "$tmp/lib/"
  if ! out="$(ct template test "$tmp" -n test 2>&1)"; then
    if [[ -f "$dir/expected-error.txt" ]] && grep -qF -f "$dir/expected-error.txt" <<<"$out"; then
      echo "ok   $name (expected error)"; continue
    fi
    echo "FAIL $name: render failed"; echo "$out"; fail=1; continue
  fi
  if [[ "${UPDATE:-}" == 1 ]]; then printf '%s\n' "$out" > "$dir/expected.yaml"; echo "upd  $name"; continue; fi
  if diff -u "$dir/expected.yaml" <(printf '%s\n' "$out"); then echo "ok   $name"; else echo "FAIL $name"; fail=1; fi
done
exit $fail
