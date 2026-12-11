#!/bin/bash
set -euo pipefail

# Dependency check: load every Koha module in a CI image
# Usage: ./tools/test-modules.sh --image IMAGE

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Default values
IMAGE=""
# Empty: the Docker daemon's own platform, where build-ci-image.sh builds
PLATFORM=""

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
  --platform PLATFORM       Platform to run (default: the Docker daemon's,
                            e.g. linux/amd64)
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

if [[ -z "${PLATFORM}" ]]; then
    PLATFORM="$(docker version --format '{{.Server.Os}}/{{.Server.Arch}}')"
fi

if [[ -z "${IMAGE}" ]]; then
    echo "Error: --image is required" >&2
    usage
    exit 1
fi

echo "=== Dependency check ==="
echo "Image: ${IMAGE}"
echo ""

# Through the image's entrypoint, which starts MariaDB and memcached first
docker run --rm --platform "${PLATFORM}" \
    -v "${SCRIPT_DIR}/container:/container:ro" \
    "${IMAGE}" \
    bash /container/check-modules.sh
