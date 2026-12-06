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

## 6. `/cab debug` sur 18449a9 (version testée, mode Apprises)

Relevé du joueur, dans l'ordre : sans métier ouvert, avec l'Alchimie, avec
l'Herboristerie, puis fenêtre fermée.

```
CraftAutoBuy : CraftAutoBuy 1.6.0-alpha
CraftAutoBuy : Recettes non apprises : mode learned, état loading, ligne de métier nil ; 0 listées, 0 apprises, 0 non apprises, 0 affichées.
CraftAutoBuy : Dernière action bloquée : -.

CraftAutoBuy : Recettes non apprises : mode learned, état own, ligne de métier 171 ; 196 listées, 85 apprises, 96 non apprises, 0 affichées.
CraftAutoBuy : Exclues : autre ligne de métier 0, premier rang appris 0, sort connu 0, factices 0, refonte 0, récolte 0, Saison de la découverte 15.
CraftAutoBuy : Avec un texte de source : 0 ; types de source : nil=96.
CraftAutoBuy : Index des recettes 71309 : 8 recettes ni connues ni listées par le jeu.
CraftAutoBuy : Premières recettes non apprises : Breuvage de marche sur l’eau (11447), Breuvage de révélation (1250775), Breuvage de vision de rêve (11468), Breuvage des langages (2365), Don d'Arthas (11466)
CraftAutoBuy : Dernière action bloquée : -.

CraftAutoBuy : Recettes non apprises : mode learned, état own, ligne de métier 182 ; 3 listées, 1 apprises, 2 non apprises, 0 affichées.
CraftAutoBuy : Exclues : autre ligne de métier 0, premier rang appris 0, sort connu 0, factices 0, refonte 0, récolte 0, Saison de la découverte 0.
CraftAutoBuy : Avec un texte de source : 0 ; types de source : nil=2.
CraftAutoBuy : Index des recettes 71309 : 0 recettes ni connues ni listées par le jeu.
CraftAutoBuy : Premières recettes non apprises : Hybrideur de graines (1263070), Serre (1262980)
CraftAutoBuy : Dernière action bloquée : -.

CraftAutoBuy : Recettes non apprises : mode learned, état closed, ligne de métier nil ; 0 listées, 0 apprises, 0 non apprises, 0 affichées.
CraftAutoBuy : Dernière action bloquée : -.
```

(Les lignes de version, de client, de recette et de catalogue sont omises ;
elles sont identiques aux relevés précédents, sauf « fabricables : 43 ».)

Ce que montre ce relevé :
- **Alchimie :** 196 = 85 apprises + 96 non apprises + 15 exclues comme Saison
  de la découverte. Cela correspond aux 15 lignes de la catégorie 2592 et à
  l'en-tête « Non apprises (96) » de la capture 04.
- **Apprises :** le compte ne porte plus que sur la ligne ouverte (85, comme
  avant pour l'Alchimie).
- **Identifiants :** ils apparaissent dans les exemples. 1250775 est une
  recette propre à Forever (catégorie 2651, Draughts).
- **Herboristerie :** métier de récolte avec deux recettes non apprises
  propres à Forever (1263070, 1262980). Elles ne sont pas exclues :
  `isGatheringRecipe` est faux pour elles.
- **Aucune lecture partielle** n'est signalée, et aucune action n'a été
  bloquée.
- **« 0 affichées » :** le relevé a été fait en mode Apprises, où le panneau
  n'est pas affiché. La comparaison « non apprises » / « affichées » demande
  le mode Non apprises, sans recherche ni filtre.

## 7. `/cab debug` sur 18449a9, Alchimie en mode Non apprises

```
CraftAutoBuy : Recettes non apprises : mode unlearned, état own, ligne de métier 171 ; 196 listées, 85 apprises, 96 non apprises, 96 affichées.
CraftAutoBuy : Exclues : autre ligne de métier 0, premier rang appris 0, sort connu 0, factices 0, refonte 0, récolte 0, Saison de la découverte 15.
CraftAutoBuy : Avec un texte de source : 0 ; types de source : nil=96.
CraftAutoBuy : Index des recettes 71309 : 8 recettes ni connues ni listées par le jeu.
CraftAutoBuy : Premières recettes non apprises : Breuvage de marche sur l’eau (11447), Breuvage de révélation (1250775), Breuvage de vision de rêve (11468), Breuvage des langages (2365), Don d'Arthas (11466)
CraftAutoBuy : Dernière action bloquée : -.
```

Sans recherche ni filtre, « non apprises » et « affichées » sont égaux
(96 / 96) : c'est le critère de vérification en jeu proposé par Codex dans
`verification-codex-0aaf19a.md`. Le panneau montre bien tout ce que le client
liste, après les exclusions. Aucune lecture partielle et aucune action
bloquée.

## 8. Fabrication après Non apprises, sur 18449a9 (`/console taintLog 1`)

Le joueur a utilisé Non apprises et la fiche, est revenu en Apprises, puis a
fabriqué une recette avec le bouton de fabrication.

```
Vous créez : [Élixir de sang de Troll].
CraftAutoBuy : Terminé : 1 fabrication(s).
CraftAutoBuy : Recette 3451 ; métier 171 ; Terminé : 1 fabrication(s).
CraftAutoBuy : Recettes non apprises : mode learned, état own, ligne de métier 171 ; 196 listées, 85 apprises, 96 non apprises, 0 affichées.
CraftAutoBuy : Exclues : autre ligne de métier 0, premier rang appris 0, sort connu 0, factices 0, refonte 0, récolte 0, Saison de la découverte 15.
CraftAutoBuy : Dernière action bloquée : -.
```

La fabrication a abouti et aucune action n'a été bloquée
(ADDON_ACTION_BLOCKED / ADDON_ACTION_FORBIDDEN pour CraftAutoBuy).

**Journal de taint.**
- Le joueur a vérifié que le réglage était actif :
  `/dump C_CVar.GetCVar("taintLog")` renvoie `"1"`.
- Il a refait le test : Non apprises, fiche, retour en Apprises, fabrication.
- Aucun nouveau `taint.log` n'est apparu. Le dossier `_forever_/Logs` ne
  contient qu'un ancien `taint.log.bak` du 30 novembre.
- Au niveau 1, WoW n'enregistre que les actions bloquées et ce qui y a mené
  (`CVar taintLog`, warcraft.wiki.gg). Une session sans action bloquée peut
  donc ne produire aucun fichier.

Résultat retenu : test effectué sur `a182521` (addon identique à `18449a9`)
avec `taintLog=1`. La fabrication a réussi, CAB ne signale aucune action
bloquée, et aucun nouveau `taint.log` n'existe après le test.

Remarque : un `/reload` efface la mémoire de « Dernière action bloquée » de
`/cab debug`. Ce relevé a été fait avant tout rechargement (voir plus haut).

## 9. Recherche agrandie et manette, sur 18449a9

- **Position de la recherche agrandie :** le joueur a fait une recherche avec
  beaucoup de résultats en Apprises, défilé au milieu, puis fait un
  aller-retour Non apprises → Apprises. La position est retrouvée.
  Test concluant.
- **Manette en combat :** non vérifié en jeu, le joueur n'a pas de manette.
  Le comportement n'a été vérifié qu'en simulation, par Codex avec le vrai
  `Sidebar.lua` (`verification-codex-0aaf19a.md`), et par le banc pour la
  partie « menu sans entrées ».
