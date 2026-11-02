# shellcheck shell=bash
# The koha-builder image Phase A and the koha-l10n build run in. Pinned by
# digest: a tag can be pushed over (the builder is due to become multi-arch), a
# digest cannot. With both, Docker uses the digest and ignores the tag, which
# is only there for readers. Sourced by build-package.sh and
# build-l10n-package.sh; a new builder means a new tag and digest here.
DEFAULT_BUILDER_IMAGE="ghcr.io/lmscloudpauld/koha-builder:v1.2.1@sha256:9497139e1495a4c9bc4e8902b902e2139499187c7c075d6af7d74abb67a066a5"
