#!/usr/bin/env bash
# Compare a packaged chart with the copy of the same version in the registry.
#
# Usage: compare-published-chart.sh <oci-registry-uri> <chart.tgz>
#
# The registry has tag immutability: a version can be pushed once. So the
# question before a push is not "does this version exist" but "is it the same
# chart". Prints one word on stdout and exits:
#   absent     0  the version is not published yet; push it
#   identical  0  published with the same content; nothing to push
#   different  1  published with other content; bump the chart version
#   (none)     2  the registry lookup failed for another reason
#
# Charts are public, so the lookup needs no credentials.
set -euo pipefail

uri=$1
tgz=$2
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/new" "$work/published" "$work/pulled"

tar -xzf "$tgz" -C "$work/new"
chart_yaml=$(echo "$work"/new/*/Chart.yaml)
name=$(awk '/^name:/ {print $2; exit}' "$chart_yaml")
version=$(awk '/^version:/ {print $2; exit}' "$chart_yaml")

if ! err=$(helm pull "$uri/$name" --version "$version" -d "$work/pulled" 2>&1); then
  if grep -qiE 'not found|manifest unknown' <<<"$err"; then
    echo absent
    exit 0
  fi
  echo "::error::Could not look up $name $version in $uri: $err" >&2
  exit 2
fi
tar -xzf "$work"/pulled/*.tgz -C "$work/published"

# Unpack vendored subchart archives so they compare by content, not by the
# bytes of their gzip headers.
normalise() {
  local dir=$1 archive
  while archive=$(find "$dir" -path '*/charts/*.tgz' -print -quit) && [[ -n $archive ]]; do
    mkdir -p "${archive%.tgz}.unpacked"
    tar -xzf "$archive" -C "${archive%.tgz}.unpacked"
    rm "$archive"
  done
}
normalise "$work/new"
normalise "$work/published"

if diff -r "$work/published" "$work/new" >"$work/diff" 2>&1; then
  echo identical
  exit 0
fi
echo different
{
  echo "::error::$name $version is already published with different content. Bump version in Chart.yaml."
  echo "Differences (published -> this chart):"
  diff -rq "$work/published" "$work/new" | sed "s|$work/||g" | head -20
} >&2
exit 1
