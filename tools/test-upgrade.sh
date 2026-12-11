#!/bin/bash
set -euo pipefail

# Upgrade test: install new packages over a CI image of the previous release
# Usage: ./tools/test-upgrade.sh --from IMAGE [--deb-dir DIR]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Default values
FROM_IMAGE=""
DEB_DIR="${PROJECT_ROOT}/out/debian"
# Empty: the Docker daemon's own platform, where build-ci-image.sh builds
PLATFORM=""

usage() {
    cat <<EOF
Usage: $0 [OPTIONS]

Upgrade test: start a CI image of the previous release (a host with a
set-up instance), install the new koha-common and koha-l10n over it the way
hosts should, upgrade the schema, then check the result: package state,
schema version, the handling of a locally edited conffile, and that the
OPAC, staff interface and REST API answer under Plack.

Required:
  --from IMAGE              CI image of the release being upgraded from
                            (e.g. ghcr.io/lmscloudpauld/lmscloud-koha-ci:25.11.09)

Optional:
  --deb-dir DIR             Phase A output with the new packages (default: ${DEB_DIR})
  --platform PLATFORM       Platform to run (default: the Docker daemon's,
                            e.g. linux/amd64)
  -h, --help                Show this help

Example:
  ./tools/test-upgrade.sh --from ghcr.io/lmscloudpauld/lmscloud-koha-ci:25.11.09
EOF
}

while [[ $# -gt 0 ]]; do
    case $1 in
        --from)
            FROM_IMAGE="$2"
            shift 2
            ;;
        --deb-dir)
            DEB_DIR="$2"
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

if [[ -z "${FROM_IMAGE}" ]]; then
    echo "Error: --from is required" >&2
    usage
    exit 1
fi

DEB_DIR="$(cd "${DEB_DIR}" && pwd)"
shopt -s nullglob
common_debs=("${DEB_DIR}"/koha-common_*_all.deb)
l10n_debs=("${DEB_DIR}"/koha-l10n_*_all.deb)
shopt -u nullglob
if [[ ${#common_debs[@]} -ne 1 ]]; then
    echo "Error: expected exactly one koha-common .deb in ${DEB_DIR}" >&2
    exit 1
fi
if [[ ${#l10n_debs[@]} -ne 1 ]]; then
    echo "Error: expected exactly one koha-l10n .deb in ${DEB_DIR}; build with --with-l10n" >&2
    exit 1
fi

echo "=== Upgrade test ==="
echo "From: ${FROM_IMAGE}"
echo "To:   $(basename "${common_debs[0]}"), $(basename "${l10n_debs[0]}")"
echo ""

# Apache's mpm-itk switches to the instance user per request, which fails
# with Docker's default capabilities (setgid: Operation not permitted, every
# request a 500); KTD's compose file grants ALL for the same reason. The test
# runs from tools/container/upgrade-test.sh, through the image's entrypoint,
# which starts MariaDB and memcached first
docker run --rm \
    --platform "${PLATFORM}" \
    --cap-add=ALL \
    -v "${SCRIPT_DIR}/container:/container:ro" \
    -v "${DEB_DIR}:/debs:ro" \
    "${FROM_IMAGE}" \
    bash /container/upgrade-test.sh \
        "/debs/$(basename "${common_debs[0]}")" \
        "/debs/$(basename "${l10n_debs[0]}")"
