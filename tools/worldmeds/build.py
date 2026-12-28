#!/usr/bin/env python3
"""Build one file of medicines from official public data, country by country.

    python3 -I build.py              all sources
    python3 -I build.py CH NO        only these sources (the others keep their last result)

Raw files are kept in <out>/<source>/ and used again on the next run: delete a
folder to download it again. Each source writes <out>/parts/<CC>.jsonl, then the
parts are merged into medicines.jsonl (rows with a barcode) and nocode.jsonl.

A barcode is never guessed. It is read from the source, or (Switzerland only)
built with the documented rule 7680 + authorisation no. + pack code + check digit.
"""
import collections, csv, datetime, html, io, json, os, re, sys, time
import urllib.error, urllib.parse, urllib.request, zipfile

try:
    import openpyxl
except ImportError:
    sys.exit("openpyxl is needed: python3 -m pip install openpyxl")

UA = "ProductLookupBot/1.0"
OUT = os.environ.get("MEDS_OUT", "/private/tmp/claude-502/s/470275228063/scratchpad/meds")
BIG = 200 * 1024 * 1024  # raw files over this size are deleted once read
csv.field_size_limit(10 ** 8)


# ---------- tools ----------

def fetch(url, headers=None, data=None, timeout=300):
    req = urllib.request.Request(url, data=data, headers={"User-Agent": UA, **(headers or {})})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(req, timeout=timeout) as r:
                return r.read(), r.headers
        except urllib.error.HTTPError as e:
            if e.code in (401, 403, 404, 429):  # a refusal is final, we do not work around it
                raise
            if attempt == 2:
                raise
        except OSError:
            if attempt == 2:
                raise
        time.sleep(3 * (attempt + 1))


def download(src, name, url, **kw):
    """Save url to <out>/<src>/<name> unless it is already there. Returns the path."""
    path = os.path.join(OUT, src, name)
    if not os.path.exists(path) or not os.path.getsize(path):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        body, _ = fetch(url, **kw)
        with open(path + ".tmp", "wb") as f:
            f.write(body)
        os.replace(path + ".tmp", path)
    return path


def drop_if_big(path):
    if os.path.getsize(path) > BIG:
        os.remove(path)


def text(url):
    return fetch(url)[0].decode("utf-8", "replace")


def clean(s):
    s = re.sub(r"\s+", " ", str(s if s is not None else "")).strip()
    return s if s and not re.fullmatch(r"[-–. ]+|N\.D\.|null|None|undefined", s) else None


def join(*parts, sep=" "):
    return sep.join(p for p in map(clean, parts) if p)


def check_digit(body12):
    return str((10 - sum(int(c) * (3 if i % 2 else 1) for i, c in enumerate(body12)) % 10) % 10)


def gtin(raw):
    """13-digit GTIN, or None when it is not a real, valid retail barcode."""
    d = re.sub(r"[\s-]", "", str(raw if raw is not None else ""))
    d = re.sub(r"\.0$", "", d)
    if not d.isdigit():
        return None
    if len(d) == 14 and d[0] == "0":
        d = d[1:]
    if len(d) not in (8, 12, 13) or not int(d):
        return None
    d = d.zfill(13)
    if check_digit(d[:12]) != d[12]:
        return None
    # 02, 04 and 20-29 are for use inside one shop: not unique in the world.
    # (Greek medicines start with 280, given by the national agency: see gr().)
    if d[:2] in ("02", "04") or (d[0] == "2" and d[:3] != "280"):
        return None
    return d


def rows_xlsx(path, sheet=0):
    with open(path, "rb") as f:
        wb = openpyxl.load_workbook(f, read_only=True)
        ws = wb.worksheets[sheet] if isinstance(sheet, int) else wb[sheet]
        yield from ws.iter_rows(values_only=True)


def rows_csv(data, enc, delim=","):
    return csv.DictReader(io.StringIO(data.decode(enc, "replace")), delimiter=delim)


def read(path):
    with open(path, "rb") as f:
        return f.read()


def row(cc, src, g, n, b=None, act=None, ing=None, form=None, route=None, rx=None, u=None, **extra):
    act = [a for a in dict.fromkeys(clean(a) for a in act or []) if a]
    r = {"g": g, "n": clean(n), "b": clean(b), "k": "medicine", "act": act, "ing": clean(ing),
         "form": clean(form), "route": clean(route), "rx": rx, "cc": cc, "src": src, "u": u}
    r.update({k: v for k, v in extra.items() if v})
    return r


# ---------- sources with a barcode ----------

def ch():
    """Switzerland, Swissmedic: approved packs, with the full composition."""
    page = "https://www.swissmedic.ch/de/therapeutic-products-lists-data/listen-und-verzeichnisse/verzeichnisse-humanarzneimittel.html"
    path = os.path.join(OUT, "ch", "pack.xlsx")
    if not os.path.exists(path):
        link = re.search(r'href="(/dam/[^"]*Zugelassene_Packungen[^"]*\.xlsx)"', text(page)).group(1)
        download("ch", "pack.xlsx", "https://www.swissmedic.ch" + link)
    for r in rows_xlsx(path):
        if not str(r[0] or "").strip().isdigit():
            continue
        body = "7680" + str(r[0]).zfill(5) + str(r[10]).zfill(3)
        act, ing = swiss_composition(r[16], r[17])
        yield row("CH", "Swissmedic", body + check_digit(body), join(r[2], join(r[11], r[12]), sep=", "), r[3],
                  act, ing, rx={"A": True, "A+": True, "B": True, "D": False, "E": False}.get(clean(r[13])), u=page)


def swiss_composition(actives, comp):
    """Split the composition text: the parts that start with an active substance, then the excipients."""
    names = [clean(a) for a in re.split(r",\s+(?![^(]*\))", actives or "") if clean(a)]
    low = [n.lower() for n in names]
    act, rest, seen = [], [], set()
    for p in re.split(r",\s+(?![^(]*\))", clean(comp) or ""):
        bare = re.sub(r"^[^:,]{1,60}:\s*", "", p)  # "Filmtablette: edoxabanum 30 mg"
        hit = next((n for n in low if bare.lower().startswith(n)), None) or next(
            (n for n in low if n not in seen and re.search(r"corresp\. " + re.escape(n) + r" \d", bare.lower())), None)
        # The same salt can be active once and excipient later: later it has no dose.
        if hit and (hit not in seen or re.search(r"\d", bare[len(hit):])):
            seen.add(hit)
            act.append(bare)
        elif p:
            rest.append(p)
    act += [n for n in names if n.lower() not in seen]
    ing = ", ".join(rest)
    if not re.sub(r"(?i)\b(excipiens|pro|ad|corresp|conserv|q\.s)\b.*", "", ing).strip(" .,"):
        ing = None  # "excipiens pro compresso": the source does not name them
    return act, ing


def no():
    """Norway, FEST (Norwegian Medical Products Agency)."""
    url = "https://www.dmp.no/globalassets/documents/om-oss/distribusjon-av-legemiddeldata/fest/festfiler/fest251.zip"
    import xml.etree.ElementTree as ET
    z = zipfile.ZipFile(download("no", "fest251.zip", url))
    subst, strength, brand, packs = {}, {}, {}, []
    tag = lambda e: e.tag.rsplit("}", 1)[-1]

    def flat(e):
        d = collections.defaultdict(list)
        for x in e.iter():
            d[tag(x)].append(x)
        return d
    val = lambda d, k: clean(d[k][0].text) if d.get(k) else None
    dn = lambda d, k: clean(d[k][0].get("DN")) if d.get(k) else None
    with z.open(z.namelist()[0]) as f:
        for _, e in ET.iterparse(f):
            t = tag(e)
            if t not in ("OppfVirkestoff", "OppfLegemiddelMerkevare", "OppfLegemiddelpakning"):
                continue
            d = flat(e)
            if t == "OppfVirkestoff" and d.get("VirkestoffMedStyrke"):
                s = d["Styrke"][0] if d.get("Styrke") else None
                per = d["StyrkeNevner"][0] if d.get("StyrkeNevner") else None
                dose = join(s.get("V"), s.get("U")) if s is not None else ""
                if dose and per is not None:
                    dose += "/" + join(per.get("V"), per.get("U"))
                strength[val(d, "Id") if len(d["Id"]) == 1 else clean(d["Id"][1].text)] = (val(d, "RefVirkestoff"), dose)
            elif t == "OppfVirkestoff" and d.get("Virkestoff"):
                subst[clean(d["Id"][-1].text)] = val(d, "Navn")
            elif t == "OppfLegemiddelMerkevare":
                brand[clean(d["Id"][1].text)] = dict(
                    refs=[clean(x.text) for x in d["RefVirkestoffMedStyrke"]], b=val(d, "Produsent"),
                    form=val(d, "LegemiddelformLang") or dn(d, "LegemiddelformKort"), route=dn(d, "Administrasjonsvei"))
            elif d.get("Ean"):
                size = join(val(d, "Pakningsstr"), d["EnhetPakning"][0].get("V") if d.get("EnhetPakning") else None)
                packs.append((val(d, "Ean"), join(val(d, "NavnFormStyrke"), size, sep=", "),
                              val(d, "RefLegemiddelMerkevare"), d["Reseptgruppe"][0].get("V") if d.get("Reseptgruppe") else None,
                              val(d, "Varenr")))
            e.clear()
    for ean, name, ref, rg, vnr in packs:
        m = brand.get(ref, {})
        act = [join(subst.get(strength[r][0]), strength[r][1]) for r in m.get("refs", []) if r in strength]
        yield row("NO", "FEST (DMP)", gtin(ean), name, m.get("b"), act, None, m.get("form"), m.get("route"),
                  True if rg in ("A", "B", "C") else False if (rg or "").startswith("F") else None,
                  "https://www.legemiddelsok.no/", nat=vnr)


def br():
    """Brazil, ANVISA/CMED price lists (consumer price + public purchase)."""
    page = "https://www.gov.br/anvisa/pt-br/assuntos/medicamentos/cmed/precos"
    need = [n for n in ("pmc", "pmvg") if not os.path.exists(os.path.join(OUT, "br", n + ".xlsx"))]
    if need:
        t = text(page)
        for n in need:
            link = re.search(r'href="([^"]*lista_%s_[^"]*\.xlsx/@@download/file)"' % n, t).group(1)
            download("br", n + ".xlsx", urllib.parse.urljoin(page, link))
    for n in ("pmc", "pmvg"):
        head = None
        for r in rows_xlsx(os.path.join(OUT, "br", n + ".xlsx"), 1):
            if head is None:
                if r and clean(r[0]) == "SUBSTÂNCIA":
                    head = {clean(c): i for i, c in enumerate(r) if clean(c)}
                continue
            c = lambda k: clean(r[head[k]]) if k in head else None
            if not c("PRODUTO"):
                continue
            act = (c("SUBSTÂNCIA") or "").split(";")
            pack = c("APRESENTAÇÃO") or ""
            # With two or more substances the order of the doses is not the same: leave the dose in the name.
            dose = re.match(r"\d[\d.,]* ?(?:MG|G|MCG|UI|MUI|U|MEQ|KUI|%)(?:/(?:\d[\d.,]* ?)?(?:ML|G|MG|H|DOS))?(?= )", pack)
            if len(act) == 1 and dose:
                act = [act[0] + " " + dose.group(0)]
            band = (c("TARJA") or "").lower()
            rx = True if "vermelha" in band or "preta" in band else False if "livre" in band or "sem tarja" in band else None
            for k in ("EAN 1", "EAN 2", "EAN 3"):
                if c(k):
                    yield row("BR", "ANVISA CMED", gtin(c(k)), join(c("PRODUTO"), pack), c("LABORATÓRIO"), act,
                              rx=rx, u=page, nat=c("REGISTRO"))


def kr_file(pk, name):
    """data.go.kr file data: open without login. Stops if the site asks for a captcha."""
    path = os.path.join(OUT, "kr", name)
    if os.path.exists(path):
        return path
    base = "https://www.data.go.kr"
    uddi = re.search(r"fn_fileDataDown\('%s', '([^']+)'" % pk, text(f"{base}/data/{pk}/fileData.do")).group(1)
    q = urllib.parse.urlencode({"publicDataDetailPk": uddi, "publicDataPk": pk, "atchFileId": "", "fileDetailSn": "1",
                                "publicDataTyCode": "PR0051"})
    j = json.loads(text(f"{base}/tcs/dss/selectFileDataDownload.do?{q}"))
    q = urllib.parse.urlencode({"atchFileId": j["atchFileId"], "fileDetailSn": j["fileDetailSn"]})
    if json.loads(fetch(f"{base}/cmm/cmm/check-limit.json", data=q.encode())[0]).get("needCaptcha"):
        raise RuntimeError("data.go.kr asks for a captcha: not downloaded")
    return download("kr", name, f"{base}/cmm/cmm/fileDownload.do?{q}&dataNm=file")


def kr():
    """South Korea, HIRA standard codes (all packs) + HIRA main ingredients."""
    ingr = collections.defaultdict(list)
    route, form = {}, {}
    for r in rows_csv(read(kr_file("15067461", "ingr.csv")), "cp949"):
        ingr[r["일반명코드"]].append(join(r["일반명"], r["함량"] + (r["단위"] or "")))
        route[r["일반명코드"]], form[r["일반명코드"]] = r["투여"], r["제형"]
    path = kr_file("15067462", "hira.csv")
    since = str(datetime.date.today().year - 3)
    for r in rows_csv(read(path), "cp949"):
        kind = r["전문일반구분"]
        if not kind.startswith(("전문", "일반")):  # raw herbs and raw materials are not products
            continue
        if "수출용" in r["비고"] + r["한글상품명"] or (r["취소일자"].strip() and r["취소일자"] < since):
            continue
        code = r["일반명코드(성분명코드)"]
        size = clean(r["약품규격"]) if r["약품규격"] != "없음" else None
        qty = r["제품총수량"].strip()
        pack = join(size, "x" + qty if qty not in ("", "0", "1") else None, r["포장형태"])
        yield row("KR", "HIRA", gtin(r["표준코드"]), join(r["한글상품명"], pack, sep=", "), r["업체명"], ingr.get(code),
                  form=form.get(code), route=route.get(code), rx=kind.startswith("전문"),
                  u="https://www.data.go.kr/data/15067462/fileData.do", nat=clean(r["품목기준코드"]))


GR = "https://www.moh.gov.gr/articles/times-farmakwn/"
# The two full lists; the newer articles of the same pages add the new packs.
GR_FULL = [("deltia-timwn", "13924-deltio-anathewrhmenwn-timwn-farmakwn-anthrwpinhs-xrhshs-dekembrioy-2025"),
           ("deltia-timwn-mhsyfa", "13661-laquo-anathewrhsh-katalogoy-mh-syntagografoymenwn-farmakwn-mh-sy-fa-gia-to-etos-2025-raquo")]


def gr():
    """Greece, Ministry of Health price bulletins (prescription + over-the-counter)."""
    index = os.path.join(OUT, "gr", "files.json")
    if not os.path.exists(index):
        todo = list(GR_FULL)
        for sec, full in GR_FULL:
            for a in dict.fromkeys(re.findall(r"/%s/(\d+-[^\"?#]+)" % sec, text(GR + sec))):
                if int(a.split("-")[0]) > int(full.split("-")[0]) and "newn" in a:
                    todo.append((sec, a))
        files = []
        for sec, a in todo:
            for fdl in dict.fromkeys(re.findall(r"\?fdl=(\d+)", text(f"{GR}{sec}/{a}"))):
                body, h = fetch(f"{GR}{sec}/{a}?fdl={fdl}")
                if body[:2] == b"PK" and ".xlsx" in str(h.get("content-disposition", "")):
                    os.makedirs(os.path.join(OUT, "gr"), exist_ok=True)
                    with open(os.path.join(OUT, "gr", fdl + ".xlsx"), "wb") as f:
                        f.write(body)
                    files.append([sec, a, fdl])
                time.sleep(0.5)
        with open(index, "w") as f:
            json.dump(files, f)
    for sec, a, fdl in json.load(open(index)):
        head = None
        for r in rows_xlsx(os.path.join(OUT, "gr", fdl + ".xlsx")):
            cells = [clean(c) or "" for c in r]
            if head is None:
                up = [c.upper() for c in cells]
                if any("BARCODE" in c for c in up):
                    find = lambda *ks: next((i for i, c in enumerate(up) if any(k in c for k in ks)), None)
                    head = dict(g=find("BARCODE"), n=find("ΠΡΟΪΌΝ", "ΠΡΟΙΟΝ", "ΠΡΟΪΟΝ", "ΠΡΟΪΌΝΤΟΣ", "ΟΝΟΜΑΣΙΑ"),
                                act=find("ΔΡΑΣΤΙΚ"), b=find("ΚΆΤΟΧΟΣ", "ΚΑΤΟΧΟΣ", "KAK", "ΚΑΚ"), nat=find("ΚΩΔΙΚ", "ΚΩΔΙΚΌΣ"))
                    if head["n"] is None:
                        break
                continue
            c = lambda k: cells[head[k]] if head[k] is not None and head[k] < len(cells) else None
            g = gtin(c("g"))
            nat = (c("nat") or "").zfill(9) if head["nat"] != head["g"] else None
            if g and g.startswith("280") and nat and nat.isdigit() and g[3:12] != nat:
                g = None  # the barcode must hold the national code
            if c("n"):
                yield row("GR", "Greek Ministry of Health", g, c("n"), c("b"), re.split(r"\s*[,;:+]\s*", c("act") or ""),
                          rx=False if "mhsyfa" in sec else None, u=f"{GR}{sec}/{a}", nat=nat)


def md():
    """Moldova, AMDM register of medicines."""
    base = "https://nomenclator.amdm.gov.md"
    for r in json.loads(read(download("md", "med.json", base + "/api/medicaments"))):
        yield row("MD", "AMDM Moldova", gtin(r.get("barcode")),
                  join(r["denumireComerciala"], r["doza"], r["volum"], r["formaFarmaceutica"], r["divizare"]),
                  r["detinatorulCertificatuluiDeIntreg"], re.split(r"\s+\+\s+", r["dci"] or ""), form=r["formaFarmaceutica"],
                  rx={"RX": True, "OTC": False}.get(r["prescription"]), u=base + "/", nat=r["codulMed"])


# ---------- sources without a barcode ----------

def code32(aic):
    """Italian AIC number (9 digits) -> the 6 characters printed as Code 39 on the pack."""
    d = [int(c) for c in aic]
    if len(d) != 9 or sum(x if i % 2 == 0 else x * 2 // 10 + x * 2 % 10 for i, x in enumerate(d[:8])) % 10 != d[8]:
        return None
    n, s = int(aic), ""
    for _ in range(6):
        n, m = divmod(n, 32)
        s = "0123456789BCDFGHJKLMNPQRSTUVWXYZ"[m] + s
    return s


assert code32("000307052") == "009CVD" and code32("012345676") == "0CSSBD"  # published examples


def it():
    """Italy, AIFA: all authorised packs. The pack carries the AIC number as Code 32."""
    base = "https://drive.aifa.gov.it/farmaci/"
    dose = collections.defaultdict(list)
    for r in rows_csv(read(download("it", "PA_confezioni.csv", base + "PA_confezioni.csv")), "utf-8-sig", ";"):
        q = re.sub(r"\.0+$", "", r["QUANTITA"].strip())
        dose[r["CODICE_AIC"]].append(join(r["PRINCIPIO_ATTIVO"], join(q, r["UNITA_MISURA"]) if q not in ("", "0") else None))
    path = download("it", "confezioni_fornitura.csv", base + "confezioni_fornitura.csv")
    seen = set()
    for r in rows_csv(read(path), "utf-8-sig", ";"):
        aic = r["CODICE_AIC"]
        if aic in seen:
            continue
        seen.add(aic)
        f = (r["FORNITURA"] or "").lower()
        rx = False if "non soggett" in f else True if "soggett" in f or "prescrizione" in f or "ospedal" in f else None
        yield row("IT", "AIFA", None, join(r["DENOMINAZIONE"], r["DESCRIZIONE"]), r["RAGIONE_SOCIALE"],
                  dose.get(aic) or (r["PA_ASSOCIATI"] or "").split("/"), form=r["FORMA"], rx=rx,
                  u="https://medicinali.aifa.gov.it/", nat=aic, code32=code32(aic))
    drop_if_big(path)


def cz():
    """Czechia, SUKL open data: actives and excipients (the EAN column is now empty)."""
    path = os.path.join(OUT, "cz", "dlp.zip")
    page = "https://opendata.sukl.gov.cz/katalog-otevrenych-dat/databaze-lecivych-pripravku-dlp"
    if not os.path.exists(path):
        download("cz", "dlp.zip", re.search(r'href="([^"]*/DLP\d+\.zip)"', text(page)).group(1))
    z = zipfile.ZipFile(path)
    tab = lambda n: rows_csv(z.read(f"dlp_{n}.csv"), "cp1250", ";")
    sub = {r["KOD_LATKY"]: clean(r["NAZEV_EN"]) or clean(r["NAZEV_INN"]) or clean(r["NAZEV"]) for r in tab("latky")}
    org = {(r["ZKR_ORG"], r["ZEM"]): r["NAZEV"] for r in tab("organizace")}
    form = {r["FORMA"]: r["NAZEV_EN"] or r["NAZEV"] for r in tab("formy")}
    way = {r["CESTA"]: r["NAZEV_EN"] or r["NAZEV"] for r in tab("cesty")}
    act, exc = collections.defaultdict(list), collections.defaultdict(list)
    for r in tab("slozeni"):
        n = sub.get(r["KOD_LATKY"])
        if not n or int(r["KOD_LATKY"]) <= 0:
            continue
        if r["S"] == "L":
            act[r["KOD_SUKL"]].append(join(n, r["AMNT"], r["UN"] if r["UN"] != "QS" else None))
        elif r["S"] in ("X", "D", "R", "C") and not n.endswith(":"):
            exc[r["KOD_SUKL"]].append(n)
    for r in tab("lecivepripravky"):
        k = r["KOD_SUKL"]
        yield row("CZ", "SUKL", None, join(r["NAZEV"], r["DOPLNEK"]), org.get((r["DRZ"], r["ZEMDRZ"])), act[k],
                  ", ".join(dict.fromkeys(exc[k])), form.get(r["FORMA"]), way.get(r["CESTA"]),
                  True if r["VYDEJ"] in ("R", "C", "L") else False if r["VYDEJ"] in ("F", "O", "P", "V") else None,
                  page, nat=k)


def nl():
    """Netherlands, CBG/MEB register: actives and excipients."""
    path = download("nl", "metadata.csv", "https://www.geneesmiddeleninformatiebank.nl/metadata.csv")
    lst = lambda s: [clean(x) for x in (s or "").split("#") if clean(x)]
    for r in rows_csv(read(path), "utf-8-sig", "|"):
        s = r["AFLEVERSTATUS"] or ""
        yield row("NL", "CBG-MEB", None, r["PRODUCTNAAM"], r["HANDELSVERGUNNINGHOUDER"], lst(r["WERKZAMESTOFFEN"]),
                  ", ".join(lst(r["HULPSTOFFEN"])), r["FARMACEUTISCHEVORM"], r["TOEDIENINGSWEG"],
                  True if "recept" in s else False if s else None, clean(r["PRODUCTDETAIL_LINK"]),
                  nat=join(r["SOORT"], r["REGISTRATIENUMMER"]))


def pt():
    """Portugal, INFARMED list of over-the-counter medicines (register no., no barcode)."""
    url = "http://app10.infarmed.pt/pt/comparticipacao_medicamentos/lista_mnsrm/lista_excel.php"
    t = read(download("pt", "mnsrm.xls", url)).decode("cp1252", "replace")
    for tr in re.findall(r"(?s)<tr class=\"sub_titulo\">(.*?)</tr>", t):
        c = [clean(html.unescape(re.sub(r"<[^>]+>", "", x))) for x in re.findall(r"(?s)<td[^>]*>(.*?)</td>", tr)]
        if len(c) >= 7:
            acts = re.split(r"\s+\+\s+", c[2] or "")
            yield row("PT", "INFARMED", None, join(c[1], c[4], c[3], c[5]), c[6],
                      [join(acts[0], c[4])] if len(acts) == 1 else acts, form=c[3], rx=False, u=url, nat=c[0])


def tw():
    """Taiwan, TFDA valid licences (the barcode column is empty in the file)."""
    z = zipfile.ZipFile(download("tw", "37.zip", "https://data.fda.gov.tw/data/opendata/export/37/json"))
    for r in json.loads(z.read(z.namelist()[0]).decode("utf-8-sig")):
        if "原料" in (r["許可證種類"] or ""):
            continue
        k = r["藥品類別"] or ""
        yield row("TW", "TFDA", None, join(r["中文品名"], r["英文品名"], r["包裝"], sep=", "), r["申請商名稱"],
                  (r["主成分略述"] or "").split(";;"), form=r["劑型"],
                  rx=True if "處方" in k and "指示" not in k else False if "成藥" in k or "指示" in k else None,
                  u="https://data.fda.gov.tw/", nat=r["許可證字號"])


def lt():
    """Lithuania, VVKT packs from the national open data portal."""
    url = "https://get.data.gov.lt/datasets/gov/vvkt/vaistiniai_preparatai/PreparatasPakuote/:format/csv"
    for r in rows_csv(read(download("lt", "packs.csv", url)), "utf-8-sig"):
        if r["stadija"].startswith("Išregistruot"):
            continue
        p = r["pak_recepto_poreikis"] or r["recepto_poreikis"]
        sub = next((x for x in (r["veikl_angl_pavad"], r["veiklioji_medz_lt"]) if x and "nesuteikt" not in x), None)
        yield row("LT", "VVKT", None, join(r["preparato_pav"], r["stiprumas"], r["farmacine_forma_lt"], r["pak_aprasymas"]),
                  r["registruotojas"], [join(sub, r["stiprumas"])] if sub else [],
                  form=r["farmacine_forma_lt"], route=r["vartojimo_budas"],
                  rx={"Receptinis": True, "Nereceptinis": False}.get(p),
                  u="https://data.gov.lt/", nat=r["npak7_id"])


def ca():
    """Canada, Drug Product Database: marketed human medicines (the UPC column is empty)."""
    z = zipfile.ZipFile(download("ca", "allfiles.zip", "https://www.canada.ca/content/dam/hc-sc/documents/services/drug-product-database/allfiles.zip"))
    tab = lambda n: csv.reader(io.StringIO(z.read(n + ".txt").decode("utf-8", "replace")))
    act, first = collections.defaultdict(list), lambda n, i: {r[0]: r[i] for r in tab(n)}
    for r in tab("ingred"):
        act[r[0]].append(join(r[2], join(r[4], r[5]) + ("/" + join(r[9], r[10]) if clean(r[10]) and r[10] != "%" else "")))
    sold = {r[0] for r in tab("status") if r[1] == "Y" and r[2] == "MARKETED"}
    form, way, owner, sched = first("form", 2), first("route", 2), first("comp", 3), first("schedule", 1)
    for r in tab("drug"):
        if r[2] == "Human" and r[0] in sold:
            s = sched.get(r[0]) or ""  # "ETHICAL" = sold without prescription, but for hospitals: left empty
            yield row("CA", "Health Canada DPD", None, join(r[4], r[5]), owner.get(r[0]), act[r[0]], form=form.get(r[0]),
                      route=way.get(r[0]), rx=False if s.startswith("NON-PRESC") else None if s in ("", "ETHICAL", "PRESCRIPTION RECOMMENDED") else True,
                      u="https://health-products.canada.ca/dpd-bdpp/info?lang=eng&code=" + r[0], nat=r[3])


def ua():
    """Ukraine, State Register of Medicines."""
    url = "http://www.drlz.com.ua/ibp/zvity.nsf/all/zvit/$file/reestr.csv"
    for r in rows_csv(read(download("ua", "reestr.csv", url)), "cp1251", ";"):
        if "убстанц" in (r["Форма випуску"] or "") or "убстанц" in (r["Фармакотерапевтична група"] or ""):
            continue
        s = (r["Умови відпуску"] or "").lower()
        yield row("UA", "State Register (DEC)", None, join(r["Торгівельне найменування"], r["Форма випуску"], sep=", "),
                  r["Заявник: назва українською"], [r["Склад (діючі)"]], form=(r["Форма випуску"] or "").split(",")[0],
                  rx=False if "без рецепт" in s and "за рецепт" not in s else True if "за рецепт" in s and "без рецепт" not in s else None,
                  u="http://www.drlz.com.ua/", nat=r["Номер Реєстраційного посвідчення"])


def co():
    """Colombia, INVIMA CUM: valid packs."""
    q = urllib.parse.urlencode({"$select": "expedientecum,consecutivocum,producto,titular,descripcioncomercial,viaadministracion,"
                                "principioactivo,cantidad,unidadmedida,formafarmaceutica", "$limit": "500000",
                                "$where": "estadocum='Activo' and muestramedica='No'"})
    packs = {}
    for r in rows_csv(read(download("co", "cum.csv", "https://www.datos.gov.co/resource/i7cb-raxc.csv?" + q)), "utf-8-sig"):
        p = packs.setdefault((r["expedientecum"], r["consecutivocum"]), (r, []))
        p[1].append(join(r["principioactivo"], r["cantidad"], r["unidadmedida"]))
    for (e, c), (r, act) in packs.items():
        yield row("CO", "INVIMA CUM", None, join(r["producto"], r["descripcioncomercial"], sep=", "), r["titular"], act,
                  form=r["formafarmaceutica"], route=r["viaadministracion"], u="https://www.datos.gov.co/d/i7cb-raxc",
                  nat=f"{e}-{c}")


def hu():
    """Hungary, NEAK price list for the public (TTT code, no barcode)."""
    base = "https://www.neak.gov.hu"
    page = base + "/felso_menu/szakmai_oldalak/gyogyszer_segedeszkoz_gyogyfurdo_tamogatas/egeszsegugyi_vallalkozasoknak/pupha/Vegleges_PUPHA"
    path = os.path.join(OUT, "hu", "lak.xlsx")
    if not os.path.exists(path):
        links = re.findall(r'"(/pfile/file\?path=[^"]*LAKOSSAGI_(\d{8})[^"]*)"', text(page))
        download("hu", "lak.xlsx", base + html.unescape(max(links, key=lambda x: x[1])[0]))
    for i, r in enumerate(rows_xlsx(path)):
        if i and clean(r[3]):
            yield row("HU", "NEAK PUPHA", None, join(r[3], r[4], sep=", "), None, [r[6]], u=page, nat=clean(r[0]))


# ---------- run and merge ----------

# Order = who wins when two countries have the same barcode: the richest first.
SOURCES = [ch, no, br, gr, md, kr, cz, nl, it, pt, tw, lt, ca, ua, co, hu]


def common_name(names):
    """The words that all the names share at the start (the pack size often differs)."""
    words = []
    for w in zip(*(n.split() for n in names)):
        if len(set(w)) > 1:
            break
        words.append(w[0])
    return " ".join(words).rstrip(" ,;(") if words else min(names, key=len)


def main():
    want = [a.upper() for a in sys.argv[1:]]
    parts = os.path.join(OUT, "parts")
    os.makedirs(parts, exist_ok=True)
    for fn in SOURCES:
        cc = fn.__name__.upper()
        if want and cc not in want:
            continue
        t0, n = time.time(), 0
        path = os.path.join(parts, cc + ".jsonl")
        try:
            with open(path + ".tmp", "w") as f:
                for r in fn():
                    if r["n"]:
                        f.write(json.dumps(r, ensure_ascii=False) + "\n")
                        n += 1
            os.replace(path + ".tmp", path)
            print(f"{cc}: {n} rows read in {time.time() - t0:.0f} s", flush=True)
        except Exception as e:  # one broken source must not stop the others; its last result is kept
            print(f"{cc}: FAILED, {type(e).__name__}: {e}", file=sys.stderr, flush=True)

    seen, stats = {}, []
    norm = lambda s: re.sub(r"\W+", "", (s or "").lower())
    with open(os.path.join(OUT, "medicines.jsonl"), "w") as good, open(os.path.join(OUT, "nocode.jsonl"), "w") as bare:
        for fn in SOURCES:
            cc = fn.__name__.upper()
            path = os.path.join(parts, cc + ".jsonl")
            if not os.path.exists(path):
                continue
            c, none, same = collections.Counter(), set(), collections.defaultdict(list)
            rows = [json.loads(l) for l in open(path)]
            for r in rows:
                if r["g"] and norm(r["n"]) not in [norm(x["n"]) for x in same[r["g"]]]:
                    same[r["g"]].append(r)
            for g, rs in same.items():
                r = rs[0]
                if len(rs) > 1:  # one barcode, several names inside one source
                    c["clash"] += 1
                    if len({tuple(sorted(norm(re.sub(r"\d.*", "", a)) for a in x["act"])) for x in rs}) > 1:
                        c["dropped"] += 1  # not even the same substance: the barcode proves nothing
                        for x in rs:
                            x["g"] = None
                        continue
                    r["n"] = common_name([x["n"] for x in rs])
                    if len({tuple(x["act"]) for x in rs}) > 1:
                        r["act"] = [re.sub(r" \d.*", "", a) for a in r["act"]]
                if g in seen:
                    c["other"] += 1
                    continue
                seen[g] = cc
                c["g"] += 1
                c["g_ing"] += bool(r["ing"])
                c["g_act"] += bool(r["act"])
                good.write(json.dumps(r, ensure_ascii=False) + "\n")
            for r in rows:
                k = (norm(r["n"]), r.get("nat"))
                if not r["g"] and k not in none:
                    none.add(k)
                    c["no"] += 1
                    c["no_ing"] += bool(r["ing"])
                    bare.write(json.dumps(r, ensure_ascii=False) + "\n")
            stats.append((cc, c))
    print("\nclash = barcodes with several names in one source; dropped = those with different substances;"
          "\nother = barcode already given by a source higher in the list")
    cols = [("g", "barcode"), ("g_act", "+active"), ("g_ing", "+excip."), ("clash", "clash"), ("dropped", "dropped"),
            ("other", "other"), ("no", "no code"), ("no_ing", "+excip.")]
    print("   " + "".join(f"{t:>9}" for _, t in cols))
    total = sum((c for _, c in stats), collections.Counter())
    for cc, c in stats + [("ALL", total)]:
        print(f"{cc:3}" + "".join(f"{c[k]:9}" for k, _ in cols))


if __name__ == "__main__":
    main()
