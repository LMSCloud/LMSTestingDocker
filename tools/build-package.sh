#!/bin/bash
set -euo pipefail

# Phase A: Build koha-common .deb locally using koha-builder
# Usage: ./tools/build-package.sh --koha-version <version> --koha-branch <koha-branch>

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Default values
KOHA_VERSION=""
KOHA_BRANCH=""
REVISION="1"
SECURITY_BRANCHES="${SECURITY_BRANCHES:-}"
WITH_L10N=""
source "${SCRIPT_DIR}/lib/builder-image.sh"
BUILDER_IMAGE="${LMS_BUILDER_IMAGE:-${DEFAULT_BUILDER_IMAGE}}"
LMSC_SYNC_REPO="${LMSC_SYNC_REPO:-}"
PACKAGE_MAINTAINER="${PACKAGE_MAINTAINER:-LMSCloud GmbH <info@lmscloud.de>}"
OUTPUT_DIR="${PROJECT_ROOT}/out/debian"

usage() {
    cat <<EOF
Usage: $0 [OPTIONS]

Build koha-common .deb package from local Koha-LMSCloud checkout.

Required:
  --koha-version VERSION    Upstream part of the package version:
                            <X.Y.Z>lmscloud<N>, N counting releases at the same
                            upstream version (25.11.09 and earlier: <X.Y.Z>lmscloud)
  --koha-branch BRANCH      Git branch in the Koha-LMSCloud checkout to build from

Optional:
  --builder-image IMAGE     Builder image to use (default: ${BUILDER_IMAGE},
                            also overridable via LMS_BUILDER_IMAGE env var)
  --output-dir DIR          Output directory for .deb (default: ${OUTPUT_DIR})
  --revision N              Debian revision (default: ${REVISION}). Raise it only
                            to rebuild the same commit with packaging changes;
                            new commits get a new --koha-version
                            (<X.Y.Z>lmscloud1, lmscloud2, ...)
  --security-branches LIST  Cherry-pick branches of the checkout onto the build
                            base: a comma-separated list of branch names or
                            git for-each-ref patterns (e.g. 'fix/*'). Applied
                            in name order; a name or pattern without a match,
                            or any conflict, aborts the build.
                            Also settable via SECURITY_BRANCHES.
  --with-l10n               Also build koha-l10n at the same version, via
                            build-l10n-package.sh (needs L10N_REPO)
  -h, --help                Show this help

Environment:
  LMSC_SYNC_REPO            Path to Koha-LMSCloud repository (required if not set)
  LMS_BUILDER_IMAGE         Override default builder image (--builder-image takes precedence)
  SECURITY_BRANCHES         Same as --security-branches (the option takes precedence)
  PACKAGE_MAINTAINER        Maintainer and changelog author of the packages,
                            "Name <address>" (default: ${PACKAGE_MAINTAINER})

Example:
  ./tools/build-package.sh \\
    --koha-version <version> \\
    --koha-branch <koha-branch>
EOF
}

while [[ $# -gt 0 ]]; do
    case $1 in
        --koha-version)
            KOHA_VERSION="$2"
            shift 2
            ;;
        --koha-branch)
            KOHA_BRANCH="$2"
            shift 2
            ;;
        --builder-image)
            BUILDER_IMAGE="$2"
            shift 2
            ;;
        --output-dir)
            OUTPUT_DIR="$2"
            shift 2
            ;;
        --revision)
            REVISION="$2"
            shift 2
            ;;
        --security-branches)
            SECURITY_BRANCHES="$2"
            shift 2
            ;;
        --with-l10n)
            WITH_L10N="yes"
            shift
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

# Validate required args
if [[ -z "${KOHA_VERSION}" || -z "${KOHA_BRANCH}" ]]; then
    echo "Error: --koha-version and --koha-branch are required" >&2
    usage
    exit 1
fi

if [[ ! "${REVISION}" =~ ^[1-9][0-9]*$ ]]; then
    echo "Error: --revision must be a positive integer, got '${REVISION}'" >&2
    exit 1
fi

if [[ ! "${PACKAGE_MAINTAINER}" =~ ^[^\<\>]+\ \<[^\<\>@\ ]+@[^\<\>\ ]+\>$ ]]; then
    echo "Error: PACKAGE_MAINTAINER must be 'Name <address>', got '${PACKAGE_MAINTAINER}'" >&2
    exit 1
fi

# Validate LMSC_SYNC_REPO
if [[ -z "${LMSC_SYNC_REPO}" ]]; then
    echo "Error: LMSC_SYNC_REPO environment variable must be set" >&2
    echo "Example: export LMSC_SYNC_REPO=/path/to/Koha-LMSCloud" >&2
    exit 1
fi

if [[ ! -d "${LMSC_SYNC_REPO}/.git" ]]; then
    echo "Error: LMSC_SYNC_REPO (${LMSC_SYNC_REPO}) is not a git repository" >&2
    exit 1
fi

# Fail before the long koha-common build, not after it
if [[ -n "${WITH_L10N}" && ! -d "${L10N_REPO:-}/.git" ]]; then
    echo "Error: --with-l10n needs L10N_REPO pointing at a koha-l10n checkout" >&2
    exit 1
fi

# Ensure output directory exists, then clear any artifacts from prior runs.
# Phase B globs koha-common_*.deb; leaving older versions around risks
# silently baking the wrong .deb into the image.
mkdir -p "${OUTPUT_DIR}"
# docker run -v needs an absolute path
OUTPUT_DIR="$(cd "${OUTPUT_DIR}" && pwd)"
rm -f "${OUTPUT_DIR}"/*.deb \
      "${OUTPUT_DIR}"/*.changes \
      "${OUTPUT_DIR}"/*.buildinfo \
      "${OUTPUT_DIR}"/*.tar.gz \
      "${OUTPUT_DIR}"/*.dsc \
      "${OUTPUT_DIR}"/build-manifest.txt

echo "=== Phase A: Building koha-common .deb ==="
echo "Koha version: ${KOHA_VERSION}"
echo "Package version: ${KOHA_VERSION}-${REVISION}"
echo "Koha branch: ${KOHA_BRANCH}"
echo "Security branches: ${SECURITY_BRANCHES:-none}"
echo "Builder image: ${BUILDER_IMAGE}"
echo "Source repo: ${LMSC_SYNC_REPO}"
echo "Output dir: ${OUTPUT_DIR}"
echo ""

# Refresh the builder image, but fall back to a local copy when the registry
# is unreachable or the stored ghcr credential has expired (a stale token turns
# even an anonymous-looking pull into a 403). Same offline posture as Phase B's
# KTD clone cache: warn, and only fail if there is nothing local to use.
echo "Pulling builder image..."
if ! docker pull "${BUILDER_IMAGE}"; then
    if docker image inspect "${BUILDER_IMAGE}" >/dev/null 2>&1; then
        echo "WARNING: could not pull ${BUILDER_IMAGE}; using the local copy" >&2
    else
        echo "Error: could not pull ${BUILDER_IMAGE} and no local copy exists" >&2
        echo "Log in to the registry (docker login ghcr.io) or set LMS_BUILDER_IMAGE" >&2
        exit 1
    fi
fi

# The build runs in the container from tools/container/build-koha-common.sh,
# mounted as a file rather than piped to bash -s: child processes like
# dpkg-buildpackage and apt-get can read the rest of a script from stdin,
# silently cutting the build short after Koha's build-koha.sh returns
echo "Starting build container (output may take a moment to appear)..."
# A fixed hostname: the build records it in the package (koha-install-log),
# and the container ID would differ on every build. The build runs as the
# calling user, so on a Linux host git accepts the mounted checkout as its own
# and the packages in the output directory belong to that user; HOME is any
# directory that user can write to
docker run --rm \
    --hostname koha-build \
    --user "$(id -u):$(id -g)" \
    -e "HOME=/tmp" \
    -e "PYTHONUNBUFFERED=1" \
    -e "DEBIAN_FRONTEND=noninteractive" \
    -e "DEBUG=${DEBUG:-}" \
    -e "PACKAGE_MAINTAINER=${PACKAGE_MAINTAINER}" \
    -v "${SCRIPT_DIR}/container:/container:ro" \
    -v "${SCRIPT_DIR}/patches:/patches:ro" \
    -v "${LMSC_SYNC_REPO}:/workspace:ro" \
    -v "${OUTPUT_DIR}:/output" \
    "${BUILDER_IMAGE}" \
    bash /container/build-koha-common.sh "${KOHA_VERSION}" "${KOHA_BRANCH}" "${SECURITY_BRANCHES}" "${REVISION}" 2>&1

# Besides the sources, two inputs shape the packages: this repo (the
# Koha-source patch, version, maintainer and changelog settings) and the
# builder image. With these lines the manifest is enough to rebuild a set
packaging="$(git -C "${PROJECT_ROOT}" rev-parse HEAD)"
if [[ -n "$(git -C "${PROJECT_ROOT}" status --porcelain -- tools)" ]]; then
    packaging+=" (uncommitted changes in tools/)"
fi
builder="$(docker image inspect --format '{{index .RepoDigests 0}}' "${BUILDER_IMAGE}" 2>/dev/null)" \
    || builder="${BUILDER_IMAGE} (local image, no registry digest)"
{
    echo "packaging: ${packaging}"
    echo "builder: ${builder}"
} >> "${OUTPUT_DIR}/build-manifest.txt"

echo ""
echo "=== Phase A Complete ==="
echo "Built packages in: ${OUTPUT_DIR}"
cat "${OUTPUT_DIR}/build-manifest.txt"

if [[ -n "${WITH_L10N}" ]]; then
    echo ""
    "${SCRIPT_DIR}/build-l10n-package.sh" \
        --koha-version "${KOHA_VERSION}" \
        --revision "${REVISION}" \
        --builder-image "${BUILDER_IMAGE}" \
        --output-dir "${OUTPUT_DIR}"
fi
ls -la "${OUTPUT_DIR}/"
