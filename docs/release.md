# Releasing a set

A set is one `koha-common` and one `koha-l10n` at the same version, built in
one run. This page walks through a release step by step. What is in the
packages and how hosts install them is in [packages.md](packages.md).

## Requirements

- Docker with buildx (for multi-arch and `--push`)
- `LMSC_SYNC_REPO`: a local Koha-LMSCloud checkout that has
  `.github/scripts/build-koha.sh`
- `L10N_REPO`: a local checkout of LMSCloud's koha-l10n fork (for
  `--with-l10n`)

## Versions

Every build that leaves this machine gets its own version, following the
Debian convention for derived packages (the counter starts at 1; the revision
means packaging-only changes):

| Change | `--koha-version` | `--revision` | Package version |
| ------ | ---------------- | ------------ | --------------- |
| First LMSCloud release on 25.11.10 | `25.11.10lmscloud1` | 1 (default) | `25.11.10lmscloud1-1` |
| New Koha-LMSCloud commits, same upstream version | `25.11.10lmscloud2` | 1 | `25.11.10lmscloud2-1` |
| Same commit, packaging-only rebuild | `25.11.10lmscloud1` | 2 | `25.11.10lmscloud1-2` |

Hosts pin the exact version, so two different builds under one version are
indistinguishable to them. A published version is never reused; new
content gets the next counter.
Versions up to 25.11.09 have no counter (`25.11.09lmscloud-1`);
`lmscloud1` sorts above them. Docker tags allow neither `+` nor `~`, so
neither appears in our versions.

## 1. Build the packages

```bash
./tools/build-package.sh --koha-version 25.11.10lmscloudN --koha-branch master --with-l10n
```

- Phase A builds only what is committed on `--koha-branch`; uncommitted edits
  in the checkout are left out. The checkout is cloned, not pushed, so local
  commits are enough.
- `--with-l10n` builds koha-l10n at the same version, from `L10N_REPO`. The
  same can be done afterwards with `tools/build-l10n-package.sh --koha-version
  <X.Y.Z>lmscloud<N>` (with the same `--revision`).
- The output goes to `out/debian/`, which the build empties first.
- `DEBUG=1` turns on bash tracing inside the build container.

To build on a Debian machine with pbuilder instead, see
[pbuilder.md](pbuilder.md).

`tools/build-image.sh --with-l10n` runs the same Phase A and then builds the
KTD image (Phase B); `--skip-phase-a` reuses the packages already in
`out/debian/` (their version must match `--koha-version`).

## 2. Build the CI image

```bash
./tools/build-ci-image.sh
```

It installs both packages from `out/debian/` with apt on plain Debian with the
community repository, the way a new host gets them, and sets up one instance
(`kohadev`) at build time. The Koha `t/` directory comes from the set's
`orig.tar.gz`, so a kept set can be rebuilt as a CI image with `--deb-dir`
and no checkout. It needs a `--with-l10n` build.

Tags: `lmscloud-koha-ci:25.11.10-lmscloudN`, `…-<short commit>`, and the
rolling `25.11.10`, which it moves locally (see [images.md](images.md#tags)).

## 3. Check the set

### Dependency check

Phase A never checks dependencies (`-d`, and the builder lacks most of
them), and installing checks only what `debian/control` declares. A module
the code uses but `control` lacks installs fine and fails at runtime, on a
fresh host only: existing hosts often have it from earlier. The CI image has
only koha-common's declared dependencies plus a few test libraries, so
`tools/test-modules.sh` loads every `C4::` and `Koha::` module in it and
lists those that fail, with the module they could not find:

```bash
./tools/test-modules.sh --image ghcr.io/lmscloudpauld/lmscloud-koha-ci:25.11.10-lmscloudN
```

It takes about 3 minutes. Scripts are not loaded, since loading runs them.

### Upgrade test

Image builds and the CI image only prove a clean install; hosts upgrade.
`tools/test-upgrade.sh` starts the CI image of the previous release, which
is a host with a set-up instance, and installs the packages in `--deb-dir`
over it:

```bash
./tools/test-upgrade.sh --from ghcr.io/lmscloudpauld/lmscloud-koha-ci:25.11.10-lmscloud<N-1>
```

It installs both packages in one `apt-get install`, pinned to their exact
versions, with `--force-confdef --force-confold` so a locally edited conffile
is kept rather than prompted for. To check that, it edits
`/etc/cron.daily/koha-common` and makes dpkg believe the package changed it
too (the prompting case), then expects the local version kept and the
package's as `.dpkg-dist`; it lists every new `.dpkg-*` file. Then it runs
`koha-upgrade-schema`, checks that the database reached the code's version,
starts the instance under Plack and checks that the OPAC, the staff
interface and the REST API answer. It needs both `.deb`s and a newer version
than the image has.

### Before publishing

A set is published only after, in this order:

1. `build-ci-image.sh` from the set;
2. `test-modules.sh` against that image;
3. `test-upgrade.sh` from the previous release's CI image.

Checks specific to a release (a fixed template, a file hash) run the same way
as the upgrade test: install the set over the previous CI image and look.

## 4. Keep the set

The next build empties `out/debian/`, so copy the set somewhere else before
it, and note the sha256 sums of the two packages:

```bash
sha256sum out/debian/koha-{common,l10n}_*_all.deb
```

Keep every set, so each version stays traceable to what it contained.

## 5. Publish

- Upload `koha-common_<version>_all.deb` and `koha-l10n_<version>_all.deb`
  with their sha256 sums, so a download can be verified. The other
  packages in `out/debian/` are not needed (see
  [packages.md](packages.md#files)).
- Push the CI image tags, so the next release's upgrade test can start from
  this one:

  ```bash
  docker push ghcr.io/lmscloudpauld/lmscloud-koha-ci:25.11.10-lmscloudN
  docker push ghcr.io/lmscloudpauld/lmscloud-koha-ci:25.11.10-lmscloudN-<short commit>
  docker push ghcr.io/lmscloudpauld/lmscloud-koha-ci:25.11.10
  ```

## Build manifest

```
koha_version: 25.11.09lmscloud
deb_version: 25.11.09lmscloud-1
base: master d14828a299a481aaaae7b45d3b0199c157b7c880
built_tree: 1972a6bb9784e2feaf66cdcd447ef8655a3d95c6
packaging: d0d2ff93713ea03630df83d54dde843a2deca080
builder: ghcr.io/lmscloudpauld/koha-builder@sha256:4494146e39b56c56286feba685a3bd1463717b1b97424a12648cd5827f386d98
l10n: 25.11 6db2b133144511c17fd098eba9317ef8589eee71
l10n_tree: facd38d62a74472eae6bdfef041742999365ce98
l10n_version: 25.11.09lmscloud-1
```

- `base` is the branch and commit Phase A built from, and `built_tree` the
  tree that actually went into the package, after any security branches.
  Without them it equals `git rev-parse <base>^{tree}`.
- The `l10n` lines appear with `--with-l10n`. `l10n_tree` identifies the
  translations even when the same content is pushed under a different
  commit, as with the fork's parentless snapshots.
- `packaging` is the commit of this repo that ran the build (marked if
  `tools/` had uncommitted changes), `builder` the exact builder image. The
  builder is pinned by digest in `tools/lib/builder-image.sh`, so a tag
  pushed over cannot change a build; `LMS_BUILDER_IMAGE` overrides it.

Keep the manifest next to the packages wherever they go.

## Rebuilding a set

Builds are binary-only (`dpkg-buildpackage -b`), so there is no `.dsc`
source package; the manifest takes its place. To rebuild a set, check out
`packaging` here, put a branch at `base` in Koha-LMSCloud (with the same
security branches at the commits in the `security:` lines, if any) and at
`l10n` in koha-l10n, and run `build-package.sh` with the `koha_version`, the
revision from `deb_version` and `LMS_BUILDER_IMAGE` set to `builder`. Check
the result against `built_tree` and `l10n_tree`. The packages carry the same
content but are not byte-identical (the changelog date differs).

`koha_<version>.orig.tar.gz` is `git archive` of the built tree: the exact
source, including any security branches. Keep it with the set, not with
the published packages: hosts don't need it.

## Unreleased security fixes

Fixes that are not yet on the build branch can be included from branches of
the Koha-LMSCloud checkout, cut from a commit the build base contains. Name
the branches, or give `git for-each-ref` patterns:

```bash
./tools/build-package.sh ... --security-branches <branch>,<branch>
./tools/build-image.sh ... --security-branches '<prefix>/*'
```

The branches' commits are cherry-picked onto the build base, in name order,
inside the builder's throwaway clone; the checkout is mounted read-only and
nothing is pushed. It is all or nothing: a name or pattern that matches no
branch, a branch with no commits beyond the base, a branch carrying commits
that are on another branch but not in the base (it was cut from a newer
commit), or a conflict stops the build before anything is built. Each
included branch and its tip commit is listed in `build-manifest.txt`.
`build-image.sh` refuses `--push` together with `--security-branches`, and
`build-ktd-image.sh` refuses `--push` when the manifest next to the package
lists security branches or is missing, so an image with unreleased fixes only
reaches a registry by a deliberate manual push. Package names, versions and changelog do not mention the fixes.

Publishing a set built with `--security-branches` discloses the fixes: the
packages carry the patched Perl modules as plain text, and anyone who gets
them can diff them against the previous release.
