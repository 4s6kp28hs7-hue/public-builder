# Idle Bridge

Il ponte tra le app delle IA (**Claude**, **ChatGPT**, **Gemini**: connettore MCP) e **Idle Pro** sull'iPad.
Dalla versione 1.2.0 dice all'app quale IA si è collegata (`clientInfo` di `initialize`, con un `Mcp-Session-Id` per ogni sessione).

```
Claude ──MCP──▶ https://<worker>/mcp/<segreto>
                       │  (un Durable Object per segreto)
Idle Pro ◀──WebSocket── wss://<worker>/app/<segreto>
```

Claude chiama uno strumento (leggi un file, eseguilo…), il ponte lo passa a Idle Pro, che lo esegue nella
cartella aperta e rimanda la risposta. Il ponte non salva nulla: passa solo i messaggi.

## Pubblicarlo (una volta, gratis)

**Dall'app (consigliato):** pannello IA › «Use in the … app (MCP)» › passo 1: account Cloudflare gratuito, token API
con il modello «Edit Cloudflare Workers», poi «Create My Bridge». Idle Pro carica questo codice (copiato nell'app in
`BridgeScript.swift` da `tools/bridge_embed.py`: rieseguirlo a ogni modifica di `src/index.js`), accende l'indirizzo
workers.dev e lo scrive nel connettore. Lo stesso pulsante aggiorna il bridge quando l'app ne ha uno più nuovo.

**A mano:**

1. Questa cartella è già nella repository idle-pro (sottocartella `idle-bridge`).
2. Su **dash.cloudflare.com** (account gratuito): *Workers & Pages › Create › Import a repository*,
   scegli `idle-pro`, imposta **Root directory** = `idle-bridge` e premi **Deploy**. Cloudflare legge `wrangler.jsonc` e crea tutto da solo.
3. Copia l'indirizzo che ottieni (`https://idle-bridge.<tuo-nome>.workers.dev`).

## Collegarlo

1. In Idle Pro: pulsante IA in alto › «Use in the … app (MCP)» › incolla l'indirizzo e accendi.
2. Copia l'indirizzo del connettore che compare in Idle.
3. Aggiungilo nell'app dell'IA (i passi per Claude, ChatGPT e Gemini sono nella pagina del connettore), nome **Idle Pro**.

Funziona mentre Idle Pro è aperta. Tieni privato l'indirizzo del connettore: contiene la chiave della tua
cartella. Se lo perdi, in Idle premi *New Secret Address* e riaggiungi il connettore.

## Strumenti

`list_files`, `read_file`, `get_open_file`, `get_problems`, `get_terminal`, `open_file`,
`write_file`, `edit_file`, `delete_file`, `run_file`, `run_python` (con i grafici matplotlib come immagini),
`browser_open`, `browser_read`, `browser_screenshot`, `browser_run_js` (il browser integrato).

## Pubblicazione automatica
Cloudflare (Workers Builds) pubblica il bridge a ogni push su `main`, ma **salta i commit con `[skip ci]`** nel messaggio:
una modifica del bridge va in un commit senza quel testo e senza file di `idle-pro.swiftpm/` (così non parte la build dell'app).

- 1.2.1: dopo una reinstallazione di Idle Pro usa la connessione aperta più recente, non quella vecchia già chiusa.
