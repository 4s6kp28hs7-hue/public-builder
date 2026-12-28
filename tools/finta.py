#!/usr/bin/env python3
"""Finto OpenF1 per provare la diretta: ritrasmette una sessione vera, spostata nel tempo, come se stesse succedendo ora.
Uso: finta.py [porta] [sessione] [secondi dalla partenza a cui cominciare]
Risponde a /token, /v1/... (anche per le altre sessioni, dall'API vera) e a MQTT su WebSocket in /mqtt. Solo libreria standard."""
import asyncio, base64, hashlib, json, re, struct, sys, time, urllib.request
from datetime import datetime, timezone
from urllib.parse import unquote

PORT, KEY, AT = int((sys.argv + ["8765"])[1]) if len(sys.argv) > 1 else 8765, int(sys.argv[2]) if len(sys.argv) > 2 else 11436, float(sys.argv[3]) if len(sys.argv) > 3 else 1800
API, LATE, SPAN = "https://api.openf1.org/v1", 3.0, 240
NAMES = ["drivers", "laps", "stints", "pit", "position", "intervals", "race_control", "weather", "team_radio", "overtakes"]


def get(path):
    for i in range(6):
        try:
            with urllib.request.urlopen(urllib.request.Request(API + path, headers={"User-Agent": "f1-test"}), timeout=60) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            if e.code == 404: return []
            time.sleep(2 + 2 * i)
        except OSError: time.sleep(2)
    raise SystemExit("OpenF1 non risponde: " + path)


def when(s): return datetime.fromisoformat(s.replace("Z", "+00:00")).replace(tzinfo=timezone.utc).timestamp()
def text(t): return datetime.fromtimestamp(t, timezone.utc).isoformat(timespec="microseconds")
DATE = re.compile(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?(\+00:00|Z)?")


def shift(row): return {k: text(when(v) + D) if isinstance(v, str) and DATE.fullmatch(v) else v for k, v in row.items()}


print("scarico la sessione", KEY, flush=True)
data = {}
for n in NAMES:
    data[n] = get(f"/{n}?session_key={KEY}")
    time.sleep(0.4)
START = min(when(l["date_start"]) for l in data["laps"] if l["lap_number"] == 1 and l["date_start"])
D = round(time.time() - START - AT)                       # secondi interi: le date restano leggibili
info = get(f"/sessions?session_key={KEY}")[0]
begin = {(l["driver_number"], l["lap_number"]): when(l["date_start"]) for l in data["laps"] if l["date_start"]}


def moment(n, r):
    """Quando la riga si saprebbe davvero."""
    if n == "drivers": return 0
    if n == "stints": return begin.get((r["driver_number"], r["lap_start"]), START) + D
    if n == "laps": return (when(r["date_start"]) if r["date_start"] else START) + (r["lap_duration"] or 0) + D
    return when(r["date"]) + D


rows = {n: sorted(((moment(n, r), shift(r)) for r in data[n]), key=lambda x: x[0]) for n in NAMES}
events = [(t, n, r) for n in NAMES for t, r in rows[n] if t > 0]
for l in data["laps"]:                                    # un giro si annuncia vuoto e si corregge alla fine
    if l["date_start"]:
        events.append((when(l["date_start"]) + D, "laps", {**shift(l), "lap_duration": None, "duration_sector_1": None, "duration_sector_2": None, "duration_sector_3": None}))
a = time.time() - D - 30
cars = get(f"/location?session_key={KEY}&date%3E={text(a)[:19]}&date%3C={text(a + SPAN * 2)[:19]}")
events += [(when(c["date"]) + D, "location", shift(c)) for c in cars]
for d in sorted(data["drivers"], key=lambda d: d["driver_number"] not in (3, 44))[:6]:                              # la telemetria di sei auto basta, e pesa molto meno
    events += [(when(c["date"]) + D, "car_data", shift(c)) for c in get(f"/car_data?session_key={KEY}&driver_number={d['driver_number']}&date%3E={text(a)[:19]}&date%3C={text(a + SPAN * 2)[:19]}")]
    time.sleep(0.4)
events.sort(key=lambda e: e[0])
names = {}
print(f"pronto: {len(events)} messaggi, la partenza è {AT:.0f} s fa", flush=True)


def rest(path, query):
    q = [unquote(x) for x in query.split("&") if x]
    if path == "sessions" and f"session_key={KEY}" not in q:
        return [{**s, "date_start": text(when(info["date_start"]) + D), "date_end": text(when(info["date_end"]) + D)} if s["session_key"] == KEY else s
                for s in get("/sessions?" + query)]
    if f"session_key={KEY}" not in q: return get(f"/{path}?{query}")
    if path in NAMES: return [r for t, r in rows[path] if t + LATE <= time.time()]
    back = DATE.sub(lambda m: text(when(m[0]) - D)[:23], unquote(query)).replace(">", "%3E").replace("<", "%3C")
    return [r for r in map(shift, get(f"/{path}?{back}")) if "date" not in r or when(r["date"]) + LATE <= time.time()]


def frame(b): return bytes([0x82]) + (bytes([len(b)]) if len(b) < 126 else bytes([126]) + struct.pack(">H", len(b)) if len(b) < 65536 else bytes([127]) + struct.pack(">Q", len(b))) + b


def packet(head, body):
    n, size = len(body), b""
    while True:
        n, x = divmod(n, 128)
        size += bytes([x | (128 if n else 0)])
        if not n: return bytes([head]) + size + body


FALLS = [30]                                              # la prima connessione cade dopo 30 s, per provare la ripresa


async def mqtt(r, w):
    buffer, feed = b"", None

    async def send(b): w.write(frame(b)); await w.drain()

    async def play():
        i = next((k for k, e in enumerate(events) if e[0] + LATE > time.time()), len(events))
        n = int(time.time() * 1000)
        while i < len(events):
            t, name, row = events[i]
            await asyncio.sleep(max(0, t + LATE - time.time()))
            n += 1
            key = f"{row.get('driver_number', '')}_{row.get('lap_number') if name == 'laps' else row.get('date', n)}_{name}"
            await send(packet(0x30, struct.pack(">H", len(name) + 3) + b"v1/" + name.encode() + json.dumps({**row, "_key": key, "_id": n}).encode()))
            i += 1

    try:
        while True:
            h = await r.readexactly(2)
            n = h[1] & 127
            if n == 126: n = struct.unpack(">H", await r.readexactly(2))[0]
            elif n == 127: n = struct.unpack(">Q", await r.readexactly(8))[0]
            mask, body = await r.readexactly(4), await r.readexactly(n)
            body = bytes(x ^ mask[i % 4] for i, x in enumerate(body))
            if h[0] & 15 == 8: break
            if h[0] & 15 == 9: w.write(bytes([0x8A, len(body)]) + body); continue
            buffer += body
            while len(buffer) >= 2:
                size, i, s = 0, 1, 0
                while i < len(buffer):
                    size |= (buffer[i] & 127) << s; s += 7; i += 1
                    if buffer[i - 1] < 128: break
                if len(buffer) < i + size: break
                kind, p, buffer = buffer[0] >> 4, buffer[i:i + size], buffer[i + size:]
                if kind == 1: await send(packet(0x20, bytes([0, 0 if b"finto-token" in p else 5]))); print("MQTT collegato", flush=True)
                if kind == 8:
                    await send(packet(0x90, p[:2] + b"\0"))
                    feed = feed or asyncio.create_task(play())
                    if FALLS: print("MQTT cadrà", flush=True); asyncio.get_running_loop().call_later(FALLS.pop(), w.close)
                if kind == 12: await send(bytes([0xD0, 0]))
    except (asyncio.IncompleteReadError, ConnectionError): pass
    finally:
        if feed: feed.cancel()
        w.close()


async def serve(r, w):
    try: head = (await r.readuntil(b"\r\n\r\n")).decode()
    except (asyncio.IncompleteReadError, ConnectionError): return w.close()
    method, target, _ = head.split("\r\n")[0].split(" ")
    h = {k.lower(): v.strip() for k, _, v in (l.partition(":") for l in head.split("\r\n")[1:])}
    path, _, query = target.partition("?")
    if path == "/mqtt":
        accept = base64.b64encode(hashlib.sha1((h["sec-websocket-key"] + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        w.write(f"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: {accept}\r\nSec-WebSocket-Protocol: mqtt\r\n\r\n".encode())
        return await mqtt(r, w)
    code = 200
    if method == "POST": await r.readexactly(int(h.get("content-length", 0)))
    if path == "/token": out = {"expires_in": "3600", "access_token": "finto-token", "token_type": "bearer"}
    elif h.get("authorization") != "Bearer finto-token": code, out = 401, {"detail": "Live F1 session in progress"}
    else: out = await asyncio.to_thread(rest, path.removeprefix("/v1/"), query)
    b = json.dumps(out).encode()
    print(code, target[:140], len(b), flush=True)
    w.write(f"HTTP/1.1 {code} X\r\nContent-Type: application/json\r\nContent-Length: {len(b)}\r\nConnection: close\r\n\r\n".encode() + b)
    await w.drain()
    w.close()


async def main():
    async with await asyncio.start_server(serve, "127.0.0.1", PORT) as s: await s.serve_forever()

asyncio.run(main())
