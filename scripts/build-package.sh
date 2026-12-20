#!/bin/sh
# Usage: scripts/build-package.sh <name>     (<name> is a folder of packaging/, e.g. koema-comp)
# Builds packaging/<name>/PKGBUILD with makepkg, as a normal user, in an Arch container, from the
# repository's committed HEAD; runs namcap on the PKGBUILD and the package; then installs the
# package (pacman -U, which pulls its depends) in a clean Arch container and checks that every
# binary it installs resolves its libraries and answers --help (koemaos, a metapackage: the three
# local Koema packages, the keyring and the applications (koemaos-aplicativos) go in the same pacman -U, the newest of each, and the checks are the sudoers
# file and the presets). A package with a `modulos` file (Python libraries: no binary to --help)
# is checked by running each line of it as a `python -c` statement instead; a package that depends
# on other packages of packaging/ gets them in the same pacman -U. A package with a folder
# `testes/instalado/` of Python unittest files gets them run after the install, in that container
# (privileged, so a test can make a file-backed disk with losetup). The package is left in
# ${XDG_CACHE_HOME:-~/.cache}/koema/pacotes/pkg/. Nothing is installed on this machine. Docker.
set -eu
# KOEMA_CPUSET (optional, e.g. 0-15 or 0,2,4) limits the cores of every container: it becomes --cpuset-cpus
case "${KOEMA_CPUSET:-}" in *[!0-9,-]*) echo "KOEMA_CPUSET must be a list of cores like 0-15 or 0,2,4" >&2; exit 2 ;; esac
cpuset=${KOEMA_CPUSET:+--cpuset-cpus=$KOEMA_CPUSET}

name=${1:?usage: build-package.sh <name>}
repo_root=$(cd "$(dirname "$0")/.." && pwd)

# the package's own tests first, if it has any (node for the polkit rules, sh for the rest)
for test in "$repo_root/packaging/$name"/testes/*.js "$repo_root/packaging/$name"/testes/*.sh; do
    [ -e "$test" ] || continue
    case "$test" in *.js) node "$test" ;; *) sh "$test" ;; esac
done
[ -f "$repo_root/packaging/$name/PKGBUILD" ] || { echo "no packaging/$name/PKGBUILD" >&2; exit 2; }
cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/koema/pacotes"
image=koema-pacote:arch

# Created here so they belong to the invoking user, not to the Docker daemon (root). The work dir
# keeps makepkg's src/ (and cargo's target/) between runs; pacman's cache keeps downloads.
mkdir -p "$cache_dir/home" "$cache_dir/cargo-home" "$cache_dir/pacman" "$cache_dir/pkg" \
    "$cache_dir/srcdest" "$cache_dir/build/$name" "$cache_dir/work/$name"
cp -rf "$repo_root/packaging/$name"/* "$cache_dir/work/$name/"

# a package that patches its sources must not find its own patched src/ of the last run (cargo's
# target/ and the git clones are kept: those need it)
clean=
grep -qE '^pkgver\(\)|cargo' "$repo_root/packaging/$name/PKGBUILD" || clean=--cleanbuild

docker build -t "$image" --build-arg UID="$(id -u)" --build-arg GID="$(id -g)" - < "$repo_root/scripts/pacote.Dockerfile"

# As root: a full update (never a partial one), the PKGBUILD's dependencies, then makepkg and
# namcap as the normal user. The repository is mounted read-only; the PKGBUILD clones it (in the
# published KoemaOS the PKGBUILDs download the KoemaDE release tarball instead, and need no clone).
# A git worktree's .git is a file naming the main repository's .git by its path: that path is
# mounted too, as it is, or the clone fails and makepkg goes on with the old clone it keeps.
git_common=$(cd "$repo_root" && cd "$(git rev-parse --git-common-dir)" && pwd) || git_common=$repo_root
# The kept clones follow the branch they were first made from (origin/HEAD), not the one built now:
# a package would come out of an old branch and be refused below. So each is pointed at this branch.
branch=$(git -C "$repo_root" symbolic-ref --quiet --short HEAD || true)
docker run --rm $cpuset \
    -e BRANCH="$branch" \
    -v "$git_common:$git_common:ro" \
    -e KOEMA_REPO=/repo -e CLEAN="$clean" -e NAME="$name" -e LOCAL="$(ls "$repo_root/packaging" | tr '\n' '|' | sed 's/|$//')" -e UID_GID="$(id -u):$(id -g)" \
    -e HOME=/cache/home -e CARGO_HOME=/cache/cargo-home \
    -e SRCDEST=/cache/srcdest -e BUILDDIR="/cache/build/$name" -e PKGDEST=/cache/pkg \
    -v "$cache_dir:/cache" -v "$cache_dir/pacman:/var/cache/pacman/pkg" \
    -v "$repo_root:/repo:ro" \
    "$image" sh -ec '
        # pacman leaves its download folders in the cache closed (mode 700, of the user alpm): given
        # back to who called, who could not delete the cache otherwise
        trap "chown -R $UID_GID /var/cache/pacman/pkg/download-* 2>/dev/null || true" EXIT
        cd "/cache/work/$NAME"
        deps=$(bash -c ". PKGBUILD; echo \"\${makedepends[@]}\" \"\${depends[@]}\"")
        # the Koema packages are local files, not in the repositories
        deps=$(echo $deps | tr " " "\n" | grep -vxE "$LOCAL" | tr "\n" " ")
        pacman -Syu --noconfirm --needed $deps
        chown -R "$UID_GID" /cache/home /cache/srcdest /cache/build /cache/pkg
        if [ -n "$BRANCH" ]; then
            for g in "$SRCDEST"/*.git "$SRCDEST"/*/ "$BUILDDIR"/*/src/*/; do
                [ -e "$g/HEAD" ] || [ -e "$g/.git" ] || continue
                runuser -u koema -- sh -c "cd \"$g\" && if [ \"\$(git rev-parse --is-bare-repository)\" = true ]; then git symbolic-ref HEAD refs/heads/$BRANCH; else git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/$BRANCH; fi 2>/dev/null; true"
            done
        fi
        runuser -u koema -- env HOME=$HOME CARGO_HOME=$CARGO_HOME SRCDEST=$SRCDEST BUILDDIR=$BUILDDIR \
            PKGDEST=$PKGDEST KOEMA_REPO=$KOEMA_REPO nice -n 10 makepkg --noconfirm --force --nodeps $CLEAN
        echo "== namcap PKGBUILD"; namcap PKGBUILD || true
        pkg=$(ls -t /cache/pkg/*.pkg.tar.zst | grep -v debug | head -1)
        echo "== namcap $pkg"; namcap "$pkg" || true
        echo "$pkg" > /cache/pkg/.last'

pkg=$(cat "$cache_dir/pkg/.last")
# a package made from the repository's git (pkgver() in its PKGBUILD) is made from HEAD, or it is
# a stale clone: refuse it
if grep -q '^pkgver()' "$repo_root/packaging/$name/PKGBUILD"; then
    head=$(git -C "$repo_root" rev-parse --short=7 HEAD)
    case "$(basename "$pkg")" in
        *".$head"*) ;;
        *) echo "$(basename "$pkg") is not made from HEAD ($head)" >&2; exit 1 ;;
    esac
fi
echo "== clean install of $pkg"
# the local packages it depends on go in the same transaction (a metapackage, a Python library
# needing another one); the newest built file of each
extra=
todo=$name
seen=" $name "
while [ -n "$todo" ]; do
    next=
    for q in $todo; do
        for p in $(bash -c ". '$repo_root/packaging/$q/PKGBUILD'; echo \"\${depends[@]}\"" | tr ' ' '\n' | sed 's/[<>=].*//'); do
            [ -f "$repo_root/packaging/$p/PKGBUILD" ] || continue
            case "$seen" in *" $p "*) continue ;; esac
            seen="$seen$p "; next="$next $p"
            extra="$extra /cache/pkg/$(basename "$(ls -t "$cache_dir"/pkg/"$p"-[0-9r]*.pkg.tar.zst | grep -v debug | head -1)")"
        done
    done
    todo=$next
done
imports=
[ -f "$repo_root/packaging/$name/modulos" ] && imports=$(cat "$repo_root/packaging/$name/modulos")
# a privileged container only for the packages whose tests need a loop device
set --
[ -d "$repo_root/packaging/$name/testes/instalado" ] && set -- --privileged -v "$repo_root/packaging/$name/testes/instalado:/testes:ro"
docker run --rm $cpuset "$@" -e PKG="/cache/pkg/$(basename "$pkg")" -e EXTRA="$extra" -e NAME="$name" -e IMPORTS="$imports" -e UID_GID="$(id -u):$(id -g)" \
    -v "$cache_dir/pkg:/cache/pkg:ro" -v "$cache_dir/pacman:/var/cache/pacman/pkg" \
    archlinux:base sh -ec '
        # as above: the download folders of the cache go back to who called
        trap "chown -R $UID_GID /var/cache/pacman/pkg/download-* 2>/dev/null || true" EXIT
        # the image drops every locale; the pt_BR and es catalog tests need them
        sed -i "/^NoExtract  = usr\/share\/locale/a NoExtract  = !usr/share/locale/pt_BR/* !usr/share/locale/es/*" /etc/pacman.conf
        pacman -Syu --noconfirm
        pacman -U --noconfirm "$PKG" $EXTRA
        for bin in $(pacman -Qlq "$(pacman -Qpq "$PKG")" | grep "^/usr/bin/[^/]"); do
            echo "-- $bin"
            ldd "$bin" | tee /dev/stderr | grep -q "not found" && { echo "MISSING LIBRARY: $bin" >&2; exit 1; }
            # gtk4-layer-shell loaded after libwayland-client turns every layer surface into a
            # plain window (ldd lists in load order)
            layer=$(ldd "$bin" | grep -n "libgtk4-layer-shell" | cut -d: -f1)
            wayland=$(ldd "$bin" | grep -n "libwayland-client" | cut -d: -f1)
            if [ -n "$layer" ] && [ -n "$wayland" ] && [ "$layer" -gt "$wayland" ]; then
                echo "gtk4-layer-shell loads after libwayland-client: $bin" >&2; exit 1
            fi
            out=$("$bin" --help 2>&1) && code=0 || code=$?
            echo "$out" | head -3; echo "--help exit code: $code"
            [ -n "$out" ] && [ "$code" -lt 126 ] || { echo "no --help from $bin" >&2; exit 1; }
        done
        echo "$IMPORTS" | while IFS= read -r stmt; do
            [ -n "$stmt" ] || continue
            python -c "$stmt" || { echo "import failed: $stmt" >&2; exit 1; }
            echo "-- python: $stmt"
        done
        if [ -d /testes ]; then
            echo "== tests of the installed package"
            cd /testes && python -m unittest discover -v -p "test_*.py"
        fi
        if [ "$NAME" = koemaos ]; then
            ls -l /etc/sudoers.d/10-koemaos-wheel; visudo -c
            # the pacman hook of the package has put the name of the system in place (the container image has a plain file as /etc/os-release, not the link a real system has)
            grep -qx "ID=koemaos" /usr/lib/os-release
            grep -q "^NAME=\"KoemaOS\"" /usr/lib/os-release
            for p in iwd tuned-ppd; do ! pacman -Qq $p 2>/dev/null || { echo "$p got installed" >&2; exit 1; }; done
            # no running systemd here: preset the units under the real root
            systemctl preset-all; systemctl --global preset-all
            echo "== enabled system units"; systemctl list-unit-files --state=enabled --no-legend
            echo "== system-resolved"; systemctl is-enabled systemd-resolved || true
            echo "== enabled user units"; systemctl --global list-unit-files --state=enabled --no-legend
        fi
        if [ "$NAME" = koema-comp ]; then
            XDG_RUNTIME_DIR=/tmp systemd-analyze --user --man=no verify /usr/lib/systemd/user/koema-session.target
            grep -q "^BindsTo=graphical-session.target" /usr/lib/systemd/user/koema-session.target
        fi
        if [ "$NAME" = koema-lock ]; then
            # The PAM service is where the lock screen and Koema Comp look, includes the
            # system stack, and that stack has pam_faillock; any argument is refused with 2
            f=/usr/lib/pam.d/koema-lock
            [ -f "$f" ] || { echo "no $f" >&2; exit 1; }
            grep -v "^[[:space:]]*\(#\|\$\)" "$f" | awk "\$1 == \"auth\" && \$2 == \"include\" && \$3 == \"system-auth\" { ok = 1 } END { exit !ok }"
            grep -q "^auth.*pam_faillock.so" /etc/pam.d/system-auth || { echo "system-auth has no pam_faillock" >&2; exit 1; }
            command -v koema-lock >/dev/null
            koema-lock --anything 2>/dev/null && code=0 || code=$?
            [ "$code" = 2 ] || { echo "koema-lock --anything exited $code, not 2" >&2; exit 1; }
            echo "koema-lock: PAM file, faillock, binary and exit 2 ok"
        fi
        if [ "$NAME" = koemaos-aplicativos ]; then
            # every launcher the default list names is installed, and the foot hook ran
            for id in $(sed -n "s/^[^#=]*=//p" /usr/share/applications/mimeapps.list | sort -u); do
                [ -f "/usr/share/applications/$id" ] || { echo "mimeapps.list names $id, not installed" >&2; exit 1; }
            done
            for f in footclient foot-server qv4l2 qvidcap vim cups lstopo; do [ -f "/usr/share/applications/$f.desktop" ] || continue; grep -q "^NoDisplay=true" "/usr/share/applications/$f.desktop" || { echo "$f is not hidden" >&2; exit 1; }; done
            ! grep -q "^NoDisplay" /usr/share/applications/foot.desktop || { echo "foot itself is hidden" >&2; exit 1; }
            gio mime image/png | grep -q Loupe && gio mime application/zip | grep -q Roller && gio mime inode/directory | grep -q Nautilus \
                && gio mime text/plain | grep -q TextEditor && gio mime x-scheme-handler/https | grep -q firefox \
                && gio mime video/mp4 | grep -q org.koema.Onda && gio mime audio/flac | grep -q org.koema.Onda \
                || { echo "gio mime does not read the defaults" >&2; exit 1; }
            # xdg-user-dirs is wanted by graphical-session-pre.target, which koema-session.target pulls in
            [ ! -e /usr/lib/systemd/user/default.target.wants/xdg-user-dirs.service ] || { echo "the default.target workaround is still there" >&2; exit 1; }
        fi
        echo "CLEAN INSTALL OK"'
