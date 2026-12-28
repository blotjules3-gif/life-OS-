#!/usr/bin/env python3
"""Trouve, pays par pays, les sites ouverts qui affichent les codes-barres.

  discover.py sortie.jsonl --keys NOM,NOM [--per 24]

Par pays: des produits connus d'Open Food Facts, leur code cherche sur Google (Serper), et les sites qui repondent. Chaque site
nouveau est ensuite teste par probe.py. Un credit par code: bien moins cher que chercher les produits un par un."""
import collections, json, re, sys, time, urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor
import fill
from probe import probe
COUNTRIES = {"FR": "france", "ES": "spain", "IT": "italy", "DE": "germany", "AT": "austria", "CH": "switzerland", "BE": "belgium", "NL": "netherlands", "LU": "luxembourg", "GB": "united-kingdom", "IE": "ireland", "DK": "denmark", "SE": "sweden", "NO": "norway",
  "FI": "finland", "IS": "iceland", "EE": "estonia", "LV": "latvia", "LT": "lithuania", "PL": "poland", "CZ": "czech-republic", "SK": "slovakia", "HU": "hungary", "RO": "romania", "BG": "bulgaria", "GR": "greece", "CY": "cyprus", "MT": "malta", "HR": "croatia",
  "SI": "slovenia", "RS": "serbia", "BA": "bosnia-and-herzegovina", "MK": "north-macedonia", "AL": "albania", "UA": "ukraine", "MD": "moldova", "RU": "russia", "GE": "georgia", "KZ": "kazakhstan", "TR": "turkey", "IL": "israel", "AE": "united-arab-emirates",
  "SA": "saudi-arabia", "QA": "qatar", "LB": "lebanon", "EG": "egypt", "MA": "morocco", "DZ": "algeria", "TN": "tunisia", "SN": "senegal", "CI": "cote-d-ivoire", "NG": "nigeria", "KE": "kenya", "ZA": "south-africa", "MU": "mauritius", "RE": "reunion",
  "CA": "canada", "US": "united-states", "MX": "mexico", "BR": "brazil", "AR": "argentina", "CL": "chile", "PE": "peru", "CO": "colombia", "EC": "ecuador", "UY": "uruguay", "BO": "bolivia", "CR": "costa-rica", "PA": "panama", "DO": "dominican-republic",
  "JP": "japan", "KR": "south-korea", "TW": "taiwan", "HK": "hong-kong", "TH": "thailand", "VN": "vietnam", "ID": "indonesia", "MY": "malaysia", "SG": "singapore", "PH": "philippines", "IN": "india", "PK": "pakistan", "LK": "sri-lanka", "BD": "bangladesh",
  "AU": "australia", "NZ": "new-zealand", "NC": "new-caledonia", "PF": "french-polynesia", "PG": "papua-new-guinea", "FJ": "fiji"}

def codes(tag, n):
    q = urllib.parse.urlencode({"q": f'countries:"en:{tag}"', "page_size": 100, "fields": "code", "sort_by": "-unique_scans_n"})
    for k in range(3):
        try:
            r = urllib.request.Request("https://search.openfoodfacts.org/search?" + q, headers={"User-Agent": "LifeOS-catalog/1.0"})
            L = [h["code"] for h in json.load(urllib.request.urlopen(r, timeout=25))["hits"] if len(h.get("code", "")) in (12, 13)]
            return L[:: max(1, len(L) // n)][:n]
        except Exception: time.sleep(3 * (k + 1))
    return []

def country(cc):
    fill.LANG.setdefault(cc, (cc.lower().replace("gb", "uk"), "en", "")); c = collections.Counter()
    for g in codes(COUNTRIES[cc], PER):
        for u in fill.search(g.lstrip("0"), cc) or []:
            h = urllib.parse.urlsplit(u).netloc
            if not fill.SKIP.search(h): c[h] += 1
    return cc, c

if __name__ == "__main__":
    a = sys.argv; PER = int(a[a.index("--per") + 1]) if "--per" in a else 24; fill.KEYS = fill.keys(a[a.index("--keys") + 1].split(","))
    have = {s["host"] for s in json.load(open("shops.json"))} | {h for l in open("candidates.txt") for h in l.split()[1:]}
    seen = {}
    with ThreadPoolExecutor(8) as ex:
        for cc, c in ex.map(country, COUNTRIES):
            for h, n in c.items():
                if h not in have and (h not in seen or n > seen[h][1]): seen[h] = (cc, n)
    print(fill.stats["recherches"], "recherches,", len(seen), "sites nouveaux", flush=True)
    with open(a[1], "w") as w, ThreadPoolExecutor(50) as ex:
        def run(x):
            try: r = probe(x[1][0], x[0])
            except Exception as e: r = {"cc": x[1][0], "host": x[0], "state": "erreur " + repr(e)[:60]}
            r["vu"] = x[1][1]; w.write(json.dumps(r, ensure_ascii=False) + "\n"); w.flush()
        list(ex.map(run, seen.items()))
    print("fini", flush=True)
