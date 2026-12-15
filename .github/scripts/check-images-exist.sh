#!/usr/bin/env bash
#
# Fail when a rendered manifest uses a Rasa image that is not published.
#
# A merge to main publishes the chart for good, so a default image that does not
# exist yet would ship as a release nobody can install. Only images in our own
# registry are checked: they are public, so no login is needed, and third-party
# images (busybox in the helm test pod) would add Docker Hub rate limits.
#
# Usage: check-images-exist.sh <rendered-dir>

set -euo pipefail

rendered=$1
registry=europe-west3-docker.pkg.dev
prefix="${registry}/rasa-releases/"
accept="application/vnd.oci.image.index.v1+json, application/vnd.oci.image.manifest.v1+json, application/vnd.docker.distribution.manifest.list.v2+json, application/vnd.docker.distribution.manifest.v2+json"

images=$(grep -rhoE "image: *[\"']?${prefix}[^\"' ]+" "$rendered" | sed -E "s/^image: *[\"']?//" | sort -u || true)

# No image found means the render or the pattern broke, not that all is well.
if [ -z "$images" ]; then
  echo "::error::No ${prefix} image found in ${rendered}. Nothing was checked."
  exit 1
fi

failed=0
for image in $images; do
  path=${image#"${registry}/"}
  # Retries cover network errors and 5xx/429 answers. A 404 is final.
  status=$(curl -sSIL -o /dev/null -w '%{http_code}' --max-time 20 \
    --retry 4 --retry-delay 5 --retry-all-errors \
    -H "Accept: ${accept}" \
    "https://${registry}/v2/${path%:*}/manifests/${path##*:}") || true

  case "$status" in
    200) echo "${image}: published" ;;
    404)
      echo "::error::${image} is not published. Publish the image or change the tag, then re-run this job."
      failed=1
      ;;
    *)
      echo "::error::Could not check ${image} (HTTP ${status:-none}). This is a registry or network problem: re-run this job."
      failed=1
      ;;
  esac
done

exit "$failed"
