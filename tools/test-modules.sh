#!/bin/bash
set -euo pipefail

# Dependency check: load every Koha module in a CI image
# Usage: ./tools/test-modules.sh --image IMAGE

# Default values
IMAGE=""
PLATFORM="linux/arm64"

usage() {
    cat <<EOF
Usage: $0 [OPTIONS]

Dependency check: in a CI image, which has only what koha-common declares
(plus a few test libraries), load every C4:: and Koha:: module, each in its
own perl, and report the ones that fail with the modules they could not find.
The build never checks dependencies, and installing checks only what is
declared; a module the code uses but debian/control lacks installs fine and
fails at runtime. Scripts (.pl) are not loaded; they run code on load.

Required:
  --image IMAGE             CI image built from the packages to check
                            (e.g. ghcr.io/lmscloudpauld/lmscloud-koha-ci:25.11.09)

Optional:
  --platform PLATFORM       Platform to run (default: ${PLATFORM})
  -h, --help                Show this help
EOF
}

while [[ $# -gt 0 ]]; do
    case $1 in
        --image)
            IMAGE="$2"
            shift 2
            ;;
        --platform)
            PLATFORM="$2"
            shift 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            usage
            exit 1
            ;;
    esac
done

if [[ -z "${IMAGE}" ]]; then
    echo "Error: --image is required" >&2
    usage
    exit 1
fi

echo "=== Dependency check ==="
echo "Image: ${IMAGE}"
echo ""

# Runs inside the container, after koha-ci-start has started MariaDB and
# memcached: some modules query the database on load. The same exclusions as
# Koha's t/00-load.t, which stops at the first failure and so cannot list
# them all
docker run --rm --platform "${PLATFORM}" "${IMAGE}" bash -c '
cd /usr/share/koha/lib
check() {
    local m=${1%.pm} out missing
    m=${m//\//::}
    if ! out=$(timeout 60 perl -e "require ${m}" 2>&1); then
        missing=$(printf "%s\n" "${out}" | sed -n "s/^Can.t locate \([^ ]*\)\.pm in @INC.*/\1/p" | head -1 | sed "s|/|::|g")
        echo "  FAIL  ${m}${missing:+: needs ${missing}}"
    fi
}
export -f check
find C4 Koha -name "*.pm" | grep -v -e Auth_with_ldap -e SIPServer | sort > /tmp/modules
total=$(wc -l < /tmp/modules)
xargs -P "$(nproc)" -I{} bash -c "check {}" < /tmp/modules | sort > /tmp/failures
cat /tmp/failures
failed=$(wc -l < /tmp/failures)
echo ""
if [[ ${failed} -eq 0 ]]; then
    echo "=== Dependency check PASSED: ${total} modules load ==="
else
    echo "=== Dependency check FAILED: ${failed} of ${total} modules do not load ==="
    exit 1
fi
'
