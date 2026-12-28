#!/usr/bin/env python3
"""Reunit magasins et bases officielles en un catalogue de petits fichiers, lus par le serveur.

  build.py sortie/ [--raw dossier]... [--official fichier.jsonl.gz]... [--meds medicines.jsonl]...

sortie/c/<n>.json : fiches par code-barres, n = code % 8192. {code: [nom, marque, type, photo, ingredients, valeurs, source, pays, principes actifs, doses, categorie]}
sortie/w/<n>.json : mots des noms -> [code, nom, marque, type], n = fnv(mot) % 4096. Chaque fiche est rangee sous ses mots les plus rares.
sortie/about.json : bilan par pays et par source, affiche dans l'app."""
import collections, gzip, hashlib, json, os, re, shutil, sys, time
from concurrent.futures import ProcessPoolExecutor
from official import micros
from parse import fold, load, parse
SHARDS, WORDS, PER_WORD = 8192, 4096, 1500

def shop(job):
    """Fiches propres d'un magasin. Deja lues la derniere fois: gardees, seules les nouvelles sont analysees."""
    host, cc, paths, cache = job; os.nice(10); P, n = [], 0
    version = hashlib.md5(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "parse.py"), "rb").read()).hexdigest()[:8]
    path = os.path.join(cache, host + ".json.gz"); done = {}
    if os.path.exists(path):
        old = json.load(gzip.open(path, "rt", encoding="utf-8"))
        if old["version"] == version: P, done = old["P"], old["done"]
    for p in paths:
        skip = done.get(p, 0); i = 0
        for i, r in enumerate(load(p), 1):
            if i > skip:
                q = parse(r)
                if q: P.append(q)
        done[p] = max(i, skip); n += done[p]
    with gzip.open(path + ".new", "wt", encoding="utf-8", compresslevel=3) as w: json.dump({"version": version, "done": done, "P": P}, w, ensure_ascii=False)
    os.replace(path + ".new", path)
    seen, count, out = set(), {}, []
    for q in P:
        if q["g"]: count.setdefault(q["g"], set()).add(fold(q["n"])[:40])
    # Un code trouve sur plusieurs produits differents est un numero du site.
    for q in P:
        if q["g"] and (q["g"], q["u"]) not in seen and len(count[q["g"]]) <= (1 if q["how"] in ("seul", "label+") else 3):
            seen.add((q["g"], q["u"])); q["cc"], q["s"] = cc, host; out.append(q)
    return host, n, out, [{"k": q["k"], "nut": bool(q["nut"])} for q in P]

def ean(g):
    g = str(g).zfill(13); return g if len(g) == 13 else None

def nice(n):
    """"CREATINA PROZIS 150G" -> "Creatina Prozis 150g": les magasins ecrivent en capitales."""
    if not n or sum(c.isupper() for c in n) < .7 * max(1, sum(c.isalpha() for c in n)): return n
    small = {"de", "da", "do", "das", "dos", "e", "com", "sem", "em", "para", "et", "du", "des", "la", "le", "au", "aux", "avec", "sans", "con", "sin", "y", "el", "und", "mit", "of", "and", "with", "in"}
    out = [w.lower() if (w.lower() in small and i) or re.match(r"\d", w) else w if len(w) <= 3 and "&" in w else w[:1] + w[1:].lower() for i, w in enumerate(n.split(" "))]
    return " ".join(out)

def words(n, b):
    out = []
    for w in re.split(r"[^\w]+", fold(f"{b or ''} {n}")):
        if len(w) >= 3 and not w.isdigit() or re.search(r"[\u3040-\u9fff\uac00-\ud7af]", w): out.append(w)
    # Japonais, chinois, thai: pas d'espaces, donc des paires de signes.
    for w in list(out):
        if re.search(r"[\u3040-\u9fff\u0e00-\u0e7f]", w) and len(w) > 2: out.remove(w); out += [w[i: i + 2] for i in range(len(w) - 1)]
    return list(dict.fromkeys(out))

def fnv(s):
    h = 2166136261
    for c in s.encode(): h = ((h ^ c) * 16777619) & 0xFFFFFFFF
    return h

def full(q):
    k, n = q["k"], q["nut"]
    if k in ("cosmetic", "household", "medicine", "supplement", "pet"): return 2 * bool(q["ing"])
    return bool(q["ing"]) + bool(n and None not in (n[0], n[2], n[4], n[5]))

def better(a, b):
    """Garde la fiche la plus complete et complete ses trous avec l'autre."""
    if (full(b), bool(b["i"]), len(b["ing"] or "")) > (full(a), bool(a["i"]), len(a["ing"] or "")): a, b = b, a
    same = a["k"] == b["k"] or {a["k"], b["k"]} <= {"food", "drink", "supplement"}
    for f in ("i", "b", "c") + (("ing", "nut", "act", "m") if same else ()):
        if not a.get(f) and b.get(f): a[f] = b[f]
    a.setdefault("ccs", {a["cc"]}).update(b.get("ccs") or {b["cc"]})
    return a

def main():
    a = sys.argv; out = a[1]; opt = lambda n: [a[i + 1] for i, x in enumerate(a) if x == n]
    here = os.path.dirname(os.path.abspath(__file__)); shops = {s["host"]: s["cc"] for s in json.load(open(os.path.join(here, "shops.json")))}
    files = collections.defaultdict(list); cache = (opt("--cache") or [out.rstrip("/") + "-cache"])[0]; os.makedirs(cache, exist_ok=True)
    for d in opt("--raw"):
        for f in sorted(os.listdir(d)):
            if f.endswith(".jsonl.gz") and f[:-9] in shops: files[f[:-9]].append(os.path.join(d, f))
    B, about = {}, {"shops": {}, "date": time.strftime("%Y-%m-%d")}
    def add(q):
        g = ean(q["g"])
        if g: B[g] = better(B[g], q) if g in B else q
    with ProcessPoolExecutor(int((opt("--procs") or [3])[0])) as ex:
        for host, n, L, P in ex.map(shop, [(h, shops[h], p, cache) for h, p in sorted(files.items(), key=lambda x: -sum(map(os.path.getsize, x[1])))]):
            for q in L: add(q)
            fk = [q for q in P if q["k"] in ("food", "drink")]
            print(f"{shops[host]} {host[:30]:30} {n:6} lues {len(L):6} avec code, ingredients {100 * sum(bool(q['ing']) for q in L) // (len(L) or 1):3} %, aliments avec valeurs {100 * sum(bool(q['nut']) for q in fk) // (len(fk) or 1):3} %", dict(collections.Counter(q["k"][:4] for q in L)), flush=True)
            if L: about["shops"][host] = {"cc": shops[host], "n": len({q["g"] for q in L})}
    print(len(B), "codes des magasins", flush=True)
    for f in opt("--official"):
        n = 0
        with gzip.open(f, "rt", encoding="utf-8") as h:
            for l in h:
                q = json.loads(l); q["cc"] = "US"; n += 1
                if q.get("act"): q["m"] = {**(micros(q["act"]) or {}), **(q.get("m") or {})} or None
                add(q)
        about["shops"][q["s"]] = {"cc": "US", "n": n}
    for f in opt("--meds"):
        c = collections.Counter()
        for l in (gzip.open if f.endswith(".gz") else open)(f, "rt", encoding="utf-8"):
            q = json.loads(l)
            q.update(k="medicine", i=None, nut=None, s=q["src"], c=" · ".join(x for x in (q.get("form"), q.get("route")) if x) or None, med=1)
            c[(q["src"], q["cc"])] += 1; g = ean(q["g"])
            if g:
                if g in B: q["i"] = B[g]["i"]          # photo du magasin, texte de la base officielle
                B[g] = q
        for (s, cc), n in c.items(): about["shops"][s] = {"cc": cc, "n": n}
    print(len(B), "codes en tout", flush=True)
    kinds, ccs = collections.Counter(), collections.Counter(); C = [dict() for _ in range(SHARDS)]; freq = collections.Counter(); W = {}
    for g, q in B.items():
        kinds[q["k"]] += 1
        for cc in q.get("ccs") or {q["cc"]}: ccs[cc] += 1
        src = q["u"] or {"USDA FoodData Central": "https://fdc.nal.usda.gov/"}.get(q["s"])
        if q["k"] == "pet" and q.get("ana"): q["act"] = [q["ana"]]
        q["n"], q["b"] = nice(q["n"]), nice(q["b"]) if q["b"] and len(q["b"]) > 4 else q["b"]
        # Nom reduit a "750 G": la marque devient le nom.
        if q["b"] and not re.search(r"[^\W\d_]{3}", q["n"]): q["n"] = f'{q["b"]} {q["n"]}'
        rec = [q["n"], q["b"], q["k"], q["i"], q["ing"], q["nut"], src, q["cc"], (q.get("act") or None) and q["act"][:25], q.get("m"), (q.get("c") or None) and q["c"][:80], q["s"]]
        while rec[-1] is None: rec.pop()
        C[int(g) % SHARDS][g] = rec
        W[g] = words(q["n"], q["b"]); freq.update(W[g])
    idx = [collections.defaultdict(list) for _ in range(WORDS)]
    order = sorted(B, key=lambda g: (-full(B[g]), not B[g]["i"], B[g]["s"] == "USDA FoodData Central"))     # les fiches utiles d'abord
    for g in order:
        q = B[g]
        for w in sorted(W[g], key=lambda w: freq[w])[:5]:
            L = idx[fnv(w) % WORDS][w]
            if len(L) < PER_WORD: L.append([g, q["n"][:90], (q["b"] or "")[:30] or None, q["k"]])
    for d in ("c", "w"): shutil.rmtree(os.path.join(out, d), ignore_errors=True); os.makedirs(os.path.join(out, d))
    size = 0
    for d, S in (("c", C), ("w", idx)):
        for i, o in enumerate(S):
            s = json.dumps(o, ensure_ascii=False, separators=(",", ":")).encode(); size += len(s)
            with open(os.path.join(out, d, f"{i}.json"), "wb") as h: h.write(s)
    about.update(total=len(B), kinds=dict(kinds), countries=dict(ccs.most_common()), complete=sum(full(q) == 2 for q in B.values()), photos=sum(bool(q["i"]) for q in B.values()))
    json.dump(about, open(os.path.join(out, "about.json"), "w"), ensure_ascii=False)
    print({k: about[k] for k in ("total", "complete", "photos", "kinds", "countries")}, f"{size / 1e6:.0f} Mo, plus gros mot {max(max((len(json.dumps(v)) for v in o.values()), default=0) for o in idx) // 1000} Ko")
if __name__ == "__main__": main()
