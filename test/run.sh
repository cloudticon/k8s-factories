#!/usr/bin/env bash
# Renders every test/cases/<name>/main.ct with ct and compares the output with
# expected.yaml, or checks that it fails with every line of expected-error.txt.
# A case imports the library either as ./lib (a copy next to it) or as the
# package github.com/cloudticon/k8s-factories@v0.0.0-test, the way users do:
# only then does an error point at main.ct and not into the library.
# UPDATE=1 rewrites the expected.yaml files.
# K8S_DIR=<dir> uses that checkout of cloudticon/k8s instead of the imported tag.
# Needs ct on PATH and network for the first fetch of cloudticon/k8s and
# cloudticon/crds (cached afterwards).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
command -v ct >/dev/null || { echo "ct not found on PATH" >&2; exit 1; }
if [[ -n "${K8S_DIR:-}" && ! -f "$K8S_DIR/index.ts" ]]; then
  echo "K8S_DIR=$K8S_DIR is not a checkout of cloudticon/k8s (no index.ts)" >&2; exit 1
fi
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT

copy_lib() { mkdir -p "$1" && cp "$root"/*.ct "$1/" && cp -r "$root/adapters" "$1/"; }
prepare() { # <case dir> <project dir>
  mkdir "$2" && cp "$1"/main.ct "$1"/values.json "$2"/ && copy_lib "$2/lib"
}

# The cases run on a temporary package cache, filled from the user's one.
user_cache="${CT_CACHE_DIR:-$HOME/.ct/cache}"
cache="$work/cache"
imports="$(sed -n 's|.*from "\(github.com/cloudticon/[^"]*\)".*|\1|p' "$root/k8s.ct")"
for pkg in $imports; do
  if [[ ! -d "$user_cache/$pkg" ]]; then
    prepare "$root/test/cases/full" "$work/fetch"
    ct template test "$work/fetch" -n test >/dev/null 2>&1 || true # only to fetch the packages
    break
  fi
done
for pkg in $imports; do
  src="$user_cache/$pkg"
  if [[ -n "${K8S_DIR:-}" && "$pkg" == github.com/cloudticon/k8s@* ]]; then src="$K8S_DIR"; fi
  [[ -d "$src" ]] || { echo "cannot fetch $pkg" >&2; exit 1; }
  mkdir -p "$cache/$pkg" && cp -r "$src"/. "$cache/$pkg/"
done
copy_lib "$cache/github.com/cloudticon/k8s-factories@v0.0.0-test"
export CT_CACHE_DIR="$cache"

fail=0
for dir in "$root"/test/cases/*/; do
  name="$(basename "$dir")"
  prepare "$dir" "$work/$name"
  rc=0; out="$(ct template test "$work/$name" -n test 2>&1)" || rc=$?
  if [[ -f "$dir/expected-error.txt" ]]; then
    missing=""
    while IFS= read -r line || [[ -n "$line" ]]; do
      grep -qF -- "$line" <<<"$out" || missing+="  missing: $line"$'\n'
    done < "$dir/expected-error.txt"
    if [[ $rc != 0 && -z "$missing" ]]; then echo "ok   $name (expected error)"; continue; fi
    echo "FAIL $name: expected an error (exit code $rc)"; printf '%s' "$missing"; echo "$out"; fail=1; continue
  fi
  if [[ $rc != 0 ]]; then echo "FAIL $name: render failed"; echo "$out"; fail=1; continue; fi
  if [[ "${UPDATE:-}" == 1 ]]; then printf '%s\n' "$out" > "$dir/expected.yaml"; echo "upd  $name"; continue; fi
  if diff -u "$dir/expected.yaml" <(printf '%s\n' "$out"); then echo "ok   $name"; else echo "FAIL $name"; fail=1; fi
done
exit $fail
