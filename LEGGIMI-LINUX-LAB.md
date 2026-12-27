# Linux Lab
App di prova per iPad, separata da Idle Pro: misura avvio, memoria e velocità di Linux, Node.js e degli agenti IA.

Basata su [OpenMinis/ish-arm64](https://github.com/OpenMinis/ish-arm64) (commit 8a61cd5), a sua volta da [iSH](https://github.com/ish-app/ish).
Licenza GPL, come l'originale: vedi `LICENSE.md` e `LICENSE.IOS`. Non è un'app ufficiale di iSH.

Modifiche (27 dicembre 2026): nome, icona e identificativo; file di Linux nella cartella dell'app (niente App Group né File Provider);
cartella condivisa `/mnt/ipad`; memoria sempre a schermo; comando `lab`; pacchetti di Alpine 3.21;
`xdg-open` apre i link nel browser dell'iPad; istruzioni ARM aggiunte al motore (SQABS, SQNEG, SCVTF/UCVTF/FCVTZS/FCVTZU a virgola fissa,
SQSHL/UQSHL/SQSHLU immediate) che servono a Claude Code, controllate con `tests/lab_neon.c` contro un processore vero.
