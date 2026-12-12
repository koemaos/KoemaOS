# Image for scripts/build-package.sh: makepkg (as a normal user) and namcap on Arch as it is when
# the image is built. The package's own makedepends are installed at run time by the script.
FROM archlinux:base-devel
RUN pacman -Syu --noconfirm --needed git namcap && pacman -Scc --noconfirm
ARG UID=1000
ARG GID=1000
RUN groupadd -o -g "$GID" koema && useradd -o -u "$UID" -g "$GID" -d /cache/home -M koema
