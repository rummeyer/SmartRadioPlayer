#!/usr/bin/env python3
"""Prüft Klassik-Radio-Kanäle: Weiterleitung, icy-name, Bitrate, erster StreamTitle."""
import sys, urllib.request, json, concurrent.futures as cf
SLUGS = sys.argv[1].split(",")
def probe(slug):
    url = f"https://stream.klassikradio.de/{slug}/mp3-192/www.klassikradio.de/"
    try:
        req = urllib.request.Request(url, headers={"Icy-MetaData": "1", "User-Agent": "SmartRadioPlayer/0.1"})
        with urllib.request.urlopen(req, timeout=8) as r:
            final = r.geturl().split("?")[0]
            mi = int(r.headers.get("icy-metaint") or 0)
            title = None
            if mi:
                for _ in range(40):
                    r.read(mi); n = r.read(1)[0] * 16
                    if n:
                        m = r.read(n).rstrip(b"\0").decode("utf-8", "replace")
                        if "StreamTitle" in m:
                            title = m; break
            return dict(slug=slug, url=url, final=final, name=r.headers.get("icy-name"),
                        br=r.headers.get("icy-br"), type=r.headers.get("content-type"), title=title)
    except Exception as e:
        return dict(slug=slug, url=url, error=str(e))
with cf.ThreadPoolExecutor(8) as ex:
    res = list(ex.map(probe, SLUGS))
json.dump(res, open(sys.argv[2], "w"), ensure_ascii=False, indent=1)
