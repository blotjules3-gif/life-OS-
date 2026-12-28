#!/usr/bin/env python3
"""Lit les fiches produit des magasins qui l'acceptent (voir probe.py) et garde le texte utile.

  crawl.py shops.json dossier/ [--part i/n] [--limit N]

Une ligne par fiche dans dossier/<magasin>.jsonl.gz: code-barres, nom, marque, photo, rayon, et le
passage qui parle d'ingredients et de valeurs. AUCUNE note ni valeur n'est decidee ici: parse.py
le fait, et peut etre relance sans relire les sites.
Robot declare, robots.txt respecte, une requete a la fois par magasin (4 au plus, champ workers). Un site qui refuse
(403, 429) plusieurs fois de suite est laisse tranquille. Arret et reprise sans rien perdre."""
import gzip, hashlib, html, json, os, random, re, sys, threading, time, urllib.parse
from parse import parse
from probe import Robots, get, gtins

ING = re.compile(r"ingredi|ingrédient|composi[cçt]|composition|zutaten|sk[lł]adniki|slo[zž]en|zlo[zž]en|sastojci|sastav|sestavine|összetev|ainesosat|koostis|sast[āa]v|sud[ėe]t|συστατικ|състав|съставки|состав|склад|içindekiler|içerik|原材料|配料|成分|원재료|ส่วนประกอบ|thành phần|komposisi|רכיב|المكونات|ინგრედიენტ|բաղադր|sammensetning|indholdsfortegnelse|innehåll|ingredienser", re.I)
NUT = re.compile(r"kcal|ккал|nutri[ct]|nährwert|voedingswaarde|энергет|enerģ|energin|energia|énergie|wartoś[cć]i? odżyw|besin değer|栄養|营养|營養|영양|โภชนาการ|dinh dưỡng|תזונתי|næring|tápérték|hranilna|hranjiv|výživov|διατροφ|хранител|харчов", re.I)
# Rayons sans rien a noter, dans l'adresse de la fiche.
SKIP = re.compile(r"brinquedo|tecnologia|papelaria|livraria|eletrodomestic|automovel|bricolage|jogos|vestuario|roupa|calcado|spielzeug|jouet|toys?/|electronic|elektronik|clothing|apparel|furniture|m[oö]bel|mobilier|libros|books|livres|juguete|hrack|zabawk|igrac|jucari|televisor|telefon|smartphone|bekleidung|garden|jardin(?!e)|kladivo|naradi|geschirr|haushaltsger|/hra?c|gift-?card|promocoes|campanha|receita|recipe|rezept|recette|/blog|/news|/magazin|/loja|/store/", re.I)
PRODUCT = re.compile(r"/(p|product|products|produto|produtos|producto|productos|produit|produits|prodotto|prodotti|produkt|produkte|produkter|produse|proizvod|izdelek|item|dp|pd|artikel|toode|toodet|tooted|produkti|prekes?|tuote|urun|goods|good)[/s-]|\d{4,}|\.html$|/p$", re.I)
TAG = re.compile(r"<[^>]+>")

def text_of(h):
    h = re.sub(r"(?is)<(script|style|noscript|svg|template)\b.*?</\1>", " ", h)
    h = re.sub(r"(?i)</(p|li|td|th|tr|h[1-6]|div|dt|dd|section|span)>|<br[^>]*>", "\n", h)
    t = html.unescape(TAG.sub(" ", h))
    return re.sub(r"\s*\n\s*", "\n", re.sub(r"[ \t\u00a0\u3000\r]+", " ", t)).strip()

def excerpt(t, limit=4200):
    L, keep = t.split("\n"), set()
    for i, l in enumerate(L):
        if ING.search(l) or NUT.search(l): keep.update(range(max(0, i - 1), min(len(L), i + 26)))
    out, n, last = [], 0, None
    for i in sorted(keep):
        s = L[i][:2500]
        if s == last: continue
        out.append(s); last = s; n += len(s) + 1
        if n > limit: break
    return "\n".join(out)[:limit]

def hidden(h, limit=4200):
    """Donnees rangees dans un script (sites Next, Nuxt...): les passages autour des memes mots."""
    out, n = [], 0
    for m in re.finditer(r'(?i)"[^"]{0,40}(ingredi|nutri|sastojci|sestavine|composi|sudet|koostis|energ)[^"]{0,40}"\s*:', h):
        if out and m.start() < out[-1][1]: continue
        a = m.start(); out.append((a, a + 1500)); n += 1500
        if n >= limit: break
    s = "\n".join(h[a:b] for a, b in out)
    s = re.sub(r"\\u([0-9a-fA-F]{4})", lambda m: chr(int(m[1], 16)), s).replace('\\"', '"').replace("\\n", "\n").replace("\\/", "/")
    return html.unescape(TAG.sub(" ", s))[:limit]

def products(h):
    """Objets Product et fil d'Ariane des donnees schema.org."""
    P, crumbs = [], []
    def walk(o, depth=0):
        if depth > 12: return
        if isinstance(o, list):
            for x in o: walk(x, depth + 1)
        elif isinstance(o, dict):
            t = o.get("@type"); t = t if isinstance(t, list) else [t]
            if any(isinstance(x, str) and x.lower() in ("product", "productgroup", "drug", "dietarysupplement", "individualproduct") for x in t): P.append(o)
            elif "BreadcrumbList" in t:
                for e in o.get("itemListElement") or []:
                    if isinstance(e, dict):
                        n = e.get("name") or (e.get("item") or {}).get("name") if isinstance(e.get("item"), dict) or e.get("name") else None
                        if isinstance(n, str): crumbs.append(n)
                return
            elif "ItemList" in t: return
            for k, v in o.items():
                if k not in ("isRelatedTo", "isSimilarTo", "review", "offers"): walk(v, depth + 1)
    for m in re.finditer(r"(?is)<script[^>]+application/ld\+json[^>]*>(.*?)</script>", h):
        s = m[1].strip()
        try: walk(json.loads(s, strict=False))
        except ValueError:
            try: walk(json.loads(html.unescape(s), strict=False))
            except ValueError: pass
    return P, crumbs

def first(x):
    while isinstance(x, list): x = x[0] if x else None
    if isinstance(x, dict): x = x.get("name") or x.get("url") or x.get("contentUrl") or x.get("@id")
    return x if isinstance(x, str) else None

def valid(s):
    g = gtins(str(s or "").strip())
    return next(iter(g)) if len(g) == 1 else None

LABELLED = re.compile(r"""(?ix)(?:gtin(?:8|12|13|14)?|\bean(?:13|code|_code|-code|s)?|barcode|bar_code|upc|codigo\ de\ barras|kod\ kreskowy|штрихкод|vonalkód|čárový\ kód|cod\ de\ bare)["'\\]*\s*(?:</?[^>]{0,60}>\s*){0,4}[:=\s>"'\\\[(]{0,8}(?:content=["'])?\s*(\d{8,14})(?!\d)""")
def meta(h, name):
    m = re.search(r'<meta[^>]+(?:property|name|itemprop)=["\']%s["\'][^>]*?content=["\']([^"\']+)' % re.escape(name), h, re.I) or re.search(r'<meta[^>]+content=["\']([^"\']+)["\'][^>]*?(?:property|name|itemprop)=["\']%s["\']' % re.escape(name), h, re.I)
    return html.unescape(m[1]) if m else None

def record(url, h):
    P, crumbs = products(h)
    p = P[0] if P else {}
    code = how = None
    for k in ("gtin13", "gtin", "gtin12", "gtin14", "gtin8", "ean", "productID", "mpn", "sku"):
        code = valid(first(p.get(k)) or p.get(k) if not isinstance(p.get(k), (dict,)) else None)
        if code: how = "ld"; break
    if not code:
        for o in (p.get("offers"), p.get("hasVariant")):
            for x in (o if isinstance(o, list) else [o]):
                if isinstance(x, dict) and not code:
                    code = next((c for c in (valid(x.get(k)) for k in ("gtin13", "gtin", "gtin12", "ean", "sku")) if c), None); how = "ld"
    if not code:
        code = next((c for c in map(valid, re.findall(r"\d{8,14}", urllib.parse.urlsplit(url).path)) if c), None); how = "url"
    if not code:
        near = [c for c in map(valid, LABELLED.findall(h) or re.findall(r"""(?i)\bean\w*["'\\]+\s*,.{0,90}?value["'\\:\s]{1,9}(\d{8,14})""", h)) if c]
        if near: code, how = near[0], "label" if len(set(near)) == 1 else "label+"
    if not code:
        g = gtins(h)
        if len(g) == 1: code, how = g.pop(), "seul"
    name = first(p.get("name")) or meta(h, "og:title") or (re.search(r"(?is)<h1[^>]*>(.*?)</h1>", h) or [None, None])[1]
    if not name: return None
    # A partir du titre: avant, c'est le menu, qui parle aussi de "nutrition" et d'ingredients.
    top = re.search(r"(?i)<h1\b", h)
    ex = excerpt(text_of(h[top.start():])) if top else ""
    if not (ING.search(ex) or NUT.search(ex)): ex = excerpt(text_of(h))
    ld = " ".join(str(p.get(k)) for k in ("nutrition", "ingredients", "activeIngredient") if p.get(k))
    if not (ING.search(ex) and NUT.search(ex)): ex = (ex + "\n" + hidden(h))[:6000]
    if not crumbs:
        # Rayon donne a l'outil de mesure du site (item_category, item_category2...).
        for a, b in re.findall(r"""item_category\d?(?:&quot;|\\?")\s*:\s*(?:&quot;([^&]{2,60}(?:&[a-z]+;[^&]{0,40})*?)&quot;|\\?"([^"\\]{2,80}))""", h)[:5]:
            w = html.unescape(a or b).strip()
            if w and w not in crumbs: crumbs.append(w)
    img = first(p.get("image")) or next((first(v.get("image")) for v in (p.get("hasVariant") or []) if isinstance(v, dict) and v.get("image")), None) or meta(h, "og:image")
    if not img:
        # Premiere photo du catalogue du site (Salesforce, Magento...), jamais un logo ni une icone.
        m = re.search(r"""https?://[^"'\s>]+(?:catalog|/products?/|/media/)[^"'\s>]*\.(?:jpe?g|png|webp)""", h)
        img = m[0] if m and not re.search(r"logo|icon|banner", m[0], re.I) else None
    return {"g": code, "how": how, "n": html.unescape(TAG.sub(" ", name)).strip()[:200], "b": (first(p.get("brand")) or "")[:80] or None,
            "i": urllib.parse.urljoin(url, img)[:400] if img else None, "c": crumbs[-5:] or ([first(p.get("category"))[:120]] if first(p.get("category")) else []),
            "d": html.unescape(TAG.sub(" ", first(p.get("description")) or meta(h, "og:description") or ""))[:400].strip() or None,
            "x": (ld[:800] + "\n" + ex).strip(), "u": url}

# Tous les magasins VTEX partagent les memes serveurs: un a la fois par processus, sinon ils refusent (429).
VTEX = threading.Semaphore(1)

# Des centaines de sites: quatorze a la fois par processus, dans l'ordre de shops.json.
ACTIVE = threading.Semaphore(14)

class Shop:
    def __init__(s, conf, out, limit):
        s.c, s.h, s.out, s.limit = conf, conf["host"], out, limit
        s.path = os.path.join(out, s.h); s.n = s.bad = 0
    def say(s, m): print(time.strftime("%H:%M:%S"), s.h, m, flush=True)
    def fetch(s, u, t=20):
        time.sleep(s.delay * random.uniform(.8, 1.3))
        for k in range(2):
            st, b, final = get(u, t, 25_000_000 if "sitemap" in u or u.endswith((".xml", ".gz")) else 3_000_000)
            if st in (429, 503): time.sleep(30 * (k + 1)); s.delay = min(8, s.delay * 1.5)
            elif st: break
            else: time.sleep(4)
        s.bad = s.bad + 1 if st in (0, 403, 429, 503) else 0
        return st, b
    def write(s, rec): s.f.write((json.dumps(rec, ensure_ascii=False) + "\n").encode())
    def run(s):
        with ACTIVE: s.go()
    def go(s):
        try:
            s.delay = 1; st, txt, _ = get(f"https://{s.h}/robots.txt")
            rb = s.rb = Robots(txt if st == 200 and "<html" not in txt[:300].lower() else "")
            if st in (0, 403, 429, 503) or rb.noai or not rb.ok(f"https://{s.h}/"): return s.say(f"refuse ({st})")
            s.delay = max(rb.delay, s.c.get("delay", .45))
            done = set(); dp = s.path + ".done"
            if os.path.exists(dp): done = set(open(dp).read().split())
            if "FIN" in done: return s.say("deja fini")
            s.f, s.df, s.done = gzip.open(s.path + ".jsonl.gz", "ab", 6), open(dp, "a"), done
            if s.c["kind"] == "vtex":
                with VTEX: s.delay = max(s.delay, 1.2); s.vtex()
            else: s.pages()
        except Exception as e: s.say("ERREUR " + repr(e)[:200])
        finally:
            for x in ("f", "df"):
                if hasattr(s, x): getattr(s, x).close()
    def mark(s, k): s.df.write(k + "\n"); s.df.flush() if s.n % 20 == 0 else None
    def pages(s):
        maps = s.rb.maps or [f"https://{s.h}/sitemap.xml", f"https://{s.h}/sitemap_index.xml"]
        seen, urls, q = set(), {}, list(maps)
        while q and len(urls) < s.c.get("urls", 150_000) and len(seen) < 700 and s.bad < 8:
            m = q.pop(0)
            if m in seen: continue
            seen.add(m); st, t = s.fetch(m, 60)
            locs = [html.unescape(x.strip()) for x in re.findall(r"<loc>\s*(?:<!\[CDATA\[)?\s*([^<\]\s]+)", t)]
            if "<sitemapindex" in t[:3000]:
                pr = [u for u in locs if re.search(r"prod|item|artic|artik|sku|goods|pdp|tuot|izdel", u, re.I) and not re.search(r"image|categ", u, re.I)]
                q += pr or [u for u in locs if not re.search(r"image|categ|blog|recipe|store|news|content|brand", u, re.I)]
            else:
                for u in locs: urls[u] = 1
        want = re.compile(s.c["match"], re.I) if s.c.get("match") else PRODUCT
        L = [u for u in urls if want.search(u) and not SKIP.search(u) and s.rb.ok(u)]
        # Des sites donnent la meme fiche en plusieurs langues: une seule, la plus locale.
        if s.c.get("drop"): L = [u for u in L if not re.search(s.c["drop"], u)]
        random.Random(7).shuffle(L); L = L[: s.c.get("max", 60_000)]
        if s.c.get("first"): L.sort(key=lambda u: not re.search(s.c["first"], u))
        if s.limit: L = L[: s.limit]
        total = len(urls); urls.clear()      # des centaines de milliers d'adresses: rendre la memoire
        s.say(f"{total} adresses, {len(L)} fiches, {len(s.done)} deja lues"); s.bad = 0; got = code = 0; known = {}
        todo = [(k, u) for k, u in ((hashlib.md5(u.encode()).hexdigest()[:12], u) for u in L) if k not in s.done]
        lock, stop, useful = threading.Lock(), [], [0]
        def work():
            nonlocal got, code
            while not stop:
                with lock:
                    if not todo: return
                    k, u = todo.pop(0)
                st, h = s.fetch(u)
                r = record(u, h) if st == 200 else None
                with lock:
                    s.n += 1
                    if r:
                        s.write(r); got += 1
                        # Un meme "code" sur plusieurs fiches est un numero du site, pas un produit.
                        if r["g"]: known[r["g"]] = known.get(r["g"], 0) + 1; code = len(known)
                    if st: s.mark(k)
                    if s.n % 200 == 0: s.f.flush()
                    if s.n % 1000 == 0: s.say(f"{s.n}, reste {len(todo)}, {code} codes")
                    if s.bad >= 12 and not stop: stop.append(1); s.say(f"s'arrete: {st} plusieurs fois ({got} fiches, {code} codes)")
                    if s.n <= 300 and r:
                        q = parse(r); useful[0] += bool(q and (q["ing"] or q["nut"]))
                    if s.n == 300 and useful[0] < 15 and not stop: stop.append(1); s.say(f"abandon: {useful[0]} compositions sur 300")
                    if s.n == 300 and code < 15 and not s.c.get("nocode"): stop.append(1); s.say(f"abandon: {code} codes sur 300")
        W = [threading.Thread(target=work) for _ in range(s.c.get("workers", 1))]
        [w.start() for w in W]; [w.join() for w in W]
        if stop: return
        if got and not s.limit: s.mark("FIN")
        s.say(f"fini: {got} fiches, {code} codes")
    def vtex(s):
        api = f"https://{s.h}/api/catalog_system/pub"
        for k in range(4):
            st, t = s.fetch(f"{api}/category/tree/3")
            if t.startswith("["): break
            time.sleep(60)
        if not t.startswith("["): return s.say(f"rayons illisibles ({st})")
        tree = json.loads(t); leaves = []
        def walk(n, path, names):
            path, names = path + [str(n["id"])], names + [n["name"]]
            if n.get("children"): [walk(c, path, names) for c in n["children"]]
            leaves.append(("/".join(path), names))
        for n in tree:
            if not SKIP.search(n["name"] + "/" + (n.get("url") or "")): walk(n, [], [])
        s.say(f"{len(leaves)} rayons"); seen = set(); code = 0
        for path, names in leaves:
            if path in s.done: continue
            for a in range(0, 2500, 50):
                st, t = s.fetch(f"{api}/products/search?fq=C:/{path}/&_from={a}&_to={a + 49}", 30)
                if st not in (200, 206): break
                try: L = json.loads(t)
                except ValueError: break
                new = 0
                for p in L:
                    if p.get("productId") in seen: continue
                    seen.add(p.get("productId")); new += 1
                    spec = {k: p.get(k) for k in (p.get("allSpecifications") or []) if p.get(k)}
                    x = "\n".join(f"{k}: {' '.join(map(str, v)) if isinstance(v, list) else v}" for k, v in spec.items())
                    x = html.unescape(TAG.sub(" ", x))[:5000]; d = html.unescape(TAG.sub(" ", str(p.get("description") or "")))[:1500]
                    for it in (p.get("items") or [])[:12]:
                        g = valid(it.get("ean")); code += bool(g); im = (it.get("images") or [{}])[0]
                        s.write({"g": g, "how": "ld", "n": (it.get("nameComplete") or p.get("productName") or "")[:200], "b": p.get("brand"), "i": im.get("imageUrl"), "c": names, "d": d[:400], "x": x + ("\n" + d if ING.search(d) or NUT.search(d) else ""), "u": p.get("link")})
                if len(L) < 50 or (a and not new) or s.bad >= 12 or (s.limit and len(seen) > s.limit): break
            if s.bad >= 12: return s.say(f"s'arrete ({len(seen)} produits)")
            s.n += 1; s.mark(path); s.f.flush()
            if s.limit and len(seen) > s.limit: return s.say(f"essai: {len(seen)} produits, {code} codes")
        s.mark("FIN"); s.say(f"fini: {len(seen)} produits, {code} codes")

if __name__ == "__main__":
    a = sys.argv; limit = int(a[a.index("--limit") + 1]) if "--limit" in a else 0
    shops = json.load(open(a[1])); os.makedirs(a[2], exist_ok=True)
        # Un magasin confie a une autre machine (champ "on") n'est lu que la-bas.
    here = a[a.index("--on") + 1] if "--on" in a else None
    shops = [s for s in shops if s.get("on") == here]
    if "--part" in a: i, n = map(int, a[a.index("--part") + 1].split("/")); shops = shops[i::n]
    if "--only" in a: o = a[a.index("--only") + 1].split(","); shops = [s for s in shops if s["host"] in o]
    T = [threading.Thread(target=Shop(s, a[2], limit).run) for s in shops]
    for t in T: t.start(); time.sleep(.05)          # garde l'ordre d'arrivee
    [t.join() for t in T]
