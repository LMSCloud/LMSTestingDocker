# koha-builder v1.2.1, layered on the published v1.2.0. Each version builds on
# the previous published image, so rebuilding needs registry access to nothing
# but the immediate parent; the steps earlier versions added (disabling the
# stale yarn apt source, baking in libtest-nowarnings-perl, Node 20) live in
# this file's git history.
FROM ghcr.io/lmscloudpauld/koha-builder:v1.2.0@sha256:4494146e39b56c56286feba685a3bd1463717b1b97424a12648cd5827f386d98

# The base image runs as the "builder" user. Switch to root for apt
# operations, then restore at the end.
USER root
ENV DEBIAN_FRONTEND=noninteractive

# No version since v1.0.0 upgraded the Debian packages it started from. Take
# bookworm's fixes, from Debian's sources only: the Koha community repo would
# also bring newer build-time Perl modules (Mojolicious and others), which
# can change what a build produces
RUN mkdir /tmp/koha-sources \
    && mv /etc/apt/sources.list.d/koha.list /tmp/koha-sources/ \
    && apt-get update -qq \
    && apt-get upgrade -y -qq \
    && mv /tmp/koha-sources/koha.list /etc/apt/sources.list.d/ \
    && rmdir /tmp/koha-sources \
    && rm -rf /var/lib/apt/lists/* \
    && node -v | grep -q '^v20\.'

USER builder
