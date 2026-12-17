#!/usr/bin/env bash
# Runs once, in the image's chroot, after every package is installed (mkarchiso).
# Removed from the image by mkarchiso itself.
set -eu

# The installer's Boss dies without en_US.UTF-8; the installed system gets it by the copy.
# The live is in Portuguese: the installer starts with the live's LANG, and its pt_BR
# catalog comes with the anaconda-koema package. The three languages of the installer's page
# (Portuguese, English, Spanish) are generated too: choosing a language the live has no locale
# for makes every module of the installer refuse the change (setlocale fails).
printf '%s\n' 'en_US.UTF-8 UTF-8' 'pt_BR.UTF-8 UTF-8' 'es_ES.UTF-8 UTF-8' 'es_MX.UTF-8 UTF-8' > /etc/locale.gen
locale-gen
echo 'LANG=pt_BR.UTF-8' > /etc/locale.conf

# The live user: in wheel, empty password like the releng root (never a password in the repo).
useradd -m -u 1000 -G wheel -s /bin/bash liveuser
passwd -d liveuser

# Automatic login into the Koema session: [initial_session] in the koemaos package's file (the file belongs to the package, so it is edited here and not laid over it).
cat >> /etc/greetd/koemaos.toml <<'TOML'

[initial_session]
command = "koema-comp --real-session"
user = "liveuser"
TOML

# koemaos' presets (80-koemaos-*.preset) plus iso's 70-live.preset: pacman does not run preset-all.
# It also switches off what releng enabled and is not in a preset (networkd, resolved, iwd, sshd...).
systemctl preset-all
systemctl --global preset-all

# The shortcut "Instalar o KoemaOS" (airootfs/usr/share/applications/koemaos-instalar.desktop: the graphical
# installer; koemaos-instalar-texto.desktop is the text one, from the Menu Iniciar), pinned on the Barra de
# Tarefas of the live user only. The pin is in liveuser's home; the shortcuts, their icon and their script
# are in anaconda-koema's CleanLiveRootTask: none reaches the installed system.
chmod 755 /usr/local/bin/koemaos-instalar
install -d -o liveuser -g liveuser /home/liveuser/.config /home/liveuser/.config/koema
echo 'apps = ["koemaos-instalar.desktop"]' > /home/liveuser/.config/koema/pinned.toml
# the icon of the shortcuts is new in the icon theme: its cache is made again, or it would not be found
gtk-update-icon-cache -f /usr/share/icons/hicolor > /dev/null 2>&1 || true
# The cockpit package tells every login "Activate the web console with: systemctl enable --now cockpit.socket":
# the installer's web service is its own, on 127.0.0.1 only, and nobody is asked to turn Cockpit on
rm -f /etc/issue.d/cockpit.issue /etc/motd.d/cockpit
# The live user has no password, so a locked session could not be unlocked again: no lock and no suspend
# in the live system (the installer's page can stay unattended for a long time while it reads or installs)
cat > /home/liveuser/.config/koema/koema-comp.toml <<'TOML'
[idle]
lock_after = 0
suspend_on_battery_after = 0
TOML
# The live system runs from memory and has nothing to update: the Koema Shell does not look for updates by
# itself there (its notice would come up over the installer). The Atualizações page still looks when opened.
echo 'updates_notice = false' > /home/liveuser/.config/koema/shell.toml
chown liveuser:liveuser /home/liveuser/.config/koema/pinned.toml /home/liveuser/.config/koema/koema-comp.toml \
    /home/liveuser/.config/koema/shell.toml

# The 32-bit repository (Steam, the 32-bit libraries of the video drivers) is off in the pacman package's file, and
# the installer copies this file to the disk, so it is turned on here: the header, its Include and the Arch SigLevel
# that koemaos.install gives [core] and [extra] (it runs before this, sees only the headers that are on, and would
# leave this one without; PackageKit would read the SigLevel of [koemaos] into it). A pattern that stops matching
# stops the build: an image with no multilib is not what is promised.
# multilib: begin
conf=/etc/pacman.conf
sed -i '/^#\[multilib\]$/,/^#Include = /{s/^#//;s/^\[multilib\]$/&\nSigLevel = Required DatabaseOptional/}' "$conf"
grep -A1 -x '\[multilib\]' "$conf" | tail -n 1 | grep -qx 'SigLevel = Required DatabaseOptional'
grep -A2 -x '\[multilib\]' "$conf" | tail -n 1 | grep -qx 'Include = /etc/pacman.d/mirrorlist'
# multilib: end

# foot's launchers "Foot Client" and "Foot Server" are hidden by the pacman hook of koemaos-aplicativos,
# here and on the installed system, again after every upgrade of foot.
