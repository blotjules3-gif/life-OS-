#!/usr/bin/env python3
"""Teste chaque magasin: robots.txt, plan du site, code-barres, ingredients, valeurs, photo.
Robot declare (ProductLookupBot). Un site qui refuse le robot, ou les robots d'IA, n'est pas lu.
Usage: probe.py candidates.txt sortie.jsonl"""
import gzip, json, random, re, ssl, sys, urllib.request, urllib.parse, urllib.error, time
from concurrent.futures import ThreadPoolExecutor
UA = "ProductLookupBot/1.0"
AI = {"gptbot","claudebot","ccbot","google-extended","chatgpt-user","perplexitybot","anthropic-ai"}
def get(u, t=9, cap=3_000_000):
    r = urllib.request.Request(u, headers={"User-Agent": UA, "Accept": "*/*", "Accept-Encoding": "gzip"})
    try:
        with OPEN.open(r, timeout=t) as f:
            b = f.read(cap)
            if b[:2] == b"\x1f\x8b":
                import zlib
                b = zlib.decompressobj(47).decompress(b, 12_000_000)
            return f.status, b.decode("utf-8", "replace"), f.url
    except urllib.error.HTTPError as e: return e.code, "", u
    except Exception as e: return 0, type(e).__name__, u
class Follow(urllib.request.HTTPRedirectHandler):
    """Python 3.9 ne suit pas une redirection 308."""
    http_error_308 = urllib.request.HTTPRedirectHandler.http_error_302
    def redirect_request(s, req, fp, code, msg, headers, url): return super().redirect_request(req, fp, 307 if code == 308 else code, msg, headers, url)
OPEN = urllib.request.build_opener(Follow)
class Robots:
    def __init__(s, txt):
        s.groups, g, open_ = [], None, False
        s.maps = re.findall(r"(?im)^\s*sitemap\s*:\s*(\S+)", txt)
        s.delay = 0
        for line in txt.splitlines():
            m = re.match(r"\s*(user-agent|allow|disallow|crawl-delay)\s*:\s*(.*?)\s*$", re.sub(r"#.*", "", line), re.I)
            if not m: continue
            k, v = m[1].lower(), m[2]
            if k == "user-agent":
                if not open_: g = ([], []); s.groups.append(g); open_ = True
                g[0].append(v.lower())
            else:
                open_ = False
                if g and v:
                    if k == "crawl-delay":
                        if "*" in g[0]:
                            try: s.delay = float(v)
                            except ValueError: pass
                    else: g[1].append((k == "allow", v))
        s.noai = any(any(a in AI for a in g[0]) and any(not ok and p == "/" for ok, p in g[1]) for g in s.groups)
        s.rules = [(ok, p, re.compile("^" + re.escape(p).replace(r"\*", ".*").replace(r"\$", "$"))) for g in s.groups if "*" in g[0] for ok, p in g[1]]
    def ok(s, url):
        if s.noai: return False
        u = urllib.parse.urlsplit(url); path = (u.path or "/") + ("?" + u.query if u.query else "")
        best = (-1, True)
        for ok, p, rx in s.rules:
            if rx.match(path) and (len(p) > best[0] or (len(p) == best[0] and ok)): best = (len(p), ok)
        return best[1]
ING = re.compile(r"ingredi|zutaten|składniki|složení|zložení|sastojci|sestavine|συστατικ|состав|склад|içindekiler|原材料|配料|成分|원재료|ส่วนประกอบ|thành phần|komposisi|összetev|ingrédient|ainesosat|koostis|sastāv|sudėt|съставки|רכיב|المكونات", re.I)
NUT = re.compile(r"kcal|ккал|kilocalor|nutri|nährwert|voedingswaarde|energ", re.I)
def gtins(h):
    out = set()
    for d in re.findall(r"(?<![\d.])(\d{8}|\d{12,14})(?![\d.])", h):
        d = d.lstrip("0") if len(d) == 14 else d
        if len(d) not in (8, 12, 13): continue
        # 2xx: code interne d'un magasin. 14 a 19: heure en millisecondes (1771341915597).
        if len(d) == 13 and (d[0] == "2" or d[0] == "1" and d[1] in "456789"): continue
        s = sum(int(c) * (3 if i % 2 == 0 else 1) for i, c in enumerate(reversed(d[:-1])))
        if (10 - s % 10) % 10 == int(d[-1]) and len(d) >= 12: out.add(d)
    return out
def probe(cc, host):
    o = {"cc": cc, "host": host}
    st, txt, _ = get(f"https://{host}/robots.txt")
    if st == 0 or st in (403, 429, 503): return {**o, "state": f"robots {st}{txt if st == 0 else ''}"}
    rb = Robots(txt if st == 200 and "<html" not in txt[:300].lower() else "")
    if rb.noai: return {**o, "state": "refuse les robots d'IA"}
    if not rb.ok(f"https://{host}/"): return {**o, "state": "refuse les robots"}
    o["delay"] = rb.delay
    a = f"https://{host}/api/catalog_system/pub/products/search?_from=0&_to=9"
    if rb.ok(a):
        s, t, _ = get(a)
        if s in (200, 206) and t.startswith("["):
            try:
                L = json.loads(t); eans = [i.get("ean") for p in L for i in p.get("items", [])]
                o.update(state="vtex", n=len(L), ean=sum(bool(e) and len(str(e)) >= 8 for e in eans), ing=sum(bool(ING.search(json.dumps(p, ensure_ascii=False))) for p in L)); return o
            except ValueError: pass
    a = f"https://{host}/products.json?limit=5"
    if rb.ok(a):
        s, t, _ = get(a)
        if s == 200 and t.startswith('{"products"'): o["shopify"] = len(json.loads(t)["products"])
    queue = rb.maps[:6] or [f"https://{host}/sitemap.xml", f"https://{host}/sitemap_index.xml"]
    seen, urls = set(), []
    for _ in range(9):
        if not queue or len(urls) > 3000: break
        queue.sort(key=lambda u: -bool(re.search(r"prod|item|artic|sku|p-\d", u, re.I)))
        m = queue.pop(0)
        if m in seen: continue
        seen.add(m); s, t, _ = get(m, 15)
        o.setdefault("map", s) if s != 200 else o.update(map=200)
        locs = [x.strip().replace("&amp;", "&") for x in re.findall(r"<loc>\s*(?:<!\[CDATA\[)?([^<\]]+)", t)]
        if "<sitemapindex" in t[:2000]: queue += locs[:60]; o["maps"] = o.get("maps", 0) + len(locs)
        else: urls += locs
    o["urls"] = len(urls)
    prod = [u for u in urls if re.search(r"/(p|product|products|produto|produtos|producto|productos|produit|produits|prodotto|produkt|produkte|item|dp|pd|artikel|toode|tuote|prekes?|urun)[/s-]|\d{4,}", u, re.I) and rb.ok(u)] or [u for u in urls if rb.ok(u)]
    random.seed(1); pick = random.sample(prod, min(4, len(prod))); o["prod"] = len(prod); hits = []
    for u in pick:
        s, t, _ = get(u); hits.append(dict(s=s, g=len(gtins(t)), ld='"Product"' in t, gl=bool(re.search(r'gtin|"ean', t, re.I)), i=bool(ING.search(t)), n=bool(NUT.search(t)), len=len(t)))
        time.sleep(max(.5, min(rb.delay, 3)))
    o["hits"] = hits; o["ex"] = pick[:2]
    ok = [h for h in hits if h["s"] == 200]
    o["state"] = "pages" if any(h["g"] and (h["gl"] or h["g"] < 4) for h in ok) else "sans code" if ok else "pages bloquees" if hits else "pas de plan"
    return o
if __name__ == "__main__":
    jobs = [(l.split()[0], h) for l in open(sys.argv[1]) if l.strip() for h in l.split()[1:] if "." in h]
    with open(sys.argv[2], "w") as f, ThreadPoolExecutor(60) as ex:
        def run(j):
            try: r = probe(*j)
            except Exception as e: r = {"cc": j[0], "host": j[1], "state": "erreur " + repr(e)[:80]}
            f.write(json.dumps(r, ensure_ascii=False) + "\n"); f.flush()
        list(ex.map(run, jobs))
