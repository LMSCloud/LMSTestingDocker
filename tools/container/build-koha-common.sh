#!/bin/bash
set -e
[[ "${DEBUG:-}" == "1" ]] && set -x

# Phase A inside the koha-builder container, started by build-package.sh
# Usage: build-koha-common.sh KOHA_VERSION KOHA_BRANCH SECURITY_BRANCHES DEB_REVISION
# Environment: PACKAGE_MAINTAINER, DEBUG
# Mounts: /workspace (Koha-LMSCloud checkout, read-only), /patches (read-only),
#         /output (packages and build-manifest.txt)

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
# The checkout may belong to another user than the one running the build; a
# local clone checks the repository at /workspace/.git
git config --global --add safe.directory /workspace
git config --global --add safe.directory /workspace/.git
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

# Opt-in: branches of the host checkout (the clone sees them as origin/*),
# given by name or git for-each-ref pattern. Their commits (BASE..branch) are
# cherry-picked onto the base in name order, so the build is reproducible
# from the manifest. All or nothing: a name or pattern that matches no
# branch, a branch cut from a commit the base lacks, a conflict, or a fix
# already contained in the base fails the whole build rather than producing a package with a partial set. The picks exist
# only in this throwaway clone; it has no push access, and /workspace is
# mounted read-only.
if [[ -n "${SECURITY_BRANCHES}" ]]; then
    echo "    Including security branches (${SECURITY_BRANCHES})..."
    sec_refs=()
    IFS=',' read -ra sec_names <<< "${SECURITY_BRANCHES}"
    for name in "${sec_names[@]}"; do
        name="${name// /}"
        [[ -z "${name}" ]] && continue
        if [[ "${name}" == *[\*?[]* ]]; then
            mapfile -t matched < <(git for-each-ref --format='%(refname:short)' "refs/remotes/origin/${name}")
        elif git rev-parse --verify --quiet "refs/remotes/origin/${name}^{commit}" >/dev/null; then
            matched=("origin/${name}")
        else
            matched=()
        fi
        if [[ ${#matched[@]} -eq 0 ]]; then
            echo "Error: no branch matches '${name}' in the source repo"
            exit 1
        fi
        sec_refs+=("${matched[@]}")
    done
    mapfile -t sec_refs < <(printf '%s\n' "${sec_refs[@]}" | sort -u)
    for ref in "${sec_refs[@]}"; do
        branch="${ref#origin/}"
        mapfile -t picks < <(git rev-list --reverse --no-merges "${BASE_SHA}..${ref}")
        # BASE..branch is only the fix if none of it is on another branch: a
        # branch cut from a commit the base does not contain carries the
        # commits in between, and those are on the branch it was cut from.
        mapfile -t other_refs < <(git for-each-ref --format='%(refname)' refs/remotes/origin \
            | grep -Fvx -e refs/remotes/origin/HEAD -e "refs/remotes/${ref}")
        for pick in "${picks[@]}"; do
            on=$(git for-each-ref --contains "${pick}" --format='%(refname:lstrip=3)' "${other_refs[@]}" | head -n 1)
            if [[ -n "${on}" ]]; then
                echo "Error: ${branch} carries ${pick:0:11}, which is also on ${on} but not in the base;"
                echo "       rebase the branch onto the base. Nothing was built."
                exit 1
            fi
        done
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
echo "built_tree: $(git rev-parse "HEAD^{tree}")" >> /tmp/build-manifest.txt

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

# Koha's build is serial only because build-koha.sh says so: with make in
# parallel, the Perl part of the build looks for api/v1/swagger/swagger_bundle.json
# before the JS part has generated it, and the build fails
if ! grep -q '^export DEB_BUILD_OPTIONS="nocheck parallel=1"$' .github/scripts/build-koha.sh; then
    echo "Error: .github/scripts/build-koha.sh no longer builds with parallel=1"
    exit 1
fi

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

# build-koha.sh leaves the .buildinfo (the package versions of the build
# environment) where dpkg-buildpackage wrote it, next to the clone
shopt -s nullglob
artifacts=(/tmp/debian/*.deb /tmp/debian/*.changes /tmp/debian/*.tar.gz /tmp/debian/*.dsc
           "${BUILD_DIR}"/*.buildinfo)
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
