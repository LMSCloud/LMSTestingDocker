#!/bin/bash

# Dependency check inside a CI image, started by test-modules.sh after
# koha-ci-start has started MariaDB and memcached: some modules query the
# database on load. The same exclusions as Koha's t/00-load.t, which stops at
# the first failure and so cannot list them all
# Usage: check-modules.sh

cd /usr/share/koha/lib || exit 1
check() {
    local m=${1%.pm} out missing
    m=${m//\//::}
    if ! out=$(timeout 60 perl -e "require ${m}" 2>&1); then
        missing=$(printf "%s\n" "${out}" | sed -n "s/^Can't locate \([^ ]*\)\.pm in @INC.*/\1/p" | head -1 | sed "s|/|::|g")
        echo "  FAIL  ${m}${missing:+: needs ${missing}}"
    fi
}
export -f check
find C4 Koha -name "*.pm" | grep -v -e Auth_with_ldap -e SIPServer | sort > /tmp/modules
total=$(wc -l < /tmp/modules)
xargs -P "$(nproc)" -I{} bash -c "check {}" < /tmp/modules | sort > /tmp/failures
cat /tmp/failures
failed=$(wc -l < /tmp/failures)
echo ""
if [[ ${failed} -eq 0 ]]; then
    echo "=== Dependency check PASSED: ${total} modules load ==="
else
    echo "=== Dependency check FAILED: ${failed} of ${total} modules do not load ==="
    exit 1
fi
