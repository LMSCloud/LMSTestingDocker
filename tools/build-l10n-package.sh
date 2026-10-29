#!/bin/bash
set -euo pipefail

# Build the koha-l10n .deb from the LMSCloud koha-l10n fork, versioned to match
# the koha-common of the same build
# Usage: ./tools/build-l10n-package.sh --koha-version <version> [--l10n-branch <branch>]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Default values
KOHA_VERSION=""
REVISION="1"
L10N_BRANCH="25.11"
source "${SCRIPT_DIR}/lib/builder-image.sh"
BUILDER_IMAGE="${LMS_BUILDER_IMAGE:-${DEFAULT_BUILDER_IMAGE}}"
L10N_REPO="${L10N_REPO:-}"
PACKAGE_MAINTAINER="${PACKAGE_MAINTAINER:-LMSCloud GmbH <info@lmscloud.de>}"
OUTPUT_DIR="${PROJECT_ROOT}/out/debian"

usage() {
    cat <<EOF
Usage: $0 [OPTIONS]

Build the koha-l10n .deb from a local koha-l10n checkout. The fork's
debian/changelog is never bumped (it stays at community's 25.11.00-1), so the
version is set at build time to <koha-version>-<revision>, the same as
koha-common, and so are the maintainer and changelog author.

Required:
  --koha-version VERSION    Version string, as given to build-package.sh
                            (e.g. <X.Y.Z>lmscloud<N>; the package gets VERSION-<revision>)

Optional:
  --l10n-branch BRANCH      Branch in the koha-l10n checkout (default: ${L10N_BRANCH})
  --builder-image IMAGE     Builder image to use (default: ${BUILDER_IMAGE},
                            also overridable via LMS_BUILDER_IMAGE env var)
  --output-dir DIR          Output directory for .deb (default: ${OUTPUT_DIR})
  --revision N              Debian revision, as for koha-common (default: ${REVISION})
  -h, --help                Show this help

Environment:
  L10N_REPO                 Path to the koha-l10n repository (required)
  LMS_BUILDER_IMAGE         Override default builder image (--builder-image takes precedence)
  PACKAGE_MAINTAINER        As for build-package.sh (default: ${PACKAGE_MAINTAINER})

If the output directory already holds a koha-common .deb, its version must
match, and the l10n source is appended to that build's build-manifest.txt.

Example:
  L10N_REPO=~/Projects/lmsc/koha-l10n ./tools/build-l10n-package.sh \\
    --koha-version <version>
EOF
}

while [[ $# -gt 0 ]]; do
    case $1 in
        --koha-version)
            KOHA_VERSION="$2"
            shift 2
            ;;
        --l10n-branch)
            L10N_BRANCH="$2"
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

if [[ -z "${KOHA_VERSION}" ]]; then
    echo "Error: --koha-version is required" >&2
    usage
    exit 1
fi

if [[ -z "${L10N_REPO}" ]]; then
    echo "Error: L10N_REPO environment variable must be set" >&2
    echo "Example: export L10N_REPO=/path/to/koha-l10n" >&2
    exit 1
fi

if [[ ! -d "${L10N_REPO}/.git" ]]; then
    echo "Error: L10N_REPO (${L10N_REPO}) is not a git repository" >&2
    exit 1
fi

if [[ ! "${REVISION}" =~ ^[1-9][0-9]*$ ]]; then
    echo "Error: --revision must be a positive integer, got '${REVISION}'" >&2
    exit 1
fi

DEB_VERSION="${KOHA_VERSION}-${REVISION}"

# A koha-l10n that disagrees with the koha-common next to it is exactly the
# drift this script exists to prevent, so refuse rather than mix versions.
mkdir -p "${OUTPUT_DIR}"
# docker run -v needs an absolute path
OUTPUT_DIR="$(cd "${OUTPUT_DIR}" && pwd)"
shopt -s nullglob
common_debs=("${OUTPUT_DIR}"/koha-common_*.deb)
shopt -u nullglob
if [[ ${#common_debs[@]} -gt 0 ]]; then
    common_name="$(basename "${common_debs[0]}")"
    if [[ "${common_name}" != "koha-common_${DEB_VERSION}_all.deb" ]]; then
        echo "Error: ${OUTPUT_DIR} holds ${common_name}, which is not version ${DEB_VERSION}" >&2
        echo "Build koha-common for the same --koha-version first, or use another --output-dir" >&2
        exit 1
    fi
fi

rm -f "${OUTPUT_DIR}"/koha-l10n_*.deb "${OUTPUT_DIR}"/koha-l10n_*.changes "${OUTPUT_DIR}"/koha-l10n_*.buildinfo

echo "=== Building koha-l10n .deb ==="
echo "Package version: ${DEB_VERSION}"
echo "l10n branch: ${L10N_BRANCH}"
echo "Builder image: ${BUILDER_IMAGE}"
echo "Source repo: ${L10N_REPO}"
echo "Output dir: ${OUTPUT_DIR}"
echo ""

# Same offline posture as build-package.sh: warn and use the local copy when
# the pull fails, and only error when there is nothing local.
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

# Runs inside the builder container. As in Phase A, the branch is cloned with
# --shared from the read-only bind mount, so only committed content is built
# and the version bump lives in the throwaway clone, never in the fork.
DOCKER_SCRIPT=$(cat <<'INNERSCRIPT'
#!/bin/bash
set -e
[[ "${DEBUG:-}" == "1" ]] && set -x

DEB_VERSION="$1"
L10N_BRANCH="$2"

BUILD_DIR=$(mktemp -d)
echo "[1/3] Cloning branch ${L10N_BRANCH}..."
git config --global --add safe.directory /workspace
git clone --quiet --shared --no-tags --branch "${L10N_BRANCH}" /workspace "${BUILD_DIR}/koha-l10n"
cd "${BUILD_DIR}/koha-l10n"
SOURCE_SHA=$(git rev-parse HEAD)
echo "    ${L10N_BRANCH} @ ${SOURCE_SHA:0:10}, debian/changelog says $(dpkg-parsechangelog -S Version)"

echo "[2/3] Setting version ${DEB_VERSION} and building..."
# Our identity, as for koha-common (see build-package.sh); the distribution
# is the Koha series (25.11.09lmscloud1-1 -> 25.11)
if [[ "$(grep -c '^Maintainer: ' debian/control)" != "1" ]]; then
    echo "Error: expected one Maintainer field in debian/control"
    exit 1
fi
sed -i "s|^Maintainer: .*|Maintainer: ${PACKAGE_MAINTAINER}|" debian/control
export DEBFULLNAME="${PACKAGE_MAINTAINER% <*}"
DEBEMAIL="${PACKAGE_MAINTAINER##*<}"
export DEBEMAIL="${DEBEMAIL%>}"
dch --force-distribution -D "${DEB_VERSION%.*}" -v "${DEB_VERSION}" \
    "LMSCloud translations for Koha ${DEB_VERSION} (koha-l10n ${L10N_BRANCH} @ ${SOURCE_SHA:0:10})"
if ! dpkg-buildpackage -us -uc -b > /tmp/l10n-build.log 2>&1; then
    tail -30 /tmp/l10n-build.log
    echo "Error: dpkg-buildpackage failed"
    exit 1
fi

built_version=$(dpkg-deb -f ../koha-l10n_*_all.deb Version)
if [[ "${built_version}" != "${DEB_VERSION}" ]]; then
    echo "Error: built koha-l10n is ${built_version}, expected ${DEB_VERSION}"
    exit 1
fi
built_maintainer=$(dpkg-deb -f ../koha-l10n_*_all.deb Maintainer)
if [[ "${built_maintainer}" != "${PACKAGE_MAINTAINER}" ]]; then
    echo "Error: built koha-l10n's maintainer is ${built_maintainer}, expected ${PACKAGE_MAINTAINER}"
    exit 1
fi

echo "[3/3] Copying outputs..."
cp ../koha-l10n_*.deb ../koha-l10n_*.changes /output/
{
    echo "l10n: ${L10N_BRANCH} ${SOURCE_SHA}"
    echo "l10n_tree: $(git rev-parse "${SOURCE_SHA}^{tree}")"
    echo "l10n_version: ${built_version}"
} > /output/.l10n-manifest
ls -la /output/koha-l10n_*
INNERSCRIPT
)

# A file inside the project tree rather than $TMPDIR or stdin, for the reasons
# given in build-package.sh.
SCRIPT_FILE="${PROJECT_ROOT}/.build-l10n-container-script.sh"
trap 'rm -f "${SCRIPT_FILE}" "${OUTPUT_DIR}/.l10n-manifest"' EXIT
printf '%s\n' "${DOCKER_SCRIPT}" > "${SCRIPT_FILE}"

docker run --rm \
    -e "DEBIAN_FRONTEND=noninteractive" \
    -e "DEBUG=${DEBUG:-}" \
    -e "PACKAGE_MAINTAINER=${PACKAGE_MAINTAINER}" \
    -v "${SCRIPT_FILE}:/run-build.sh:ro" \
    -v "${L10N_REPO}:/workspace:ro" \
    -v "${OUTPUT_DIR}:/output" \
    "${BUILDER_IMAGE}" \
    bash /run-build.sh "${DEB_VERSION}" "${L10N_BRANCH}" 2>&1

# Record the l10n source in this build's manifest, replacing the lines of an
# earlier l10n build into the same directory.
MANIFEST="${OUTPUT_DIR}/build-manifest.txt"
if [[ -f "${MANIFEST}" ]]; then
    grep -v '^l10n' "${MANIFEST}" > "${MANIFEST}.new" || true
    mv "${MANIFEST}.new" "${MANIFEST}"
else
    echo "koha_version: ${KOHA_VERSION}" > "${MANIFEST}"
fi
cat "${OUTPUT_DIR}/.l10n-manifest" >> "${MANIFEST}"

echo ""
echo "=== koha-l10n build complete ==="
cat "${MANIFEST}"
