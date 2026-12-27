# Linux Lab
App di prova per iPad, separata da Idle Pro: misura avvio, memoria e velocità di Linux, Node.js e degli agenti IA.

Basata su [OpenMinis/ish-arm64](https://github.com/OpenMinis/ish-arm64) (commit 8a61cd5), a sua volta da [iSH](https://github.com/ish-app/ish).
Licenza GPL, come l'originale: vedi `LICENSE.md` e `LICENSE.IOS`. Non è un'app ufficiale di iSH.

Modifiche (27 dicembre 2026): nome, icona e identificativo; file di Linux nella cartella dell'app (niente App Group né File Provider);
cartella condivisa `/mnt/ipad`; memoria sempre a schermo; comando `lab`; pacchetti di Alpine 3.21;
`xdg-open` apre i link nel browser dell'iPad; istruzioni ARM aggiunte al motore (SQABS, SQNEG, SCVTF/UCVTF/FCVTZS/FCVTZU a virgola fissa,
SQSHL/UQSHL/SQSHLU immediate) che servono a Claude Code, controllate con `tests/lab_neon.c` contro un processore vero.

Versione 0.2 (27 dicembre 2026): `lab` installa Claude Code, Codex, Gemini CLI, OpenCode, Copilot CLI e Qwen Code; `lab two` ne apre due affiancati (tmux);
`lab mcp` collega a Claude Code il server MCP `mcp-ipad`; `background` e `ipad-notify`; la barra dei tasti non copre più le ultime righe.
Motore: passaggio di descrittori tra processi (SCM_RIGHTS) corretto per i programmi a 64 bit; confronti scalari FCMEQ/FCMGE/FCMGT/FACGE/FACGT.

Versione 0.3: `background on` usa il nome vero dell'app (SideStore lo cambia); notifiche unite alle impostazioni di Claude Code; `lab ssh` per Idle Pro. Prova completa della versione 0.3 in `linux-lab`.

Versione 0.4: `lab ssh` cerca una porta libera, controlla di essere partito, riparte da solo e si chiude con `lab ssh off`; la barra dei tasti non copre il terminale con due app affiancate.
