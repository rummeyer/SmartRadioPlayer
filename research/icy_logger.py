#!/usr/bin/env python3
"""Loggt ICY-Metadaten (StreamTitle) eines Streams mit Zeitstempel und Lautheit.
Aufruf: python3 icy_logger.py <url> <ausgabe.tsv> [dauer_sekunden]"""
import sys, time, urllib.request, math, struct, datetime
url, out = sys.argv[1], sys.argv[2]
dur = int(sys.argv[3]) if len(sys.argv) > 3 else 10800
req = urllib.request.Request(url, headers={"Icy-MetaData": "1", "User-Agent": "SmartRadioPlayer-research/0.1"})
t0 = time.time()
with urllib.request.urlopen(req, timeout=30) as r, open(out, "a", buffering=1) as f:
    mi = int(r.headers["icy-metaint"])
    f.write(f"# start {datetime.datetime.now().isoformat()} metaint={mi} headers={dict(r.headers)}\n")
    nbytes = 0; last = None
    while time.time() - t0 < dur:
        audio = r.read(mi); nbytes += len(audio)
        if len(audio) < mi: break
        n = r.read(1)[0] * 16
        if n:
            meta = r.read(n).rstrip(b"\0").decode("utf-8", "replace")
            if meta != last:
                ts = datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
                f.write(f"{ts}\t{nbytes}\t{meta}\n"); last = meta
