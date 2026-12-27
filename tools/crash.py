"""Stampa in breve i rapporti di crash: motivo e pila di chiamate."""
import json, os, sys

for path in [p for p in sys.argv[1:] if os.path.exists(p)][:3]:
    head, _, body = open(path).read().partition("\n")
    r = json.loads(body)
    images = [i.get("name", "?") for i in r["usedImages"]]
    print("CRASH", os.path.basename(path), r.get("exception"), r.get("termination"), r.get("asi"))

    def show(title, frames):
        print(" ", title, len(frames))
        for f in frames[:45]:
            print("   ", images[f["imageIndex"]], f.get("symbol", hex(f["imageOffset"])), f.get("sourceFile", ""), f.get("sourceLine", ""))

    show("eccezione", r.get("lastExceptionBacktrace") or [])
    show("thread", r["threads"][r["faultingThread"]]["frames"])
