# Expliquer au client le nouveau calcul du prix d'achat (coût moyen)

> Fichier pour **toi**. D'abord tu comprends (parties 1 à 3), ensuite tu parles (partie 4).
> Tout ce qui est écrit ici correspond exactement à ce que fait le logiciel.

---

## 1. Le problème qu'on a corrigé (à comprendre en premier)

**Avant**, à chaque achat chez le fournisseur, MaliStock **remplaçait** le prix d'achat de l'article par le dernier prix payé.

Ça posait 2 problèmes :

1. **Le bénéfice affiché était faux.**
   Si tu avais encore du vieux stock acheté moins cher, le logiciel faisait comme si **tout** le stock avait été payé au nouveau prix, plus cher.
2. **Les bénéfices déjà réalisés changeaient tout seuls.**
   Une vente faite le mois dernier pouvait passer de « bénéfice » à « perte » juste parce qu'on avait racheté plus cher ensuite. L'historique n'était donc pas fiable.

**Maintenant**, MaliStock calcule comme **Sage** (le logiciel de gestion de référence) : avec le **coût moyen pondéré**, qu'on appelle aussi **CMUP**.

---

## 2. Le coût moyen pondéré, en une phrase

> **Le prix d'achat d'un article, c'est la moyenne de ce que tu as vraiment payé pour le stock que tu as en boutique.**

« Pondéré » veut seulement dire qu'on tient compte des **quantités** : 10 cartons à 1 000 comptent plus que 1 carton à 1 400.

### L'exemple à connaître par cœur

| | Quantité | Prix payé | Valeur |
|---|---|---|---|
| Stock déjà en boutique | 10 | 1 000 F | 10 000 F |
| Nouvel achat | 10 | 1 400 F | 14 000 F |
| **Total** | **20** | | **24 000 F** |

**Nouveau prix d'achat = 24 000 ÷ 20 = 1 200 F**

- Avant (ancien calcul), le logiciel aurait mis **1 400 F**, comme si les 10 premiers avaient coûté 1 400. **C'est faux**, ils ont coûté 1 000.
- Maintenant, il met **1 200 F**, ce qui correspond à la **réalité** de ton stock.

### Pourquoi c'est important pour le bénéfice (prix de vente 1 500 F, on vend les 20)

| | Coût utilisé | Bénéfice affiché |
|---|---|---|
| Ancien calcul | 1 400 F | 20 × 100 = **2 000 F** ❌ |
| Nouveau calcul (CMUP) | 1 200 F | 20 × 300 = **6 000 F** ✅ |
| Réalité (10 × 500 + 10 × 100) | | **6 000 F** ✅ |

👉 L'ancien calcul cachait **4 000 F** de bénéfice. Le nouveau tombe juste.

> Ça marche aussi dans l'autre sens : si le prix du fournisseur **baisse**, l'ancien calcul montrait un bénéfice **plus gros** que la réalité. Le client pouvait croire qu'il gagnait de l'argent alors que non.

---

## 3. Les 4 nouveautés que le client va voir

### ① Le prix d'achat sur la fiche article = le coût moyen
Sous le prix d'achat, une petite ligne affiche :
*« Prix d'achat = coût moyen pondéré du stock (mis à jour à chaque achat). Dernier prix payé au fournisseur : 1 400 FCFA »*

Le logiciel retient donc **deux** chiffres :
- le **coût moyen** (1 200) : sert à calculer les bénéfices ;
- le **dernier prix payé** (1 400) : sert à préremplir le prochain bon d'achat.

### ② Le bénéfice d'une vente est « figé »
Au moment de la vente, le logiciel **enregistre le coût de ce jour-là** sur la vente.
Si tu rachètes plus cher demain, **le bénéfice de la vente d'hier ne bouge plus**. Les rapports et le tableau de bord sont stables.

### ③ La fenêtre « Prix d'achat en hausse »
Quand on enregistre un achat et qu'un article a été payé **plus cher que la dernière fois**, une fenêtre s'ouvre :

| Article | Ancien achat | Nouvel achat | Vente actuelle | Nouvelle vente |
|---|---|---|---|---|
| Riz 25 kg | 1 000 | 1 400 (+40 %) | 1 500 | **2 100** (proposé) |

- Le **nouveau prix de vente proposé garde la même marge en %** qu'avant.
  Calcul : 1 500 × 1 400 ÷ 1 000 = 2 100.
- Le client peut **cocher / décocher**, **modifier le prix**, ou cliquer **« Garder les prix actuels »**.
- **Le logiciel ne change jamais un prix de vente tout seul.** C'est toujours le commerçant qui décide.
- Si le prix de vente actuel est **plus bas que le nouveau prix d'achat**, il s'affiche **en rouge** (vente à perte).

### ④ L'alerte « Vente à perte » à la caisse
Pendant une vente, si le prix (après remise) est **plus bas que le coût moyen**, un message orange apparaît :
*« Vente à perte : prix inférieur au coût de revient (1 200 F) »*
- Ça **ne bloque pas** la vente (parfois on vend à perte exprès : déstockage, promo).
- Ça ne s'affiche **que pour ceux qui ont le droit de voir les prix d'achat** (l'admin). Le vendeur ne voit pas tes coûts.

---

## 4. Le speech (à dire en face du client)

> Ton : calme, simple, avec un papier et un stylo. Fais le calcul **devant lui** : quand il le voit, il comprend.

**1. L'accroche (montrer qu'on a résolu SON problème)**
« Patron, on a fait une mise à jour importante sur la façon dont MaliStock calcule votre prix d'achat. Avant, le logiciel pouvait vous montrer un bénéfice qui n'était pas le vrai. Maintenant, il vous montre ce que vous gagnez réellement. »

**2. Le problème, avec son vocabulaire**
« Imaginez : vous avez 10 sacs de riz que vous avez payés 1 000 chacun. Le fournisseur augmente, et vous en rachetez 10 à 1 400.
Avant, le logiciel disait : *tous vos sacs ont coûté 1 400*. Mais ce n'est pas vrai : les 10 premiers vous ont coûté 1 000. Donc il vous montrait un bénéfice plus petit que la réalité. »

**3. La solution (écrire le calcul sur le papier)**
« Maintenant, il fait comme un comptable : il fait la moyenne.
10 sacs à 1 000, ça fait 10 000. 10 sacs à 1 400, ça fait 14 000. Total : 24 000 pour 20 sacs.
24 000 divisé par 20 = **1 200**. Voilà votre vrai prix d'achat moyen.
C'est la même méthode que Sage, le logiciel utilisé par les grandes entreprises et les comptables. »

**4. Le bénéfice qui ne bouge plus**
« Autre chose : quand vous faites une vente, le logiciel enregistre le coût du jour. Si demain vous rachetez plus cher, le bénéfice d'hier reste le même. Vos chiffres du mois ne changent plus tout seuls. Vous pouvez leur faire confiance. »

**5. Il protège sa marge (c'est là qu'il est convaincu)**
« Et le plus utile : quand vous achetez plus cher que la dernière fois, le logiciel vous prévient tout de suite. Il vous montre l'ancien prix, le nouveau, et il vous **propose** un nouveau prix de vente pour garder la même marge.
Mais c'est **vous** qui décidez. Il ne change rien sans votre accord. Vous cochez, vous modifiez, ou vous gardez vos prix. »

**6. La sécurité à la caisse**
« Et si un vendeur vend un article en dessous de ce qu'il vous a coûté, une alerte s'affiche. Ça ne bloque pas, parce que parfois vous voulez faire une promo, mais au moins personne ne vend à perte sans le savoir. Et vos vendeurs ne voient pas vos prix d'achat : c'est réservé à vous. »

**7. La conclusion**
« En résumé : un prix d'achat juste, un bénéfice juste, et un logiciel qui vous prévient quand le fournisseur augmente. Vous gardez le contrôle, et vous ne perdez plus de marge sans le voir. »

---

## 5. Démo à faire en direct (3 minutes)

1. Ouvre un article qui a du stock et note son **prix d'achat**.
2. Fais un **achat** de cet article à un prix **plus élevé**.
3. Au moment d'enregistrer, la fenêtre **« Prix d'achat en hausse »** s'ouvre. Montre la colonne « Nouvelle vente » proposée.
4. Reviens sur la fiche article : le **prix d'achat** a monté **un peu** (c'est la moyenne), et la ligne « Dernier prix payé » affiche le nouveau prix.
5. Fais une **vente** à un prix plus bas que le coût : l'alerte orange **« Vente à perte »** apparaît.

---

## 6. Les questions qu'il va poser (et tes réponses)

**« Pourquoi mon prix d'achat n'est pas 1 400, alors que j'ai payé 1 400 ? »**
→ « Parce que vous avez encore du stock payé 1 000. 1 200, c'est ce que vous a coûté **en moyenne** ce que vous avez dans la boutique. Le 1 400 n'est pas perdu : il est affiché juste en dessous, comme "dernier prix payé", et il est proposé automatiquement à votre prochain achat. »

**« Mes anciens bénéfices vont changer ? »**
→ « Les nouvelles ventes enregistrent leur coût, donc elles ne bougeront plus jamais. Les ventes faites avant la mise à jour n'avaient pas ce coût enregistré : pour elles, le logiciel utilise le prix d'achat actuel de l'article, comme avant. »

**« Est-ce que le logiciel va changer mes prix de vente tout seul ? »**
→ « Non, jamais. Il propose, vous décidez. Si vous cliquez "Garder les prix actuels", rien ne change. »

**« Comment il calcule le prix de vente proposé ? »**
→ « Il garde le même pourcentage de marge. Si votre achat augmente de 40 %, il propose un prix de vente 40 % plus haut. Vous pouvez le modifier avant de valider. »

**« Et si le prix du fournisseur baisse ? »**
→ « La moyenne baisse aussi, petit à petit. Pas de fenêtre dans ce cas, parce qu'il n'y a pas de risque pour votre marge. »

**« Et si je n'avais plus de stock ? »**
→ « Alors il n'y a rien à mélanger : le prix d'achat devient directement le nouveau prix payé. »

**« Et si je corrige un achat déjà enregistré ? »**
→ « Le logiciel retire l'ancien achat de la moyenne et remet le bon. La moyenne reste juste. »

**« Pourquoi mes vendeurs ne voient pas l'alerte "vente à perte" ? »**
→ « Pour ça, il faudrait leur montrer votre coût d'achat. On a choisi de protéger vos prix d'achat : seuls ceux qui ont le droit de les voir ont l'alerte. »

---

## 7. Antisèche (à relire 1 minute avant le rendez-vous)

- **Coût moyen** = (vieux stock × vieux prix + nouvel achat × nouveau prix) ÷ quantité totale.
- Exemple : 10 à 1 000 + 10 à 1 400 → **1 200**.
- Avant : on remplaçait par le dernier prix → **bénéfice faux** et **historique qui bougeait**.
- Maintenant : **coût juste**, **bénéfice figé sur chaque vente**, **dernier prix payé gardé à part**.
- Hausse fournisseur → **fenêtre** qui **propose** un prix de vente (même marge en %). **Le client décide toujours.**
- Vente sous le coût → **alerte orange**, sans blocage, visible **seulement par l'admin**.
- Argument massue : **« C'est la même méthode que Sage et que les comptables. »**
