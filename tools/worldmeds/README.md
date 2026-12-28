# worldmeds

One file of medicines from official public data. France, Spain and the USA are not here: the app has them already.

- Run: `python3 -I build.py` (all) or `python3 -I build.py CH NO` (some). Needs `openpyxl`.
- Output folder: `MEDS_OUT`, or the path at the top of `build.py`.
- `medicines.jsonl`: rows with a barcode, one row per barcode. `nocode.jsonl`: same fields, `g` is null.
- To refresh a country, delete its folder in the output folder, then run it again.
- Extra fields: `nat` = national number of the pack or licence, `code32` = the 6 characters read on an Italian pack.

Built 28 Dec 2026.

## With a barcode (246,286)

| Country | Source | Rows | Active | Excipients | Licence |
|---|---|---|---|---|---|
| KR | HIRA standard codes + main ingredients, data.go.kr 15067462 and 15067461 | 180,908 | 56 % | none | KOGL type 1 (name the source) |
| BR | ANVISA CMED price lists, gov.br/anvisa | 28,171 | 100 % | none | CC BY-ND 3.0 (site footer) |
| CH | Swissmedic "Zugelassene Packungen" | 18,198 | 99.9 % | 97 % | not found on the page |
| GR | Ministry of Health price bulletins, moh.gov.gr | 9,496 | 99.9 % | none | not found on the page |
| NO | FEST, dmp.no | 9,339 | 98 % | none | NLOD (open, name the source) |
| MD | AMDM register, nomenclator.amdm.gov.md | 174 | 100 % | none | not found on the page |

## Without a barcode (373,373)

| Country | Source | Rows | Excipients | `nat` | Licence |
|---|---|---|---|---|---|
| IT | AIFA open data, drive.aifa.gov.it | 159,835 | none | AIC (+ `code32`) | not found on the page |
| CZ | SUKL open data DLP | 69,411 | 92 % | SUKL code | SUKL open data terms (name the source, do not change the meaning) |
| CO | INVIMA CUM, datos.gov.co i7cb-raxc | 39,815 | none | CUM | CC BY-SA 4.0 |
| LT | VVKT, get.data.gov.lt | 27,537 | none | NPAKID7 | not confirmed |
| NL | CBG-MEB metadata.csv | 19,501 | 93 % | RVG | not found on the page |
| TW | TFDA dataset 37 | 19,396 | none | licence no. | Open Government Data License v1 |
| UA | State Register, drlz.com.ua | 12,262 | none | licence no. | CC BY |
| CA | Health Canada DPD | 11,515 | none | DIN | not checked |
| HU | NEAK PUPHA | 5,312 | none | TTT | not found on the page |
| PT | INFARMED over-the-counter list | 2,482 | none | register no. | not found on the page |

BR, NO, MD and KR also have 6,327 rows here, because the source gave no valid barcode.

## Rules

- Barcodes come from the source. Only Switzerland is built: 7680 + authorisation no. (5) + pack code (3) + check digit.
  Proof: the 15 Swiss packs that Norway lists with their barcode all match, name and pack included.
- Refused: wrong check digit, codes for use inside one shop (02, 04, 20-29). Greek codes start with 280 and must hold the national code.
- One barcode, several names in one source: 152. Different substances = barcode removed (10, Brazil). Same substance = one row, with only the words the names share.
- Korea: raw herbs, raw materials, export packs and packs cancelled more than 3 years ago are left out.
- Code 32: AIC number in base 32, checked on two published examples and on the AIC check digit.

## Missing

- `ing` for Switzerland can still hold an active substance when the source writes it another way.
- Korea: no active substance for most over-the-counter packs (HIRA gives it only for the reimbursed codes).
- Brazil: with two or more substances the dose stays in the name (the order is not the same in the source).
- Portugal: only the over-the-counter list, and no barcode. No rule from register number to barcode was proven.
- Not used:
  - Turkey (TITCK): the firewall blocks robots.txt. The Excel lists open, but we could not read the robot rules.
  - Poland (rejestry.ezdrowie.gov.pl): every request blocked.
  - Russia (GRLS), MFDS Korea, Japan (MEDIS), Portugal Infomed: robots.txt says no to all robots.
  - Estonia: the data folder is closed in robots.txt. Lithuania's own site: Cloudflare check (the open data portal was used).
  - Latvia: robots.txt refuses a long list of AI robots.
  - United Kingdom (dm+d browser): 403. New Zealand (NZULM): name and contact needed.
  - North Macedonia (MALMED): has the EAN, one page per medicine, but about 40 s per page. Stopped.
  - Slovenia (CBZ), Croatia, Slovakia, South Africa, Saudi Arabia: no bulk file with a barcode found.
