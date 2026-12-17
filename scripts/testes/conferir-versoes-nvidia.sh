#!/bin/sh
# Usage: scripts/testes/conferir-versoes-nvidia.sh
# scripts/conferir-versoes-nvidia.sh against a made-up `pacman -Q` (a table of installed packages).
set -eu
root=$(cd "$(dirname "$0")/../.." && pwd)
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
mkdir "$dir/bin"
cat > "$dir/bin/pacman" <<'P'
#!/bin/sh
# pacman -Q <name>: the line of the table, or a failure
[ "$1" = -Q ] || exit 99
grep "^$2 " "$TABLE" || exit 1
P
chmod +x "$dir/bin/pacman"

run() { # the table as the arguments, one package per argument; prints the output and the status
    : > "$dir/table"
    for line in "$@"; do echo "$line" >> "$dir/table"; done
    TABLE="$dir/table" PATH="$dir/bin:$PATH" sh "$root/scripts/conferir-versoes-nvidia.sh" 2>&1 && echo "status 0" || echo "status $?"
}
expect() { # <what> <output> <text it must contain>
    case $2 in *"$3"*) ;; *) echo "FAIL: $1: wanted [$3] in:" >&2; echo "$2" >&2; exit 1 ;; esac
}

out=$(run "nvidia-open 620.85.02-3" "nvidia-utils 620.85.02-1" "lib32-nvidia-utils 620.85.02-1")
expect "same version, different releases" "$out" "nvidia-utils 620.85.02, lib32-nvidia-utils 620.85.02, nvidia-open 620.85.02"
expect "same version, different releases" "$out" "status 0"

out=$(run "nvidia-open 620.90.01-1" "nvidia-utils 620.90.01-1" "lib32-nvidia-utils 620.85.02-1")
expect "the 32-bit libraries behind" "$out" "different: lib32-nvidia-utils 620.85.02, nvidia-utils 620.90.01"
expect "the 32-bit libraries behind" "$out" "status 1"

out=$(run "nvidia-open 620.85.02-3" "nvidia-utils 620.85.02-1")
expect "no 32-bit libraries" "$out" "missing: lib32-nvidia-utils"
expect "no 32-bit libraries" "$out" "status 1"

out=$(run "nvidia-open 620.85.02-3" "nvidia-utils 620.85.02-1" "lib32-nvidia-utils 620.85.02-1" "nvidia-utils-extra 1-1")
expect "a name that only starts like it" "$out" "status 0"

out=$(run "nvidia-580xx-dkms 580.196.11-1" "nvidia-580xx-utils 580.196.11-1" "lib32-nvidia-580xx-utils 580.196.07-1")
expect "the 580 branch" "$out" "different: lib32-nvidia-580xx-utils 580.196.07, nvidia-580xx-utils 580.196.11"

out=$(run "linux 7.3.6.arch1-2")
expect "no driver" "$out" "no NVIDIA driver installed"
expect "no driver" "$out" "status 2"
echo "conferir-versoes-nvidia: ok"
