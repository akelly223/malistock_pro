# Installer le multi-postes (1 PC admin + PC vendeurs)

Les données restent sur le **PC admin**. Les PC vendeurs n'en gardent aucune copie : ils vendent en direct sur le stock du PC admin. Internet n'est pas nécessaire, seul le réseau de la boutique compte.

**Le PC admin doit rester allumé, avec MaliStock Pro ouvert sur le dossier de la boutique.** S'il est éteint, les vendeurs ne peuvent pas vendre.

## 1. Avant de commencer

- Branchez tous les PC sur la même box ou le même routeur. Le câble est plus fiable que le Wi-Fi.
- Installez **la même version** de MaliStock Pro sur tous les PC, avec l'installateur : il autorise la connexion dans le pare-feu Windows.
- Vérifiez la date et l'heure de chaque PC. Au-delà de 5 minutes d'écart, la connexion est refusée.
- Seul le PC admin a besoin d'une licence.

## 2. Sur le PC admin

1. Faites une copie du fichier `.mstk` sur une clé USB.
2. Ouvrez le dossier de la boutique avec le compte administrateur.
3. Menu **Utilisateurs** : créez un compte **Employé** par vendeur.
4. Menu **Paramètres**, onglet **Postes vendeurs** : activez le multi-postes. Notez l'adresse et le code de connexion.

Conseils :
- Donnez une adresse IP fixe à ce PC (réservation dans la box). Si l'adresse change, les postes cherchent le PC admin tout seuls, mais cela prend quelques secondes.
- MaliStock Pro empêche la mise en veille automatique tant que le multi-postes est actif. Fermer l'écran d'un portable peut quand même l'endormir.
- Un onduleur protège d'une coupure de courant. Après une coupure, MaliStock Pro propose de récupérer les dernières opérations à la réouverture du dossier.

## 3. Sur chaque PC vendeur

1. Ouvrez MaliStock Pro et cliquez sur **Connecter ce PC comme poste vendeur**.
2. Le PC admin apparaît dans la liste. Sinon, saisissez son adresse.
3. Saisissez le code de connexion. Il n'est demandé qu'une seule fois.
4. Le vendeur se connecte avec son compte employé.
5. Il ouvre sa caisse en comptant la monnaie de départ, puis il vend.

## 4. Ce que peut faire un vendeur

| Oui | Non |
|---|---|
| Vendre et imprimer | Voir les prix d'achat et les bénéfices |
| Faire des devis et des proformas | Créer ou modifier un client |
| Encaisser les dettes | Modifier un article ou un prix du catalogue |
| Modifier **ses** ventes | Annuler une vente |
| Voir les articles et le stock | Voir achats, fournisseurs, dépenses, paramètres |
| Ouvrir et clôturer **sa** caisse | Voir la caisse des autres |

## 5. La caisse

- Matin : le vendeur ouvre sa caisse avec le fond de départ.
- Journée : ventes, dettes encaissées et argent rendu s'ajoutent tout seuls.
- Argent remis au patron ou petit achat : **Caisse › Entrée / sortie d'argent**.
- Soir : **Clôturer ma caisse**, compter les espèces. L'écart s'affiche.
- L'administrateur voit toutes les caisses, jour par jour, et peut les imprimer.

Sur un PC seul, la caisse est facultative : si personne ne l'ouvre, rien ne change.

## 6. En cas de problème

| Message ou situation | Solution |
|---|---|
| PC admin introuvable | Vérifiez qu'il est allumé, dossier ouvert, multi-postes activé, et sur le même réseau. Certaines box isolent les appareils Wi-Fi : essayez avec un câble. |
| Connexion refusée, vérifiez le code | Le code a changé : reprenez celui affiché sur le PC admin. |
| Versions différentes | Installez la même version partout. |
| Bandeau rouge « Connexion perdue » | La saisie est conservée et la reconnexion est automatique. |
| PC vendeur perdu ou volé | Paramètres › Postes vendeurs › **Nouveau code**, puis changez le mot de passe du vendeur. |

**Mise à jour : mettez à jour tous les PC le même jour.** Un poste qui n'a pas la même version que le PC admin ne peut pas se connecter. Commencez par copier le `.mstk`, puis ne l'ouvrez plus avec une ancienne version.
