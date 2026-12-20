# Os aplicativos do KoemaOS: quem traz cada um e por quê

Uma linha por dependência do pacote `koemaos-aplicativos`, que o metapacote `koemaos` puxa.
Decidido pelo mantenedor em 2026-12-08.

- `foot`: o terminal. Fica no sistema instalado (o instalador só tira o atalho "Instalar o KoemaOS", o script dele e o usuário do live). Os lançadores "Foot Client" e "Foot Server" ficam escondidos do Menu Iniciar (`NoDisplay=true`) pelo gancho do pacman `koemaos-launchers`, que roda a cada instalação ou atualização do `foot`.
- `nautilus`: o gerenciador de arquivos (GNOME Files). Traz sozinho o `gvfs` (lixeira, discos e montagens), o `xdg-user-dirs-gtk` e o `xdg-user-dirs` (as pastas Documentos, Downloads... na língua da sessão), o `dconf` e o `libadwaita`.
- `gnome-text-editor`: o editor de texto.
- `loupe`: o visualizador de imagens.
- `file-roller`: o descompactador (GNOME Archive Manager).
- `koema-onda`: o Onda, o tocador de música e vídeo, compilado do código dele (`packaging/koema-onda`, a partir de uma versão publicada do Onda). O KoemaOS nunca usa o AppImage do Onda, que é para outras distribuições.
- `firefox`: o navegador (pacote do Arch, `firefox.desktop`). Navegador padrão pelo `mimeapps.list` abaixo. Compartilhar a tela no Wayland não pede opção nem arquivo de configuração: o Firefox fala com o portal `org.freedesktop.portal.ScreenCast` (o `xdg-desktop-portal-wlr`, no `koemaos`) e recebe o vídeo pelo PipeWire.
- `xdg-utils`: `xdg-open` e `xdg-settings`; é por eles que o navegador padrão é consultado e que os aplicativos abrem links e arquivos.
- `perl-file-mimeinfo` (uns 40 KB): o `mimetype`. Sem ele o `xdg-open` decide o tipo de um arquivo só pelo conteúdo; com ele decide também pelo nome. Por isso um `*.AppImage` deixa de ir ao navegador (o conteúdo é um executável qualquer) e vai ao tipo `application/vnd.appimage`, que a Loja abre; e um `.csv`, `.md` ou `.json` com conteúdo de texto simples passa a ser o tipo do nome, o que os padrões do `mimeapps.list` abaixo já esperam.
- `zip`, `unzip`, `7zip`: o que o `file-roller` chama para criar `.zip` e abrir `.zip` e `.7z`; sem eles o File Roller só abre os formatos que o `libarchive` entende.
- `firefox-i18n-pt-br`, `firefox-i18n-es-mx`: os textos do Firefox em português e em espanhol (meio MB cada). Ele segue sozinho o idioma da conta; em inglês não muda nada.
- `noto-fonts`: uma fonte de verdade para as páginas da web e para os aplicativos GTK (o `ttf-font` que o Firefox pede; sem um pacote escolhido o pacman pega o primeiro, o `gnu-free-fonts`).

Lançadores de dependências que o gancho `koemaos-launchers` também esconde do Menu Iniciar: `qv4l2` e `qvidcap` ("Utilitário de teste V4L2" e "Qt V4L2 video capture utility", do `v4l-utils`, que vem com o `gst-plugins-good`) e `vim` (o `vim` da lista da ISO fica como editor de terminal; a entrada dele no menu não faz falta) e `lstopo` ("Hardware Locality lstopo", do `hwloc`, uma ferramenta de diagnóstico) e `cups` ("Gerenciador de impressão", do `cups`, que só abre a página web do CUPS: a página Impressoras do Painel a substitui; o pacote `avahi` do Arch não instala nenhum lançador). O `lftp`, o `openconnect` e o `stoken` ("Software Token") não ficam escondidos: saem da ISO (`scripts/build-iso.sh` os tira da lista do archiso), pois ninguém os puxa.

Arquivos do pacote:

- `/usr/share/applications/mimeapps.list`: o padrão do sistema para "abrir com": pastas no Nautilus; texto simples, Markdown, CSV, registros, código e JSON no Editor de Texto; PNG, JPEG, GIF, WebP, BMP, TIFF, SVG, AVIF, HEIF e JXL no Loupe; `.zip`, `.tar.*`, `.gz`, `.7z`, `.rar` no File Roller; links `http` e `https`, HTML e PDF no Firefox (todos tipos que o `firefox.desktop` do Arch declara em `MimeType=`). O `~/.config/mimeapps.list` de cada pessoa vale mais que ele. Música e vídeo abrem no Onda, o tocador do KoemaOS: os 24 tipos que o `org.koema.Onda.desktop` declara em `MimeType=` (FLAC, MP3, Ogg, WAV, AIFF, M4A, AAC, WMA, MP4, Matroska, WebM, AVI, QuickTime, MPEG, WMV, MPEG-TS e outros).
- O `xdg-user-dirs.service` (cria `Documentos`, `Downloads`... no primeiro login) é ligado pelo preset do `systemd` a `graphical-session-pre.target`, que o `koema-session.target` do `koema-comp` alcança ao entrar; o antigo link em `default.target.wants` saiu.

O que os aplicativos GTK precisam e já vem de outros pacotes: `dconf` (puxado pelo `gtk4`, `libadwaita` e pelos próprios aplicativos) é o que guarda o `color-scheme` que o Koema Shell escreve ao trocar o Tema; o `xdg-desktop-portal-gtk` (no `koemaos`) entrega esse valor aos aplicativos pelo portal de configurações e abre o seletor de arquivos. Não há aplicativo Qt na lista (o Firefox usa GTK).
