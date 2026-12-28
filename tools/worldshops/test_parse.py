"""python3 test_parse.py : tableaux nutritionnels de vrais magasins."""
import parse
T = [('tortitas', 'Ingredientes\narroz integral (99,4%) e sal (0,6%)\nValores nutricionais médios por 100 g: energia: 1591 kj / 375 kcal; lípidos: 0,9 g, dos quais saturados: 0,3 g; hidratos de carbono: 82,9 g, dos quais açúcares: 0,5 g; fibra: 1,4 g; proteínas: 8,2 g; sal: 0,60 g', [375, 0.9, 0.3, 82.9, 0.5, 0.6, 8.2, 1.4]), ('nata', 'Valores Nutricionais por: 100 Mililitros :Não Preparado\nEnergia\n821.00\nkJ\nEnergia\n198.00\nkcal\nLípidos\n18.00\ng\nDos quais ácidos gordos saturados\n12 .00\ng\nHidratos de carbono\n5.70\ng\nDos quais açúcares\n3.60\ng\nProteínas\n3.30\ng\nSal\n0.70\ng', [198, 18, 12, 5.7, 3.6, 0.7, 3.3, None]), ('de', 'Nährwerte\nje 100 g\nEnergie 2100 kJ / 500 kcal\nFett 25 g\ndavon gesättigte Fettsäuren 12 g\nKohlenhydrate 60 g\ndavon Zucker 40 g\nEiweiß 6 g\nSalz 0,3 g', [500, 25, 12, 60, 40, 0.3, 6, None]), ('us', 'Serving Size 40 g\nCalories 200\nTotal Fat 8g\nSaturated Fat 2g\nSodium 160mg\nTotal Carbohydrate 28g\nTotal Sugars 10g\nProtein 4g', [500, 20, 5, 70, 25, 1, 10, None]), ('sans quantite', 'Energia 200 kcal\nLípidos 8 g\nsaturados 2 g\nhidratos de carbono 28 g\naçúcares 10 g\nproteínas 4 g\nsal 1 g', None)]
for n, x, want in T:
    got = parse.nutrition(x)
    assert got == want, (n, got, want)
print(len(T), "tableaux lus sans erreur")
for c, want in [("Farinha de TRIGO, gordura vegetal (palma), sal", True), ("Potiron* 43,5%, carotte* 35%, maïs* 21,5%", True), ("AQUA, GLYCERIN, CI 77891", True), ("Parque D. Ana, Lote B - 2625-090 Póvoa", False), ("* Link de afiliado: a loja pode receber uma comissão", False), ('":"","legal_info":null', False)]:
    assert parse.plausible(c) == want, c
print("listes d'ingredients : ok")
