# shellcheck shell=bash
# Image tags for a koha-common Debian version, one per line, most specific
# first. Sourced by build-ktd-image.sh and build-ci-image.sh.
#
#   25.11.10lmscloud1-1  ->  25.11.10-lmscloud1, 25.11.10 (rolling)
#   25.11.10lmscloud1-2  ->  25.11.10-lmscloud1-2, 25.11.10
#   25.11.09lmscloud-1   ->  25.11.09 (versions before the release counter)
#
# Docker tags allow [A-Za-z0-9_.-] only, so versions with + or ~ are refused.
image_tags() {
    local deb_version="$1"
    local upstream="${deb_version%-*}" revision="${deb_version##*-}"
    local rev_suffix=""
    [[ "${revision}" != "1" ]] && rev_suffix="-${revision}"

    if [[ "${deb_version}" != *-* || ! "${deb_version}" =~ ^[A-Za-z0-9_.-]+$ ]]; then
        echo "Error: cannot derive image tags from version '${deb_version}'" >&2
        return 1
    fi

    if [[ "${upstream}" =~ ^(.+)lmscloud([0-9]+)$ ]]; then
        echo "${BASH_REMATCH[1]}-lmscloud${BASH_REMATCH[2]}${rev_suffix}"
        echo "${BASH_REMATCH[1]}"
    elif [[ "${upstream}" =~ ^(.+)lmscloud$ ]]; then
        echo "${BASH_REMATCH[1]}${rev_suffix}"
    else
        echo "Error: version '${deb_version}' has no lmscloud suffix" >&2
        return 1
    fi
}
