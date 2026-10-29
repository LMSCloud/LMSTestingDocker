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
  --security-branches LIST  Cherry-pick held-back security/fix/* branches onto
                            the build base: 'all', or a comma-separated list of
                            names (the 'security/fix/' prefix is optional).
                            Applied in name order; any conflict aborts the build.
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

# The script that runs inside the builder container. Written as a heredoc
# so we can keep the entire build pipeline in one file; ${PROJECT_ROOT}-side
# variables are passed as positional args, not substituted at heredoc time.
DOCKER_SCRIPT=$(cat <<'INNERSCRIPT'
#!/bin/bash
set -e
[[ "${DEBUG:-}" == "1" ]] && set -x

KOHA_VERSION="$1"
KOHA_BRANCH="$2"
SECURITY_BRANCHES="$3"
DEB_REVISION="$4"

echo "=========================================="
echo "Building version: ${KOHA_VERSION}"
echo "From branch: ${KOHA_BRANCH}"
echo "=========================================="

# Use /tmp for writable workspace (works with any user)
BUILD_DIR=$(mktemp -d)
echo "[1/6] Created build directory: ${BUILD_DIR}"

# Materialise the requested branch as a fresh clone that shares the host
# repo's object store (--shared: alternates into /workspace/.git, nothing is
# copied). Only the committed tree gets checked out, so this is a few hundred
# MB instead of the full working copy with .git, node_modules and yarn/cypress
# output (15 GB+, which overflowed the Docker VM's disk). It also means
# tracked-but-uncommitted edits in the host checkout cannot leak into a .deb
# that claims to be a specific commit. The bind mount must stay in place for
# the whole build: the alternates file points at it.
echo "[2/6] Cloning branch ${KOHA_BRANCH} into build directory..."
git config --global --add safe.directory /workspace
git clone --quiet --shared --no-tags --branch "${KOHA_BRANCH}" /workspace ${BUILD_DIR}/workspace
cd ${BUILD_DIR}/workspace
echo "    Checked out $(du -sh . | cut -f1)"

# Create the /tmp/koha-common symlink that build-koha.sh expects
echo "    Creating expected directory structure..."
ln -s ${BUILD_DIR}/workspace /tmp/koha-common

BASE_SHA=$(git rev-parse HEAD)
{
    echo "koha_version: ${KOHA_VERSION}"
    echo "deb_version: ${KOHA_VERSION}-${DEB_REVISION}"
    echo "base: ${KOHA_BRANCH} ${BASE_SHA}"
} > /tmp/build-manifest.txt

# Opt-in: held-back security fixes live only as local security/fix/* branches
# in the host checkout, which the clone sees as origin/security/fix/*. Their
# commits (BASE..branch) are cherry-picked onto the base in name order, so
# the build is reproducible from the manifest. All or nothing: a conflict, or
# a fix already contained in the base, fails the whole build rather than
# producing a package with a partial set. The picks exist only in this
# throwaway clone; it has no push access, and /workspace is mounted read-only.
if [[ -n "${SECURITY_BRANCHES}" ]]; then
    echo "    Including security branches (${SECURITY_BRANCHES})..."
    if [[ "${SECURITY_BRANCHES}" == "all" ]]; then
        mapfile -t sec_refs < <(git for-each-ref --format='%(refname:short)' 'refs/remotes/origin/security/fix/')
        if [[ ${#sec_refs[@]} -eq 0 ]]; then
            echo "Error: no security/fix/* branches in the source repo"
            exit 1
        fi
    else
        sec_refs=()
        IFS=',' read -ra sec_names <<< "${SECURITY_BRANCHES}"
        for name in "${sec_names[@]}"; do
            name="${name// /}"
            [[ -z "${name}" ]] && continue
            ref="origin/security/fix/${name#security/fix/}"
            if ! git rev-parse --verify --quiet "${ref}^{commit}" >/dev/null; then
                echo "Error: no branch security/fix/${name#security/fix/} in the source repo"
                exit 1
            fi
            sec_refs+=("${ref}")
        done
        mapfile -t sec_refs < <(printf '%s\n' "${sec_refs[@]}" | sort -u)
    fi
    for ref in "${sec_refs[@]}"; do
        branch="${ref#origin/}"
        # The branches sit on master; BASE..branch is only the fix if the
        # base already contains the master commit the branch was cut from.
        fork_point=$(git merge-base origin/master "${ref}")
        if ! git merge-base --is-ancestor "${fork_point}" "${BASE_SHA}"; then
            echo "Error: ${branch} sits on master @ ${fork_point:0:11}, which ${KOHA_BRANCH} does not contain;"
            echo "       build from master or rebase the branch. Nothing was built."
            exit 1
        fi
        mapfile -t picks < <(git rev-list --reverse --no-merges "${BASE_SHA}..${ref}")
        if [[ ${#picks[@]} -eq 0 ]]; then
            echo "Error: ${branch} has no commits beyond the base; drop it from the list"
            exit 1
        fi
        echo "    ${branch}: ${#picks[@]} commit(s)"
        if ! git -c user.name="Phase A build" -c user.email="build@localhost" \
                cherry-pick --allow-empty-message "${picks[@]}"; then
            git cherry-pick --abort || true
            echo "Error: ${branch} does not apply cleanly to ${KOHA_BRANCH} @ ${BASE_SHA:0:11};"
            echo "       rebase it onto the base and rerun. Nothing was built."
            exit 1
        fi
        echo "security: ${branch} $(git rev-parse "${ref}") (${#picks[@]} commit(s))" >> /tmp/build-manifest.txt
    done
fi
echo "built_tree: $(git rev-parse HEAD^{tree})" >> /tmp/build-manifest.txt

echo "[3/6] Building commit: $(git rev-parse --short HEAD) on $(git branch --show-current)"

# Apply the Koha-source patch: forces binary-only dpkg-buildpackage
# (drops the source package build) and takes the Debian revision from
# DEB_REVISION instead of a fixed -1, and the changelog's author name,
# distribution and text from BUILD_NAME, DEB_DISTRIBUTION and CHANGELOG_TEXT. A real patch file (not sed) so
# upstream drift fails loudly.
echo "    Applying Koha-source patch..."
patch -p1 --no-backup-if-mismatch < /patches/phase-a-koha-source.patch

# Our packages carry our identity rather than community's maintainer and the
# builder container's hostname. Set in the throwaway clone; nothing is
# committed to debian/control
if [[ "$(grep -c '^Maintainer: ' debian/control)" != "1" ]]; then
    echo "Error: expected one Maintainer field in debian/control"
    exit 1
fi
sed -i "s|^Maintainer: .*|Maintainer: ${PACKAGE_MAINTAINER}|" debian/control
export BUILD_NAME="${PACKAGE_MAINTAINER% <*}"
BUILD_EMAIL="${PACKAGE_MAINTAINER##*<}"
export BUILD_EMAIL="${BUILD_EMAIL%>}"
# The Koha series, as in community's changelog (25.11.09lmscloud1 -> 25.11)
export DEB_DISTRIBUTION="${KOHA_VERSION%.*}"
# The base commit only; the manifest records any security branches
export CHANGELOG_TEXT="LMSCloud build of Koha-LMSCloud ${KOHA_BRANCH} @ ${BASE_SHA:0:10}"

# Run build
echo "[4/6] Starting package build (this may take several minutes)..."
export KOHA_VERSION="${KOHA_VERSION}"
export DEB_REVISION="${DEB_REVISION}"
if [[ -f .github/scripts/build-koha.sh ]]; then
    bash .github/scripts/build-koha.sh 2>&1
else
    echo "Error: .github/scripts/build-koha.sh not found"
    exit 1
fi

# build-koha.sh places artifacts in /tmp/debian.
echo "[5/6] Build complete. Copying outputs from /tmp/debian to /output/..."
if [[ ! -d /tmp/debian ]]; then
    echo "Error: /tmp/debian not found — build-koha.sh did not produce artifacts"
    exit 1
fi
ls -la /tmp/debian/

# The patch is what carries the revision into build-koha.sh; check it took,
# and that the identity set above reached the package
built_version=$(dpkg-deb -f /tmp/debian/koha-common_*_all.deb Version)
if [[ "${built_version}" != "${KOHA_VERSION}-${DEB_REVISION}" ]]; then
    echo "Error: built koha-common is ${built_version}, expected ${KOHA_VERSION}-${DEB_REVISION}"
    exit 1
fi
built_maintainer=$(dpkg-deb -f /tmp/debian/koha-common_*_all.deb Maintainer)
if [[ "${built_maintainer}" != "${PACKAGE_MAINTAINER}" ]]; then
    echo "Error: built koha-common's maintainer is ${built_maintainer}, expected ${PACKAGE_MAINTAINER}"
    exit 1
fi

shopt -s nullglob
artifacts=(/tmp/debian/*.deb /tmp/debian/*.changes /tmp/debian/*.tar.gz /tmp/debian/*.dsc)
shopt -u nullglob
if [[ ${#artifacts[@]} -eq 0 ]]; then
    echo "Error: no build artifacts found in /tmp/debian"
    exit 1
fi
cp "${artifacts[@]}" /tmp/build-manifest.txt /output/
echo "    Copied ${#artifacts[@]} artifact(s)"

echo "[6/6] Final output contents:"
ls -la /output/
echo "=========================================="
echo "Build complete"
echo "=========================================="
INNERSCRIPT
)

# Write the script to a file inside the project tree and mount it into the
# container. Piping via stdin (bash -s) is unsafe: child processes like
# dpkg-buildpackage/apt-get can consume remaining script lines from stdin,
# silently truncating execution after build-koha.sh returns. We avoid
# $TMPDIR because on macOS it resolves under /var/folders/... which Docker
# Desktop does not share by default — a bind-mount with a missing source
# silently becomes a directory on the target.
SCRIPT_FILE="${PROJECT_ROOT}/.build-container-script.sh"
trap 'rm -f "${SCRIPT_FILE}"' EXIT
printf '%s\n' "${DOCKER_SCRIPT}" > "${SCRIPT_FILE}"

echo "Starting build container (output may take a moment to appear)..."
docker run --rm \
    -e "PYTHONUNBUFFERED=1" \
    -e "DEBIAN_FRONTEND=noninteractive" \
    -e "DEBUG=${DEBUG:-}" \
    -e "PACKAGE_MAINTAINER=${PACKAGE_MAINTAINER}" \
    -v "${SCRIPT_FILE}:/run-build.sh:ro" \
    -v "${SCRIPT_DIR}/patches:/patches:ro" \
    -v "${LMSC_SYNC_REPO}:/workspace:ro" \
    -v "${OUTPUT_DIR}:/output" \
    "${BUILDER_IMAGE}" \
    bash /run-build.sh "${KOHA_VERSION}" "${KOHA_BRANCH}" "${SECURITY_BRANCHES}" "${REVISION}" 2>&1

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
