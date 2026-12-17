#!/usr/bin/env bash
#
# Assert a rendered manifest satisfies the restricted Pod Security Standard.
#
# `kyverno apply` exits 1 on a policy violation, which is the easy half. The
# hard half is that it also exits 0 when it validated nothing at all:
#
#   - an unparsable policy file      -> its rules are not applied, exit 0
#   - an unsupported policy field    -> its rules are not applied, exit 0,
#                                       no warning
#   - a manifest with no pod-shaped  -> 0 passes, exit 0
#     objects (op-kits renders only CRs)
#
# So this checks four things, not one: the exit code, that every policy file
# contributed its rule, that no rule errored, and that the rules actually
# evaluated something.
#
# Usage: pod-security-scan.sh <rendered-manifest>

# No `-e`: the kyverno exit code is load-bearing and must be captured.
set -uo pipefail

manifest=$1
policy=".github/policies/pod-security"

# One ValidatingPolicy per file, one rule per policy. With 19 files, "more than
# 0 rules" would hide a single dropped policy, so require all of them.
expected=$(find "$policy" -name '*.yaml' | wc -l | tr -d ' ')

if [ ! -s "$manifest" ]; then
  echo "::error::${manifest} is missing or empty — nothing to scan."
  exit 1
fi

output=$(kyverno apply "$policy" --resource "$manifest" 2>&1)
status=$?
echo "$output"

# "Applying 19 policy rule(s) to 12 resource(s)..."
rules=$(grep -oE 'Applying [0-9]+ policy rule' <<<"$output" | grep -oE '[0-9]+' | head -1)
passes=$(grep -oE 'pass: [0-9]+' <<<"$output" | grep -oE '[0-9]+' | head -1)
failures=$(grep -oE 'fail: [0-9]+' <<<"$output" | grep -oE '[0-9]+' | head -1)
errors=$(grep -oE 'error: [0-9]+' <<<"$output" | grep -oE '[0-9]+' | head -1)

if [ -z "$rules" ] || [ "$rules" -ne "$expected" ]; then
  echo "::error::Kyverno applied ${rules:-0} policy rules, expected ${expected}, one per file in ${policy}. A dropped policy is not a satisfied one."
  echo "::error::Check every file in ${policy} parses and uses only fields this CLI version supports."
  exit 1
fi

# An error is a rule that could not evaluate a resource, for example a field
# the policy iterates over that renders as null. It is neither a pass nor a
# violation, so report it as itself.
if [ "${errors:-0}" -ne 0 ]; then
  echo "::error::${errors} policy evaluations errored on ${manifest}. Rerun with --table to see which policy and resource."
  exit 1
fi

# Evaluated, not passed. Checking the pass count alone misreports a manifest
# whose pods ALL violate the standard: that is pass: 0, fail: n, which is a real
# finding and must not be described as "evaluated nothing".
evaluated=$(( ${passes:-0} + ${failures:-0} ))
if [ "$evaluated" -eq 0 ]; then
  echo "::error::Kyverno evaluated 0 pods in ${manifest}. A green result here means nothing."
  echo "::error::Either the render emitted no pod-shaped objects, or the match block no longer matches them."
  exit 1
fi

if [ "$status" -ne 0 ]; then
  echo "::error::${manifest} violates the restricted Pod Security Standard — see the failures above."
  exit "$status"
fi

echo "${manifest}: ${rules} rules applied, ${passes} checks passed the restricted Pod Security Standard."
