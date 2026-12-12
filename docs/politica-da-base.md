# A política da base rolante do KoemaOS

O KoemaOS segue o Arch Linux, que muda todo dia. Esta é a regra de como o projeto acompanha essas
mudanças. Decisão do mantenedor em 2026-12-05.

## A regra

- **Uma vez por semana, todo sábado**, a base sobe para o Arch daquela semana, com os testes.
- **Quem faz:** o mantenedor do KoemaOS.
- **Sem rotina automática** (nem CI, nem tarefa agendada): é uma conferência feita junto, à mão.
  Se um dia isso mudar, vira uma issue nova.
- **A imagem é reprodutível:** ela vem de um dia fixo do Arch Linux Archive, escrito numa linha só,
  em `iso/mirrorlist-archive`. A data só muda no sábado, e só se tudo abaixo passar.

## O que se faz a cada sábado

1. **Subir a data da imagem.** Em `iso/mirrorlist-archive`, trocar a data pela de ontem (sexta), o
   último dia que o Arquivo já fechou por inteiro:
   `Server = https://archive.archlinux.org/repos/AAAA/MM/DD/$repo/os/$arch`.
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
   o Arch (são os instáveis conhecidos).
5. **Os pacotes e o repositório.** `scripts/build-package.sh` para `koemawm`, `koema-shell`,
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
8. **Aceitar ou não.** Tudo passou: commit com a data nova ("Base de AAAA-MM-DD"). Algo quebrou:
   a data volta para a da semana anterior, e o que quebrou vira uma issue.

## Em aberto

- **A chave de assinatura de verdade e a hospedagem do repositório:** ficam para a primeira versão
  pública (decidido pelo mantenedor em 2026-12-07). Até lá a rotina usa a chave de teste
  (`scripts/build-repo.sh --test-key`), e nenhuma imagem sai desta máquina.
