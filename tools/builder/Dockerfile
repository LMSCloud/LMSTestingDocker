# koha-builder v1.2.2, one image for linux/amd64 and linux/arm64. It starts
# from v1.1.0, the newest builder published for both platforms, and adds Node
# 20 and bookworm's security fixes. Earlier steps (disabling the stale yarn apt
# source, baking in libtest-nowarnings-perl) live in this file's git history.
FROM ghcr.io/lmscloudpauld/koha-builder:v1.1.0@sha256:89a170dce7dbe5768540c013a13d950e9c5fdada5a541d7f458865af218f57de

# The base image runs as the "builder" user. Switch to root for apt
# operations, then restore at the end.
USER root
ENV DEBIAN_FRONTEND=noninteractive

# Koha 25.11.08's yarn.lock resolves serialize-javascript@7, which requires
# Node >= 20. With Node 18 `yarn install` refuses, build-resources.PL never
# produces api/v1/swagger/swagger_bundle.json, and dpkg-buildpackage fails in
# debian/rules build. Upstream KTD 25.11 installs from node_20.x; match it.
RUN sed -i 's#/node_18\.x#/node_20.x#' /etc/apt/sources.list.d/nodesource.list \
    && grep -q node_20.x /etc/apt/sources.list.d/nodesource.list \
    && apt-get update -qq \
    && apt-get install -y -qq --no-install-recommends nodejs \
    && rm -rf /var/lib/apt/lists/* \
    && node -v | grep -q '^v20\.'

# Take bookworm's fixes, from Debian's sources only: the Koha community repo
# would also bring newer build-time Perl modules (Mojolicious and others),
# which can change what a build produces
RUN mkdir /tmp/koha-sources \
    && mv /etc/apt/sources.list.d/koha.list /tmp/koha-sources/ \
    && apt-get update -qq \
    && apt-get upgrade -y -qq \
    && mv /tmp/koha-sources/koha.list /etc/apt/sources.list.d/ \
    && rmdir /tmp/koha-sources \
    && rm -rf /var/lib/apt/lists/* \
    && node -v | grep -q '^v20\.'

USER builder
