#!/bin/bash
set -e
[[ "${DEBUG:-}" == "1" ]] && set -x

# koha-l10n inside the koha-builder container, started by build-l10n-package.sh
# Usage: build-l10n.sh DEB_VERSION L10N_BRANCH
# Environment: PACKAGE_MAINTAINER, DEBUG
# Mounts: /workspace (koha-l10n checkout, read-only), /output (package and
#         .l10n-manifest, which the host appends to build-manifest.txt)

DEB_VERSION="$1"
L10N_BRANCH="$2"

BUILD_DIR=$(mktemp -d)
echo "[1/3] Cloning branch ${L10N_BRANCH}..."
git config --global --add safe.directory /workspace
git config --global --add safe.directory /workspace/.git
git clone --quiet --shared --no-tags --branch "${L10N_BRANCH}" /workspace "${BUILD_DIR}/koha-l10n"
cd "${BUILD_DIR}/koha-l10n"
SOURCE_SHA=$(git rev-parse HEAD)
echo "    ${L10N_BRANCH} @ ${SOURCE_SHA:0:10}, debian/changelog says $(dpkg-parsechangelog -S Version)"

echo "[2/3] Setting version ${DEB_VERSION} and building..."
# Our identity, as for koha-common (see build-koha-common.sh); the distribution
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
cp ../koha-l10n_*.deb ../koha-l10n_*.changes ../koha-l10n_*.buildinfo /output/
{
    echo "l10n: ${L10N_BRANCH} ${SOURCE_SHA}"
    echo "l10n_tree: $(git rev-parse "${SOURCE_SHA}^{tree}")"
    echo "l10n_version: ${built_version}"
} > /output/.l10n-manifest
ls -la /output/koha-l10n_*
