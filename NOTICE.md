# Avisos de terceiros

O KoemaOS é uma distribuição baseada no Arch Linux. "Arch Linux" é marca de seus donos; o KoemaOS não é um produto do Arch Linux nem é apoiado por ele.

- Os pacotes que o KoemaOS usa do Arch (o sistema base, o kernel, o GRUB etc.) vêm dos espelhos do Arch, cada um com a sua licença.
- `packaging/anaconda-koema`: o instalador parte do [Anaconda](https://github.com/rhinstaller/anaconda) (GPL-2.0-or-later, sem o `pykickstart`, que é GPL-2.0-only; ver `docs/adr/0009-instalador-sem-pykickstart.md`). Os `*.patch` são as nossas mudanças.
- `packaging/python-*`: bibliotecas Python do instalador, empacotadas como as publicam os autores (cada `PKGBUILD` diz a licença e o endereço).
- `packaging/greetd-koema`: o [greetd](https://git.sr.ht/~kennylevinsen/greetd) com duas mudanças (`*.patch`), uma delas de Victor Tran, sob a licença do greetd.
- O código do ambiente gráfico (KoemaDE) tem os seus próprios avisos (Smithay, MIT) no repositório dele.

## Nome e logotipo

O código é livre (GPL-3.0-or-later), mas os nomes Koema, KoemaOS e KoemaDE, o logotipo e a mascote Biá identificam este projeto. Você pode usá-los para se referir ao projeto, para dizer que algo é compatível com ele ou baseado nele, e em notícias, tutoriais e resenhas. Uma versão modificada que seja distribuída a outras pessoas deve usar outro nome e outro logotipo, para que ninguém a confunda com a original. Em caso de dúvida, pergunte numa issue.
