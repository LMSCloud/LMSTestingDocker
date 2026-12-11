# Building with pbuilder

An alternative to Phase A for building the packages on a Debian machine with
pbuilder instead of the builder image. The steps below set what Phase A sets,
so the packages match a Phase A build in content: version, maintainer,
debhelper level and changelog distribution. They are not byte-identical, and
a set comes from one recipe or the other, never both: a version names one
build (see [release.md](release.md#versions)).

Phase A does the settings below by itself and records its build
environment by digest. Here they are part of the steps, so the steps matter
as written: pbuilder's and `build-git-snapshot`'s defaults are made for
community's packages (debhelper level 9, community's maintainer, a
`testing` changelog, koha-l10n at the fork's version).

Unreleased security fixes go in by hand, as described under
[Unreleased security fixes](#unreleased-security-fixes) in step 3.

## Environment

Steps 1 to 3 and the manifest in step 4 run on the Debian host, as a user
with sudo, in one bash shell: later steps use the variables earlier ones
set. Only the second half of step 1 runs inside the chroot. Steps 2 and 3
never enter it: `build-git-snapshot` runs on the host and starts pbuilder
by itself.

| Step | Where | Directory | Variables |
|---|---|---|---|
| 1. Chroot | host, then inside the chroot | any | |
| 2. koha-l10n | host | `$OUT/koha-l10n` | sets `VER`, `MAINT`, `OUT` |
| 3. koha-common | host | `$OUT/koha` | sets `BASE`; uses `VER`, `MAINT`, `OUT` |
| 4. Manifest | host | `$OUT/koha` | `VER`, `OUT`, `BASE` |
| 4. Checks | any machine with Docker | a checkout of this repo | `OUT` (a copy of it) |

In a new shell, set them again before going on, `BASE` included:

```bash
VER=25.11.10lmscloud<N>-<rev>
MAINT="LMSCloud GmbH <info@lmscloud.de>"
OUT=~/build/$VER
BASE=$(cat "$OUT/base")    # saved by step 3
```

`/path/to/Koha-LMSCloud` and `/path/to/koha-l10n` are checkouts on the
Debian host. Steps 2 and 3 clone their local branches, so whatever the set
needs has to be in those checkouts first, including security fix branches
that are on no remote (see step 3).

## 1. Set up the chroot (once)

On a Debian host (bookworm or later):

```bash
sudo apt-get -y install devscripts pbuilder debhelper fakeroot debian-archive-keyring \
    libmodern-perl-perl bash-completion
echo "MIRRORSITE=http://deb.debian.org/debian" | sudo tee -a /etc/pbuilderrc
echo "USENETWORK=yes" | sudo tee -a /etc/pbuilderrc
sudo pbuilder create --distribution bookworm
```

`build-git-snapshot` and the `debian/rules clean` that pdebuild runs on the
host need `libmodern-perl-perl` and `bash-completion` there, outside the
chroot.

Installing pbuilder asks for a mirror when it cannot find one in
`/etc/apt/sources.list`, which bookworm no longer uses: answer
`http://deb.debian.org/debian`. The `MIRRORSITE` line sets the same for the
chroot, also on Ubuntu.

The build needs Koha's dependencies from the community repository and Node 20
with yarn 1 for the JS assets. Log in to the chroot, saving the changes:

```bash
sudo pbuilder --login --save-after-login
```

Inside the chroot:

```bash
apt-get update
apt-get -y install ca-certificates curl gnupg

# Koha community repository, the suite of the Koha series being built
curl -fsSL https://debian.koha-community.org/koha/gpg.asc \
    | gpg --dearmor -o /usr/share/keyrings/koha.gpg
echo "deb [signed-by=/usr/share/keyrings/koha.gpg] https://debian.koha-community.org/koha 25.11 main" \
    > /etc/apt/sources.list.d/koha.list

# Node 20
curl -fsSL https://deb.nodesource.com/gpgkey/nodesource-repo.gpg.key \
    | gpg --dearmor -o /usr/share/keyrings/nodesource.gpg
echo "deb [signed-by=/usr/share/keyrings/nodesource.gpg] https://deb.nodesource.com/node_20.x nodistro main" \
    > /etc/apt/sources.list.d/nodesource.list

apt-get update
apt-get -y install nodejs
npm install -g yarn@1 gulp-cli

# The build user's home is /nonexistent; yarn needs its cache there
mkdir -p /nonexistent/.yarn /nonexistent/.cache/yarn
chmod -R 777 /nonexistent

node -v     # v20.x
yarn -v     # 1.22.x
exit
```

## 2. Build koha-l10n

`<N>` is the next unused counter, `<rev>` the Debian revision (1 unless it is
a packaging-only rebuild). koha-l10n carries only PO files and builds on the
host without the chroot. Build from a throwaway clone, so the version change
never reaches the checkout:

```bash
# Host, any directory
VER=25.11.10lmscloud<N>-<rev>
MAINT="LMSCloud GmbH <info@lmscloud.de>"
OUT=~/build/$VER && mkdir -p "$OUT"

git clone --shared --branch 25.11 /path/to/koha-l10n "$OUT/koha-l10n"
cd "$OUT/koha-l10n"
sed -i "s|^Maintainer: .*|Maintainer: $MAINT|" debian/control
DEBFULLNAME="${MAINT% <*}" DEBEMAIL="info@lmscloud.de" \
    dch --force-distribution -D 25.11 -v "$VER" \
    "LMSCloud translations for Koha $VER (koha-l10n 25.11 @ $(git rev-parse --short=10 HEAD))"
dpkg-buildpackage -us -uc -b
```

Without the `dch`, the package keeps the fork's version (`25.11.00-1`), and
apt skips it on hosts that have community's koha-l10n.

## 3. Build koha-common

Again from a throwaway clone of the branch, so only committed code goes in:
`build-git-snapshot` builds the working tree as it is.

```bash
# Host, same shell as step 2
git clone --shared --branch master /path/to/Koha-LMSCloud "$OUT/koha"
cd "$OUT/koha"
BASE=$(git rev-parse HEAD) && echo "$BASE" > "$OUT/base"
```

`BASE` is the build branch's commit before any security fix is applied. The
fix ranges below start from it, and the manifest records it as `base` (step
4): after cherry-picks, `HEAD` is a commit that exists only in this clone,
so `$OUT/base` keeps the value for a new shell.

### Unreleased security fixes

Skip this for a set without them. Fixes that are not on the build branch
come from branches of `/path/to/Koha-LMSCloud` on the Debian host, each cut
from a commit the base contains. The throwaway clone's `origin` is that
checkout, so its local branches appear there as `origin/<branch>`. A branch
that carries all fixes on top of the base, such as a release candidate,
counts as one branch.

Fix branches are usually on no remote, so a checkout on the Debian host
does not have them until they are copied over, for example as a bundle:

```bash
# Where the branches are, in the Koha-LMSCloud checkout
git bundle create /tmp/fixes.bundle <branch> <branch> ^<base-commit>

# On the Debian host, in /path/to/Koha-LMSCloud
git fetch /path/to/fixes.bundle '<branch>:<branch>' '<branch>:<branch>'
```

The bundle holds the fixes as plain source: copy it only between machines
that may have them, and delete it after the fetch.

Then cherry-pick each branch's commits onto the base in name order, as
Phase A does, and record them for the manifest:

```bash
# Host, in $OUT/koha, same shell as above (needs BASE and OUT)
cd "$OUT/koha"
SECURITY="<branch> <branch>"    # in name order
: > "$OUT/security.txt"
for b in $SECURITY; do
    picks=$(git rev-list --reverse --no-merges "$BASE..origin/$b")
    test -n "$picks" || { echo "$b has no commits beyond the base"; break; }
    git -c user.name="pbuilder build" -c user.email="build@localhost" \
        cherry-pick $picks || { git cherry-pick --abort; break; }
    echo "security: $b $(git rev-parse "origin/$b") ($(git rev-list --count --no-merges "$BASE..origin/$b") commit(s))" \
        >> "$OUT/security.txt"
done
```

- All or nothing, as in Phase A: when a branch has no commits beyond the
  base or does not apply cleanly, delete `$OUT` and rebase the branch
  instead of building a partial set.
- `$BASE..origin/<branch>` must list only the fixes. A branch cut from a
  commit the base lacks carries the commits in between as well; rebase it
  onto the base first.
- The picks exist only in the throwaway clone. `$OUT/koha`, the source
  package and its tarballs contain the fixes as plain source: keep `$OUT`
  private until the fixes are disclosed. The changelog text and the
  version do not name them.
- The `security:` lines in the manifest (step 4) make
  `build-ktd-image.sh` refuse `--push` for an image of this set.
- Publishing the set discloses the fixes (see
  [release.md](release.md#unreleased-security-fixes)).

### Build

```bash
# Host, in $OUT/koha (needs VER, MAINT, OUT)
cd "$OUT/koha"
# What Phase A sets: our maintainer, and debhelper level 11 (see packages.md)
sed -i "s|^Maintainer: .*|Maintainer: $MAINT|" debian/control
echo 11 > debian/compat

sudo env DEB_BUILD_OPTIONS="nocheck parallel=1" \
    DEBFULLNAME="${MAINT% <*}" DEBEMAIL="info@lmscloud.de" EMAIL="info@lmscloud.de" \
    ./debian/build-git-snapshot -r "$OUT" -D 25.11 \
    -v "${VER%-*}" -i "${VER##*-}" --noautoversion
```

- `parallel=1`, as Phase A builds: from debhelper level 10 on, `make` runs
  in parallel by default, and the Perl part of Koha's build then races the
  JS part for `api/v1/swagger/swagger_bundle.json` and fails.
- `-v` is the upstream part (`25.11.10lmscloud<N>`), `-i` the revision.
- `-D 25.11` sets the changelog distribution, as Phase A does; the default is
  `testing`.
- The result also holds a source package (`.dsc`, tarballs) and the other
  Koha packages. Only `koha-common_<VER>_all.deb` and
  `koha-l10n_<VER>_all.deb` are published.

Check what came out:

```bash
# Host, any directory
dpkg-deb -f "$OUT/koha-common_${VER}_all.deb" Version Maintainer
dpkg-deb -f "$OUT/koha-l10n_${VER}_all.deb" Version Maintainer
```

## 4. Manifest and checks

The checks in [release.md](release.md#3-check-the-set) read the manifest
Phase A writes. Write it for this build:

```bash
# Host, in $OUT/koha (needs VER, OUT, BASE)
cd "$OUT/koha"
{
    echo "koha_version: ${VER%-*}"
    echo "deb_version: $VER"
    echo "base: master $BASE"
    cat "$OUT/security.txt" 2>/dev/null
    echo "built_tree: $(git rev-parse 'HEAD^{tree}')"
    echo "packaging: pbuilder recipe (docs/pbuilder.md)"
    echo "builder: pbuilder bookworm chroot"
    echo "l10n: 25.11 $(git -C ../koha-l10n rev-parse HEAD)"
    echo "l10n_tree: $(git -C ../koha-l10n rev-parse 'HEAD^{tree}')"
    echo "l10n_version: $VER"
} > "$OUT/build-manifest.txt"
```

Then run the same checks from a checkout of this repo, on a machine with
Docker, pointing them at the output directory. When that is another
machine, copy `$OUT` there first (it holds the fixes, if any) and set
`OUT` to the copy. `LMSC_SYNC_REPO` there needs the base commit:

```bash
# Machine with Docker, in a checkout of this repo
OUT=/path/to/copy/of/<VER>
export LMSC_SYNC_REPO=/path/to/Koha-LMSCloud
./tools/build-ci-image.sh --deb-dir "$OUT"
./tools/test-modules.sh --image ghcr.io/lmscloudpauld/lmscloud-koha-ci:25.11.10-lmscloud<N>
./tools/test-upgrade.sh --from ghcr.io/lmscloudpauld/lmscloud-koha-ci:25.11.10-lmscloud<N-1> --deb-dir "$OUT"
```

## The set

A set is the same as from Phase A: `koha-common_<VER>_all.deb` and
`koha-l10n_<VER>_all.deb`, with their sha256 sums for the upload, and kept
together with `build-manifest.txt` and the `.buildinfo` files:

```bash
sha256sum "$OUT"/koha-{common,l10n}_${VER}_all.deb
```

Building needs only pbuilder. The checks in step 4 run in Docker, on any
machine that has the output directory; they are the same checks every set
gets before it is published, and they look at:

- a fresh install on plain Debian with the community repository
- modules the code uses but koha-common's runtime dependencies do not
  declare, which install fine and fail at runtime on new hosts. pbuilder
  checks only the build dependencies, and the build does not load the
  modules
- the upgrade from the previous release: schema upgrade, conffile
  handling, and the OPAC, staff interface and REST API answering

## Differences from Phase A

| | Phase A | pbuilder |
|---|---|---|
| Build environment | builder image, pinned by digest | the chroot as set up above |
| Changelog text | `LMSCloud build of Koha-LMSCloud <branch> @ <commit>` | `New upstream release (<version>)` |
| Source package | not built | built (`.dsc`), not published |
| Manifest | written by the build | written by hand (step 4) |
| Security branches | `--security-branches` | cherry-picked by hand (step 3) |
