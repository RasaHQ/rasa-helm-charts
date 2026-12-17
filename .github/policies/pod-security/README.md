# Pod Security Standard policies

These are the Kyverno policies that `.github/scripts/pod-security-scan.sh` applies to every rendered chart in CI. Together they assert the restricted Pod Security Standard: `baseline/` holds the baseline controls and `restricted/` the controls the restricted level adds. Nothing installs them into a cluster.

They are copied unchanged from [`kyverno/policies`](https://github.com/kyverno/policies/tree/39ad3cebdfcd9da4cd8129f36ae9b0f4016d5d27/pod-security-vpol), commit `39ad3ce`, directory `pod-security-vpol/`. Keep them unchanged so they can be refreshed by copying again. Renovate does not track them.

## Why these and not our own policy

Until Kyverno 1.19 this folder held one `ClusterPolicy` with `validate.podSecurity: {level: restricted}`. Kyverno 1.20 no longer runs `ClusterPolicy`, and its replacement, `ValidatingPolicy`, has no `podSecurity` field: each control has to be written in CEL. Kyverno maintains those CEL versions upstream, with tests, so we copy them instead of writing our own.

The policies set `validationActions: [Audit]`. That only matters in a cluster: `kyverno apply` still exits 1 when a resource fails.

## Refreshing

1. Copy every `pod-security-vpol/{baseline,restricted}/<name>/<name>.yaml` from a newer upstream commit into the matching folder here.
2. Update the commit above.
3. Run the scan against every rendered case. The script checks that the number of rules Kyverno applies equals the number of policy files, so a policy the CLI cannot read fails the job.
