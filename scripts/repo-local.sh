#!/bin/sh
# Usage: scripts/repo-local.sh <command> [options]
# A package repository on THIS machine, for the maintainer's own KoemaOS: it carries what is on main
# to the installed system without waiting for the public repository. Not the public repository (that
# is scripts/build-repo.sh and scripts/publicar-repo.sh, signed with the real key) and nothing of it
# goes into the product: no KoemaOS of anyone else has a local repository. Needs docker (through
# scripts/build-package.sh), git, pacman, gnupg, libarchive (bsdtar), coreutils and flock.
#
#   key                        make the key of this repository (a gpg home of its own, mode 700, no
#                              passphrase) and export its public half
#   trust                      make this machine's pacman trust that key (pacman-key --add and
#                              --lsign-key, as administrator)
#   build [--dry-run] [name..] build the packages of the Koema's own code (koema-comp koema-shell
#                              koema-painel koema-loja koema-login koema-lock koema-hw koema-boot, or the names given)
#                              from the committed HEAD of main, keep only what is strictly newer than
#                              the public repository's, sign, and swap the repository in at the end
#   prune                      drop from the repository what the public one has caught up with
#   enable                     make pacman and PackageKit read the repository: a file in
#                              /etc/pacman.d and one Include line in /etc/pacman.conf (administrator)
#   status                     what is in the repository, what the public one has, what is installed
#   rollback                   the public version of each installed package that came from here, and
#                              the commands to go back to it (it prints, it does not run)
#   disable                    take the Include line and the file out (administrator)
#   untrust                    make pacman forget the key (pacman-key --delete, as administrator)
#
# Why the repository is read BEFORE [koemaos]: pacman and PackageKit take a package from the FIRST
# repository that has its name and only then compare versions. A local build is offered only when its
# repository comes first, and then a local package that is older than the public one hides it.
# So `build` and `prune` leave in the repository only what is strictly newer than the public
# repository as this machine last saw it (sudo pacman -Sy), and `status` says when that is no
# longer so. The versions are the project's own (r<commits>.<hash>-1), already newer than any
# earlier public build and no newer than the next one.
#
# Everything lives in one folder, ${KOEMA_REPO_LOCAL:-${XDG_CACHE_HOME:-~/.cache}/koema/repo-local}:
#   chave/   the gpg home (the private key never leaves it)    koema-local.asc   the public key
#   build/   the cache folder given to build-package.sh        gen/<id>/        the generations
#   atual    a link to the generation pacman reads (swapped in one rename; the one before is kept)
# The folder must be readable by every user, up to the root: pacman run as root downloads a file://
# repository as the user "alpm". The script refuses a folder that is, holds or lies inside one of the
# public repository's or the proofs' folders (repo, repo.anterior, repo.novo, repo.descartar,
# repo-chave-teste, pacotes, iso, repo-prova-*, iso-prova-*) or inside this checkout.
#
# Variables: KOEMA_REPO_LOCAL (the folder), KOEMA_LOCAL_PACMAN_CONF (the pacman.conf, default
# /etc/pacman.conf; the included file goes in pacman.d beside it), KOEMA_LOCAL_SUDO (the prefix of
# the steps that need the administrator, default sudo), KOEMA_LOCAL_PUBLIC_REPO (the public
# repository's name in that pacman.conf, default koemaos), KOEMA_CPUSET (passed on to build-package.sh).
# Every step that needs the administrator is shown first and asked; --yes answers for you.
# The test: scripts/testes/repo-local.sh.
set -eu
LC_ALL=C

repo_root=$(cd "$(dirname "$0")/.." && pwd -P)
cache="${XDG_CACHE_HOME:-$HOME/.cache}/koema"
base=${KOEMA_REPO_LOCAL:-$cache/repo-local}
conf=${KOEMA_LOCAL_PACMAN_CONF:-/etc/pacman.conf}
sudo=${KOEMA_LOCAL_SUDO:-sudo}
public=${KOEMA_LOCAL_PUBLIC_REPO:-koemaos}
repo=koema-local
packages="koema-comp koema-shell koema-painel koema-loja koema-login koema-lock koema-hw koema-boot"
key_uid="KoemaOS local repository"
marker="KoemaOS local build"
# makepkg warns, twice a package, about a packager with no address; .invalid is nobody's
packager="$marker <local@koemaos.invalid>"
incfile=$(dirname "$conf")/pacman.d/koema-local.conf
incline="Include = $incfile"
incnote="# Local package repository of this machine (scripts/repo-local.sh disable takes it out)"
chave="$base/chave"
atual="$base/atual"
asc="$base/$repo.asc"
yes=

die() { echo "repo-local: $*" >&2; exit 2; }
pk() { LC_ALL=C pacman --config "$conf" "$@"; }
gpg_() { gpg --homedir "$chave" --batch "$@"; }
stop_agent() { gpgconf --homedir "$chave" --kill gpg-agent >/dev/null 2>&1 || true; }
# a field of the .PKGINFO of a package file
pkginfo() { bsdtar -xOf "$1" .PKGINFO | awk -F ' = ' -v k="$2" '$1 == k {print $2; exit}'; }
# the version of a package in the public repository, as this machine last synchronised it
public_ver() { pk -Sl "$public" 2>/dev/null | awk -v n="$1" '$2 == n {print $3; exit}'; }
installed_ver() { pk -Q "$1" 2>/dev/null | awk '{print $2}'; }
# $1 is equal to or inside $2 (both absolute and normalised)
under() { case "$1/" in "$2"/*) return 0 ;; esac; return 1; }

# --- the folder -----------------------------------------------------------------------------------

check_base() {
    case $base in /*) ;; *) die "KOEMA_REPO_LOCAL must be an absolute path ($base)" ;; esac
    phys=$(realpath -m -- "$base")
    lex=$(realpath -ms -- "$base")
    case $phys$lex in
        *[!A-Za-z0-9_./+=-]*) die "the folder's path may only hold letters, digits and _ . / + = - (no spaces, colons or commas: it goes into a pacman Server line and into docker -v): $base" ;;
    esac
    cache_lex=$(realpath -ms -- "$cache")
    cache_phys=$(realpath -m -- "$cache")
    nl='
'
    # the public repository's and the proofs' folders, by name, in the cache folder and in the place it
    # really is; and where the ones that exist really are (each can be a link to another disk), whose
    # folder counts as one more cache folder, so that a name that is not there yet is refused there too
    roots="$cache_lex$nl$cache_phys"
    forbidden=
    for c in "$cache_lex" "$cache_phys"; do
        for n in repo repo.anterior repo.novo repo.descartar repo-chave-teste pacotes iso; do forbidden="$forbidden$nl$c/$n"; done
        for d in "$c"/repo-prova-* "$c"/iso-prova-*; do
            if [ -e "$d" ]; then forbidden="$forbidden$nl$d"; fi
        done
    done
    oldifs=$IFS; IFS=$nl
    for f in $forbidden; do
        [ -n "$f" ] && [ -e "$f" ] || continue
        r=$(realpath -m -- "$f")
        forbidden="$forbidden$nl$r"
        roots="$roots$nl$(dirname "$r")"
    done
    for b in "$phys" "$lex"; do
        for r in $roots; do
            [ -n "$r" ] || continue
            # it is the cache folder or holds it (and so the public repository's folders)
            if under "$r" "$b"; then die "$base is or holds the cache folder $r, which has the public repository's folders: choose another"; fi
            if under "$b" "$r"; then
                rel=${b#"$r"/}
                case ${rel%%/*} in
                    repo | repo.anterior | repo.novo | repo.descartar | repo-chave-teste | pacotes | iso | repo-prova-* | iso-prova-*)
                        die "$base is inside ${rel%%/*}, a folder of the public repository or of a proof: refused" ;;
                esac
            fi
        done
        for f in $forbidden; do
            [ -n "$f" ] || continue
            if under "$b" "$f" || under "$f" "$b"; then die "$base is, holds or lies inside $f, a folder of the public repository or of a proof: refused"; fi
        done
        if under "$b" "$repo_root"; then die "$base is inside this checkout"; fi
    done
    IFS=$oldifs
}

# every folder from / down to $1 can be entered by anyone (pacman as root downloads as the user alpm)
check_readable() {
    p=$1
    while [ "$p" != / ]; do
        mode=$(stat -c %a "$p")
        case ${mode#"${mode%?}"} in
            1 | 3 | 5 | 7) ;;
            *) die "$p (mode $mode) cannot be entered by every user, and pacman run as root reads this repository as the user alpm. Use a folder whose whole path is open, outside the home folder: set KOEMA_REPO_LOCAL to it (or, to keep the default name, make ${cache}/repo-local a link to it)" ;;
        esac
        p=$(dirname "$p")
    done
}
# the same for the folder as it will be: from the nearest folder of it that exists
check_open() {
    p=$phys
    while [ ! -e "$p" ]; do p=$(dirname "$p"); done
    check_readable "$p"
}

# --- the key --------------------------------------------------------------------------------------

need_key() {
    [ -d "$chave" ] || die "no key yet: run '$0 key' first"
    [ -O "$chave" ] && [ "$(stat -c %a "$chave")" = 700 ] || die "$chave must be yours and mode 700"
    listing=$(gpg_ --with-colons --list-secret-keys 2>/dev/null) || die "cannot read the key in $chave"
    [ "$(printf '%s\n' "$listing" | grep -c '^sec:')" = 1 ] || die "$chave must hold exactly one secret key"
    printf '%s\n' "$listing" | awk -F: -v u="$key_uid" '$1 == "uid" && $10 == u {f = 1} END {exit !f}' \
        || die "the key in $chave is not the one made by '$0 key'"
    fpr=$(printf '%s\n' "$listing" | awk -F: '$1 == "fpr" {print $10; exit}')
    real=$(grep -v '^#' "$repo_root/packaging/koemaos-keyring/chave-de-assinatura" 2>/dev/null | tr -d ' \t\r\n' | tr a-f A-F || true)
    [ -z "$real" ] || [ "$fpr" != "$real" ] || die "this is the real signing key: it never goes near the local repository"
}

# pacman's keyring holds the key with full or ultimate trust
trusted() {
    gdir=$(pacman-conf --config "$conf" GPGDir) || return 1
    gpg --homedir "$gdir" --batch --no-auto-check-trustdb --with-colons --list-keys "$1" 2>/dev/null \
        | awk -F: '$1 == "pub" {print $2; exit}' | grep -q '^[fu]$'
}

cmd_key() {
    check_base; check_open
    if [ ! -d "$base" ]; then mkdir -p "$base"; chmod 755 "$base"; fi
    if [ -d "$chave" ]; then
        need_key
        echo "the key already exists: $fpr"
    else
        mkdir -m 700 "$chave"
        gpg_ --pinentry-mode loopback --passphrase '' --quick-gen-key "$key_uid" ed25519 sign never >/dev/null 2>&1 \
            || { stop_agent; rm -rf "$chave"; die "could not make the key"; }
        need_key
        echo "made the key $fpr"
    fi
    gpg_ --armor --export "$fpr" > "$asc"
    stop_agent
    echo "public key: $asc"
    echo "next: $0 trust"
}

# --- steps that need the administrator --------------------------------------------------------------

ask() {
    [ -z "$yes" ] || return 0
    printf '   Run it? [y/N] '
    read -r answer || answer=
    case $answer in y | Y | yes) return 0 ;; esac
    echo "   skipped"
    return 1
}
# admin <what it does> <command...>
admin() {
    echo "-- needs the administrator: $1"
    shift
    echo "   $sudo $*"
    ask || return 1
    $sudo "$@"
}

cmd_trust() {
    check_base; need_key
    [ -f "$asc" ] || die "no $asc: run '$0 key'"
    if trusted "$fpr"; then echo "pacman already trusts $fpr"; return 0; fi
    admin "put the key in pacman's keyring" pacman-key --config "$conf" --add "$asc" || exit 1
    admin "certify it with this machine's keyring master key, so that pacman trusts it" pacman-key --config "$conf" --lsign-key "$fpr" || exit 1
    trusted "$fpr" || die "pacman does not trust the key after all (see pacman-key --list-keys)"
    echo "pacman trusts $fpr. To undo: $0 untrust"
}

cmd_untrust() {
    check_base
    f=
    if [ -d "$chave" ]; then need_key; f=$fpr
    elif [ -f "$asc" ]; then f=$(gpg --batch --show-keys --with-colons "$asc" | awk -F: '$1 == "fpr" {print $10; exit}')
    fi
    [ -n "$f" ] || die "no key to forget"
    admin "take the key out of pacman's keyring" pacman-key --config "$conf" --delete "$f" || exit 1
    echo "pacman no longer trusts $f"
}

# --- reading and writing pacman.conf ------------------------------------------------------------------

conf_has_line() { [ -f "$conf" ] && grep -qxF "$incline" "$conf"; }

cmd_enable() {
    check_base; need_key
    [ -e "$atual/$repo.db" ] || die "no repository to read yet: run '$0 build' first"
    trusted "$fpr" || die "pacman does not trust the key: run '$0 trust' first (a repository it cannot verify breaks every pacman -Sy)"
    phys=$(cd -P "$atual" && pwd -P)
    check_readable "$phys"
    server="file://$(cd -P "$base" && pwd -P)/atual"
    if conf_has_line && [ -f "$incfile" ]; then echo "already enabled"; return 0; fi
    w=$(mktemp -d)
    trap 'rm -rf "$w"' EXIT
    printf '# Local package repository of the maintainer (scripts/repo-local.sh)\n[%s]\nSigLevel = Required\nServer = %s\n' "$repo" "$server" > "$w/inc"
    # the line is the last of [options]: right before the first repository header (a directive after an
    # Include that opens a section would belong to that section in pacman)
    awk -v line="$incline" -v note="$incnote" '
        /^[ \t]*\[/ && $0 !~ /^[ \t]*\[options\][ \t]*$/ && !done { print note; print line; print ""; done = 1 }
        { print }
        END { if (!done) exit 3 }' "$conf" > "$w/conf" || die "$conf has no repository section to put the line before"
    echo "the repository file:"; sed 's/^/   | /' "$w/inc"
    echo "the change to $conf:"; diff -u "$conf" "$w/conf" | sed 's/^/   | /' || true
    # the file first: a line that includes a missing file stops every pacman command
    admin "write $incfile" install -m 644 -- "$w/inc" "$incfile" || exit 1
    admin "add the Include line to $conf" install -m 644 -- "$w/conf" "$conf" || exit 1
    echo "enabled. Refresh and look: sudo pacman -Sy && pacman -Sl $repo; the Atualizações page offers what is newer."
    echo "If the folder $base is ever deleted, run '$0 disable' first: with it gone, every pacman -Sy fails."
}

cmd_disable() {
    check_base
    w=$(mktemp -d)
    trap 'rm -rf "$w"' EXIT
    if conf_has_line; then
        awk -v line="$incline" -v note="$incnote" '
            $0 == note { next }
            $0 == line { drop = 1; next }
            drop && $0 == "" { drop = 0; next }
            { drop = 0; print }' "$conf" > "$w/conf"
        echo "the change to $conf:"; diff -u "$conf" "$w/conf" | sed 's/^/   | /' || true
        # the line first: a line that includes a missing file stops every pacman command
        admin "take the Include line out of $conf" install -m 644 -- "$w/conf" "$conf" || exit 1
    fi
    if [ -e "$incfile" ]; then admin "remove $incfile" rm -f "$incfile" || exit 1; fi
    echo "disabled: pacman and PackageKit read only the other repositories again. The folder and the key stay ($0 untrust forgets the key)."
}

# --- the repository itself --------------------------------------------------------------------------

# every package file of the generation $1 whose version the public repository has not reached
# (its own name, version and file go on stdout, tab separated, for the ones to keep)
keepers() {
    for f in "$1"/*.pkg.tar.zst; do
        [ -e "$f" ] || continue
        n=$(pkginfo "$f" pkgname); v=$(pkginfo "$f" pkgver)
        p=$(public_ver "$n")
        if [ -n "$p" ] && [ "$(vercmp "$v" "$p")" -le 0 ]; then
            echo "$n $v: the public repository has $p, not older: not offered" >&2
            continue
        fi
        printf '%s\t%s\t%s\n' "$n" "$v" "$f"
    done
}

# an empty database: repo-add refuses to make one
empty_db() {
    for k in db files; do
        bsdtar -czf "$1/$repo.$k.tar.gz" -T /dev/null
        ln -s "$repo.$k.tar.gz" "$1/$repo.$k"
    done
}

# generation <new package file>...: the previous generation, with these in the place of the same
# names, and nothing the public repository has caught up with; signed; checked; swapped in
generation() {
    stage="$base/gen/.novo-$$"
    cand="$base/gen/.candidatos-$$"
    trap 'rm -rf "$stage" "$cand"; stop_agent' EXIT
    rm -rf "$stage" "$cand"; mkdir -m 755 "$stage"; mkdir "$cand"
    if [ -d "$atual" ]; then
        for f in "$atual"/*.pkg.tar.zst; do
            [ -e "$f" ] || continue
            ln -s "$(readlink -f "$f")" "$cand/$(basename "$f")"
            [ ! -e "$f.sig" ] || ln -s "$(readlink -f "$f.sig")" "$cand/$(basename "$f").sig"
        done
    fi
    for f in "$@"; do
        # a package of this name from the previous generation is replaced
        n=$(pkginfo "$f" pkgname)
        for old in "$cand"/*.pkg.tar.zst; do
            [ -e "$old" ] || continue
            if [ "$(pkginfo "$old" pkgname)" = "$n" ]; then rm -f "$old" "$old.sig"; fi
        done
        cp "$f" "$cand/"
    done
    count=0
    keepers "$cand" | while IFS="$(printf '\t')" read -r n v f; do
        cp -L "$f" "$stage/"
        if [ -e "$f.sig" ]; then cp -L "$f.sig" "$stage/"; else gpg_ --local-user "$fpr!" --detach-sign --no-armor "$stage/$(basename "$f")"; fi
        echo "keeping $n $v"
    done
    rm -rf "$cand"
    ls "$stage"/*.pkg.tar.zst >/dev/null 2>&1 && count=$(ls "$stage"/*.pkg.tar.zst | wc -l) || count=0
    if [ "$count" -gt 0 ]; then
        (cd "$stage" && GNUPGHOME=$chave repo-add --sign --key "$fpr" "$repo.db.tar.gz" ./*.pkg.tar.zst >/dev/null 2>&1) || die "repo-add failed"
    else
        echo "nothing here is newer than the public repository: the local repository will be empty"
        empty_db "$stage"
        for k in db files; do
            gpg_ --local-user "$fpr!" --detach-sign --no-armor "$stage/$repo.$k.tar.gz"
            ln -s "$repo.$k.tar.gz.sig" "$stage/$repo.$k.sig"
        done
    fi
    chmod -R a+rX,u+w "$stage"
    # the check: every signature verifies, and the database lists every file
    for s in "$stage"/*.sig; do
        gpg_ --verify "$s" "${s%.sig}" >/dev/null 2>&1 || die "the signature does not verify: $s"
    done
    listed=$(bsdtar -tf "$stage/$repo.db.tar.gz" | grep -c '/desc$' || true)
    [ "$listed" = "$count" ] || die "the database lists $listed packages and the folder has $count"
    stop_agent
    id=$(date +%Y%m%d-%H%M%S)-$(git -C "$repo_root" rev-parse --short HEAD 2>/dev/null || echo none)
    [ ! -e "$base/gen/$id" ] || id=$id-$$
    # the swap: the folder in its place, then the link over the old link in one rename
    mv -T "$stage" "$base/gen/$id"
    trap - EXIT
    rm -f "$base/atual.novo"
    ln -s "gen/$id" "$base/atual.novo"
    mv -T "$base/atual.novo" "$atual"
    # keep this generation and the one before it
    ls -1 "$base/gen" | grep -E '^[0-9]{8}-[0-9]{6}-' | sort -r | tail -n +3 | while IFS= read -r old; do
        [ -d "$base/gen/$old" ] && [ ! -L "$base/gen/$old" ] && rm -rf "$base/gen/${old:?}"
    done
    echo "== $atual -> gen/$id ($count packages)"
    for f in "$atual"/*.pkg.tar.zst; do [ -e "$f" ] && echo "   $(pkginfo "$f" pkgname) $(pkginfo "$f" pkgver)"; done
    true
}

public_note() {
    d=$(pacman-conf --config "$conf" DBPath 2>/dev/null) || return 0
    d=${d%/}
    if [ ! -e "$d/sync/$public.db" ]; then
        echo "warning: this machine has no copy of the $public database (sudo pacman -Sy): every package counts as newer than the public one" >&2
    else
        echo "the $public database this machine has was published $(( ($(date +%s) - $(stat -c %Y "$d/sync/$public.db")) / 3600 )) hours ago; to compare with a newer public repository, sudo pacman -Sy first"
    fi
}

cmd_build() {
    dry=; names=
    while [ $# -gt 0 ]; do
        case $1 in
            --dry-run) dry=1 ;;
            -*) die "usage: $0 build [--dry-run] [package...]" ;;
            *) names="$names $1" ;;
        esac
        shift
    done
    [ -n "$names" ] || names=$packages
    check_base; check_open
    for n in $names; do
        # the others (koemaos and the rest) need each other built in the same cache for their clean install
        case " $packages " in *" $n "*) ;; *) die "$n is not one of the packages made from the project's code ($packages)" ;; esac
        [ -f "$repo_root/packaging/$n/PKGBUILD" ] || die "no packaging/$n/PKGBUILD"
    done
    branch=$(git -C "$repo_root" symbolic-ref --quiet --short HEAD || true)
    [ "$branch" = main ] || die "this checkout is on ${branch:-a detached commit}, not on main: only main goes to the local repository"
    head=$(git -C "$repo_root" rev-parse --short HEAD)
    [ -z "$(git -C "$repo_root" status --porcelain --untracked-files=no)" ] || echo "warning: uncommitted changes are not in the packages (they are made from the committed HEAD)" >&2
    if [ -n "$dry" ]; then
        echo "dry run: nothing is built, written or run"
        echo "folder:   $phys$([ -d "$base" ] || echo ' (does not exist yet)')"
        echo "checkout: $repo_root, main at $head"
        echo "key:      $([ -d "$chave" ] && echo "$chave" || echo "none yet ($0 key)")"
        for n in $names; do
            p=$(public_ver "$n" || true)
            echo "package:  $n (public repository: ${p:-none})"
            echo "          XDG_CACHE_HOME=$base/build sh $repo_root/scripts/build-package.sh $n"
        done
        echo "then:     keep what is strictly newer than the public repository, sign with the local key, check, and swap $atual in"
        public_note || true
        exit 0
    fi
    need_key
    if [ ! -d "$base" ]; then mkdir -p "$base"; chmod 755 "$base"; fi
    mkdir -p "$base/gen" "$base/build/koema/pacotes/home"
    exec 9> "$base/.lock"
    flock -n 9 || die "another $0 is running"
    # what pacman -Qi shows as the packager, read by makepkg in the build's own home
    printf 'PACKAGER="%s"\n' "$packager" > "$base/build/koema/pacotes/home/.makepkg.conf"
    built=
    for n in $names; do
        echo "== building $n"
        XDG_CACHE_HOME="$base/build" sh "$repo_root/scripts/build-package.sh" "$n" || die "building $n failed: the local repository is as it was"
        f="$base/build/koema/pacotes/pkg/$(basename "$(cat "$base/build/koema/pacotes/pkg/.last")")"
        [ -f "$f" ] || die "build-package.sh left no package for $n"
        [ "$(pkginfo "$f" pkgname)" = "$n" ] || die "$f is not the package $n"
        [ "$(pkginfo "$f" packager)" = "$packager" ] || echo "warning: $n has the packager '$(pkginfo "$f" packager)', not '$packager': pacman -Qi will not say it is a local build" >&2
        built="$built
$f"
    done
    public_note
    IFS='
'
    # shellcheck disable=SC2086
    set -- $built
    unset IFS
    generation "$@"
}

cmd_prune() {
    check_base; need_key
    [ -e "$atual" ] || die "no repository yet: run '$0 build'"
    if [ ! -d "$base/gen" ]; then mkdir -p "$base/gen"; fi
    exec 9> "$base/.lock"
    flock -n 9 || die "another $0 is running"
    public_note
    generation
}

# --- looking and going back -------------------------------------------------------------------------

cmd_status() {
    check_base
    echo "folder:     $base"
    if [ -d "$chave" ]; then need_key; echo "key:        $fpr ($(trusted "$fpr" && echo 'trusted by pacman' || echo "not trusted yet: $0 trust"))"; else echo "key:        none ($0 key)"; fi
    on=
    if conf_has_line && [ -f "$incfile" ]; then on=1; echo "enabled:    yes ($incfile, read before the others in $conf)"
    else echo "enabled:    no ($0 enable)"; fi
    public_note || true
    [ -d "$atual" ] || { echo "repository: none yet ($0 build)"; return 0; }
    echo "repository: $(readlink "$atual")"
    for f in "$atual"/*.pkg.tar.zst; do
        [ -e "$f" ] || { echo "   (empty)"; break; }
        n=$(pkginfo "$f" pkgname); v=$(pkginfo "$f" pkgver)
        p=$(public_ver "$n" || true); i=$(installed_ver "$n" || true)
        verdict=
        if [ -n "$p" ] && [ "$(vercmp "$v" "$p")" -le 0 ]; then verdict="HIDES the public one: run '$0 prune'"
        elif [ "$i" = "$v" ]; then verdict="installed"
        elif [ -n "$i" ] && [ "$(vercmp "$v" "$i")" -gt 0 ]; then verdict="newer than the installed one$([ -n "$on" ] && echo ': offered by the Atualizações page and by pacman -Syu' || echo " (once enabled)")"
        else verdict="not installed"; fi
        echo "   $n  local $v  public ${p:-none}  installed ${i:-none}  $verdict"
    done
}

cmd_rollback() {
    check_base
    list=$(pk -Qi 2>/dev/null | awk -v m="$marker" '/^Name/ {n = $3} /^Packager/ && index($0, m) {print n}')
    # also what is installed at the version of the local repository (a build that lost its packager)
    if [ -d "$atual" ]; then
        for f in "$atual"/*.pkg.tar.zst; do
            [ -e "$f" ] || continue
            n=$(pkginfo "$f" pkgname)
            if [ "$(installed_ver "$n")" = "$(pkginfo "$f" pkgver)" ]; then list="$list
$n"; fi
        done
    fi
    list=$(printf '%s\n' "$list" | sed '/^$/d' | sort -u)
    [ -n "$list" ] || { echo "nothing installed came from the local repository"; return 0; }
    targets=
    echo "installed from the local repository:"
    for n in $list; do
        p=$(public_ver "$n" || true)
        echo "   $n $(installed_ver "$n") -> public ${p:-none}"
        [ -z "$p" ] || targets="$targets $public/$n"
    done
    echo
    echo "to go back to the public versions:"
    echo "   1. $0 disable     (or the next pacman -Syu takes the local build again)"
    [ -z "$targets" ] || echo "   2. sudo pacman -S$targets"
    echo "a package that is in the list with no public version has none to go back to: pacman -R it, or keep it."
}

usage() { sed -n '2,/^# Why the repository/p' "$0" | sed '$d; s/^# \{0,1\}//'; }
case ${1:-} in
    key | trust | untrust | build | prune | enable | disable | status | rollback) c=$1; shift ;;
    -h | --help | help) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
esac
# --yes may come anywhere after the command
n=$#
while [ "$n" -gt 0 ]; do
    a=$1; shift; n=$((n - 1))
    if [ "$a" = --yes ]; then yes=1; else set -- "$@" "$a"; fi
done
"cmd_$c" "$@"
