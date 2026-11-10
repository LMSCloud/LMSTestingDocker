# Images

The KTD dev image (Phase B) and the CI image: tags, running, and working
from a git worktree.

## Building the KTD image

```bash
export LMSC_SYNC_REPO=/path/to/Koha-LMSCloud

# Packages and image for local use (arm64)
./tools/build-image.sh \
  --koha-version <X.Y.Z>lmscloud<N> \
  --koha-branch <koha-branch> \
  --ktd-branch 25.11 \
  --platforms linux/arm64

# Multi-arch, pushed to ghcr.io (needs a PAT with write:packages)
./tools/build-image.sh \
  --koha-version <X.Y.Z>lmscloud<N> \
  --koha-branch <koha-branch> \
  --ktd-branch 25.11 \
  --platforms linux/amd64,linux/arm64 \
  --push
```

`--skip-phase-a` reuses the packages already in `out/debian/`;
`tools/build-ktd-image.sh` runs Phase B alone.

## Tags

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
