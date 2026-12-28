#!/usr/bin/env python3
"""Texte des magasins -> fiche propre: type, ingredients, valeurs pour 100 g.

Regle: rien n'est devine. Une valeur sans quantite de reference ("pour 100 g", "por 30 g") est
jetee, un tableau incoherent (sucres > glucides, calories impossibles) aussi. Une mauvaise note est
pire que pas de note: l'app a deja de quoi estimer.
  parse.py fichier.jsonl.gz ...   -> bilan par magasin et exemples"""
import gzip, html, json, re, sys, unicodedata

MARKS = re.compile("[\u0300-\u036f\u0591-\u05c7]")
SPECIAL = str.maketrans({"ł": "l", "đ": "d", "ı": "i", "ø": "o", "æ": "ae", "ß": "ss"})
def fold(s):
    s = str(s or "")
    if s.isascii(): return s.lower()
    return unicodedata.normalize("NFC", MARKS.sub("", unicodedata.normalize("NFD", unicodedata.normalize("NFKC", s).lower().translate(SPECIAL))))

N = {
 "sat": r"satur|gesattigt|nasycen|nasycon|telitett|nasicen|zasicen|verzadig|maettede|mattede|mattat|mettede|tyydytty|kullastu|piesatin|sociosios|sociuj|doymus|насыщ|насич|наситен|κορεσμ|饱和|飽和|포화|רווי|saturaz|acizi grasi",
 "sugar": r"acucar|\bsucres?\b|zucker|azucar|zuccher|\bsugars?\b|\bcukr|\bcukor|cukrok|sladkor|secer|\bseceri|suiker|socker|sukker|sokeri|suhkru|cukur|\bseker|zahar|сахар|цукр|захар|σακχαρ|糖类|糖類|당류|סוכר|sucres",
 "carb": r"hidratos?|glucid|kohlenhydr|carboh?i?d|\bcarbo|weglowod|sacharid|szenhidrat|ogljikov|ugljikohidr|ugljeni|koolhydr|kolhydr|kulhydr|karbohydr|hiilihydr|susivesik|oglhidr|angliavand|karbonhidr|glucide|углевод|вуглевод|въглехидр|υδατανθρακ|炭水化物|碳水|탄수화물|פחמימ",
 "fat": r"lipid|\bfett?e?\b|gordura|grasas?\b|\bgrassi\b|\bfats?\b|matieres grasses|graisses|tluszcz|\btuky?\b|\bzsir|mascob|\bmasti\b|\bmast\b|grasimi|\brasv|\btauki|riebal|\bvet(ten)?\b|\byag\b|\bfedt|\brasva|жир|мазнин|λιπαρ|脂質|脂肪|지방|שומנ|שומן",
 "fiber": r"fibra|\bfibre|\bfiber|ballast|blonnik|vlaknin|\brost\b|elelmi rost|vezel|\bkostfib|kostfiber|ravintokuitu|kuitu|kiudain|skiedrvie|skaidul|\blif\b|волокн|клетчат|ινες|влакнин|食物繊維|膳食纤维|膳食纖維|식이섬유|סיבים",
 "protein": r"prote|eiweiss|eiwit|bialk|bilkovin|feherje|beljakov|bjelancev|valgud|valku|olbaltum|baltym|белк|білк|белтъч|белтък|πρωτ|たんぱく質|蛋白|단백질|חלבונ|חלבון",
 "salt": r"\bsal\b|\bsel\b|\bsalz|\bsale\b|\bsalt\b|\bsol\b|\bsul\b|\bso\b(?!d)|\bzout|\bsuola|\bsool\b|\bsals\b|\bdruska|\bsare\b|\btuz\b|соль|\bсіль|\bсол\b|αλατι|食塩|食盐|\bsoli\b|\bso l\b|\bsare",
 "sodium": r"sodi[uo]|natrium|natrij|natrio|\bsod\b|натри|натрі|νατριο|ナトリウム|钠|鈉|나트륨|נתרן|nátrium|sodyum",
}
RX = {k: re.compile(v) for k, v in N.items()}
ANY = re.compile("|".join(N.values()))
NUM = re.compile(r"(?<![\w.,])[<~≤]?\s*(\d{1,4}(?:[.,]\d{1,3})?)(?!\d)\s*(mg|µg|mcg|kj|kcal|ккал|g|г|gr|克|毫克|%|mL|ml)?", re.I)
U100 = r"(?:mililitros?|millilit(?:res?|ers?)|mililitri|mililitru|g|gr|gramas?|gramos?|grammes?|grams?|gramm|ml|cl|г|гр|мл|克|公克|毫升|グラム|גרם|מ\"ל|γρ|γραμμαρια|מל)"
B100 = re.compile(r"(?<![\d.,])100(?:[.,]0+)?\s*[(]?\s*%s\b|(?<![\d.,])100\s*(?:g|ml|г|мл)" % U100)
BX = re.compile(r"(?:por|per|pour|pro|je|na|za|cada|valores nutricionais por|serving size|tamanho da porcao|porcao(?: de)?|porcion(?: de)?|portion(?: de)?|dose(?: de)?|tamano de la porcion|racion(?: de)?)\s*:?\s*[^\d\n]{0,24}?(\d{1,3}(?:[.,]\d+)?)\s*%s\b" % U100)

def f(x): return float(x.replace(",", "."))

def value(t, key):
    """Premier nombre apres le nom du nutriment, sans autre nutriment entre les deux."""
    for m in RX[key].finditer(t):
        tail = t[m.end(): m.end() + 90]; k = NUM.search(tail)
        if not k: continue
        gap = tail[: k.start()]
        if len(gap) > 70 or key != "sat" and any(RX[o].search(gap) for o in N if o != key and not (key == "salt" and o == "sodium")): continue
        if key == "sat" and any(RX[o].search(gap) for o in ("sugar", "carb", "protein", "salt", "fiber")): continue
        if key == "fat" and RX["sat"].search(t[max(0, m.start() - 24): m.end() + len(gap)]): continue
        unit = (k[2] or "").lower(); v = f(k[1])
        # "3 % | 12 g": un pourcentage des apports n'est pas la valeur.
        if unit == "%":
            k = NUM.search(tail, k.end()); 
            if not k or (k[2] or "").lower() == "%": continue
            unit = (k[2] or "").lower(); v = f(k[1])
        if unit in ("kj", "kcal", "ккал", "ml"): continue
        if unit in ("mg", "毫克"): v /= 1000
        elif unit in ("µg", "mcg"): v /= 1e6
        elif key == "sodium" and not unit:
            label = t[m.start(): m.end() + len(gap)]
            if "mg" in label or "мг" in label: v /= 1000
            elif v > 5: v /= 1000
        return v
    return None

def energy(t):
    m = re.search(r"(?<![\d.,])(\d{1,4}(?:[.,]\d{1,2})?)\s*(?:kcal|ккал|千卡|大卡|kilocalor|קלוריות)", t)
    if m: return f(m[1])
    m = re.search(r"(?:kcal|ккал|kilocalor\w*|千卡|大卡|קלוריות)\W{0,14}(\d{1,4}(?:[.,]\d{1,2})?)(?!\d)", t)
    if m: return f(m[1])
    m = re.search(r"(?<![\d.,])(\d{1,4}(?:[.,]\d{1,2})?)\s*(?:kj|кдж)", t) or re.search(r"(?:kj|кдж)\W{0,14}(\d{2,4}(?:[.,]\d{1,2})?)(?!\d)", t)
    if m: return round(f(m[1]) / 4.184, 1)
    m = re.search(r"\bcalorias?\b\W{0,10}(\d{1,4})\b|\bcalories\b\W{0,10}(\d{1,4})\b", t)
    return f(m[1] or m[2]) if m else None

QUICK = re.compile(r"(?i)kcal|\bkj\b|ккал|кдж|calor|千卡|大卡|kilocal|energ|קלוריות|熱量|エネルギー")
KEYS = ["kcal", "fat", "sat", "carb", "sugar", "salt", "protein", "fiber"]
def nutrition(x, basis=None):
    """Valeurs pour 100 g dans l'ordre de KEYS, ou None."""
    if not QUICK.search(x): return None
    t = re.sub(r"[ \t]+", " ", fold(x)).replace("\n", " ")
    t = re.sub(r"(\d) ?\. ?(\d\d)(?= ?(?:g|mg|kj|kcal|mcg)\b)", r"\1.\2", t)      # "12 .00 g", "5. 40 g"
    hits = [m.start() for m in ANY.finditer(t)]
    # Le passage ou les noms de nutriments sont les plus serres.
    best = max(((sum(1 for h in hits if a <= h < a + 700), -a) for a in hits), default=(0, 0))
    if best[0] < 4: return None
    a = max(0, -best[1] - 260); z = t[a: a + 1500]
    if basis is None:
        b100, bx = B100.search(z), BX.search(z)
        if b100 and (not bx or b100.start() <= bx.start() or f(bx[1]) == 100): basis = 100
        elif bx and 2 <= f(bx[1]) <= 1000: basis = f(bx[1])
        else: return None
    # Le tableau commence apres "pour 100 g": avant, "sal (0,6 %)" est un ingredient.
    for m in re.finditer(B100.pattern + "|" + BX.pattern, z):
        after = z[m.end():]
        if len({k for k in N if RX[k].search(after[:700])}) >= 4: z = after; break
    raw = {k: value(z, k) for k in ("sat", "sugar", "carb", "fat", "fiber", "protein", "salt", "sodium")}
    raw["kcal"] = energy(z)
    if raw["salt"] is None and raw["sodium"] is not None: raw["salt"] = raw["sodium"] * 2.5
    k = 100 / basis
    n = {q: None if raw[q] is None else round(raw[q] * k, 3) for q in KEYS}
    return check(n)

def check(n):
    v = lambda q: n[q] or 0
    if any(n[q] is not None and n[q] > 100.5 for q in KEYS[1:]) or v("kcal") > 905: return None
    if n["sat"] is not None and n["fat"] is not None and n["sat"] > n["fat"] + .3: return None
    if n["sugar"] is not None and n["carb"] is not None and n["sugar"] > n["carb"] + .5: return None
    if v("fat") + v("carb") + v("protein") + v("salt") > 106: return None
    if None not in (n["kcal"], n["fat"], n["carb"], n["protein"]):
        want = 9 * n["fat"] + 4 * n["carb"] + 4 * n["protein"] + 2 * v("fiber")
        # Alcool, polyols et fibres font des ecarts: seul un vrai desaccord est refuse.
        if abs(want - n["kcal"]) > max(25, .28 * max(want, n["kcal"])): return None
    elif n["kcal"] is not None and 4 * v("sugar") + 9 * v("sat") + 4 * v("protein") > n["kcal"] * 1.2 + 6: return None
    if sum(n[q] is not None for q in ("kcal", "sugar", "sat", "salt")) < 3: return None
    # Tout a zero avec des calories, ou l'inverse: tableau non rempli par le magasin.
    if n["kcal"] and n["kcal"] > 15 and not any(v(q) for q in ("fat", "carb", "protein", "sugar", "sat")): return None
    return [None if n[q] is None else round(n[q], 2) for q in KEYS]

HEAD = re.compile(r"^\W*(?:lista?e? (?:de |des |d')?)?(ingredientes?(?:/composicao)?|ingredients?(?: list)?|ingredienti|composicao|composicion|composition|composizione|zutaten(?:liste)?|zusammensetzung|inhaltsstoffe|skladniki|sklad|slozeni|zlozenie|sastojci|sastav|sestavine|sestava|osszetevok|osszetetel|ainesosat|koostisosad|koostis|sastavdalas|sastavs|sudedamosios dalys|sudetis|ingrediente|ingredienten|ingredienser|innehallsforteckning|innehall|ingredientliste|συστατικα|συνθεση|съставки|състав|состав|склад|icindekiler|原材料名?|配料表?|成分|원재료명?|ส่วนประกอบ|thanh phan|komposisi|רכיבים|רשימת רכיבים|المكونات|ინგრედიენტები|բաղադրություն)\b\s*(?:/\s*composicao|e alergenios|et allergenes|und allergene|en allergenen|y alergenos|e allergeni|i alergeny|a alergeny|inci|\(inci\))?\s*[:\-–：]?\s*", re.I)
STOP = re.compile(r"^\W*(inverkehrbringer|denomination|distribu|vyrobce|producent|proizvajalec|valmistaja|informac|valor|nutri|nahrwert|voedings|wartosc|vyziv|tapert|hranil|hranjiv|næring|narings|energ|conserva|modo de|preparac|denominac|nome e|alergen|allergen|aufbewahr|lagerung|hersteller|storage|direction|warning|caract|descri|detalh|avalia|review|origem|origin|пищев|харчов|энерг|условия|способ|besin|saklama|opombe|kontakt|adicionar|add to|em stock|marca|brand|fabric|produt|product)", re.I)
MAY = re.compile(r"^\W*(pode[m]? conter|puede contener|may contain|peut contenir|kann spuren|moze zawierac|consult|ver (?:rotulo|embal)|see (?:pack|label)|n/?a\b|nao (?:aplic|dispon)|sem informac|not available|refer to|check|-|\.)", re.I)

TRACES = re.compile(r"(?i)\b(?:pode[m]? conter|puede contener|may contain|peut contenir|kann spuren|può contenere|puo contenere|może zawierać|poate con[țt]ine|kan (?:spor|inneholde|innehålla|bevatten)|voi sisältää|může obsahovat|lahko vsebuje|может содержать|може містити)\b")
INJSON = re.compile(r'(?i)"[^"{}]{0,30}(?:ingredient|ingrediente|zutaten|composi[cç]|sastojci|sestavine|inci)[^"{}]{0,30}"\s*:\s*"([^"{}]{6,4000})"')
NOTLIST = re.compile(r"""(?ix)":|https?:|www\.|@|\{|\}|\\b\d+[.,]?\d*\s*kj\b|afiliad|affiliat|comissao|commission|\b\d{4}-\d{3}\b|\b(?:tel|fax|telefone)\b|\bs\.?\s?a\.?\s*$|\blda\b|\bgmbh\b|\bd\.o\.o\b|\bs\.r\.o\b|\bsp\. z o|\boy\b|\bavenida\b|\brua\b|\bestrada\b|
 \bconhecid|\bdelicad|\bassocia\b|\bdesconto|\brico\ em\b|\bfoi\ (?:criad|desenvolvid|pensad)|\bajuda\ a\b|\bdeixa\ (?:a|o)\b|\bideal\ para\b|\bperfeit[oa]\ para\b|\bconsult[ea]\b|\brotul|\bcookies?\b.*\b(?:site|browser)|\bcarrinho\b|\badd\ to\ cart\b|\bin\ den\ warenkorb\b|\benvio\b|\bentrega\b|\bclique\b|\breview|
 \bdescubra\b|\bdiscover\b|\bentdecke|\bunser[e]?\b|\byour\b|\bvotre\b|\btua\b|\bsua\ pele\b|\bnossa\b""")
def plausible(c):
    """Une liste d'ingredients, pas une adresse, une publicite ou un bout de code."""
    t = fold(c)
    bare = re.sub(r"\d+(?:[.,]\d+)?\s*%|\be\s?-?\d{3,4}[a-z]?\b|\bci \d{5}|[*()\[\]]", "", t)
    if NOTLIST.search(t) or len(re.findall(r"[^\W\d_]", bare)) < max(3, .5 * len(bare)): return False
    parts = [p.strip() for p in re.split(r"[,;:()\[\]•、，]| - ", t) if p.strip()]
    # Une phrase a de longs morceaux; un ingredient fait un a six mots.
    long = sum(len(p.split()) > 11 for p in parts)
    return long <= max(0 if len(parts) < 4 else 1, len(parts) // 5)

def ingredients(x):
    m = next((m for m in INJSON.finditer(x) if plausible(m[1]) and len(re.split(r"[,;]", m[1])) >= 2), None)
    if m: return TRACES.split(html.unescape(re.sub(r"\s+", " ", m[1])))[0].strip(" .:-,;([")[:3000] or None
    L = [l.strip() for l in x.split("\n") if l.strip()]
    best = (0, None)
    for i, l in enumerate(L):
        m = HEAD.match(fold(l))
        if not m: continue
        rest = l[len(l) - len(fold(l)[m.end():]):].strip() if len(fold(l)) == len(l) else re.split(r"[:：]", l, maxsplit=1)[-1].strip()
        cands = [(rest, 2)] if len(rest) > 2 else [(c, 1.6 if j == 0 else 1) for j, c in enumerate(L[i + 1: i + 9])]
        for c, w in cands:
            g = fold(c)
            if MAY.match(g) or (w < 1.6 and STOP.match(g)) or HEAD.match(g) and len(g) < 40: continue
            parts = re.split(r"[,;،、，•]", c); n = len([p for p in parts if 1 < len(p.strip()) < 160])
            if n < 2 and (w < 1.6 or len(c) > 90 or not re.search(r"[^\W\d]{3}", c) or STOP.match(g)): continue
            if len(c) / max(n, 1) > 110 or not plausible(c): continue            # une phrase, pas une liste
            s = min(n, 25) * w + (2 if re.search(r"\be\s?\d{3}|%|\(", g) else 0)
            if s > best[0]: best = (s, c)
    c = best[1]
    if not c: return None
    c = html.unescape(re.sub(r"\s+", " ", c)).strip(" .:-")
    c = re.sub(r"^(?:ingredientes?|ingredients?|zutaten|composition|inci)\s*[:\-]\s*", "", c, flags=re.I)
    return c[:3000] if len(c) >= 3 else None

FOODLIKE = re.compile(r"\bbarr?[aeit]|\bbars?\b|riegel|iogurt|yogur|yaourt|joghurt|jogurt|pudim|pudding|bebida lac|drink|sobremesa|bolach|cookie|biscoit|wafer|crisps|chips|\bleite|milk|muesli|granola|cereal|panqueca|pancake|brownie|gelado|chocolat")
ANALYSIS = re.compile(r"(?:proteina (?:bruta|grezza)|proteine[s]? brutes?|prot[ée]ines? brutes?|crude protein|rohprotein|ruw eiwit|bialko surowe|raprotein|raakavalk|hruby protein|nyersfeherje|surove bielkoviny|сырой протеин|сирий протеїн|constituintes analiticos|componentes analiticos|constituants analytiques|analytical constituents|analytische bestandteile)", re.I)
def analysis(x):
    """Constituants d'un aliment pour animaux ("Proteina bruta 32 %, ..."), tels quels."""
    L = x.split("\n")
    for i, l in enumerate(L):
        m = ANALYSIS.search(fold(l))
        if not m: continue
        t = l if len(re.findall(r"\d\s*%", l)) >= 2 else " ".join(L[i: i + 14])
        if len(fold(t)) == len(t): t = t[max(0, ANALYSIS.search(fold(t)).start()):] if ANALYSIS.search(fold(t)) else t
        if "%" in t: return re.sub(r"\s+", " ", t)[:500]
    return None
INCI = re.compile(r"\b(aqua|glycerin|parfum|sodium laure|sodium lauryl|cocamidopropyl|phenoxyethanol|dimethicone|butyrospermum|tocopheryl|cetearyl|limonene|linalool|sodium benzoate, citric|peg-\d+|ci \d{5}|petrolatum|carbomer|disodium edta|titanium dioxide, |mica)\b")
K = [  # Dans l'ordre: le premier qui repond gagne.
 ("medicine", r"medicament|medicine|arzneimittel|legemid|lakemedel|laakke|otc\b|\blek[iy]?\b|\bleky\b|farmacos?\b|remedio|reseptfri|receptfri|opioid|analges|paracetamol|ibuprofen|antibiotic|recepty|na recepte"),
 ("pet", r"\bpets?\b|animais|animal|mascota|animaux|\bchiens?\b|\bchats?\b|\bcao\b|\bcaes\b|\bgatos?\b|\bperros?\b|\bgatti?\b|\bcani\b|\bhunde?|\bkatzen?|\bkatze|\bhond|\bkatt|\bhund|\bkoira|\bkissa|\bkoer|\bkass(?:i|id|ide|idele)?\b|\bpsy?\b|\bpsi\b|\bkocky?|\bkoty?\b|\bkutya|\bmacska|\bcaini?\b|\bpisic|\bpas\b|\bmacke?|\bsuni?\b|\bsunims\bgyvun|\bdzivniek|haustier|heimtier|dieren|kjaeledyr|kaeledyr|husdjur|lemmik|zvier|zvire|domaci milac|hisni ljub|собак|кошек|кошк|котов|котик|котів|животн|тварин|זוגות|חיות|宠物|寵物|ペット|dog |cat |evcil|kopek|\bkedi"),
 ("supplement", r"suplement|supplement|complement\w* alim|integrator|nahrungserg|sportnahrung|vitamin|creatin|kreatin|creatine|\bwhey\b|protein powder|proteina en polvo|proteina em po|kosttil|kosttillskott|ravintolis|ravintolisa|toidulis|uztura bagat|papildai|maisto papil|doplnk\w* strav|vyzivov\w* dopln|vyziv\w+ dopln|taplalekkieg|etrend|prehransk|prehrambeni dod|dodaci prehr|suplimente|voedingssup|takviye|бад\b|витамин|вітамін|дієтичн|добавк|サプリ|保健食品|營養補充|omega.?3|collagen|colagen|melaton|magnesi[ou]|multivit|nutricao desportiva|sports nutrition|dietas y nutricion"),
 ("household", r"limpeza|limpieza|detergent|lessive|entretien|menager|haushaltsrein|reinigung|waschmittel|spulmittel|putzmittel|schoonmaak|wasmiddel|rengor|rengjor|tvatt|vaskemid|vask\b|puhdist|pesuaine|pesuvah|puhastus|mazgas|tirit|skalb|valikl|cistic|cisten|praci|\bprani\b|mosas|mososzer|takarit|tisztit|srodki czyst|pranie|sprzatan|detersiv|pulizia|curatenie|detergen|pranje|ciscenj|ciscen|чистящ|моющ|стирк|прання|миття|побутов\w* хім|бытов\w* хим|temizlik|deterjan|laundry|cleaning|dishwash|lavavajil|lavado|roupa|lava.?louca|amaciante|softener|bleach|ניקוי|כביסה|洗剤|清潔用品|洗衣"),
 ("cosmetic", r"beleza|higiene|belleza|beaute|hygiene|beauty|kosmeti|cosmet|perfum|parfum|korperpflege|gesichts|haarpflege|\bhaar|shamp|champo|champu|szampon|sampon|sampoo|sampuan|deodor|desodor|dentif|toothpaste|zahn|zahnpasta|tannkrem|tandkram|hammas|sunscreen|protetor solar|solaire|sonnen|maquill|maquiag|makeup|make-up|make up|\bskin|hudpleie|hudpleje|hudvard|ihonhoit|nahahool|\bcreme (?:rosto|corp|main|facial)|crema (?:facial|corp|mani)|body lotion|shower|\bdusch|gel (?:de )?(?:banho|douche|ducha)|\bzel pod prysz|savon|sabonete|jabon|\bseife|\bsoap|mydlo|szappan|sapun|\bsaippu|personal care|cuidado personal|igiena|ingrijire|higien|pielegnac|pletov|vlasov|kosmetyk|nega (?:koz|obraz|telesa|las)|lepota|косметик|гигиен|гігієн|шампун|красота|уход за|догляд|kisisel bakim|cilt|makyaj|\bsac bak|טיפוח|פארם|化粧|コスメ|美妝|個人清潔|護膚"),
 ("drink", r"ice tea|iced tea|cha gelado|cha frio|energetic|energy|bebida|boisson|getrank|\bdrinks?\b|beverage|bevand|napoj|napoje|napitk|\bital(?:ok)?\b|udito|bauturi|\bdryck|\bdrikke|drikkevar|juoma|\bjoogi|dzerien|gerim|dranken|frisdrank|icecek|напит|напої|напитк|ποτα|αναψυκτ|משקא|飲料|饮料|\bsumos?\b|\bjugos?\b|\bjus\b|\bsaft|\bjuice|\bsoda\b|refrigerante|gaseosa|\bcerveja|\bcerveza|\bbiere?\b|\bbeer|\bpivo|\bpiwo|\bwein|\bwine|\bvinhos?|\bvinos?\b|\bvins?\b|\bwino|\bwodk|\bvodka|whisk|licor|\blikor|\bspirit|\bagua|\beau minerale|\bwater\b|mineralwasser|\bwoda\b|\bvoda\b"),
 ("food", r"\bbolos?\b|pastelaria|padaria|queque|\bpeixaria|\btalho\b|charcutaria|laticinio|\bmanteiga|\btempero|especiaria|\brefeic|\bpetiscos? e|sobremesa|\bnatas?\b|\bpure\b|\bfarinha|\bacucar\b|\bsal\b|\batum\b|\bfeijao|\bgrao\b|aliment|\bfood|lebensmittel|mercearia|abarrotes|almacen|despensa|epicerie|grocer|spozywcz|potravin|elelmiszer|zivila|hrana|namirnic|prehran|livsmedel|matvar|dagligvar|kolonial|elintarvik|\btoit|\btoidu|partik|maisto|produse alim|gida|продукт|продукти|їжа|бакал|τροφιμ|מזון|食品|食料|snack|\bdoces?\b|dulce|sweet|chocol|cioccol|czekol|cokol|csoki|sokolaa|suklaa|biscuit|bolach|gallet|cookie|keks|\bkex|\bkjeks|sucharit|iogurt|yogur|yaourt|joghurt|jogurt|\bjoghurt|lacte|lactic|laitier|\bdairy|milch|mlecz|mleko|mlekar|mliec|mlecn|\btej|\bpiima|piena|\bpien|mejeri|meieri|maito|\bqueijo|\bqueso|fromage|\bkase\b|\bcheese|\bser[y]?\b|\bsyr|\bost\b|juusto|\bsajt|\bbranza|\bsir\b|carne|viande|fleisch|\bmeat|\bmieso|\bhus|\bliha|\bkott|\bkjott|\bkod\b|charcut|enchidos|fiambre|wurst|wedlin|\bpeix|pescad|poisson|\bfisch|\bfish|\bryb|\bfisk|\bkala\b|\bpan\b|\bpao\b|padaria|panader|boulang|\bbrot|\bbread|pieczyw|pecivo|\bbrod|\bleipa|\bkruh|paine|\bmassas?\b|\bpasta|\barroz|\brice|\breis\b|\briz\b|molho|\bsalsa|\bsauce|sosse|\bsos\b|conserva|congelad|surgel|tiefkuhl|frozen|mrozon|mrazen|zamrznj|\bfrys|pakast|cereal|cerea|muesli|\bmusli|\bgranola|\bfrutas?|\bfruits?|\bobst|\bowoc|\bovoc|legum|verdura|gemuse|vegetab|warzyw|zelenin|azeite|aceite|\bhuile|\bol\b|\boil\b|\bolej|\bmel\b|\bmiel|\bhonig|\bhoney|cafe\b|\bcoffee|kaffee|\bkawa|\bcha\b|\btea\b|tisana|infus|\bovo[s]?\b|\bhuevo|\boeuf|\beggs?\b|\beier|\bsopa|\bsoup|\bsupp|bebe|baby|\bpizza|helado|gelado|glace|\beis\b|ice cream"),
]
K = [(k, re.compile(v)) for k, v in K]
PETTOY = re.compile(r"\bbola\b|\bcorda\b|\bnylon|\bgancho|\bfiltro|\bball\b|\brope\b|\btoy|brinquedo|juguete|spielzeug|jouet|peluche")
PETFOOD = re.compile(r"racao|racoes|comida|alimento|snack|petisc|guloseim|biscoit|pate\b|patee|terrine|mousse|humid|croquet|pienso|granul|semente|mistura|muesli|feno|barrita|stick|dental|leite|suplement|vitamin|food|treat|kibble|futter|leckerli|nassfutter|trockenfutter|voer|brokjes|crocchett|umido|secco|friandis|foin|karma|przysmak|krmivo|pamlsk|granule|foder|godbid|ruoka|корм|лакомств|מזון")
OTHER = re.compile(r"\bmordedor|\bpeitoral|\bharness|\barnes\b|\barranh|\bcaniche|\bbebedour|\bcomedour|\btransportad|\bcasota|\bgaiola|\baquario|planta artificial|\bcanas? para|\belastico|\blima\b.{0,14}(?:unha|podolog|steripan)|\bpinca|\bpincel|\besponja|\btesoura|\bcorta.?unhas|\bbandolete|\btouca|\bnecessaire|\bporta.?chaves|\bcalcador|\bmeias\b|\bpantufa|\bchinelo|consegues encontrar|\bcolorir|\bautocolante|\bcromos|\bjogo\b|\bcasaco para|\bimpermeavel|\blaser|\blego\b|\btaca\b|\btacas\b|\btigela|\bcaneca|\bchavena|\bpanela|\bfrigideira|\btalher|\bcapacho|\bcortina|\balmofada|\bmanta\b|couverture|\bpulseira|bracelet|\bconjunto (?:de )?(?:mesa|cama)|\bpuzzle|\bpeluche|\bmochila|\bcaderno|\bcaneta|\blivro|\bvaso\b|\bbowl\b|\bplate\b|\bmug\b|\bschussel|\bteller\b|\btasse\b|\bpfanne|\bassiette|\bsaladier|\bpoele\b|\bbrush|escova|cepillo|\bburste|toalha|toallit|guardanap|papel hig|toilet paper|\bvela[s]?\b|candle|preservativ|condom|kondom|fralda|panales|\bcouches|windeln|diaper|pensos|tampon|\btampax|absorvent|\bcoleira|\btrela|juguete|brinquedo|\btoy|\bspielzeug|jouet|arranhador|\bcama\b|litter|\bareia|\barena\b|streu|transport|comedouro|bebedouro|\bprato|\bcopo|\bgarfo|\bpilha|batter|lampad|\bbulb|aspirador|vassoura|\bmop|esfreg|luvas|gloves|handschuh|sacos? (?:do|de) lixo|trash bag|mullbeutel|algodao|cotton|navalha|lamina|razor|maquina de|rasier|\bhaarburst|\bpente\b|\bkamm\b|\bcomb\b|ligadura|bandage|\bpenso|pflaster|\bplaster|thermomet|termomet|tensiometr|mascara cirurg|teste? (?:de )?(?:gravidez|covid)|biberon|\bbiberao|chupeta|schnuller|tetina|pacifier")

def kind(r, ing, nut):
    path = fold(" / ".join(c for c in (r.get("c") or []) if c)); name = fold(r["n"]); u = fold(re.sub(r"^https?://[^/]+", "", r.get("u") or "")).replace("-", " ").replace("/", " / ")
    if OTHER.search(name) and not ing: return None
    inci = bool(ing and len(INCI.findall(fold(ing))) >= 2)
    for text in (path, name, u):
        if not text: continue
        for k, rx in K:
            if rx.search(text):
                if k in ("food", "drink", "supplement") and inci and not nut: return "cosmetic"
                if k in ("cosmetic", "household") and nut and not inci: continue
                # Une niche ou un jouet du rayon animaux: rien a noter.
                if k == "pet" and not ing and (OTHER.search(name) or PETTOY.search(name) or not PETFOOD.search(name + " " + path)): return None
                # Un bol a cereales n'est pas un aliment: son rayon ne dit rien de mangeable.
                if text is not path and len(path) > 3 and k in ("food", "drink", "cosmetic", "household", "supplement") and not ing and not nut: return None
                return k
    return "cosmetic" if inci else "food" if nut else None

def parse(r):
    x = r.get("x") or ""
    if len(r["n"]) < 3: return None
    ing = ingredients(x); nut = nutrition(x)
    k = kind(r, ing, nut)
    if not k: return None
    if k in ("cosmetic", "household", "medicine", "pet"): nut = None
    low = fold(r["n"])
    # Rayon "sport", mais mange comme un aliment: barre, yaourt, boisson lactee.
    if k == "supplement" and nut and nut[0] and FOODLIKE.search(low): k = "food"
    # Tout a zero: le magasin n'a pas rempli le tableau. Vrai seulement pour une eau ou une poudre pure.
    if nut and not any(nut) and not (k == "drink" and re.search(r"agua|water|\beau\b|wasser|\bvoda|\bwoda|acqua|vand|vatten|вода", low) or k == "supplement" and not re.search(r"acucar|sucre|sugar|azucar|glucose|frutose", fold(ing))): nut = None
    name = re.sub(r"\s+", " ", re.sub(r"\s*[|–-]\s*(?:S-kaupat.*|Auchan|Continente.*|Mercator.*|Zona Sul|.{0,30}Picard|SPAR Online|カルディ.*|Pingo Doce.*|Wells.*|Lidl.*)\s*$", "", html.unescape(r["n"]))).strip(" -|")
    return {"g": r["g"], "how": r["how"], "n": name[:160], "b": r.get("b"), "k": k, "i": r.get("i"), "ing": ing, "nut": nut, "ana": analysis(x) if k == "pet" else None, "c": (r.get("c") or [None])[-1], "u": r.get("u")}

def load(path):
    """Lignes d'un .gz ecrit en plusieurs fois. Un arret brutal coupe un morceau: on repart au suivant."""
    import zlib
    b = open(path, "rb").read(); starts = [m.start() for m in re.finditer(b"\x1f\x8b\x08\x08", b)] or [0]
    i = 0
    while i < len(starts):
        d, pos, buf = zlib.decompressobj(47), starts[i], b""
        while pos < len(b) and not d.eof:
            try: buf += d.decompress(b[pos: pos + 4096])
            except zlib.error: break
            pos += 4096
            *L, buf = buf.split(b"\n")
            for l in L:
                try: r = json.loads(l)
                except ValueError: continue
                if isinstance(r, dict) and r.get("n") and "x" in r: yield r
        end = pos - len(d.unused_data) if d.eof else starts[i] + 1
        if not d.eof and pos >= len(b) and i + 1 == len(starts): return
        i = next((k for k in range(i + 1, len(starts)) if starts[k] >= end), len(starts))

if __name__ == "__main__":
    import collections, random
    for p in sys.argv[1:]:
        R = list(load(p)); P = [q for q in map(parse, R) if q]; n = len(P) or 1; fk = [q for q in P if q["k"] in ("food", "drink")]
        print(p.split("/")[-1][:28].ljust(28), len(R), "gardes", len(P), "ing %d%%" % (100 * sum(bool(q["ing"]) for q in P) / n), "aliments avec valeurs %d%%" % (100 * sum(bool(q["nut"]) for q in fk) / (len(fk) or 1)), dict(collections.Counter(q["k"] for q in P)))
        if len(sys.argv) < 5:
            for q in random.Random(3).sample(P, min(12, len(P))): print("   ", q["k"], "|", q["n"][:60], "|", (q["ing"] or "-")[:110], "|", q["nut"])
