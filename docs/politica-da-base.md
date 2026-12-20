# A política da base rolante do KoemaOS

O KoemaOS segue o Arch Linux, que muda todo dia. Esta é a regra de como o projeto acompanha essas
mudanças. Decisão do mantenedor em 2026-12-05.

## A regra

- **Uma vez por semana, todo sábado**, a base sobe para o Arch daquela semana, com os testes.
- **Quem faz:** o mantenedor do KoemaOS.
- **Sem rotina automática** (nem CI, nem tarefa agendada): é uma conferência feita junto, à mão.
  Se um dia isso mudar, vira uma issue nova.
- **A imagem é reprodutível:** ela vem de um dia fixo do Arch Linux Archive, escrito numa linha só,
  em `iso/mirrorlist-archive`. A data só muda no sábado, e só se tudo abaixo passar. A linha vale para os
  três repositórios do Arch que a imagem liga (`core`, `extra` e `multilib`, em `iso/pacman.conf`): o `multilib`
  não tem data própria.

## O que se faz a cada sábado

1. **Subir a data da imagem.** Em `iso/mirrorlist-archive`, trocar a data pela de ontem (sexta), o
   último dia que o Arquivo já fechou por inteiro:
   `Server = https://archive.archlinux.org/repos/AAAA/MM/DD/$repo/os/$arch`.

   **Conferir o par do driver da NVIDIA na data nova.** O `extra` e o `multilib` são publicados à parte, e as
   bibliotecas de 32 bits do driver (`lib32-nvidia-utils`, do `multilib`) pedem a versão exata do `nvidia-utils`
   (do `extra`). Um dia que apanhou um sem o outro é um dia a não usar. Com a data nova em `dia`:

   ```sh
   dia=AAAA/MM/DD
   for par in extra:nvidia-utils multilib:lib32-nvidia-utils; do
       curl -sf "https://archive.archlinux.org/repos/$dia/${par%%:*}/os/x86_64/${par%%:*}.db" \
           | tar -tz | grep "^${par##*:}-[0-9][^/]*/$"
   done
   ```

   Saem duas linhas, `nvidia-utils-V-R/` e `lib32-nvidia-utils-V-R/`, e o `V` (a versão antes do último
   traço) tem de ser o mesmo. O `R` pode diferir.
2. **Renovar o Arch dos contêineres.** O `scripts/check-arch.sh` (do repositório KoemaDE) e o `scripts/build-package.sh`
   usam o Arch do dia em que a imagem do Docker foi construída, e o Docker a guarda até o arquivo
   dela mudar. Para pegar o Arch desta semana:

   ```sh
   docker pull archlinux:base-devel
   docker pull archlinux:base
   docker image rm koema-check:arch koema-pacote:arch
   ```

   As duas imagens são refeitas sozinhas na próxima vez que os scripts rodarem.
3. **Subir a versão mínima do Rust** (decidido pelo mantenedor em 2026-12-07): `rust-version` no
   `Cargo.toml` passa a ser o Rust do Arch desta semana, o que o contêiner novo mostra em
   `docker run --rm koema-check:arch rustc --version` (só os dois primeiros números, como
   `"1.100"`). O projeto só é construído com o Rust do Arch, então não se segura um mínimo mais
   velho. Subir o mínimo pode acordar avisos do `clippy` que dependem dele: são corrigidos no
   mesmo sábado, antes de aceitar.
4. **A suíte inteira**, aqui (`cargo test --workspace`) e no Arch (`scripts/check-arch.sh`, do repositório KoemaDE).
   Se um teste das janelas do Koema Shell falhar uma vez por tempo, rodar de novo antes de culpar
   o Arch (são os instáveis conhecidos). No contêiner, os testes que precisam de isolamento de
   verdade (os do leitor de AppImage, das montagens do AUR e do ajudante do Flatpak) aparecem como
   ignorados, com o motivo: o Docker não dá esse isolamento sem privilégios. Eles contam pela suíte
   daqui. São 72 (o motivo de cada um começa com "needs user namespaces"); um número diferente
   pede ver por quê antes de aceitar a base.
5. **Os pacotes e o repositório.** `scripts/build-package.sh` para `koema-comp`, `koema-shell`,
   `koema-painel` e `koemaos`, depois `scripts/build-repo.sh` (com a chave de verdade, quando
   houver).

   O `build-repo.sh` assina com a subchave de assinatura (a primária fica fora desta máquina) e
   pede a senha dela uma vez, no terminal, dentro do contêiner. Monta numa pasta `repo.novo`,
   confere cada assinatura num Arch limpo que só confia na chave pública que vai no chaveiro, e só
   então troca: o `repo` de antes vira `repo.anterior` (a versão anterior inteira, para voltar
   atrás e para o envio) e a anterior a essa some. Uma montagem que falha ou é morta deixa o `repo`
   como estava.

   **O navegador** é o Firefox, dos espelhos do Arch: nenhum pacote do repositório baixa binário de
   fora do Arch, então não há versão para trocar à mão no sábado.
6. **A imagem.** `scripts/build-iso.sh --serial` (a ISO de teste, com o console
   serial), depois `scripts/boot-iso.sh uefi` e `scripts/boot-iso.sh bios`. A ISO que se entrega é a de
   `scripts/build-iso.sh`, sem a opção (`koemaos-AAAA.MM.DD-x86_64.iso`; a de teste se chama `koemaos-serial-...`).
7. **Uma instalação numa VM**, do começo ao fim, com o instalador (quando estiver pronto), entrando na sessão do Koema.
   No sistema instalado `swapon --show` lista `/dev/zram0` e `systemctl is-active earlyoom` diz `active` (veja "A memória cheia" no manual).
   No sistema instalado o `multilib` está ligado: `grep -A2 '^\[multilib\]' /etc/pacman.conf` mostra o `SigLevel` e
   o `Include`, e `pacman -Sy` baixa o banco dele. Se a VM tem o driver da NVIDIA (o caminho forçado), depois do
   `pacman -Syu` o `scripts/conferir-versoes-nvidia.sh` sai com 0: o `nvidia-utils`, o `nvidia-open` e o
   `lib32-nvidia-utils` na mesma versão do programa.
   O arranque tem a cara do KoemaOS: no sistema instalado, olhar o menu do GRUB (tema, nomes simples das entradas,
   o outro sistema ao lado) e a animação de arranque até a tela de entrar, e conferir que `plymouth.enable=0` na linha do
   kernel a desliga e que o "vídeo seguro" sobe com as mensagens. No sábado mudam o `grub` (o `00_header` e o `10_linux`
   que o `koema-boot grub-cfg` lê), o `plymouth` (o gancho `plymouth` do `mkinitcpio` e a linguagem de script do tema) e
   o `mkinitcpio`: se um deles mudou, refazer `grub-mkconfig` + `koema-boot grub-cfg` numa VM e olhar. Na imagem:
   o menu do GRUB em UEFI (CD, pendrive e, por `loopback.cfg`, o ISO em arquivo) e o menu do syslinux em BIOS.
8. **Aceitar ou não.** Tudo passou: commit com a data nova ("Base de AAAA-MM-DD"). Algo quebrou:
   a data volta para a da semana anterior, e o que quebrou vira uma issue.

## O que o sistema instalado segue

A data fixa é da **imagem**. O sistema instalado usa o espelho do Arch do dia (`/etc/pacman.d/mirrorlist`), para
os três repositórios do Arch, mais o `[koemaos]`, que sobe no sábado. Por isso:

- Os 32 bits da NVIDIA (`lib32-nvidia-utils`) saem do `multilib` e o driver de 64 bits do `extra` (hoje nenhum
  pacote do driver é do `[koemaos]`). O `pacman` só aceita os dois na mesma versão do programa.
- Se o `extra` já tem o `nvidia-utils` novo e o `multilib` ainda não tem o par, quem tem os 32 bits instalados vê
  o `pacman -Syu` recusar ("installing nvidia-utils breaks dependency ... required by lib32-nvidia-utils") até o
  `multilib` alcançar. Espere e rode de novo; não force com `-dd` nem pule o pacote.
- O driver de 64 bits que o instalador põe vem da pasta da imagem (a data da imagem). As bibliotecas de 32 bits
  pedidas depois vêm do `multilib` do dia: o `koema-hw instalar` só as instala depois de `pacman -Syu`.

## Em aberto

- **A chave de assinatura de verdade e a hospedagem do repositório:** ficam para a primeira versão
  pública (decidido pelo mantenedor em 2026-12-07). Até lá a rotina usa a chave de teste
  (`scripts/build-repo.sh --test-key`), e nenhuma imagem sai desta máquina.
