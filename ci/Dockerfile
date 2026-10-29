# CI image: our koha-common and koha-l10n installed the way a host installs
# them, with one instance whose database is fully set up at build time.
# Starting a container only starts MariaDB and memcached, so tests can run
# within seconds.
#
# Built by tools/build-ci-image.sh, which provides the build context:
#   koha-common.deb   the packages to install, from the same build
#   koha-l10n.deb
#   koha-t.tar        Koha's t/ from the commit the package was built from

FROM debian:bookworm-slim

ARG KOHA_SUITE=25.11
ARG KOHA_DEB_VERSION
# Pinned, so every image build loads the same sample data
ARG MISC4DEV_SHA=6c05b733185872ee944e2ec4cd105c940c3f8ea4
ARG KOHA_INSTANCE=kohadev

ENV DEBIAN_FRONTEND=noninteractive \
    LANG=en_US.UTF-8 \
    LC_ALL=en_US.UTF-8

RUN apt-get update \
    && apt-get -y install --no-install-recommends \
        ca-certificates curl gnupg locales \
    && sed -i -e 's/^# *\(en_US.UTF-8\)/\1/' -e 's/^# *\(de_DE.UTF-8\)/\1/' /etc/locale.gen \
    && locale-gen \
    && rm -rf /var/lib/apt/lists/*

# Same suite as the hosts; koha-testing is left out on purpose
RUN curl -fsS https://debian.koha-community.org/koha/gpg.asc \
        | gpg --dearmor -o /etc/apt/trusted.gpg.d/koha.gpg \
    && echo "deb [signed-by=/etc/apt/trusted.gpg.d/koha.gpg] https://debian.koha-community.org/koha ${KOHA_SUITE} main" \
        > /etc/apt/sources.list.d/koha.list

# The server first, so koha-common's postinst finds /etc/mysql/debian.cnf
RUN apt-get update \
    && apt-get -y install --no-install-recommends mariadb-server \
    && rm -rf /var/lib/apt/lists/*

# As in Phase B: pin the exact version so apt cannot substitute the community
# packages, install both in one apt transaction so dependencies resolve as on
# a host (koha-common's unversioned koha-l10n dependency would otherwise pull
# community's), then assert and hold
RUN --mount=type=bind,source=koha-common.deb,target=/tmp/koha-common.deb \
    --mount=type=bind,source=koha-l10n.deb,target=/tmp/koha-l10n.deb \
    test -n "${KOHA_DEB_VERSION}" \
    && for p in koha-common koha-l10n; do \
         printf 'Package: %s\nPin: version %s\nPin-Priority: 1001\n' \
           "${p}" "${KOHA_DEB_VERSION}" > "/etc/apt/preferences.d/99-lmscloud-${p}"; \
       done \
    && apt-get update \
    && apt-get -y install --no-install-recommends /tmp/koha-l10n.deb /tmp/koha-common.deb \
    && dpkg -s koha-common | sed -n 's/^Version: //p' | grep -qx "${KOHA_DEB_VERSION}" \
    && dpkg -s koha-l10n | sed -n 's/^Version: //p' | grep -qx "${KOHA_DEB_VERSION}" \
    && apt-mark hold koha-common koha-l10n \
    && /etc/init.d/koha-common stop \
    && rm -rf /var/lib/apt/lists/* \
    || { echo "ERROR: koha-common and koha-l10n ${KOHA_DEB_VERSION} did not install cleanly (see above)" >&2; exit 1; }

# Test-only libraries that koha-common does not depend on (the test subset of
# KTD's koha-dev list), plus sudo for koha-shell
RUN apt-get update \
    && apt-get -y install --no-install-recommends \
        libtest-dbix-class-perl \
        libmoosex-attribute-env-perl \
        libtap-harness-junit-perl \
        libtest-differences-perl \
        libtext-csv-unicode-perl \
        sudo \
    && rm -rf /var/lib/apt/lists/*

RUN a2enmod rewrite headers proxy_http cgi \
    && a2dissite 000-default

RUN mkdir -p /kohadevbox/misc4dev \
    && curl -fsSL "https://gitlab.com/koha-community/koha-misc4dev/-/archive/${MISC4DEV_SHA}/koha-misc4dev-${MISC4DEV_SHA}.tar.gz" \
        | tar -xz --strip-components=1 -C /kohadevbox/misc4dev

# Koha's t/ (t::lib::TestBuilder, t::lib::Mocks) at /kohadevbox/koha, the
# Koha root tests are run from
RUN --mount=type=bind,source=koha-t.tar,target=/tmp/koha-t.tar \
    mkdir -p /kohadevbox/koha \
    && tar -xf /tmp/koha-t.tar -C /kohadevbox/koha

COPY setup-instance.sh koha-ci-start /usr/local/bin/
RUN /usr/local/bin/setup-instance.sh "${KOHA_INSTANCE}"

ENV KOHA_INSTANCE=${KOHA_INSTANCE} \
    KOHA_CONF=/etc/koha/sites/${KOHA_INSTANCE}/koha-conf.xml \
    PERL5LIB=/usr/share/koha/lib:/kohadevbox/koha \
    KOHA_TESTING=1

WORKDIR /kohadevbox/koha
ENTRYPOINT ["/usr/local/bin/koha-ci-start"]
CMD ["bash"]
