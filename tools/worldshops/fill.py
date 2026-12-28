#!/usr/bin/env python3
"""Complete les fiches sans composition avec ce que Google trouve ailleurs (Serper), sans IA.

  fill.py trous.jsonl sortie.jsonl.gz [--max N] [--keys NOM,NOM]

Pour chaque produit (code, nom, marque): une recherche par code-barres, puis une par nom si rien. Une page est gardee
seulement si elle cite CE code-barres, ou si elle a la meme marque et exactement les memes mots de nom (build.same_as).
robots.txt respecte. Un produit deja cherche n'est pas repaye."""
import gzip, json, os, re, sys, threading, time, urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor
from build import same_as
from crawl import record
from parse import fold, parse
from probe import Robots, get
CRED = ["/Users/Shared/Claude/.credentials/serper.env", "/Users/Shared/Claude/.credentials/serper-produits.env"]     # la 2e: les cles de Theo pour ce travail
LANG = {"PT": ("pt", "pt-pt", "ingredientes informação nutricional"), "ES": ("es", "es", "ingredientes información nutricional"), "FR": ("fr", "fr", "ingrédients valeurs nutritionnelles"), "DE": ("de", "de", "Zutaten Nährwerte"),
        "IT": ("it", "it", "ingredienti valori nutrizionali"), "BR": ("br", "pt-br", "ingredientes informação nutricional"), "PL": ("pl", "pl", "składniki wartości odżywcze")}
SKIP = re.compile(r"(^|\.)(facebook|instagram|tiktok|youtube|pinterest|x|twitter|wikipedia|amazon|ebay|olx|openfoodfacts)\.")
# --once: le code-barres seulement. Mesure: la premiere recherche trouve 1 fois sur 2, la deuxieme 1 fois sur 8.
ONCE = "--once" in sys.argv
lock = threading.Lock(); robots = {}; stats = {"recherches": 0, "par code": 0, "par nom": 0, "rien": 0}

def lines(path):
    """Fichier peut-etre encore en cours d'ecriture: la fin coupee est ignoree."""
    try:
        for l in gzip.open(path, "rt", encoding="utf-8"):
            try: yield json.loads(l)
            except ValueError: pass
    except (EOFError, OSError): return

def keys(names):
    t = "\n".join(open(f).read() for f in CRED if os.path.exists(f))
    return [m[1] for m in (re.search(rf"^{n}=\s*[\"']?([0-9a-f]{{40}})", t, re.M) for n in names) if m]

def search(q, cc):
    gl, hl, _ = LANG.get(cc, ("us", "en", "ingredients"))
    while KEYS:
        k = KEYS[0]
        r = urllib.request.Request("https://google.serper.dev/search", data=json.dumps({"q": q, "gl": gl, "hl": hl, "num": 10}).encode(), headers={"X-API-KEY": k, "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(r, timeout=20) as f:
                with lock: stats["recherches"] += 1
                return [x["link"] for x in json.load(f).get("organic", []) if x.get("link", "").startswith("https")]
        except urllib.error.HTTPError as e:
            if e.code in (400, 402, 403):           # cle vide: la suivante
                with lock:
                    if KEYS and KEYS[0] == k: KEYS.pop(0)
                continue
            time.sleep(3); return []
        except Exception: return []
    return None

def page(u):
    host = urllib.parse.urlsplit(u).netloc
    if SKIP.search(host): return None
    if host not in robots:
        st, t, _ = get(f"https://{host}/robots.txt"); robots[host] = Robots(t if st == 200 and "<html" not in t[:300].lower() else "") if st not in (0, 403, 429, 503) else None
    if not robots[host] or not robots[host].ok(u): return None
    st, h, _ = get(u, 12)
    return record(u, h) if st == 200 else None

def one(q):
    cc = q["cc"]; words = LANG.get(cc, ("", "", "ingredients"))[2]; me = same_as(q); best = None; tried = set()
    for query in (q["g"].lstrip("0"),) if ONCE else (q["g"].lstrip("0"), f'{q["b"] or ""} {q["n"]} {words}'):
        L = search(query, cc)
        if L is None: return None
        for u in [u for u in L if u not in tried and urllib.parse.urlsplit(u).netloc != q["s"]][:5]:
            tried.add(u); r = page(u)
            if not r: continue
            p = parse(r)
            if not p or not (p["ing"] or p["nut"]): continue
            # Sur un site inconnu, un seul mot n'est une liste que s'il est dans le nom ("Pimenta branca").
            if p["ing"] and len(re.split(r"[,;]", p["ing"])) < 3 and not set(re.findall(r"[^\W\d_]{4,}", fold(p["ing"]))) <= set(re.findall(r"[^\W\d_]{4,}", fold(q["n"]))): p["ing"] = None
            if not (p["ing"] or p["nut"]): continue
            exact = q["g"] in re.sub(r"[\s-]", "", json.dumps(r, ensure_ascii=False)) or str(r["g"] or "").zfill(13) == q["g"]
            if not exact:
                other = same_as({"n": p["n"], "b": q["b"]})
                if not me or not other or other[1] != me[1] or fold(q["b"]).replace(" ", "") not in fold(json.dumps([p["n"], p["b"], r["d"]], ensure_ascii=False)).replace(" ", ""): continue
            c = {"g": q["g"], "ing": p["ing"], "nut": p["nut"], "u": u, "by": "code" if exact else "nom"}
            if not best: best = c
            else:
                for f in ("ing", "nut"): best[f] = best[f] or c[f]
            if best["ing"] and (best["nut"] or q["k"] in ("cosmetic", "household", "pet", "supplement")): return best
        if best: break
    return best or {"g": q["g"], "by": None}

if __name__ == "__main__":
    a = sys.argv; out = a[2]; n = int(a[a.index("--max") + 1]) if "--max" in a else 10**9
    KEYS = keys((a[a.index("--keys") + 1] if "--keys" in a else "SERPER_API_KEY_40").split(","))
    done = set()
    if os.path.exists(out): done = {r["g"] for r in lines(out)}
    todo = [q for q in map(json.loads, open(a[1])) if q["g"] not in done][:n]
    with gzip.open(out, "at") as w, ThreadPoolExecutor(10) as ex:
        def run(q):
            try: r = one(q)
            except Exception as e: print("erreur", repr(e)[:120]); return
            if r is None: return
            with lock:
                stats["par " + r["by"] if r["by"] else "rien"] += 1; w.write(json.dumps(r, ensure_ascii=False) + "\n"); w.flush()
                if len(todo) <= 100 and r["by"]: print(q["n"][:46], "|", r["by"], "|", (r["ing"] or "-")[:60], "|", r["nut"], "|", urllib.parse.urlsplit(r["u"]).netloc)
        list(ex.map(run, todo))
    print(stats)
