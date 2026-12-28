#!/usr/bin/env python3
"""Cosmetiques absents du fichier et de la recherche d'Open Beauty Facts.

Ils sont listes par Open Prices (source=obf, deja scannes au moins une fois) ou ranges dans la
base alimentaire; leur fiche complete vient du moteur de recherche. Environ 10 minutes.
    python3 tools/cosmetics/find_hidden.py <fichier.csv.gz>     # ecrit hidden.json ici
"""
import json,subprocess,gzip,sys,time,concurrent.futures as cf
UA='ProductApp - iOS - 1.0'
def get(u,*a):
    for t in range(5):
        r=subprocess.run(['curl','-s','-m','60','-A',UA,'-G',u,*a],capture_output=True).stdout
        try:
            d=json.loads(r)
            if 'items' in d or 'hits' in d: return d
        except Exception: pass
        time.sleep(3*(t+1))
    return {}
have={l.split('\t',1)[0] for l in gzip.open(sys.argv[1],'rt',encoding='utf8',errors='replace')}
def page(p): return p,[x['code'] for x in get('https://prices.openfoodfacts.org/api/v1/products','-d','source=obf','-d','unique_scans_n__gte=1','-d','size=100','-d',f'page={p}','-d','order_by=id').get('items',[])]
codes=set(); bad=[]
with cf.ThreadPoolExecutor(3) as ex:
    for p,c in ex.map(page,range(1,218)):
        codes|=set(c); 
        if not c: bad.append(p)

# Cosmetiques encore ranges dans la base alimentaire.
for tag in ['open-beauty-facts','cosmetics','shampoos','shower-gels','deodorants','toothpastes','hair-dyes','soaps','face-creams','hand-creams','lip-balms','sunscreens','perfumes','make-up','body','hair','face','hygiene']:
    for pg in range(1,60):
        h=get('https://search.openfoodfacts.org/search','--data-urlencode','q=categories:"en:'+tag+'"','-d','page_size=100','-d',f'page={pg}','-d','fields=code').get('hits',[])
        codes|={x['code'] for x in h}
        if len(h)<100: break
print('avec la base alimentaire',len(codes),flush=True)
miss=sorted(codes-have); json.dump(miss,open('hidden_codes.json','w')); print('listes',len(codes),'pages vides',bad[:9],'caches',len(miss),flush=True)
F='code,product_name,product_name_fr,brands,quantity,categories,countries,ingredients_text,ingredients_text_fr,allergens,labels,image_front_url,image_ingredients_url,last_modified_t,nutriments'
def batch(b): return get('https://search.openfoodfacts.org/search','--data-urlencode','q=code:('+' OR '.join(b)+')','-d','page_size=100','--data-urlencode','fields='+F).get('hits',[])
B=[miss[i:i+100] for i in range(0,len(miss),100)]
with cf.ThreadPoolExecutor(2) as ex: H=[h for x in ex.map(batch,B) for h in x]
# Pas de fiche dans le moteur: Open Prices garde le nom, la marque et la photo.
left=sorted(set(miss)-{h['code'] for h in H})
def small(b): return get('https://prices.openfoodfacts.org/api/v1/products','-d','source=obf','-d','size=100','--data-urlencode','code__in='+','.join(b)).get('items',[])
with cf.ThreadPoolExecutor(2) as ex:
    for x in (x for r in ex.map(small,[left[i:i+50] for i in range(0,len(left),50)]) for x in r):
        H.append({'code':x['code'],'product_name':x.get('product_name'),'brands':x.get('brands'),'categories':x.get('categories_tags') or [],'image_front_url':x.get('image_url')})
json.dump(H,open('hidden.json','w')); print('fiches',len(H),'avec nom',sum(bool(h.get('product_name')) for h in H),'avec ingr',sum(bool(h.get('ingredients_text')) for h in H),'france',sum('en:france' in (h.get('countries') or []) for h in H),flush=True)
