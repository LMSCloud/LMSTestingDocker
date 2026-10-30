#!/bin/bash
set -uo pipefail

# Upgrade test inside a CI image, started by test-upgrade.sh after
# koha-ci-start has started MariaDB and memcached
# Usage: upgrade-test.sh COMMON_DEB L10N_DEB
# Environment: KOHA_INSTANCE (set by the CI image)
# Mounts: /debs (the new packages, read-only)

INSTANCE="${KOHA_INSTANCE}"
COMMON_DEB="$1"
L10N_DEB="$2"
CONFFILE=/etc/cron.daily/koha-common
failures=()

check() {
    local what="$1"; shift
    if "$@"; then
        echo "  ok    ${what}"
    else
        echo "  FAIL  ${what}"
        failures+=("${what}")
    fi
}

db_version() {
    koha-mysql "${INSTANCE}" -N -e 'SELECT value FROM systempreferences WHERE variable="Version"'
}

new_common=$(dpkg-deb -f "${COMMON_DEB}" Version)
new_l10n=$(dpkg-deb -f "${L10N_DEB}" Version)

echo "[1/5] Before"
echo "  koha-common $(dpkg-query -W -f='${Version}' koha-common)"
echo "  koha-l10n   $(dpkg-query -W -f='${Version}' koha-l10n)"
before_db=$(db_version)
echo "  database    ${before_db}"

# A host's admin may have edited a conffile that the new package also
# changes; dpkg must not stop to ask. The admin's edit is real; the package's
# change is faked by altering the checksum dpkg recorded for the installed
# file, since the new package usually ships the same content. dpkg then sees
# both sides changed, which is the case that prompts.
echo "# local edit (upgrade test)" >> "${CONFFILE}"
sed -i "s|^ ${CONFFILE} [0-9a-f]\{32\}$| ${CONFFILE} 00000000000000000000000000000000|" /var/lib/dpkg/status
grep -q "^ ${CONFFILE} 0\{32\}$" /var/lib/dpkg/status \
    || { echo "  FAIL  could not fake a package change to ${CONFFILE}"; exit 1; }
find /etc -name '*.dpkg-*' | sort > /tmp/dpkg-files.before

echo "[2/5] Installing as on a host"
# The CI image pins and holds its own versions (older images: koha-common
# only); a host pins the exact new versions of both packages at priority 1000
# and holds nothing
rm -f /etc/apt/preferences.d/99-lmscloud-koha-common /etc/apt/preferences.d/99-lmscloud-koha-l10n
apt-mark unhold koha-common koha-l10n >/dev/null
printf 'Package: koha-common\nPin: version %s\nPin-Priority: 1000\n' "${new_common}" > /etc/apt/preferences.d/koha-common
printf 'Package: koha-l10n\nPin: version %s\nPin-Priority: 1000\n' "${new_l10n}" > /etc/apt/preferences.d/koha-l10n

apt-get update -qq
# One transaction for both packages; conffiles: keep local edits, take the
# package's version only where the admin changed nothing
if DEBIAN_FRONTEND=noninteractive apt-get install -y -q \
        -o Dpkg::Options::=--force-confdef \
        -o Dpkg::Options::=--force-confold \
        "${L10N_DEB}" "${COMMON_DEB}" < /dev/null > /tmp/apt-install.log 2>&1; then
    install_ok=yes
else
    install_ok=""
    tail -30 /tmp/apt-install.log
fi
check "apt-get install exits 0" test -n "${install_ok}"
check "koha-common is ${new_common}" test "$(dpkg-query -W -f='${Version}' koha-common)" = "${new_common}"
check "koha-l10n is ${new_l10n}" test "$(dpkg-query -W -f='${Version}' koha-l10n)" = "${new_l10n}"
check "dpkg --audit reports nothing" test -z "$(dpkg --audit)"
check "local conffile edit kept" grep -q '^# local edit (upgrade test)$' "${CONFFILE}"
check "package's version saved as ${CONFFILE}.dpkg-dist" test -e "${CONFFILE}.dpkg-dist"
# What a host's admin has to look at after an update: conffiles where their
# edit was kept over a changed package version (.dpkg-dist), or replaced
# (.dpkg-old)
find /etc -name '*.dpkg-*' | sort | comm -13 /tmp/dpkg-files.before - | while read -r f; do
    echo "  note  new ${f}"
done

echo "[3/5] Schema upgrade"
if koha-upgrade-schema "${INSTANCE}" > /tmp/upgrade-schema.log 2>&1; then
    schema_ok=yes
else
    schema_ok=""
fi
grep -iE 'error|fail|warn' /tmp/upgrade-schema.log | head -20
check "koha-upgrade-schema exits 0" test -n "${schema_ok}"
after_db=$(db_version)
echo "  database    ${before_db} -> ${after_db}"
# The database version must reach what the new code expects, or every
# request redirects to the web installer
code_version=$(perl -MKoha -MKoha::Installer -e 'print Koha::Installer::TransformToNum(Koha::version())')
check "database at code version ${code_version}" test "${after_db}" = "${code_version}"

echo "[4/5] Starting the instance under Plack"
koha-plack --enable "${INSTANCE}" >/dev/null 2>&1 || true
koha-plack --start "${INSTANCE}" >/dev/null 2>&1
koha-worker --start "${INSTANCE}" >/dev/null 2>&1 || true
service apache2 start >/dev/null 2>&1

opac_host="${INSTANCE}.lmscloud.net"
staff_host="${INSTANCE}-lms.lmscloud.net"
http_code() {
    curl -s -o /dev/null -w '%{http_code}' --max-time 20 "$@"
}
# Plack workers take a few seconds to load Koha
for _ in $(seq 1 30); do
    [[ "$(http_code -H "Host: ${opac_host}" http://localhost/)" == "200" ]] && break
    sleep 2
done

echo "[5/5] Smoke checks"
check "OPAC answers 200" test "$(http_code -H "Host: ${opac_host}" http://localhost/cgi-bin/koha/opac-main.pl)" = "200"
check "staff login page answers 200" test "$(http_code -H "Host: ${staff_host}" http://localhost/cgi-bin/koha/mainpage.pl)" = "200"
check "REST API answers 200 with basic auth" test "$(http_code -u koha:koha -H "Host: ${staff_host}" 'http://localhost/api/v1/patrons?_per_page=1')" = "200"
check "Plack error log has no errors" bash -c "! grep -qiE '\\b(error|died)\\b' /var/log/koha/${INSTANCE}/plack-error.log 2>/dev/null"

echo ""
if [[ ${#failures[@]} -eq 0 ]]; then
    echo "=== Upgrade test PASSED ==="
else
    echo "=== Upgrade test FAILED: ${#failures[@]} check(s) ==="
    printf '  - %s\n' "${failures[@]}"
    echo "Logs: /tmp/apt-install.log, /tmp/upgrade-schema.log, /var/log/koha/${INSTANCE}/"
    exit 1
fi
