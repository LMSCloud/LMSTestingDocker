# shellcheck shell=bash
# The koha-builder image Phase A and the koha-l10n build run in. Pinned by
# digest: a tag can be pushed over, a digest cannot. With both, Docker uses the
# digest and ignores the tag, which is only there for readers. The digest names
# the multi-platform index, so the same pin serves amd64 and arm64 hosts.
# Sourced by build-package.sh and build-l10n-package.sh; a new builder means a
# new tag and digest here.
DEFAULT_BUILDER_IMAGE="ghcr.io/lmscloudpauld/koha-builder:v1.2.2@sha256:092b940fdcdc257884b639afa11210201721f12c5485778d18af10ef825c74de"
