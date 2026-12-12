# 0009: O instalador parte do Anaconda, sem o pykickstart

Data: 2026-12-07
Status: aceita

## Contexto

O mantenedor decidiu em 2026-12-05 que o instalador do KoemaOS parte do instalador do Fedora 45 (o Anaconda). Lidas as licenças: o Anaconda é GPL-2.0-or-later, mas o `pykickstart`, que ele carrega no mesmo processo, é GPL-2.0-only. Com ele dentro, o instalador só poderia ser distribuído como GPL-2.0-only, e não como o GPL-3.0-or-later do Koema. Essa é uma leitura da licença, não um parecer jurídico.

## Decisão

- O instalador do Koema não carrega o `pykickstart`. O que o Anaconda pede dele é trocado por código próprio ou deixado de fora.
- Sem o `pykickstart`, o instalador fica GPL-3.0-or-later, como o resto do Koema. Isso vale também para a parte que vem do Anaconda, que é GPL-2.0-or-later.

## Consequências

- O kickstart (instalação automática por arquivo) não entra no instalador do Koema.
- A troca é trabalho a mais: achar cada uso do `pykickstart` no Anaconda e na interface web, e o que cada um precisa.
