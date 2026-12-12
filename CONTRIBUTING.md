# Contribuindo com o KoemaOS

Este repositório é a distribuição: pacotes, imagem, instalador e scripts de montagem. O ambiente gráfico fica em [koemaos/KoemaDE](https://github.com/koemaos/KoemaDE).

## Problemas e ideias

Abra uma issue em <https://github.com/koemaos/KoemaOS/issues>. Para o instalador, diga se foi em UEFI ou BIOS, o disco (e se havia outro sistema nele) e o que a tela dizia. Problema da sessão gráfica (janelas, barra, Painel) vai para o KoemaDE.

## Antes de enviar uma mudança

- Cada `PKGBUILD` passa em `bash -n` e `makepkg --printsrcinfo`; os scripts, em `sh -n`.
- Um pacote que mudou é montado com `scripts/build-package.sh <pacote>` (monta, roda o `namcap` e instala num Arch limpo). Suba o `pkgrel` de um pacote que mudou sem mudar a versão do que ele empacota.
- Um pacote de terceiros que muda comportamento leva um `*.patch` numerado, com uma linha dizendo o que e por quê, e a licença do programa original continua valendo.
- A base acompanha o Arch como diz `docs/politica-da-base.md`.
- Comentários e documentos devem se sustentar sozinhos.
- Uma mudança por pedido de integração (pull request), com uma descrição curta do que muda e do que foi conferido.

## Licença

Ao contribuir você concorda que o seu trabalho é distribuído sob a GPL-3.0-or-later, a licença do projeto (arquivo `LICENSE`), ou sob a licença do programa original, no caso de um `*.patch`.
