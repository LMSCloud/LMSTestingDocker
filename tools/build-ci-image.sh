#!/bin/bash
set -euo pipefail

# Build the CI image from a Phase A output directory
# Usage: ./tools/build-ci-image.sh [--deb-dir DIR] [--platform PLATFORM]

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

# Default values
DEB_DIR="${PROJECT_ROOT}/out/debian"
# Empty: the Docker daemon's own platform, so the image runs natively where
# it is built
PLATFORM=""
REGISTRY="${LMS_REGISTRY:-ghcr.io/lmscloudpauld}"
LMSC_SYNC_REPO="${LMSC_SYNC_REPO:-}"

usage() {
    cat <<EOF
Usage: $0 [OPTIONS]

Build the CI image: the koha-common and koha-l10n .debs from a Phase A
output directory (built with --with-l10n), installed with apt, and one instance (kohadev) whose database is set up at
build time. The Koha t/ directory comes from the commit in the directory's
build-manifest.txt.

Optional:
  --deb-dir DIR             Phase A output directory (default: ${DEB_DIR})
  --platform PLATFORM       Platform to build for (default: the Docker
                            daemon's, e.g. linux/amd64)
  -h, --help                Show this help

Environment:
  LMSC_SYNC_REPO            Path to the Koha-LMSCloud repository (required)
  LMS_REGISTRY              Registry prefix for the tag (default: ${REGISTRY})

Example:
  LMSC_SYNC_REPO=~/Projects/lmsc/Koha-LMSCloud ./tools/build-ci-image.sh
EOF
}

while [[ $# -gt 0 ]]; do
    case $1 in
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

if [[ -z "${LMSC_SYNC_REPO}" || ! -d "${LMSC_SYNC_REPO}/.git" ]]; then
    echo "Error: LMSC_SYNC_REPO must point to the Koha-LMSCloud repository" >&2
    exit 1
fi

MANIFEST="${DEB_DIR}/build-manifest.txt"
if [[ ! -f "${MANIFEST}" ]]; then
    echo "Error: ${MANIFEST} not found; build the package with build-package.sh first" >&2
    exit 1
fi

KOHA_VERSION="$(sed -n 's/^koha_version: //p' "${MANIFEST}")"
BASE_SHA="$(sed -n 's/^base: [^ ]* //p' "${MANIFEST}")"
BUILT_TREE="$(sed -n 's/^built_tree: //p' "${MANIFEST}")"
DEB_VERSION="$(sed -n 's/^deb_version: //p' "${MANIFEST}")"
# Manifests from before --revision have no deb_version line; those were all -1
DEB_VERSION="${DEB_VERSION:-${KOHA_VERSION}-1}"
DEB="${DEB_DIR}/koha-common_${DEB_VERSION}_all.deb"
L10N_DEB="${DEB_DIR}/koha-l10n_${DEB_VERSION}_all.deb"

if [[ ! -f "${DEB}" ]]; then
    echo "Error: ${DEB} not found" >&2
    exit 1
fi
# Hosts get both packages; without ours, the image would get community's
# koha-l10n through koha-common's unversioned dependency
if [[ ! -f "${L10N_DEB}" ]]; then
    echo "Error: ${L10N_DEB} not found; build the package with --with-l10n" >&2
    exit 1
fi

# t/ must come from the tree the package was built from. With security
# branches the built tree is not the base commit's, so refuse rather than
# ship tests that do not match the code.
if [[ "$(git -C "${LMSC_SYNC_REPO}" rev-parse "${BASE_SHA}^{tree}")" != "${BUILT_TREE}" ]]; then
    echo "Error: the package was not built from ${BASE_SHA} as is (built_tree ${BUILT_TREE});" >&2
    echo "builds with --security-branches are not supported here" >&2
    exit 1
fi

# Same tags as the KTD images, plus a commit-pinned alias of the first
source "${SCRIPT_DIR}/lib/image-tags.sh"
image_tags_out="$(image_tags "${DEB_VERSION}")" || exit 1
tag_args=()
while IFS= read -r tag; do
    tag_args+=(-t "${REGISTRY}/lmscloud-koha-ci:${tag}")
done <<< "${image_tags_out}"
IMAGE="${REGISTRY}/lmscloud-koha-ci:${image_tags_out%%$'\n'*}"
IMAGE_SHA_TAG="${IMAGE}-${BASE_SHA:0:7}"

CONTEXT="${PROJECT_ROOT}/.cache/ci-context"
rm -rf "${CONTEXT}"
mkdir -p "${CONTEXT}"
trap 'rm -rf "${CONTEXT}"' EXIT

cp "${PROJECT_ROOT}"/ci/Dockerfile "${PROJECT_ROOT}"/ci/setup-instance.sh "${PROJECT_ROOT}"/ci/koha-ci-start "${CONTEXT}/"
chmod +x "${CONTEXT}/setup-instance.sh" "${CONTEXT}/koha-ci-start"
cp "${DEB}" "${CONTEXT}/koha-common.deb"
cp "${L10N_DEB}" "${CONTEXT}/koha-l10n.deb"
git -C "${LMSC_SYNC_REPO}" archive --format=tar -o "${CONTEXT}/koha-t.tar" "${BASE_SHA}" t

echo "=== Building CI image ==="
echo "Package:  ${DEB_VERSION}"
echo "Source:   ${BASE_SHA}"
echo "Platform: ${PLATFORM}"
echo "Image:    ${IMAGE} (${IMAGE_SHA_TAG})"
echo ""

docker buildx build \
    --load \
    --platform "${PLATFORM}" \
    --build-arg "KOHA_DEB_VERSION=${DEB_VERSION}" \
    --label "org.opencontainers.image.revision=${BASE_SHA}" \
    --label "org.opencontainers.image.version=${DEB_VERSION}" \
    "${tag_args[@]}" \
    -t "${IMAGE_SHA_TAG}" \
    "${CONTEXT}"

echo ""
echo "=== CI image built: ${IMAGE} ==="
