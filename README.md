# LMSTestingDocker

LMSCloud's extensions for Koha Testing Docker (KTD) and a two-phase build
pipeline for producing container images with a locally-built Koha package.

Upstream KTD installs `koha-common` from the public apt repo. This pipeline
builds `koha-common` from a Koha-LMSCloud (LMSCloud's Koha fork) checkout
instead and injects it into a KTD-style image.

## Layout

```
tools/build-image.sh          Orchestrator: Phase A, then Phase B
tools/build-package.sh        Phase A: Koha packages from a Koha-LMSCloud branch
tools/build-l10n-package.sh   koha-l10n package from the koha-l10n fork
tools/build-ktd-image.sh      Phase B: KTD image with the koha-common package
tools/container/              Scripts the tools/ scripts run inside containers
tools/patches/                Koha-source and per-branch Dockerfile patches
tools/builder/                Dockerfile of the koha-builder image
tools/install-node-modules.sh Install node_modules via a Linux Node container
dists/lmscloud/files/run.sh   KTD entrypoint with LMS-specific hooks
docker-compose-lmscloud.yml   Compose overlay for dev use
docker-compose.worktree.yml   Compose overlay: use a git worktree as sync repo
out/debian/                   Package build output (git-ignored)
```

## Requirements

- Docker with buildx (for multi-arch / `--push`)
- `LMSC_SYNC_REPO` pointing to a local Koha-LMSCloud checkout
- The checkout must have `.github/scripts/build-koha.sh`
- For `--with-l10n`: `L10N_REPO` pointing to a local checkout of LMSCloud's
  koha-l10n fork

## Quick start

```bash
export LMSC_SYNC_REPO="/path/to/Koha-LMSCloud"

# Build .deb and image for local use (arm64)
./tools/build-image.sh \
  --koha-version <X.Y.Z>lmscloud<N> \
  --koha-branch <koha-branch> \
  --ktd-branch 25.11 \
  --platforms linux/arm64

# Multi-arch + push to ghcr.io (needs PAT with write:packages)
./tools/build-image.sh \
  --koha-version <X.Y.Z>lmscloud<N> \
  --koha-branch <koha-branch> \
  --ktd-branch 25.11 \
  --platforms linux/amd64,linux/arm64 \
  --push
```

Phase A builds only what is committed on `--koha-branch`; uncommitted edits
in the checkout are left out. `--skip-phase-a` reuses the packages already in
`out/debian/` (their version must match `--koha-version`). Every script takes
`--help`.

Set `DEBUG=1` to enable bash-trace inside the Phase A container.

## Packages

Phase A writes to `out/debian/`, which it empties first: copy packages you
want to keep somewhere else before the next run.

| File | Purpose |
| ---- | ------- |
| `koha-common_<version>-<revision>_all.deb` | Koha itself; what the image and instance hosts install |
| `koha-l10n_<version>-<revision>_all.deb` | Translations (PO files), only with `--with-l10n` |
| `koha-core`, `koha`, `koha-full`, `koha-deps`, `koha-perldeps` | Alternative and meta packages; not needed by the image or instance hosts |
| `build-manifest.txt` | Where the packages came from (below) |

### Versions

Every build that leaves this machine gets its own version, following the
Debian convention for derived packages (counter starts at 1; the revision
means packaging-only changes):

| Change | `--koha-version` | `--revision` | Package version |
| ------ | ---------------- | ------------ | --------------- |
| First LMSCloud release on 25.11.10 | `25.11.10lmscloud1` | 1 (default) | `25.11.10lmscloud1-1` |
| New Koha-LMSCloud commits, same upstream version | `25.11.10lmscloud2` | 1 | `25.11.10lmscloud2-1` |
| Same commit, packaging-only rebuild | `25.11.10lmscloud1` | 2 | `25.11.10lmscloud1-2` |

Hosts pin the exact version, so two different builds under one version are
indistinguishable to them. Versions up to 25.11.09 have no counter
(`25.11.09lmscloud-1`); `lmscloud1` sorts above them. Docker tags allow
neither `+` nor `~`, so neither appears in our versions.

### Identity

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

### debhelper level

Koha's `debian/compat` says 9, but `build-koha.sh` exports `DH_COMPAT=11`,
and has since it was added; every package built with it, 22.11 and 25.11,
is level 11. Community builds at 9. The difference is in the generated
maintainer scripts only: ours also enable `koha-common.service` through
`deb-systemd-helper`, make `/etc/init.d/koha-common` non-executable on
remove and clean up the systemd state on purge. We keep 11 for continuity
with the packages built so far. A host switching from community packages to ours
gets the service re-enabled on install even if it had been disabled.

### Translations

To build the translations at the same version as Koha, add `--with-l10n`
(with `L10N_REPO` set) to `build-package.sh` or `build-image.sh`, or run
`tools/build-l10n-package.sh --koha-version <X.Y.Z>lmscloud<N>` afterwards
(with the same `--revision`). The fork's `debian/changelog` stays at
community's version, so the script sets the koha-common version with `dch` in a
throwaway clone; without that, apt
would treat our koha-l10n as community's and skip it. It refuses to build
next to a koha-common of a different version.

### Build manifest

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

`base` is the branch and commit Phase A built from, and `built_tree` the tree
that actually went into the package, after any security branches. Without
them it equals `git rev-parse <base>^{tree}`. The `l10n` lines appear with
`--with-l10n`. `l10n_tree` identifies the translations even when the same
content is pushed under a different commit, as with the fork's parentless
snapshots. `packaging` is the commit of this repo that ran the build
(marked if `tools/` had uncommitted changes), `builder` the exact builder
image. The builder is pinned by digest in `tools/lib/builder-image.sh`, so
a tag pushed over cannot change a build; `LMS_BUILDER_IMAGE` overrides it. Keep the manifest next to the packages wherever they go.

### Rebuilding a set

Builds are binary-only (`dpkg-buildpackage -b`), so there is no `.dsc`
source package; the manifest takes its place. To rebuild a set, check out
`packaging` here, put a branch at `base` in Koha-LMSCloud (with the same
security branches at the commits in the `security:` lines, if any) and at `l10n` in
koha-l10n, and run `build-package.sh` with the `koha_version`, the revision
from `deb_version` and `LMS_BUILDER_IMAGE` set to `builder`. Check the
result against `built_tree` and `l10n_tree`. The packages carry the same
content but are not byte-identical (the changelog date differs).

`koha_<version>.orig.tar.gz` is `git archive` of the built tree: the exact
source, including any security branches. Keep it with the set, not with
the published packages: hosts don't need it.

Uploading a set built with `--security-branches` discloses the fixes: the
packages carry the patched Perl modules as plain text, and anyone who gets
them can diff them against the previous release.

### Installing on instance hosts

Instance hosts need `koha-common` and `koha-l10n`, installed together:

```bash
DEBIAN_FRONTEND=noninteractive apt-get install -y \
    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
    ./koha-common_<version>_all.deb ./koha-l10n_<version>_all.deb
```

- koha-common depends on `koha-l10n` without a version, so an installed
  community koha-l10n satisfies it; ours only goes in when named explicitly.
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
- The packages carry PO files only. Run `koha-translate --update de-DE` (or
  `--install`) per instance afterwards, or the instance keeps its old
  translations.

The KTD image (Phase B) does not use our koha-l10n: it gets community's
through koha-common's dependency. The CI image installs ours, from the same
build, so `build-ci-image.sh` needs a `--with-l10n` build.

### Upgrade test

Image builds and the CI image only prove a clean install; hosts upgrade.
`tools/test-upgrade.sh` starts the CI image of the previous release, which
is a host with a set-up instance, and installs the packages in `--deb-dir`
over it:

```bash
./tools/test-upgrade.sh --from ghcr.io/lmscloudpauld/lmscloud-koha-ci:<previous tag>
```

It installs the way hosts should: both packages in one `apt-get install`,
pinned to their exact versions, with `--force-confdef --force-confold` so a
locally edited conffile is kept rather than prompted for. To check that, it
edits `/etc/cron.daily/koha-common` and makes dpkg believe the package
changed it too (the prompting case), then expects the local version kept and
the package's as `.dpkg-dist`; it lists every new `.dpkg-*` file. Then it runs
`koha-upgrade-schema`, checks that the database reached the code's version,
starts the instance under Plack and checks that the OPAC, the staff
interface and the REST API answer. It needs both `.deb`s, so build with
`--with-l10n`, and a newer version than the image has.

### Dependency check

Phase A never checks dependencies (`-d`, and the builder lacks most of
them), and installing checks only what `debian/control` declares. A module
the code uses but `control` lacks installs fine and fails at runtime, on a
fresh host only: existing hosts often have it from earlier. The CI image has
only koha-common's declared dependencies plus a few test libraries, so
`tools/test-modules.sh` loads every `C4::` and `Koha::` module in it and
lists those that fail, with the module they could not find:

```bash
./tools/test-modules.sh --image ghcr.io/lmscloudpauld/lmscloud-koha-ci:<tag>
```

It takes about 3 minutes. Scripts are not loaded, since loading runs them.

### Before uploading a set

A set is published only after, in this order:

1. `build-ci-image.sh` from the set: a fresh install of both packages on
   plain Debian with the community repository, the way a new host gets it;
2. `test-modules.sh` against that image;
3. `test-upgrade.sh` from the previous release's CI image.

## Including held-back security fixes

Unreleased security fixes are kept as local `security/fix/*` branches in the
Koha-LMSCloud checkout, on top of `master`. To build with them:

```bash
./tools/build-image.sh ... --security-branches all
./tools/build-package.sh ... --security-branches <name>,<name>   # prefix optional
```

The branches' commits are cherry-picked onto the build base, in name order,
inside the builder's throwaway clone; the checkout is mounted read-only and
nothing is pushed. It is all or nothing: an unknown branch, a branch with no
commits beyond the base, a branch cut from a `master` commit the base does
not contain, or a conflict stops the build before anything is built. Each
included branch and its tip commit is listed in `build-manifest.txt`.
`build-image.sh` refuses `--push` together with `--security-branches`, so an
image with unreleased fixes only reaches a registry by a deliberate manual
push. Package names, versions and changelog do not mention the fixes.

## Image tag convention

| Platform                              | Image                                              |
| ------------------------------------- | -------------------------------------------------- |
| `linux/arm64`                         | `<registry>/lmscloud-koha-aarch64:<tag>`           |
| `linux/amd64`                         | `<registry>/lmscloud-koha-x86_64:<tag>`            |
| multi-arch                            | `<registry>/lmscloud-koha:<tag>` (no suffix)       |
| CI image (`build-ci-image.sh`)        | `<registry>/lmscloud-koha-ci:<tag>`                |

Tags come from the version of the koha-common `.deb` that went into the image
(`tools/lib/image-tags.sh`):

| Package version | Tags |
| --------------- | ---- |
| `25.11.10lmscloud1-1` | `25.11.10-lmscloud1`, `25.11.10` (rolling) |
| `25.11.10lmscloud1-2` | `25.11.10-lmscloud1-2`, `25.11.10` (rolling) |
| `25.11.09lmscloud-1` (no counter) | `25.11.09` |

The default `<registry>` is `ghcr.io/lmscloudpauld` (the namespace this
repo's pipeline currently publishes to). Override with `LMS_REGISTRY` (or
`--registry` on `build-ktd-image.sh`) when forking or pushing elsewhere.

### Provenance and rollback

The `<X.Y.Z>` tag is rolling — every build of the same upstream version
overwrites it; the `-lmscloud<N>` tag names one release. Alongside them, tag
each push with the short commit of the Koha-LMSCloud tree it was built from
(`build-ci-image.sh` does this itself):

| Purpose                       | Example                             |
| ----------------------------- | ----------------------------------- |
| Rolling, latest build         | `lmscloud-koha-aarch64:25.11.03`    |
| Immutable, one source commit  | `lmscloud-koha-aarch64:25.11.03-27f28ae` |

```bash
docker tag <image>:25.11.03 <image>:25.11.03-$(git -C "${LMSC_SYNC_REPO}" rev-parse --short HEAD)
```

The commit suffix, not a date stamp: the same Koha version gets rebuilt from
different trees, so "which tree is inside this image" is the question a tag
needs to answer, and a build date does not answer it.

For reproducible deployments pin the digest rather than any tag — it survives
someone else overwriting the rolling tag:

```bash
docker buildx imagetools inspect <image>:25.11.03   # prints Digest: sha256:...
KOHA_IMAGE=<image>@sha256:<digest> docker compose -f docker-compose-lmscloud.yml up
```

## KTD branch → Debian dist

| KTD branch                         | Debian dist |
| ---------------------------------- | ----------- |
| `24.05`, `24.11`                   | bullseye    |
| `25.05`, `25.11`                   | bookworm    |
| `26.05`, `26.11`, `master`, `main` | trixie      |
| anything else                      | bookworm    |

## Running the image

```bash
KOHA_IMAGE=ghcr.io/lmscloudpauld/lmscloud-koha-aarch64:25.11.03 \
SKIP_DATA_INIT=yes \
docker compose -f docker-compose-lmscloud.yml up
```

The compose overlay mounts `${LMSC_SYNC_REPO}` at `/kohadevbox/koha`. The
patched `run.sh` is baked into the image at build time.

`${LMSC_SYNC_REPO}` may be a Git worktree; `run.sh` detects
`GIT_WORKTREE_SOURCE` and adds the main-checkout root to `safe.directory`
so git ops as the instance user don't trip on dubious-ownership.

`ktd --wait-ready N` works against this image — `run.sh` writes
`/ktd_ready` once init completes.

### Runtime environment variables

LMSCloud-specific:

| Variable | Effect |
|---|---|
| `SKIP_DATA_INIT=yes` | Skip `do_all_you_can_do.pl` (DB schema + seed data). Populate manually after boot. |

Carried over from upstream KTD's `run.sh`:

| Variable | Effect |
|---|---|
| `EXTRA_APT` | apt packages to install before any Koha code runs |
| `EXTRA_CPAN` | CPAN modules to install before any Koha code runs |
| `CPAN=yes` | Install latest versions of installed CPAN deps via `cpan-outdated` |
| `INSTALL_MISSING_FROM_CPANFILE=yes` | `cpanm --installdeps ${BUILD_DIR}/koha/` at boot (slow — prefer baking deps into the image) |
| `USE_EXISTING_DB=yes` | Pass `--use-existing-db` to `do_all_you_can_do.pl` |
| `SKIP_L10N=yes` | Skip auto-clone/fetch of `koha-l10n` into `misc/translator/po` |
| `SKIP_CYPRESS_CHOWN=yes` | Skip recursive chown of `/kohadevbox/Cypress` after UID remap |
| `ENABLE_PLUGINS=yes` | Wire `${BUILD_DIR}/plugins/*` entries into `koha-conf.xml` |
| `RUN_TESTS_AND_EXIT=yes` + `TEST_SUITE=…` | Run a named suite (`light`, `es-only`, `selenium-only`, `all-perl-tests`, `db-compare-only`, `specific-tests`) via `misc4dev/run_tests.pl` and exit |
| `DEBUG_RUN=yes` + `DEBUG_RUN_URL` | wget a remote `run.sh` and exec it instead — iterate without rebuilding the image |
| `DEBUG_GIT_REPO_MISC4DEV=yes` (+ `_URL` + `_BRANCH`) | Re-clone `misc4dev` from the given branch |
| `DEBUG_GIT_REPO_QATESTTOOLS=yes` (+ `_URL` + `_BRANCH`) | Re-clone `qa-test-tools` |

## Using a git worktree as the sync repo

`LMSC_SYNC_REPO` can point at a linked git *worktree*, but two macOS-specific
snags will otherwise stop the stack from booting:

1. **`fatal: not a git repository` → koha exits 128.** A worktree's `.git` is a
   file pointing at the main checkout's gitdir by absolute host path, which
   isn't mounted into the container. Layer in `docker-compose.worktree.yml`,
   which bind-mounts the main checkout's `.git` at its identical host path:

   ```bash
   export LMSC_SYNC_REPO=/path/to/koha-lmscloud-worktree
   export LMSC_GIT_COMMONDIR=/path/to/Koha-LMSCloud/.git   # the MAIN checkout's .git
   ktd --name lmscloud \
     -f docker-compose-lmscloud.yml \
     -f docker-compose.worktree.yml \
     up
   ```

2. **Asset build fails (`@rspack/binding-linux-*` missing / `rspack: not
   found`).** A `node_modules` installed on macOS carries the wrong native
   bindings. Install them in a Linux Node container first:

   ```bash
   ./tools/install-node-modules.sh --repo /path/to/koha-lmscloud-worktree
   ```

   (Defaults to `$LMSC_SYNC_REPO` and Node 20, matching the 25.11 container — see `--help`.) Run this once
   before starting the stack, or whenever the branch's JS dependencies change.

## Legacy 22.11 branch

For the old rsync-based 22.11 workflow, check out the `22.11` git branch and
follow its README. The tooling here does not apply.
