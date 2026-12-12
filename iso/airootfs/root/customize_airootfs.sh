#!/usr/bin/env bash
# Runs once, in the image's chroot, after every package is installed (mkarchiso).
# Removed from the image by mkarchiso itself.
set -eu

# The installer's Boss dies without en_US.UTF-8; the installed system gets it by the copy.
# The live is in Portuguese: the installer starts with the live's LANG, and its pt_BR
# catalog comes with the anaconda-koema package.
printf '%s\n' 'en_US.UTF-8 UTF-8' 'pt_BR.UTF-8 UTF-8' > /etc/locale.gen
locale-gen
echo 'LANG=pt_BR.UTF-8' > /etc/locale.conf

# The live user: in wheel, empty password like the releng root (never a password in the repo).
useradd -m -u 1000 -G wheel -s /bin/bash liveuser
passwd -d liveuser

# Automatic login into the Koema session: [initial_session] in the koemaos package's file (the file belongs to the package, so it is edited here and not laid over it).
cat >> /etc/greetd/koemaos.toml <<'TOML'

[initial_session]
command = "koemawm --real-session"
user = "liveuser"
TOML

# koemaos' presets (80-koemaos-*.preset) plus iso's 70-live.preset: pacman does not run preset-all.
# It also switches off what releng enabled and is not in a preset (networkd, resolved, iwd, sshd...).
systemctl preset-all
systemctl --global preset-all

# The shortcut "Instalar o KoemaOS" (airootfs/usr/share/applications/koemaos-instalar.desktop), pinned on
# the Barra de Tarefas of the live user only. The pin is in liveuser's home; the shortcut
# and its script are in anaconda-koema's CleanLiveRootTask: none reaches the installed system.
chmod 755 /usr/local/bin/koemaos-instalar
install -d -o liveuser -g liveuser /home/liveuser/.config /home/liveuser/.config/koema
echo 'apps = ["koemaos-instalar.desktop"]' > /home/liveuser/.config/koema/pinned.toml
chown liveuser:liveuser /home/liveuser/.config/koema/pinned.toml

# foot's launchers "Foot Client" and "Foot Server" are hidden by the pacman hook of koemaos-aplicativos,
# here and on the installed system, again after every upgrade of foot.
