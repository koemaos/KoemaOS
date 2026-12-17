# 0014: O instalador gráfico é a Web UI do Anaconda; a interface de texto fica de reserva

Data: 2026-12-13
Status: aceita

## Contexto

O KoemaOS usa o Anaconda, o instalador do Fedora. O primeiro empacotamento trouxe só a interface de texto, por ser a mais leve e a que as provas em máquina virtual dirigem pelo console serial; a gráfica ficou para depois. O dono do projeto pediu o instalador do Fedora de forma gráfica.

## Decisão

- O instalador padrão da sessão live é a Web UI do Anaconda (`anaconda-webui`), servida pelo Cockpit e mostrada em tela cheia na sessão do Koema.
- A interface de texto continua no pacote: é a reserva quando a gráfica não sobe e o caminho das provas automáticas.
- O servidor da página atende só a própria máquina; o modo de instalação remota fica desligado.
- As telas que só existem na interface de texto (as que o KoemaOS acrescentou) passam a existir também na gráfica.

## Alternativas descartadas

- **A interface GTK do Anaconda.** No Fedora ela só resta nas edições Server e IoT; no Arch pede peças sem pacote (`python-meh-gui`, `AnacondaWidgets`) e o `blivet-gui` do AUR.
- **Ficar só na interface de texto.** Não é o que o dono pediu, nem o que quem instala espera de um sistema de mesa.
- **Um instalador gráfico próprio.** Refaria o que a Web UI já traz.

## Consequências

- A imagem ganha o Cockpit, o pacote da Web UI e algo que mostre a página.
- Cada tela nova do instalador passa a ser feita duas vezes, ou só na gráfica com a de texto recebendo o mínimo.
- A Web UI tem licença LGPL-2.1-or-later e MIT, a registrar no `NOTICE`.
