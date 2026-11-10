# Packages

What Phase A produces, and how instance hosts install it. Building and
releasing a set is in [release.md](release.md).

## Files

Phase A writes to `out/debian/`, which it empties first.

| File | Purpose |
| ---- | ------- |
| `koha-common_<version>-<revision>_all.deb` | Koha itself; what the images and instance hosts install |
| `koha-l10n_<version>-<revision>_all.deb` | Translations (PO files), only with `--with-l10n` |
| `koha-core`, `koha`, `koha-full`, `koha-deps`, `koha-perldeps` | Alternative and meta packages; not needed by the images or instance hosts |
| `koha_<version>.orig.tar.gz` | The exact source; kept privately, not uploaded (see [release.md](release.md#rebuilding-a-set)) |
| `*.buildinfo` | The package versions of the build environment, as dpkg-buildpackage records them; kept with the set, not uploaded |
| `build-manifest.txt` | Where the packages came from (see [release.md](release.md#build-manifest)) |

## Identity

Both packages name us, not community, as their source. The builds set,
in the throwaway clone only:

- `Maintainer:` `LMSCloud GmbH <info@lmscloud.de>`, overridable with
  `PACKAGE_MAINTAINER="Name <address>"`; the same name and address author
  the changelog entry.
- Changelog distribution: the Koha series (`25.11`), as in community's
  changelog.
- Changelog text: `LMSCloud build of Koha-LMSCloud <branch> @ <commit>`, the
  base commit; security branches appear only in the manifest.

The build fails if the built package carries a different maintainer.
`apt-cache show koha-common` and `/usr/share/doc/koha-common/changelog.Debian.gz`
on a host then say where a package came from.

## Translations

koha-l10n is built at the koha-common version. The fork's `debian/changelog`
stays at community's version, so the build sets ours with `dch` in a
throwaway clone; without that, apt would treat our koha-l10n as community's
and skip it. It refuses to build next to a koha-common of a different
version.

The package carries PO files only. The translated templates (de-DE) are
generated on the host by `koha-translate`, which koha-common's postinst runs
(see below).

## debhelper level

Koha's `debian/compat` says 9, but `build-koha.sh` exports `DH_COMPAT=11`,
and has since it was added; every package built with it, 22.11 and 25.11,
is level 11. Community builds at 9. The difference is in the generated
maintainer scripts only: ours also enable `koha-common.service` through
`deb-systemd-helper`, make `/etc/init.d/koha-common` non-executable on
remove and clean up the systemd state on purge. We keep 11 for continuity
with the packages built so far. A host switching from community packages to ours
gets the service re-enabled on install even if it had been disabled.

## Installing on instance hosts

Instance hosts need `koha-common` and `koha-l10n` at the same version:

```bash
DEBIAN_FRONTEND=noninteractive apt-get install -y \
    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
    ./koha-common_<version>_all.deb ./koha-l10n_<version>_all.deb
```

- koha-common depends on `koha-l10n` without a version, so an installed
  community koha-l10n satisfies it; ours only goes in when named explicitly.
  If the two are installed one at a time (e.g. with `gdebi`), install
  koha-l10n first: koha-common's postinst generates the templates from the
  koha-l10n that is installed at that moment.
- koha-common's postinst runs `koha-upgrade-schema` for every instance, then
  `koha-translate --update` for every installed language, unless
  `AUTOMATIC_TRANSLATIONS_UPDATE="no"` in `/etc/koha/koha-common.conf`; then
  run `koha-translate --update de-DE` yourself, or the instance keeps its old
  templates.
- Restart afterwards (`systemctl restart koha-common`) so Plack, the
  workers and SIP load the new code.
- The remaining dependencies come from Debian and the Koha community apt
  repository; use its versioned suite (e.g. `25.11`), not `stable`.
- Pin both packages to the exact version at priority 1000:
  `<X.Y.Z>lmscloud<N>-1` sorts below any later community release, which apt
  would otherwise install as an upgrade. Don't also `apt-mark hold` them; a
  hold makes the next `apt-get install -y` of the new `.deb`s fail.
- Conffiles (`/etc/koha/*`, `/etc/cron.*/koha-common`, ...): a file nobody
  edited takes the package's version silently; a locally edited file the
  package also changed keeps the local version, and the package's goes next
  to it as `<file>.dpkg-dist`. Nothing prompts, but nothing applies our
  change there either, so check after every update and merge by hand:
  `find /etc -name '*.dpkg-dist' -o -name '*.dpkg-old'`. This matters most
  for `plack.psgi`, the `apache-shared-*.conf` files and the `*.in`
  templates `koha-create` uses, where an old local copy can stop working
  with new code.

The KTD image (Phase B) does not use our koha-l10n: it gets community's
through koha-common's dependency. The CI image installs ours, from the same
build.
