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
#   - a policy that matches only     -> no result for those objects, exit 0
#     some of the rendered pods
#
# So this checks five things, not one: the exit code, that every policy file
# contributed its rule, that no rule errored, that the rules evaluated
# something, and that each policy evaluated every pod-shaped object.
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

# --table lists one row per policy and resource, which the per-policy check
# needs. It replaces the "pass: n, fail: n" summary line, so the counts below
# come from the rows.
output=$(kyverno apply "$policy" --resource "$manifest" --table 2>&1)
status=$?
echo "$output"

# "Applying 19 policy rule(s) to 12 resource(s)..."
rules=$(grep -oE 'Applying [0-9]+ policy rule' <<<"$output" | grep -oE '[0-9]+' | head -1)

# Rows are "│ ID │ POLICY │ RULE │ RESOURCE │ RESULT │ REASON │".
# Keep "policy resource result".
results=$(awk -F'│' '{ p = $3; o = $5; r = $6; gsub(/ /, "", p); gsub(/ /, "", o); gsub(/ /, "", r) }
  r ~ /^(Pass|Fail|Error|Warn|Skip)$/ { print p, o, r }' <<<"$output")
count() { grep -c " $1\$" <<<"$results"; }
passes=$(count Pass)
failures=$(count Fail)
errors=$(count Error)

if [ -z "$rules" ] || [ "$rules" -ne "$expected" ]; then
  echo "::error::Kyverno applied ${rules:-0} policy rules, expected ${expected}, one per file in ${policy}. A dropped policy is not a satisfied one."
  echo "::error::Check every file in ${policy} parses and uses only fields this CLI version supports."
  exit 1
fi

# An error is a rule that could not evaluate a resource, for example a field
# the policy iterates over that renders as null. It is neither a pass nor a
# violation, so report it as itself.
if [ "${errors:-0}" -ne 0 ]; then
  echo "::error::${errors} policy evaluations errored on ${manifest} — see the Error rows above."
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

# The total above can stay positive while one policy skips some pods. Three of
# the upstream policies match only pods and reach Deployments and Jobs only
# through Kyverno's autogen; if that stopped, they would still pass the chart's
# bare test Pod and skip every Deployment. So every policy must evaluate every
# pod-shaped object that any policy evaluated.
declared=$(find "$policy" -name '*.yaml' -exec awk '/^metadata:/ { m = 1; next } m && /^  name:/ { print $2; exit }' {} \; | sort)
pods=$(awk '$3 == "Pass" || $3 == "Fail" { print $2 }' <<<"$results" | sort -u | wc -l | tr -d ' ')
incomplete=0
for name in $declared; do
  covered=$(awk -v p="$name" '$1 == p && ($3 == "Pass" || $3 == "Fail") { print $2 }' <<<"$results" | sort -u | wc -l | tr -d ' ')
  if [ "$covered" -ne "$pods" ]; then
    echo "::error::Policy ${name} evaluated ${covered} of the ${pods} pod-shaped objects in ${manifest}."
    incomplete=1
  fi
done
if [ "$incomplete" -ne 0 ]; then
  echo "::error::Its match block no longer reaches every rendered pod, so it is not checking them all."
  exit 1
fi

if [ "$status" -ne 0 ]; then
  echo "::error::${manifest} violates the restricted Pod Security Standard — see the failures above."
  exit "$status"
fi

echo "${manifest}: ${rules} rules applied, ${passes} checks passed the restricted Pod Security Standard."
