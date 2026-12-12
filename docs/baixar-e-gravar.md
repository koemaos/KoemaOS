# Baixar, conferir e gravar a imagem do KoemaOS

A imagem é um arquivo `koemaos-AAAA.MM.DD-x86_64.iso`. Junto dela são publicados dois arquivos pequenos:

- `koemaos-AAAA.MM.DD-x86_64.iso.sha256`: a soma do arquivo, para saber se ele chegou inteiro.
- `koemaos-AAAA.MM.DD-x86_64.iso.sig`: a assinatura, para saber se a imagem é mesmo a do KoemaOS.

Baixe os três para a mesma pasta. Nos comandos abaixo, troque `AAAA.MM.DD` pela data do arquivo que você baixou.

O que foi testado: os passos do **Linux** (soma, assinatura, gravação e arranque da imagem gravada). Os do **Windows** e do
**macOS** vêm da documentação das ferramentas citadas e **não foram testados** pelo projeto.

## 1. A imagem chegou inteira? (a soma)

**Linux**, na pasta do download:

```
sha256sum -c koemaos-AAAA.MM.DD-x86_64.iso.sha256
```

Tem de responder `koemaos-AAAA.MM.DD-x86_64.iso: OK` (ou `SUCESSO`). Qualquer outra resposta: baixe de novo.

**Windows**, no PowerShell, na pasta do download (o `Get-FileHash` usa SHA256 quando nada é dito):

```
Get-FileHash koemaos-AAAA.MM.DD-x86_64.iso | Format-List
```

Compare o valor de `Hash` com os 64 caracteres do começo do arquivo `.sha256` (abra-o no Bloco de Notas). Maiúsculas e
minúsculas não fazem diferença.

**macOS**: o comando `sha256sum` vem com o pacote `coreutils` do Homebrew (`brew install coreutils`); com ele, o comando é o
mesmo do Linux.

## 2. A imagem é a do KoemaOS? (a assinatura)

A soma só mostra que o arquivo não se estragou no caminho. Quem trocasse a imagem trocaria a soma também. A assinatura
é feita com a chave do projeto, a mesma que assina os pacotes.

Você precisa do GnuPG: no Linux ele costuma já estar instalado (`gpg`); no macOS, `brew install gnupg`; no Windows, o
Gpg4win.

1. Pegue a chave pública do projeto. Ela é o arquivo `packaging/koemaos-keyring/koemaos.gpg` do repositório
   `https://github.com/koemaos/KoemaOS`. Importe:
   ```
   gpg --import koemaos.gpg
   ```
2. Confira a assinatura:
   ```
   gpg --verify koemaos-AAAA.MM.DD-x86_64.iso.sig koemaos-AAAA.MM.DD-x86_64.iso
   ```
3. Leia a resposta. Ela tem de dizer que a assinatura é **válida** (`Good signature`, ou `Assinatura válida`), de
   `KoemaOS (assinatura de pacotes)`, e mostrar a **impressão digital da chave principal** (`Primary key fingerprint`):
   ```
   20C1 FB2E D1D3 41B1 619E  0E7E 64CA DC6C 461E 38FC
   ```
   É essa linha, a da chave principal, que você compara. A resposta mostra também a subchave que fez a assinatura; ela muda de
   tempos em tempos e não é a que se compara.
4. Compare essa impressão digital com a publicada em **outro lugar** que não a pasta de onde veio o download: a página
   `https://koemaos.com.br` e o arquivo `packaging/koemaos-keyring/chave-de-assinatura` do repositório. Se as duas batem com
   a que o `gpg` mostrou, a imagem é a do projeto.

O `gpg` avisa que a chave "não é certificada com uma assinatura confiável". É o esperado: o aviso diz só que você ainda não
marcou essa chave como confiável no seu computador, e é por isso que se compara a impressão digital.

`BAD signature` ou `Assinatura incorreta`: não use a imagem.

## 3. Gravar no pendrive

Gravar **apaga tudo** o que está no pendrive. Ele precisa ter 2 GB ou mais. A imagem é gravada inteira, como está, por
cima do pendrive todo (não é copiar o arquivo para dentro dele).

### Linux

1. Com o pendrive **fora**, rode `lsblk`. Conecte o pendrive e rode `lsblk` de novo: a linha nova (por exemplo `sdb`, com o
   tamanho do pendrive) é ele. Use o disco inteiro (`sdb`), não uma partição (`sdb1`).
2. Grave, trocando `sdX` pelo nome que você achou. **Confira duas vezes:** o nome errado apaga outro disco.
   ```
   sudo dd if=koemaos-AAAA.MM.DD-x86_64.iso of=/dev/sdX bs=4M conv=fsync status=progress
   ```
3. Espere o comando terminar e só então tire o pendrive.

### Windows e macOS

Use o balenaEtcher (`https://etcher.balena.io`), que grava a imagem como ela é: escolha o arquivo da imagem, escolha o
pendrive e mande gravar; ele confere a gravação no fim.

No macOS, depois de gravar, o sistema pode dizer que o disco inserido não pôde ser lido. Escolha **Ejetar**, não
"Inicializar".

## 4. Iniciar pelo pendrive

Desligue o computador, conecte o pendrive e ligue escolhendo o pendrive no menu de arranque do firmware (a tecla depende do
fabricante: costuma ser F12, F10, F8 ou Esc; num Mac, segure Option). O KoemaOS abre direto na área de trabalho, sem
instalar nada; para instalar, abra "Instalar o KoemaOS" no Menu Iniciar.
