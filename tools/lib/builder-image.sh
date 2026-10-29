# shellcheck shell=bash
# The koha-builder image Phase A and the koha-l10n build run in. Pinned by
# digest: a tag can be pushed over (v1.2.0 is due to become multi-arch), a
# digest cannot. With both, Docker uses the digest and ignores the tag, which
# is only there for readers. Sourced by build-package.sh and
# build-l10n-package.sh; a new builder means a new tag and digest here.
DEFAULT_BUILDER_IMAGE="ghcr.io/lmscloudpauld/koha-builder:v1.2.0@sha256:4494146e39b56c56286feba685a3bd1463717b1b97424a12648cd5827f386d98"
