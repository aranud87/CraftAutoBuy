# CraftAutoBuy 1.6.0-alpha — rapport pour audit

Ce dossier rassemble tout ce qu'il faut pour auditer la 1.6.0-alpha sans
accès à la session qui l'a produite : ce rapport, le banc de test, les preuves
tirées des données du client, les observations en jeu et les résultats des
deux revues automatiques.

- **Branche :** `1.6.0-alpha`, partie du tag `v1.5.3` (commit `0e1a0c0`).
- **Cible :** WoW Forever 1.60.1, build 71309, Interface 16001, Lua 5.1.
- **Écart avec v1.5.3 (addon et README) :** 20 fichiers, +2071 / −8 lignes
  (`git diff --stat v1.5.3..HEAD -- CraftAutoBuy README.md`).
- **État :** testé avec un banc de test et en jeu par le joueur (sorties
  `/cab debug` et captures dans `evidence/`). Aucun journal de taint n'a
  encore été relevé en jeu (voir la section 10).

## 1. La demande et ce qui a été livré

**Demande initiale :** dans les onglets natifs de chaque métier, pouvoir afficher
ou masquer les recettes manquantes, avec un filtre Toutes / Apprises / Non
apprises, Apprises par défaut.

**Version finale, après les retours du joueur :**

1. **Le filtre.**
   - Le menu **Filtre** de la liste native commence par **Recettes : Apprises /
     Non apprises (N)**, suivi d'un séparateur.
   - Le choix par défaut est Apprises. Il est mémorisé par personnage dans
     `CraftAutoBuyDB.recipeFilter`.
   - Le mode « Toutes » a été retiré, pour les raisons données à la section 2.
2. **Apprises :** la liste de Blizzard reste exactement celle de la 1.5.3.
3. **Non apprises :** un panneau CAB opaque recouvre la liste native, sous la
   barre de recherche, et liste les recettes non apprises du métier ouvert.
   - Elles sont rangées par catégorie, dans l'ordre de la liste native.
   - Le panneau suit la recherche (nom, ou niveau d'objet `~N` et `N-M`), le
     filtre **Gain de compétence** et le filtre des recettes fabricables.
   - Les filtres d'emplacement ne s'y appliquent pas ; une note le signale.
4. **Fiche :** un clic sur une recette non apprise affiche une fiche CAB à la
   place de la fiche native, boutons Créer compris. Elle contient :
   - l'icône, le nom, « Recette non apprise » et la raison si la recette est
     désactivée ;
   - l'objet fabriqué, avec la quantité dans les sacs ;
   - jusqu'à 8 composants, chacun avec la quantité possédée sur la quantité
     requise, la banque et les marchands connus de CAB ;
   - la source, quand le client la donne. Sur Forever, il ne la donne jamais.

   Maj-clic sur une ligne ou sur l'icône de la fiche lie la recette dans la
   discussion.
5. **Saison de la découverte :** les recettes de la Saison de la découverte de
   WoW Classic, que le client liste encore mais que Forever ne propose pas,
   sont exclues.
6. **Désactivation :** le filtre est désactivé en mode manette et pour les
   métiers liés, de guilde, de PNJ ou de forge runique. Le bouton de
   réinitialisation (X) du menu Filtre revient à Apprises.
7. **Diagnostic :** `/cab debug` indique ce que le client liste pour le métier
   ouvert (voir la section 6).
8. **Langues et documentation :** 31 clés de traduction dans les 12 langues.
   `README.md` (EN et FR) et `CraftAutoBuy/README.md` sont à jour.

## 2. Historique des décisions

| Commit | Contenu |
| --- | --- |
| `b52cbe9` | Première version, à trois modes. « Toutes » était une vue partagée : la liste native raccourcie en déplaçant l'ancre BOTTOMLEFT de `RecipeList`, hors combat, avec une fenêtre de stabilisation de deux images, et une section CAB repliable en dessous. |
| `b988e97` | Corrections de la première revue (section 8.1). |
| `948ead5` | Retrait de « Toutes », à la demande du joueur. CAB ne modifie plus aucune ancre native. `NativeUI.lua` est revenu au code de la 1.5.3, et `NativeSearchViewport.lua` ne garde que le test `CoversNativeList()`. |
| `481891a` | Exclusion des 7 catégories « SEASON OF DISCOVERY », remarquées par le joueur. |
| `9b3b3eb` | Fiche affichée au clic, et suppression de la ligne « source inconnue » dans les bulles. |
| `c482e0d` | Corrections de la seconde revue (section 8.2). |
| `941e662` | La fiche passe au-dessus du texte Coût / Gains d'Auctionator, bug trouvé en jeu. |
| (ce commit) | Dossier `audit/`, et correction de deux commentaires d'`API.lua`. |

**Pourquoi pas de liste unique fusionnée dans les onglets natifs ?**
Le dossier `evidence/design-initial-spec.json` contient l'analyse complète.
Elle date de la version à trois modes, mais son verdict sur la voie native
vaut toujours.

- Camelot, la variante de l'interface des métiers utilisée par Forever, retire
  volontairement les filtres natifs appris / non appris
  (`Blizzard_ProfessionsTemplates/Camelot/Blizzard_Professions.lua:1-14`).
- Camelot remet aussi `C_TradeSkillUI.SetShowUnlearned(false)` après chaque
  génération de la liste (`:16-25`).
- Insérer des lignes dans le fournisseur de données natif, ou appeler la
  sélection native depuis CAB, ferait exécuter le code de Blizzard avec la
  marque de taint de CAB. C'est la même famille de bug que le rejeu de
  `SelectRecipe` en 1.5.1, voir le commentaire dans `CraftAutoBuy/Sidebar.lua:37-38`.
- Réactiver le drapeau à chaque génération risquerait une boucle de
  reconstruction de la liste. Le test en jeu proposé (`/run` qui ajoute un
  hook sur `GenerateCraftingDataProvider`) n'a pas pu être fait.
- Même dans l'interface moderne de Blizzard, les recettes non apprises ne sont
  pas mélangées aux apprises : elles forment une seconde hiérarchie, après un
  séparateur (`Blizzard_Professions.lua:866-1003`).

Le joueur a donc choisi de retirer « Toutes ».

## 3. Fichiers modifiés

Tous les chemins sont relatifs à la racine du dépôt. Les numéros de ligne
correspondent à ce commit.

### 3.1 `CraftAutoBuy/NativeRecipeFilter.lua` (nouveau, ≈1370 lignes, `ns.NativeRecipeFilter`)

| Zone | Rôle |
| --- | --- |
| l.1-45 | Constantes (modes, délais de relecture, niveaux de la fiche, rangs des strates) et état du module. |
| `LoadSettings`, `GetMode` (l.68-82) | Réglages par personnage. Un mode inconnu, dont `"all"` des alphas précédentes, revient à `learned`. `sectionCollapsed` est supprimé. |
| `schedule` / `onUpdate` / `flush` | Chaque déclencheur ne fait que demander un seul rendu à l'image suivante (`C_Timer.After(0)`, avec un repli sur l'OnUpdate du cadre d'événements). `flush` passe par `xpcall` : à la première erreur, elle est signalée une fois et la fonctionnalité se coupe pour la session (`failed`). |
| `RefreshSheet` (l.138) | Appelé par `ns.Refresh` : met à jour les lignes marchand et banque de la fiche ouverte. |
| `ensureData` (l.166) | Cache indexé par (ligne de métier enfant, `sourceCounter`, `sourceEpoch`, `learnedEpoch`). Relectures à 0,2 / 0,5 / 1 s (8 au plus) quand la lecture est partielle. À chaque TRADE_SKILL_LIST_UPDATE, une vérification légère retire les recettes que le grimoire connaît. |
| `readSearch` / `matches` (l.202-230) | Reproduit la syntaxe native de niveau d'objet (`Professions.OnRecipeListSearchTextChanged`). Sinon, recherche dans le nom sans tenir compte des accents (`ns.Locale.SearchText`). |
| `buildProvider` (l.256) | Arbre de catégories : ordre `uiOrder` puis nom, recettes par difficulté, niveau trivial max décroissant, niveau d'objet décroissant, puis nom. Une catégorie n'est imbriquée que si son parent contient lui-même des recettes. Protection contre les catégories orphelines ou cycliques. Le repli des catégories est mémorisé pour la session. |
| Lignes (`buildRow`, `initRecipe`, l.435-480) | Boutons CAB simples : libellé, icône de gain de compétence, cadenas si la recette est désactivée, surbrillance de sélection (atlas `Professions_Recipe_Active`), survol. Le modèle natif des lignes n'est pas utilisé. |
| Bulle (`showRecipeTooltip`, l.349) | Objet fabriqué (`SetRecipeResultItem`) ou sort, « Recette non apprise », source si elle existe, raison de désactivation, composants (8 au plus), aide « Clic / Maj-clic ». |
| Fiche (l.556-878) | Voir la section 5. |
| `build` (l.880) | Construit le panneau `CraftAutoBuyUnlearnedOverlay`, enfant de `RecipeList`. Ancres (4, −33) / (−4, 4), niveau liste +50. Le fond est un cadre enfant au niveau +51 (atlas `Professions-background-summarylist`), le contenu est au niveau +53. Le panneau intercepte la souris et la molette. L'en-tête vient de `ProfessionsRecipeListCategoryTemplate`, sans son bouton de repli, avec un ✕ qui revient à Apprises. La liste est une `WowScrollBoxList` CAB avec une `MinimalScrollBar` et une vue en arbre aux mêmes paramètres que la liste native. Le cadre « driver », enfant de la liste, programme un rendu sur OnShow et OnHide. |
| `renderContent` (l.1015) | États chargement, aucune recette, aucun résultat, fabricables et gain de compétence. En-tête « Non apprises (N) » ou « (n/N) » quand un filtre s'applique. Signature de rendu pour éviter de reconstruire l'arbre sans raison ; retour en haut de liste quand la recherche ou le métier change. |
| `flushInner` (l.1077) | Calcule l'état (`own`, `loading`, `external` ou `closed`, et `loading` tant que `page.professionInfo.professionID` ne correspond pas encore au métier). Affiche ou masque le panneau, puis rend le contenu et la fiche. |
| `SetMode` / `onReset` / `modifyMenu` (l.1130-1186) | Radios ajoutées au menu, sans restriction de combat. Le compteur n'est affiché que si le cache correspond au métier, à la source et aux recettes apprises actuels. |
| `Menu.ModifyMenu` (l.1188) | Enregistré au chargement du fichier, protégé par `xpcall`. N'agit que si le propriétaire est `RecipeList.FilterDropdown`, hors mode manette et hors source externe. |
| Événements (l.1199-1244) | TRADE_SKILL_SHOW, CLOSE, LIST_UPDATE, DATA_SOURCE_CHANGING, DATA_SOURCE_CHANGED, NEW_RECIPE_LEARNED, SKILL_LINES_CHANGED, SPELL_DATA_LOAD_RESULT, BAG_UPDATE_DELAYED, GET_ITEM_INFO_RECEIVED, ADDON_ACTION_BLOCKED et ADDON_ACTION_FORBIDDEN (ces deux derniers seulement notés pour le diagnostic). |
| `installHooks` (l.1246) | Voir la section 4. |
| `DebugLines` (l.1331) | Lignes ajoutées à `/cab debug`. |

### 3.2 `CraftAutoBuy/API.lua` (ajouts, après `ScanRecipes`)

Ce sont uniquement des lectures du client, avec les validateurs déjà présents
dans le fichier (`call`, `positiveInteger`, `readableName`, etc.).

- **`API.ProfessionSourceState()` (l.508).** Renvoie :
  - `external` si l'une des sources externes est active ou illisible
    (liée, guilde, membre de guilde, PNJ, forge runique) ;
  - `closed` après TRADE_SKILL_CLOSE ;
  - `loading` pendant un changement de source, quand le métier n'est pas prêt,
    ou sans clé de métier ;
  - `own` sinon.
- **`API.ProfessionSourceCounter()` (l.530).** Le `sourceCounter` de
  `GetChildProfessionInfo()`.
- **`SEASON_CATEGORIES` et `seasonalCategory` (l.590-602).** Les catégories
  2592 à 2598 et leurs descendantes (voir la section 6).
- **`API.ReadUnlearnedRecipes(childKey)` (l.604).** Étapes de la lecture :
  - parcourt `GetAllRecipeIDs` et garde les recettes avec `learned == false` ;
  - garde celles de `IsRecipeInSkillLine(id, childKey)`, la ligne enfant
    ouverte ;
  - remonte les chaînes de rangs jusqu'au premier rang (16 pas au plus,
    protégé contre les cycles) et écarte la recette si ce premier rang est
    appris ;
  - exclut les recettes factices, de refonte, de récolte et de la Saison de la
    découverte, puis celles que le grimoire connaît ;
  - pour chaque recette gardée, lit nom, icône, catégorie, difficulté, niveau
    trivial, niveau d'objet, difficulté relative, gain de compétence, état
    désactivé et raison, type de source ;
  - garde la chaîne complète des catégories parentes ;
  - à la fin, vérifie que la clé, l'état et le compteur de source n'ont pas
    changé pendant la lecture.

  Résultat : `{key, sourceCounter, total, learned, unlearned, complete,
  excluded, records, byID, categories, pendingNames}`.
- **`API.ReadUnlearnedRecipeDetails(recipeID)` (l.707).** Lit `sourceText` et,
  dans `GetRecipeSchematic`, `outputItemID`, `quantityMin` et `quantityMax`.
  Pour les composants, ne garde que les emplacements obligatoires ou de base,
  et leur premier composant.

### 3.3 Intégration (petites modifications)

- **`CraftAutoBuy/CraftAutoBuy.toc` :**
  - `## Version: 1.6.0-alpha` ;
  - `NativeRecipeFilter.lua` est chargé après `NativeCraft.lua`.
- **`CraftAutoBuy/Core.lua` :**
  - `LoadSettings()` à ADDON_LOADED (l.1513) ;
  - `Install()` après NativeUI et NativeCraft, sur les deux chemins
    d'installation (l.1523, l.1563) ;
  - lignes de diagnostic à la fin de `/cab debug` (l.1802) ;
  - `RefreshSheet()` dans `ns.Refresh` (l.348).
- **`CraftAutoBuy/Sidebar.lua:79` :** `Refresh()` après la restauration du
  mode de saisie.
- **`CraftAutoBuy/NativeSearchViewport.lua:169-177` :** la vue de recherche
  agrandie se retire quand le panneau CAB couvre la liste.
- **`CraftAutoBuy/NativeUI.lua` :** identique à la v1.5.3.
- **`CraftAutoBuy/Locales/*.lua` (12 fichiers) :** 31 clés, présentes et
  utilisées dans chaque langue. Le français utilise « tu ».
  - `NATIVE_RECIPES_FILTER_TITLE`, `_LEARNED`, `_UNLEARNED`, `_UNLEARNED_COUNT`,
    `_UNLEARNED_FILTERED`, `_LEARNED_HELP`, `_UNLEARNED_HELP` ;
  - `_BACK`, `_LOADING`, `_NONE`, `_NO_MATCH`, `_MAKEABLE`, `_SKILLUP_EMPTY`,
    `_SLOT_NOTE` ;
  - `_TOOLTIP_TITLE`, `_REAGENTS`, `_REAGENT_LINE`, `_LINK_HINT`, `_ROW_HINT` ;
  - `_SHEET_OUTPUT`, `_SHEET_SOURCE`, `_SHEET_MORE`, `_SHEET_CLOSE`,
    `_SHEET_OWNED`, `_TIP` ;
  - `DEBUG_NATIVE_RECIPES`, `_EXCLUDED`, `_SOURCES`, `_INDEX`, `_SAMPLE`,
    `_BLOCKED`.
- **`README.md` (EN et FR) et `CraftAutoBuy/README.md` :** version, description
  de la fonctionnalité, ligne `/cab debug`.

## 4. Discipline anti-taint (le point le plus important à auditer)

**Ce que CAB ne fait jamais dans cette fonctionnalité :**
- appeler un setter de filtre `C_TradeSkillUI` ;
- écrire dans un cadre ou une table de Blizzard : pas de `SetPoint`, `Hide`,
  `SetAlpha` ni `SetScript` sur un cadre natif ;
- remplacer une fonction de Blizzard ;
- sélectionner une recette native ;
- mesurer un cadre natif (`GetWidth`, `GetHeight`, `GetRect`). Le banc de test
  vérifie `H.measured == 0` et `#H.log == 0`, le journal des écritures sur la
  liste native.

**Points de contact avec le code de Blizzard, à vérifier un par un :**
1. `hooksecurefunc(page, "Init", …)` (l.1250). Programme un rendu. Ferme la fiche
   si l'argument `professionInfo` est une nouvelle table qui contient un
   `openRecipeID` : c'est le cas quand le suivi des objectifs ouvre une
   recette.
2. `hooksecurefunc(page, "SelectRecipe", …)` (l.1269). Ferme la fiche quand
   Blizzard sélectionne une autre recette que la dernière qu'il a sélectionnée.
3. `RecipeList.SearchBox:HookScript("OnTextChanged", schedule)`.
4. `FilterDropdown.ResetButton:HookScript("OnClick", onReset)`.
5. `Menu.ModifyMenu("MENU_PROFESSIONS_FILTER", …)`, enregistré au chargement du
   fichier. La fonction n'insère que des descriptions de menu CAB.
6. Lectures seules :
   - `page.professionInfo.professionID` ;
   - `SearchBox:GetText()` ;
   - les accesseurs `C_TradeSkillUI` ;
   - `SchematicForm.Background:GetAtlas()` ;
   - pour `coverLayer` : strates, niveaux, enfants et ancres (`GetPoint`) des
     cadres de la page, de la fenêtre et des enfants de `UIParent`.
7. Cadres CAB ancrés à des cadres natifs :
   - le panneau, ancré à `RecipeList`, et son fond (`SetAllPoints(list)`) ;
   - la fiche, ancrée à `SchematicForm` et à la page, et son fond
     (`SetAllPoints(SchematicForm)`).

   Ils sont tous parents de cadres natifs (`RecipeList` ou la page). Les
   niveaux et les strates ne sont écrits que sur des cadres CAB.
8. Code Blizzard appelé depuis CAB : `ChatFrameUtil.InsertLink` (Maj-clic) et
   les méthodes de `GameTooltip`. Ce sont les usages habituels des addons.

## 5. La fiche au clic (détails)

- **Cadre et placement.** Le cadre `CraftAutoBuyUnlearnedSheet` est enfant de
  `ProfessionsFrame.CraftingPage`. Il est ancré en TOPLEFT sur `SchematicForm`
  et en BOTTOMRIGHT sur la page (−4, 4).
  - Il recouvre la fiche native et les boutons Créer, Tout créer et la
    quantité.
  - Il intercepte la souris et la molette.
  - Fond sombre, plus l'atlas de fond de la fiche native recopié, ancré sur
    `SchematicForm`.
- **Contenu.** Les éléments sont empilés par ancres relatives, sans aucune
  mesure :
  - ligne du haut : l'icône (44 px, avec la bulle de l'objet fabriqué ;
    Maj-clic lie la recette), le titre (2 lignes au plus) et le ✕ ;
  - « Recette non apprise », puis la raison de désactivation ;
  - « Fabrique : » et l'objet fabriqué (×N, quantité dans les sacs) ;
  - « Composants : » et 8 lignes de 34 px au plus. Chaque ligne affiche
    possédés / requis et le nom, avec une 2e ligne
    `NativeUI.FormatSources(banque, marchand, true)` ;
  - « Autres composants : N » s'il y en a plus de 8 ;
  - « Où l'apprendre : » et la source, si le client la donne.
- **Couche d'affichage (`coverLayer`, l.752).** La fiche cherche la strate et le
  niveau les plus hauts parmi les cadres affichés qu'elle doit couvrir, puis se
  place 20 niveaux au-dessus (9990 au plus). Elle parcourt :
  - les descendants de la page, sauf `RecipeList`, `RankBar`,
    `CraftingOutputLog`, `MinimizedSearchResults`, `MinimizedSearchBox` et
    `GuildFrame` ;
  - les enfants de la fenêtre qui ne sont rangés sous aucune clé ;
  - les enfants de `UIParent` ancrés à un cadre déjà vu.

  La recherche s'arrête après 3000 cadres. Si elle échoue, la fiche se place au
  niveau de la page +20. Cette correction vient du texte Coût / Gains
  d'Auctionator, dessiné par-dessus la fiche.
- **Fermeture.**
  - par le ✕ ;
  - quand le panneau se masque (retour à Apprises, réinitialisation, mode
    manette, source externe, erreur) ;
  - quand la recette sélectionnée n'est plus dans le cache (changement de
    métier, recette apprise) ;
  - par les deux hooks de la section 4.

  Fermer la fenêtre des métiers ne vide pas la sélection : la fiche réapparaît
  à la réouverture, comme la sélection native. C'est voulu.
- **Mise à jour.** BAG_UPDATE_DELAYED, GET_ITEM_INFO_RECEIVED et `ns.Refresh`
  (marchand, banque, stock) relancent un rendu quand la fiche est affichée.

## 6. Données et preuves

**Données du client en jeu** (`evidence/en-jeu.md`) :

| Métier | Listées | Apprises | Non apprises |
| --- | --- | --- | --- |
| Alchimie (ligne 171) | 196 | 85 | 111, dont 15 de la Saison de la découverte, donc 96 affichées |
| Secourisme (ligne 129) | 32 | 19 | 13 |

Le client ne donne aucun texte de source ni aucun type de source pour ces
recettes.

**Saison de la découverte :**
- Dans `evidence/TradeSkillCategory-1.60.1.71309.csv`, les catégories 2592 à
  2598 s'appellent « SEASON OF DISCOVERY ». Il y en a une par métier (171, 164,
  185, 333, 202, 165, 197). Ce sont des racines (parent 0), sans aucune
  catégorie fille.
- `evidence/season-of-discovery-recipes-1.60.1.71309.csv` liste leurs 287
  lignes `SkillLineAbility`, soit 286 sorts distincts (1213492 apparaît deux
  fois). Répartition : 15 en Alchimie, 66 en Forge, 7 en Cuisine, 37 en
  Enchantement, 28 en Ingénierie, 80 en Travail du cuir, 54 en Couture.
- Ces exports viennent de wago.tools pour la build 1.60.1.71309 :
  `https://wago.tools/db2/<Table>/csv?build=1.60.1.71309`.
  - sha256 de `SkillLineAbility.csv` :
    `ecdc96fca011a72281802b0a10e6e36dbcc9c072c2dfae93b5ceaa9f31aa74e7`.
    C'est le hachage déjà épinglé dans `scripts/generate_recipe_index.py`.
  - sha256 de `TradeSkillCategory.csv` :
    `96d291070c6e099a16e5251fcf511cdfe0fef700a7dc1d691d8839c8633699c8`.

**Code de l'interface de Blizzard pour cette build :** dépôt
`https://github.com/Gethe/wow-ui-source`, commit `e52e9b1` « 1.60.1 (71309) ».
Les références du rapport (Camelot, ScrollBox, Menu) viennent de ce commit.

**Lignes ajoutées à `/cab debug` :**
- mode, état, ligne de métier, recettes listées, apprises, non apprises et
  affichées ;
- exclusions : autre ligne, premier rang appris, sort connu, factices, refonte,
  récolte, Saison de la découverte ;
- nombre de textes de source et histogramme des types de source ;
- comparaison avec `RecipeIndex` (recettes ni connues ni listées) ;
- 5 premiers noms, par ordre alphabétique ;
- dernière action bloquée, suivie de « (error) » si la fonctionnalité s'est
  coupée.

## 7. Tests

**Banc de test** : `audit/1.6.0-alpha/harness/run.lua` et `wow_stubs.lua`, des
bouchons Lua 5.1 qui imitent l'API WoW. À lancer depuis la racine du dépôt :
`lua5.1 audit/1.6.0-alpha/harness/run.lua CraftAutoBuy`. Il charge
`Localization.lua`, les 12 langues, `RecipeIndex.lua`, `API.lua` et
`NativeRecipeFilter.lua`. Résultat : `ALL PASSED`. La ligne
`ERROR HANDLER: …: boom` est une erreur provoquée exprès, pour tester qu'elle
est bien contenue.

Ce qu'il couvre :
- **Lecture des recettes :** les 5 non apprises gardées, la chaîne de rangs
  repliée, les exclusions (autre ligne, premier rang appris, factice, sort
  connu, Saison de la découverte), les détails (source, objet, composant).
- **Réglages et menu :** réglages abîmés réparés, `"all"` ramené à `learned`,
  titre + 2 radios + séparateur en tête du menu, menus d'autres propriétaires
  intacts, compteur absent quand le cache est périmé.
- **Panneau :** niveau +50, ordre des catégories et des recettes.
- **Lignes :** bulle, Maj-clic, sélection.
- **Recherche :** sans accents, `~15`, retour en haut de liste, position
  gardée sur un simple rafraîchissement.
- **Filtres natifs :** filtre fabricable, note des emplacements qui passe sur
  deux lignes et décale la liste.
- **Combat et sources :** changement de mode en combat, bouton de
  réinitialisation, métier lié, mode manette.
- **Recettes apprises :** recette apprise retirée, vérification par le
  grimoire, nouveau rendu au changement de langue.
- **Fiche :**
  - ouverture, couche au-dessus du schéma, contenu, rafraîchissement après les
    sacs et par `RefreshSheet` ;
  - fermeture par la resélection native, par le suivi des objectifs, par le ✕
    et en quittant Non apprises ;
  - couverture des cadres d'addons : niveau, strate, cadres de la fenêtre,
    cadres de `UIParent` ancrés ;
  - cadres masqués, cadres accolés à la fenêtre et barre de rang ignorés.
- **Garanties globales :** aucune écriture sur la liste native, aucune mesure
  native, erreur contenue.

Autres vérifications :
- `luac5.1 -p` : aucune erreur sur tous les fichiers.
- `luacheck CraftAutoBuy` : 0 erreur. Le dépôt n'a pas de `.luacheckrc`, d'où
  de nombreux avertissements sur les globales WoW. Les autres avertissements
  des fichiers modifiés existaient déjà en v1.5.3.

## 8. Revues adversariales

Chaque revue a fait travailler un agent par angle, puis un ou deux
vérificateurs chargés de réfuter chaque constat. Le JSON brut est dans
`reviews/`.

### 8.1 Première revue (`reviews/round1-initial-filter.json`, version à trois modes)

Six constats confirmés, soit quatre défauts distincts, tous corrigés dans
`b988e97` :
1. Une nouvelle recherche ne remontait pas en haut de la liste : l'idiome
   `a and false or b` avec `DiscardScrollPosition == false`.
2. Un déplacement de l'ancre par un autre addon n'était détecté qu'à
   l'écriture suivante. Ce point concernait le mode « Toutes », retiré depuis.
3. Le compteur du menu restait périmé en mode Apprises.
4. La note des emplacements était tronquée dans 5 langues.

Trois constats ont été rejetés : cycle de catégories impossible en pratique,
imbrication pendant une recherche voulue, formulation de la documentation sur
le combat.

### 8.2 Seconde revue (`reviews/round2-sheet-and-two-modes.json`)

Trois constats confirmés, corrigés dans `c482e0d` :
1. La fiche ne se fermait pas quand le suivi des objectifs ouvrait la recette
   déjà sélectionnée nativement.
2. Les lignes marchand et banque de la fiche ne suivaient pas `ns.Refresh`.
3. Le README se contredisait sur la recherche (nom seul ou niveau d'objet).

Six constats ont été rejetés, avec leurs raisons dans le JSON :
- fiche conservée quand la fenêtre se ferme : voulu ;
- `hideFeature` dans un état de construction impossible ;
- débordement de la fiche : possible seulement avec un texte de source, que
  Forever ne donne pas ;
- 5 recettes de l'époque de la Saison de la découverte rangées dans des
  catégories ordinaires de Forever (voir la section 9) ;
- deux commentaires périmés, corrigés dans ce commit.

### 8.3 Trouvé en jeu

Le texte Coût / Gains d'Auctionator passait par-dessus la fiche. Corrigé dans
`941e662`. Ni les revues ni le banc de test ne pouvaient le voir.

## 9. Limites connues et questions ouvertes

1. **Recherche.** Celle du jeu (`SetRecipeItemNameFilter`, côté client) trouve
   aussi des recettes dont le nom ne contient pas le texte cherché (capture
   03). Celle de CAB ne regarde que le nom, ou le niveau d'objet. Les deux
   résultats peuvent donc différer.
2. **Source.** Forever ne donne aucune source : la ligne « Où l'apprendre »
   de la fiche ne s'affiche jamais en pratique.
3. **Cinq recettes de l'époque de la Saison de la découverte, rangées dans des
   catégories ordinaires :** 428424 (Brassards), 435848 (Épaulières), 435841
   (Ceintures), 424641 (Appareils) et 470349 (Bandages). Elles restent
   affichées, faute de preuve qu'elles soient absentes de Forever. À confirmer
   en jeu.
4. **Doublon de nom** en Secourisme : deux « Bandage épais en étoffe
   runique ». Cause non recherchée : deux identifiants, peut-être une version
   Classic et une version Forever.
5. **Strate de la fiche.** Si un cadre couvert est en HIGH, par exemple un
   addon, ou le panneau de détails natif `Fill` / `DividerGlow` si une recette
   à qualités s'affichait, la fiche passe aussi en HIGH. Une autre fenêtre
   posée par-dessus la fenêtre des métiers pourrait alors passer sous la
   fiche.
6. **Coût de `coverLayer`.** Jusqu'à 3000 cadres, plus un passage sur les
   enfants de `UIParent`, à chaque rendu de la fiche : clic, sacs, `ns.Refresh`.
   Aucun problème de performance n'a été observé, mais rien n'a été mesuré.
7. **Panneau de liste.** Son niveau est fixé à liste +50. Un addon qui
   dessinerait sur la liste native pourrait passer au-dessus ; aucun cas
   observé.
8. **Mode réduit de la fenêtre.** Camelot n'a pas de bouton
   `MaximizeMinimize` (il n'existe que dans le XML Mainline), donc pas de mode
   réduit sur Forever.
9. **`RecipeIndex.lua`** contient encore les identifiants de la Saison de la
   découverte. Il ne sert ici qu'à la comparaison de `/cab debug`.
10. **Banc de test.** Ses bouchons ne remplacent pas le client. Le niveau
    réel des cadres, le taint, l'apparence et les performances ne se
    vérifient qu'en jeu.

## 10. Reste à vérifier en jeu

- **Journal de taint :** `/console taintLog 1`, utiliser Non apprises et la
  fiche, revenir à Apprises, fabriquer, puis lire `Logs/taint.log`. Vérifier
  aussi la ligne « Dernière action bloquée » de `/cab debug`.
- **Métiers volumineux** (Forge, Travail du cuir) : fluidité du panneau, et de
  la fiche quand les sacs bougent.
- **Combat :** changer de mode et ouvrir la fiche.
- **Métier lié, de guilde ou de PNJ, et mode manette :** fonctionnalité
  désactivée.
- **Marchand et banque ouverts :** lignes de la fiche.
- **Suivi des objectifs :** ouvrir une recette suivie pendant que la fiche est
  affichée.
- **Autre langue client** (ou langue CAB) : textes, et nom de la Saison dans
  `/cab debug`.
- **Les cinq recettes de la section 9.3 :** existent-elles sur Forever ?

## 11. Pour l'audit

- `git diff v1.5.3..HEAD -- CraftAutoBuy` : tout le code de la version.
- `git log --oneline v1.5.3..HEAD` : les étapes de la section 2.
- `lua5.1 audit/1.6.0-alpha/harness/run.lua CraftAutoBuy` : le banc de test.
- `evidence/` : données du client, observations et captures en jeu, analyse de
  conception initiale.
- `reviews/` : résultats bruts des deux revues.

Le dossier `audit/` sert au développement. Il est versionné sur cette branche
grâce à une exception `!/audit/` dans `.gitignore` ; on peut le retirer avant
la publication de la version finale.
