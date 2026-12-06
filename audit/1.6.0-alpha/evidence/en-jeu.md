# Observations en jeu (WoW Forever 1.60.1.71309, client frFR)

Le joueur a relevé ces éléments en jeu pendant le développement. Les sorties
`/cab debug` sont recopiées telles qu'il les a envoyées.

## 1. Premier chargement de la 1.6.0-alpha (aucun métier ouvert)

Avant ce chargement, le dossier installé était encore la 1.5.3, que CurseForge
avait réinstallée. Le joueur a ensuite passé CurseForge en mode manuel.

```
CraftAutoBuy : CraftAutoBuy 1.6.0-alpha
CraftAutoBuy : Client 1.60.1 / 71309 / interface 16001
CraftAutoBuy : Recette nil ; métier nil ; Ouvre un métier et sélectionne une recette.
CraftAutoBuy : Catalogue : métier actif nil ; métier parent nil ; recettes lues : 0 ; mémorisées : 164 ; fabricables : 38.
CraftAutoBuy : Recettes non apprises : mode learned, état loading, ligne de métier nil ; 0 listées, 0 apprises, 0 non apprises, 0 affichées.
CraftAutoBuy : Disposition : 0 ; stabilisation : false ; dernière action bloquée : -.
CraftAutoBuy : Nouveau : le menu Filtre de la liste des recettes peut afficher tes recettes non apprises (Toutes / Apprises / Non apprises).
```

À ce stade, la ligne « Disposition » et le mode « Toutes » existaient encore.
Ils ont été retirés depuis. Sans métier ouvert, l'état vaut `loading` et non
`closed`, parce qu'aucun TRADE_SKILL_CLOSE n'a encore eu lieu (voir
`API.ProfessionSourceState`).

## 2. Alchimie ouverte (commit b988e97, avant l'exclusion de la Saison de la découverte)

```
CraftAutoBuy : Recettes non apprises : mode learned, état own, ligne de métier 171 ; 196 listées, 85 apprises, 111 non apprises, 0 affichées.
CraftAutoBuy : Exclues : autre ligne de métier 0, premier rang appris 0, sort connu 0, factices 0, refonte 0, récolte 0.
CraftAutoBuy : Avec un texte de source : 0 ; types de source : nil=111.
CraftAutoBuy : Index des recettes 71309 : 8 recettes ni connues ni listées par le jeu.
CraftAutoBuy : Premières recettes non apprises : Breuvage de marche sur l’eau, Breuvage de révélation, Breuvage de vision de rêve, Breuvage des langages, Don d'Arthas
CraftAutoBuy : Disposition : 0 ; stabilisation : false ; dernière action bloquée : -.
```

Ce que montre cette sortie :
- `C_TradeSkillUI.GetAllRecipeIDs` liste bien les recettes non apprises sur
  Forever. C'était le principal risque de la conception.
- Sur Forever, la ligne de métier enfant de l'Alchimie est 171. Le banc de
  test utilise 2485, comme sur les clients Classic.
- Le client ne donne aucun texte de source (`GetRecipeSourceText`) ni aucun
  `sourceType` pour ces recettes.

## 3. Secourisme ouvert (même build)

```
CraftAutoBuy : Recettes non apprises : mode learned, état own, ligne de métier 129 ; 32 listées, 19 apprises, 13 non apprises, 0 affichées.
CraftAutoBuy : Exclues : autre ligne de métier 0, premier rang appris 0, sort connu 0, factices 0, refonte 0, récolte 0.
CraftAutoBuy : Avec un texte de source : 0 ; types de source : nil=13.
CraftAutoBuy : Index des recettes 71309 : 0 recettes ni connues ni listées par le jeu.
CraftAutoBuy : Premières recettes non apprises : Anti-venin puissant, Bandage en étoffe runique, Bandage épais en étoffe runique, Bandage épais en étoffe runique, Bandage épais en tisse-mage
```

Point ouvert : « Bandage épais en étoffe runique » apparaît deux fois. Le client
liste donc deux recettes non apprises de même nom, avec deux identifiants
différents. La cause n'a pas été recherchée (voir la section 9 du rapport).

## 4. Captures d'écran (dossier `screenshots/`)

| Fichier | Version | Ce qu'on y voit |
| --- | --- | --- |
| `01-non-apprises-ancienne-version.png` | b988e97 | Panneau « Non apprises (111) » sur la liste, et bulle d'une recette : composants, et « Le jeu n'indique pas où apprendre cette recette », ligne retirée depuis. |
| `02-toutes-menu-ancienne-version.png` | b988e97 | Mode « Toutes », retiré depuis : liste native raccourcie et section CAB en dessous. Le menu Filtre montre le titre « Recettes » et les trois choix. |
| `03-recherche-alchimi-ancienne-version.png` | b988e97 | Recherche « ALchimi » : la liste native trouve des recettes dont le nom ne contient pas ce texte, alors que CAB ne cherche que dans le nom (2 sur 111). |
| `04-fiche-avec-bug-auctionator.png` | c482e0d | Fiche CAB d'une recette non apprise, avec le texte « Coût / Gains » d'Auctionator dessiné par-dessus. Corrigé dans 941e662 ; le joueur a confirmé la correction. |

Sur la capture 04, l'en-tête affiche « Non apprises (96) » : 111 − 15 recettes
de la Saison de la découverte en Alchimie, ce qui correspond aux données du
client.

## 5. Retours du joueur et décisions prises

1. Demande initiale : un filtre Toutes / Apprises / Non apprises dans les
   onglets natifs, avec Apprises par défaut.
2. Après les premiers essais :
   - en mode « Toutes », le joueur trouve étrange d'avoir deux listes séparées
     au lieu d'une seule ;
   - la recherche « alchimi » le surprend (capture 03) ;
   - il regrette qu'un clic sur une recette non apprise n'affiche pas son
     détail à droite.
3. Le test proposé pour réactiver l'affichage natif des recettes non apprises
   n'a pas pu être fait : la commande `/run` a été tronquée au copier-coller.
   Le joueur a alors décidé de retirer « Toutes » et de garder Apprises / Non
   apprises.
4. Le joueur remarque la catégorie « SAISON DE LA DÉCOUVERTE », propre à WoW
   Classic et absente de Forever. Elle est exclue depuis.
5. La fiche au clic fonctionne. Le texte Coût / Gains d'Auctionator passait
   par-dessus. Après correction, le joueur répond : « non ça me semble bien
   là, c'est corrigé ».
