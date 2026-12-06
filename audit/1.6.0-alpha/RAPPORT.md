# CraftAutoBuy 1.6.0-alpha — rapport pour audit

> Ce rapport décrit le commit `039db58`, celui que Codex a contre-audité
> (`contre-audit-codex-039db58.md`). Les corrections faites depuis sont
> détaillées dans `REPONSE-CONTRE-AUDIT.md`, dont les numéros de ligne
> renvoient aux commits suivants.

Ce dossier rassemble tout ce qu'il faut pour auditer la 1.6.0-alpha sans
accès à la session qui l'a produite : ce rapport, le banc de test, les preuves
tirées des données du client, les observations en jeu et les résultats des
deux revues automatiques.

- **Branche :** `1.6.0-alpha`, partie du tag `v1.5.3` (commit `0e1a0c0`).
- **Cible :** WoW Forever 1.60.1, build 71309, Interface 16001, Lua 5.1.
- **Écart avec v1.5.3 (addon et README) :** 20 fichiers, +2081 / −8 lignes au
  commit qui ajoute ce rapport
  (`git diff --stat v1.5.3..HEAD -- CraftAutoBuy README.md`).
- **État :**
  - le banc de test passe (`ALL PASSED`) sur ce commit ;
  - en jeu, le joueur n'a testé que des versions intermédiaires :
    - sorties `/cab debug` de `b988e97`, encore à trois modes et avant
      l'exclusion de la Saison de la découverte ;
    - captures de `b988e97` et `c482e0d` (`evidence/`) ;
    - sur `941e662`, il a seulement confirmé la correction d'Auctionator ;
  - aucune sortie `/cab debug` de la version finale et aucun journal de taint
    n'ont encore été relevés (section 10).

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
2. **Apprises :** la liste de Blizzard reste celle de la 1.5.3.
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
   - la source, quand le client la donne. Pour les 124 recettes non apprises
     relevées en jeu (Alchimie et Secourisme), il n'en a donné aucune ; les
     autres métiers n'ont pas été vérifiés.

   Maj-clic sur une ligne ou sur l'icône de la fiche lie la recette dans la
   discussion.
5. **Saison de la découverte :** les recettes des 7 catégories « SEASON OF
   DISCOVERY » (2592 à 2598) et de leurs sous-catégories sont exclues : le
   client les liste encore mais Forever ne les propose pas. Cinq recettes de
   la même époque, rangées dans des catégories ordinaires, restent affichées
   (section 9.3).
6. **Désactivation :** le filtre est désactivé en mode manette et pour les
   métiers liés, de guilde, de PNJ ou de forge runique. Le bouton de
   réinitialisation (X) du menu Filtre revient à Apprises.
7. **Diagnostic :** `/cab debug` indique ce que le client liste pour le métier
   ouvert (voir la section 6).
8. **Langues et documentation :** 31 clés de traduction dans les 12 langues.
   `README.md` (EN et FR) et `CraftAutoBuy/README.md` sont à jour.
9. **Message unique :** la première fois que la liste d'un métier du personnage
   s'affiche, quel que soit le mode, CAB écrit une fois dans la discussion :
   « Nouveau : le menu Filtre de la liste des recettes peut afficher tes
   recettes non apprises (Apprises / Non apprises). »
   (`showTip`, l.1071), mémorisé dans `CraftAutoBuyDB.recipeFilter.tipShown`.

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
| `5aa9d30` | Dossier `audit/`, exception `!/audit/` dans `.gitignore`, correction de deux commentaires d'`API.lua`. |
| (ce commit) | Corrections de ce rapport après sa vérification. La fiche se ferme maintenant quand la fenêtre des métiers se ferme. Cinq lignes de code de plus de 120 caractères sont coupées. |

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
  reconstruction de la liste.
- Une commande `/run` a été proposée pendant la session pour réactiver
  l'affichage natif. Le test n'a pas pu être fait : la commande a été tronquée
  au copier-coller (`evidence/en-jeu.md`, 5.3). Son texte n'est pas conservé.
  La spec ne documente qu'un essai manuel plus simple :
  `SetShowUnlearned(true)`, puis `SetShowUnlearned(false)`.
- Même dans le code natif commun, que Forever charge et que Camelot ne fait
  qu'envelopper, les recettes non apprises ne sont pas mélangées aux apprises
  quand le drapeau est actif : elles forment une seconde hiérarchie, après un
  séparateur (`Blizzard_ProfessionsTemplates/Blizzard_Professions.lua:866-999`).

Le joueur a donc choisi de retirer « Toutes ».

## 3. Fichiers modifiés

Tous les chemins sont relatifs à la racine du dépôt. Les numéros de ligne
correspondent à ce commit.

### 3.1 `CraftAutoBuy/NativeRecipeFilter.lua` (nouveau, ≈1370 lignes, `ns.NativeRecipeFilter`)

| Zone | Rôle |
| --- | --- |
| l.1-45 | Constantes (modes, délais de relecture, niveaux de la fiche, rangs des strates) et état du module. |
| `LoadSettings`, `GetMode` (l.68-82) | Réglages par personnage. Un mode inconnu, dont `"all"` des alphas précédentes, revient à `learned`. `sectionCollapsed` est supprimé, `tipShown` est initialisé à `false`. |
| `schedule` / `onUpdate` / `flush` | Chaque déclencheur ne fait que demander un seul rendu à l'image suivante (`C_Timer.After(0)`, avec un repli sur l'OnUpdate du cadre d'événements). `flush` passe par `xpcall` : à la première erreur, elle est signalée une fois et la fonctionnalité se coupe pour la session (`failed`). |
| `RefreshSheet` (l.138) | Appelé par `ns.Refresh` : met à jour les lignes marchand et banque de la fiche ouverte. |
| `ensureData` (l.166) | Cache indexé par (ligne de métier enfant, `sourceCounter`, `sourceEpoch`, `learnedEpoch`). Relectures à 0,2 / 0,5 / 1 s (8 au plus) quand la lecture est partielle. À chaque TRADE_SKILL_LIST_UPDATE, une vérification légère retire les recettes que le grimoire connaît. |
| `readSearch` / `matches` (l.202-230) | Reproduit la syntaxe native de niveau d'objet (`Professions.OnRecipeListSearchTextChanged`). Sinon, recherche dans le nom sans tenir compte des accents (`ns.Locale.SearchText`). |
| `buildProvider` (l.256) | Arbre de catégories : ordre `uiOrder` puis nom, recettes par difficulté, niveau trivial max décroissant, niveau d'objet décroissant, puis nom. Une catégorie n'est imbriquée que si son parent contient lui-même des recettes. Protection contre les catégories orphelines ou cycliques. Le repli des catégories est mémorisé pour la session. |
| Lignes (`buildRow`, `initRecipe`, l.436-480) | Boutons CAB simples : libellé, icône de gain de compétence, cadenas si la recette est désactivée, surbrillance de sélection (atlas `Professions_Recipe_Active`), survol. Le modèle natif des lignes n'est pas utilisé. |
| Bulle (`showRecipeTooltip`, l.349) | Objet fabriqué (`SetRecipeResultItem`) ou sort, « Recette non apprise », source si elle existe, raison de désactivation, composants (8 au plus), aide « Clic / Maj-clic ». |
| Fiche (l.557-879) | Voir la section 5. |
| `build` (l.881) | Construit le panneau `CraftAutoBuyUnlearnedOverlay`, enfant de `RecipeList`. Ancres (4, −33) / (−4, 4), niveau liste +50. Le fond est un cadre enfant au niveau +51 (atlas `Professions-background-summarylist`), le contenu est au niveau +53. Le panneau intercepte la souris et la molette. L'en-tête vient de `ProfessionsRecipeListCategoryTemplate`, sans son bouton de repli, avec un ✕ qui revient à Apprises. La liste est une `WowScrollBoxList` CAB avec une `MinimalScrollBar` et une vue en arbre aux mêmes paramètres que la liste native. Le cadre « driver », enfant de la liste, programme un rendu sur OnShow et OnHide. |
| `renderContent` (l.1016) | États chargement, aucune recette, aucun résultat, fabricables et gain de compétence. En-tête « Non apprises (N) » ou « (n/N) » quand un filtre s'applique. Signature de rendu pour éviter de reconstruire l'arbre sans raison ; retour en haut de liste quand la recherche ou le métier change. |
| `flushInner` (l.1078) | Calcule l'état (`own`, `loading`, `external` ou `closed`, et `loading` tant que `page.professionInfo.professionID` ne correspond pas encore au métier). Affiche ou masque le panneau, puis rend le contenu et la fiche. |
| `SetMode` / `onReset` / `modifyMenu` (l.1131-1187) | Radios ajoutées au menu, sans restriction de combat. Le compteur n'est affiché que si le cache correspond au métier, à la source et aux recettes apprises actuels. |
| `Menu.ModifyMenu` (l.1189) | Enregistré au chargement du fichier, protégé par `xpcall`. N'agit que si le propriétaire est `RecipeList.FilterDropdown`, hors mode manette et hors source externe. |
| Événements (l.1200-1247) | TRADE_SKILL_SHOW, CLOSE, LIST_UPDATE, DATA_SOURCE_CHANGING, DATA_SOURCE_CHANGED, NEW_RECIPE_LEARNED, SKILL_LINES_CHANGED, SPELL_DATA_LOAD_RESULT, BAG_UPDATE_DELAYED, GET_ITEM_INFO_RECEIVED, ADDON_ACTION_BLOCKED et ADDON_ACTION_FORBIDDEN (ces deux derniers seulement notés pour le diagnostic). TRADE_SKILL_CLOSE ferme aussi la fiche. |
| `installHooks` (l.1249) | Voir la section 4. |
| `DebugLines` (l.1336) | Lignes ajoutées à `/cab debug`. |

### 3.2 `CraftAutoBuy/API.lua` (ajouts, après `ScanRecipes`)

Ce sont des lectures du client, plus une demande de chargement
(`C_Spell.RequestLoadSpellData`, l.577) quand le nom d'une recette manque ; la
réponse arrive par SPELL_DATA_LOAD_RESULT. Le code utilise les validateurs
déjà présents dans le fichier (`call`, `positiveInteger`, `readableName`,
etc.).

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
    découverte, puis celles que le grimoire connaît (`C_SpellBook`) ;
  - pour chaque recette gardée, lit nom, icône, catégorie, difficulté, niveau
    trivial, niveau d'objet, difficulté relative, gain de compétence, état
    désactivé et raison, type de source ;
  - garde la chaîne complète des catégories parentes ;
  - à la fin, vérifie que la clé, l'état et le compteur de source n'ont pas
    changé pendant la lecture.

  Résultat : `{key, sourceCounter, total, learned, unlearned, complete,
  excluded, records, byID, categories, pendingNames}`. `unlearned` est compté
  après les exclusions (l.699).
- **`API.ReadUnlearnedRecipeDetails(recipeID)` (l.709).** Lit `sourceText` et,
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
  agrandie se retire quand le panneau CAB couvre la liste (voir la section 4,
  point 9).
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

**Ce que le module ne fait jamais**, en dehors des points de contact listés
ci-dessous (hooks, insertion dans la description du menu Filtre, `GameTooltip`) :
- appeler un setter de filtre `C_TradeSkillUI` ;
- remplacer une fonction de Blizzard ;
- sélectionner une recette native ;
- écrire dans un cadre natif : pas de `SetPoint`, `SetAlpha` ni `SetScript`, et
  `Hide` seulement sur `GameTooltip` quand CAB en est le propriétaire ;
- mesurer un cadre natif (`GetWidth`, `GetHeight`, `GetRect`).

Le banc de test ne vérifie qu'une partie de ces règles (section 7). Le reste
se vérifie à la lecture du code.

**Points de contact avec le code de Blizzard, à vérifier un par un :**
1. `hooksecurefunc(page, "Init", …)` (l.1255). Programme un rendu. Ferme la fiche
   si l'argument `professionInfo` est une nouvelle table qui contient un
   `openRecipeID` : c'est le cas quand le suivi des objectifs ouvre une
   recette.
2. `hooksecurefunc(page, "SelectRecipe", …)` (l.1272). Ferme la fiche quand
   Blizzard sélectionne une autre recette que la dernière qu'il a sélectionnée.
3. `RecipeList.SearchBox:HookScript("OnTextChanged", schedule)`.
4. `FilterDropdown.ResetButton:HookScript("OnClick", onReset)`.
5. `Menu.ModifyMenu("MENU_PROFESSIONS_FILTER", …)`, enregistré au chargement du
   fichier. La fonction insère des descriptions CAB dans la description racine
   que Blizzard construit pour le menu Filtre (`root:Insert`).
6. Lectures seules :
   - `page.professionInfo.professionID` ;
   - `RecipeList:IsVisible()` et `RecipeList:GetFrameLevel()`, la strate et le
     niveau de la page ;
   - `SearchBox:GetText()` ;
   - les accesseurs de `C_TradeSkillUI`, `C_SpellBook` et `C_Item`, et
     `C_Spell.GetSpellName` ;
   - `SchematicForm.Background:GetAtlas()` ;
   - pour `coverLayer` : visibilité (`IsShown`), strates, niveaux, parent,
     enfants et ancres (`GetNumPoints`, `GetPoint`) des cadres de la page, de
     la fenêtre et des enfants de `UIParent`, plus un parcours de tous les
     champs de `ProfessionsFrame` (`pairs`).

   S'y ajoute une demande qui n'est pas une lecture : `C_Spell.RequestLoadSpellData`.
7. Cadres CAB ancrés à des cadres natifs, et leurs parents :
   - le panneau, enfant de `RecipeList`, ancré à `RecipeList` ;
   - son fond, enfant du panneau, ancré avec `SetAllPoints(list)` ;
   - la fiche, enfant de la page, ancrée à `SchematicForm` et à la page ;
   - son fond, une texture de la fiche, ancré avec `SetAllPoints(SchematicForm)` ;
   - le cadre « driver », enfant de `RecipeList`, sans ancre (l.979).

   Les niveaux et les strates ne sont écrits que sur des cadres CAB.
8. Code Blizzard exécuté depuis CAB, toujours sur des objets CAB, sauf la
   description racine du menu Filtre :
   - `ChatFrameUtil.InsertLink` (ou `ChatEdit_InsertLink`) au Maj-clic ;
   - les méthodes de `GameTooltip`, plus `GameTooltip_SetTitle` et
     `GameTooltip_AddNormalLine` ;
   - dans le menu : `MenuUtil.CreateTitle`, `CreateRadio`, `CreateDivider`,
     `SetTooltip` et `rootDescription:Insert`. La radio renvoie
     `MenuResponse.Refresh` ;
   - la pile ScrollBox : les modèles `WowScrollBoxList` et `MinimalScrollBar`,
     `CreateScrollBoxListTreeListView`, `ScrollUtil.InitScrollBoxListWithScrollBar`,
     `CreateTreeDataProvider`, `SetDataProvider`, `ForEachFrame` et les
     méthodes des nœuds ;
   - le modèle `ProfessionsRecipeListCategoryTemplate`. Son mixin exécute
     OnLoad, OnEnter et OnLeave, et CAB appelle `SetHeaderText`,
     `SetTitleColor`, `UpdateCollapsedState`, `GetCollapseButton` et
     `SetTooltipText`.
9. **Vue de recherche agrandie** (`NativeSearchViewport.lua`, code de la 1.5.3).
   - Quand le panneau CAB couvre la liste, `sync`, qui tourne toutes les 0,1 s
     hors combat, appelle `leave`.
   - `leave` remet en place le `ScrollBox` natif de `RecipeList` :
     `ClearAllPoints`, `SetParent`, `SetSize`, `SetPoint`, `EnableMouseWheel`.
     Il réaffiche aussi sa `ScrollBar` (`SetShown`).
   - Ce sont des écritures natives, faites hors combat par du code de la 1.5.3,
     qui écrivait déjà ces cadres à la fin d'une recherche.
   - Le banc de test ne charge pas ce fichier.

## 5. La fiche au clic (détails)

- **Cadre et placement.** Le cadre `CraftAutoBuyUnlearnedSheet` (l.648) est
  enfant de `ProfessionsFrame.CraftingPage`. Il est ancré en TOPLEFT sur
  `SchematicForm` et en BOTTOMRIGHT sur la page (−4, 4).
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
- **Couche d'affichage (`coverLayer`, l.753).** La fiche cherche la strate et le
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
  - quand la fenêtre des métiers se ferme (TRADE_SKILL_CLOSE). Blizzard remet
    aussi à zéro sa propre sélection à la fermeture (`CraftingPage:Reset()`) ;
  - quand le panneau se masque (retour à Apprises, réinitialisation, mode
    manette, source externe, erreur) ;
  - quand la recette sélectionnée n'est pas dans le cache du métier affiché :
    changement de métier, recette apprise, ou cache pas encore relu ;
  - par les deux hooks de la section 4.
- **Mise à jour.** BAG_UPDATE_DELAYED, GET_ITEM_INFO_RECEIVED et `ns.Refresh`
  (marchand, banque, stock) relancent un rendu quand la fiche est affichée.
  Tous les autres déclencheurs de rendu la redessinent aussi (section 9.6).

## 6. Données et preuves

**Données du client en jeu** (`evidence/en-jeu.md`, sorties de `b988e97`) :

| Métier | Listées | Apprises | Non apprises |
| --- | --- | --- | --- |
| Alchimie (ligne 171) | 196 | 85 | 111 en `b988e97`, avant l'exclusion. 15 sont depuis exclues comme Saison de la découverte, d'où 96 affichées (en-tête de la capture 04). Avec cette version, `/cab debug` afficherait « 96 non apprises » et « Saison de la découverte 15 ». |
| Secourisme (ligne 129) | 32 | 19 | 13 |

Pour ces recettes, le client ne donne aucun texte de source ni aucun type de
source.

**Saison de la découverte :**
- Dans `evidence/TradeSkillCategory-1.60.1.71309.csv`, les catégories 2592 à
  2598 s'appellent « SEASON OF DISCOVERY ». Il y en a une par métier (171, 164,
  185, 333, 202, 165, 197). Ce sont des racines (parent 0), sans aucune
  catégorie fille.
- `evidence/season-of-discovery-recipes-1.60.1.71309.csv` liste leurs 287
  lignes `SkillLineAbility`, soit 285 sorts distincts :
  - 1213492 apparaît deux fois en Forge ;
  - 461692 apparaît une fois en Travail du cuir et une fois en Couture.

  Répartition des lignes : 15 en Alchimie, 66 en Forge (65 recettes
  distinctes), 7 en Cuisine, 37 en Enchantement, 28 en Ingénierie, 80 en
  Travail du cuir, 54 en Couture.
- `TradeSkillCategory-1.60.1.71309.csv` est l'export brut de wago.tools
  (`https://wago.tools/db2/TradeSkillCategory/csv?build=1.60.1.71309`), de
  sha256 `96d291070c6e099a16e5251fcf511cdfe0fef700a7dc1d691d8839c8633699c8`.
- `season-of-discovery-recipes-1.60.1.71309.csv` est un extrait de
  `SkillLineAbility.csv` : les lignes dont TradeSkillCategoryID vaut 2592 à
  2598, avec les colonnes ID (renommée SkillLineAbilityID), Spell, SkillLine et
  TradeSkillCategoryID.
  - Le fichier source n'est pas inclus. Il se télécharge depuis
    `https://wago.tools/db2/SkillLineAbility/csv?build=1.60.1.71309`.
  - Son sha256 est
    `ecdc96fca011a72281802b0a10e6e36dbcc9c072c2dfae93b5ceaa9f31aa74e7`,
    le hachage déjà épinglé dans `scripts/generate_recipe_index.py`.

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
`NativeRecipeFilter.lua`. Résultat : `ALL PASSED`, 89 vérifications. La ligne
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
- **Filtres natifs :** filtre fabricable ; note des emplacements affichée,
  avec la liste ancrée sous elle puis remise sous l'en-tête quand la note
  disparaît. Le retour à la ligne de la note ne peut pas être vérifié avec les
  bouchons.
- **Combat et sources :** changement de mode en combat, bouton de
  réinitialisation, métier lié, mode manette.
- **Recettes apprises :** recette apprise retirée, vérification par le
  grimoire, nouveau rendu au changement de langue.
- **Fiche :**
  - ouverture, couche au-dessus du schéma, contenu, rafraîchissement après les
    sacs et par `RefreshSheet` ;
  - fermeture par la resélection native, par le suivi des objectifs, par le ✕,
    par la fermeture de la fenêtre, et en quittant Non apprises ;
  - couverture des cadres d'addons : niveau, strate, cadres de la fenêtre,
    cadres de `UIParent` ancrés ;
  - cadres masqués, cadres accolés à la fenêtre et barre de rang ignorés.
- **Garanties globales :**
  - aucun `SetPoint` sur `RecipeList` : le journal `H.log` n'enregistre que ces
    appels ;
  - aucun `GetWidth` ni `GetHeight` sur aucun cadre (`H.measured`) ;
  - erreur contenue.

  Le banc ne journalise pas les autres écritures sur des cadres natifs
  (`Hide`, `SetScript`, `SetFrameLevel`…) : leur absence se vérifie à la
  lecture du code (section 4).

Autres vérifications :
- `luac5.1 -p` : aucune erreur sur tous les fichiers.
- `luacheck CraftAutoBuy` : 0 erreur, 1994 avertissements dans 41 fichiers.
  - Le dépôt n'a pas de `.luacheckrc`, d'où de nombreux avertissements sur les
    globales WoW.
  - Hors globales, la version n'ajoute que 42 avertissements « line is too
    long » (plus de 120 caractères), tous sur des chaînes traduites, dans 9
    fichiers de langue.
  - Le code ajouté n'a aucun autre avertissement hors globales.

## 8. Revues adversariales

Chaque revue a fait travailler un agent par angle, puis un ou deux
vérificateurs chargés de réfuter chaque constat. Les résultats sont dans
`reviews/` :
- pour les constats confirmés : scénario, correctif et verdict ;
- pour les constats rejetés : titre et raison du rejet seulement.

Leurs numéros de ligne renvoient à la version revue (`b52cbe9` pour la
première revue, `9b3b3eb` pour la seconde), pas à ce commit.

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
- fiche conservée quand la fenêtre se ferme, jugé voulu à l'époque. Depuis ce
  commit, la fermeture de la fenêtre ferme la fiche ;
- ancienne fiche affichée une image sur le métier suivant : ne se produit pas,
  la sélection native de Blizzard la ferme à la réouverture ;
- `hideFeature` dans un état de construction impossible ;
- débordement de la fiche : possible seulement avec un texte de source, que
  Forever n'a donné pour aucune recette relevée ;
- 5 recettes de l'époque de la Saison de la découverte rangées dans des
  catégories ordinaires (voir la section 9) ;
- commentaire périmé de `ReadUnlearnedRecipeDetails`. Ce commentaire, et celui
  sur le nombre de recettes de la Saison de la découverte signalé dans la même
  revue, ont été corrigés.

### 8.3 Trouvé en jeu

Le texte Coût / Gains d'Auctionator passait par-dessus la fiche. Corrigé dans
`941e662`. Ni les revues ni le banc de test ne pouvaient le voir.

### 8.4 Vérification de ce rapport

Trois agents ont confronté chaque affirmation du rapport au code, à
l'historique et aux preuves. Leurs 28 remarques (chiffres, numéros de ligne,
formulations trop affirmatives) sont intégrées dans cette version.

## 9. Limites connues et questions ouvertes

1. **Recherche.** Celle du jeu (`SetRecipeItemNameFilter`, côté client) trouve
   aussi des recettes dont le nom ne contient pas le texte cherché (capture
   03). Celle de CAB ne regarde que le nom, ou le niveau d'objet. Les deux
   résultats peuvent donc différer.
2. **Source.** Pour l'Alchimie et le Secourisme, les deux métiers relevés en
   jeu, Forever ne donne aucune source (0 texte, aucun type). La ligne « Où
   l'apprendre » de la fiche ne s'y affiche donc pas. Les autres métiers n'ont
   pas été vérifiés.
3. **Recettes de l'époque de la Saison de la découverte rangées dans des
   catégories ordinaires :** 428424 (Brassards), 435848 (Épaulières), 435841
   (Ceintures), 424641 (Appareils) et 470349 (Bandages).
   - La revue cite aussi deux enchantements de gants, 1213622 et 1213626
     (catégorie ordinaire 2497), et 1213638 (Minage, catégorie 0). Leur époque
     n'est pas établie.
   - Toutes restent affichées, faute de preuve qu'elles soient absentes de
     Forever. À confirmer en jeu.
4. **Doublon de nom** en Secourisme : deux « Bandage épais en étoffe
   runique ». Cause probable d'après `SkillLineAbility` (ligne 129) : 18630
   (Heavy Runecloth Bandage, Classic) et 470349 (Dense Runecloth Bandage).
   470349 est l'une des recettes du point 3. Son nom français reste à
   confirmer en jeu.
5. **Strate de la fiche.** Si un cadre couvert est en HIGH, par exemple un
   addon, ou le panneau de détails natif `Fill` / `DividerGlow` si une recette
   à qualités s'affichait, la fiche passe aussi en HIGH. Une autre fenêtre
   posée par-dessus la fenêtre des métiers pourrait alors passer sous la
   fiche.
6. **Coût de `coverLayer`.** Le parcours va jusqu'à 3000 cadres, plus un
   passage sur les enfants de `UIParent`. Il a lieu à chaque rendu tant
   qu'une fiche est ouverte, avec au plus un rendu par image :
   - clic, sacs, `ns.Refresh` ;
   - chaque frappe dans la recherche ;
   - chaque TRADE_SKILL_LIST_UPDATE et GET_ITEM_INFO_RECEIVED ;
   - chaque `Init` de la page.

   Aucun problème de performance n'a été observé, mais rien n'a été mesuré.
7. **Panneau de liste.** Son niveau est fixé à liste +50. Un addon qui
   dessinerait sur la liste native pourrait passer au-dessus ; aucun cas
   observé.
8. **Mode réduit de la fenêtre.** Camelot n'a pas de bouton
   `MaximizeMinimize` (il n'existe que dans le XML Mainline), donc pas de mode
   réduit sur Forever.
9. **`RecipeIndex.lua`** contient encore les identifiants de la Saison de la
   découverte. Il ne sert ici qu'à la comparaison de `/cab debug`.
10. **Banc de test.** Ses bouchons ne remplacent pas le client. Le niveau réel
    des cadres, le taint, l'apparence et les performances ne se vérifient
    qu'en jeu.

## 10. Reste à vérifier en jeu

- **`/cab debug` sur la version finale**, pour l'Alchimie et un métier riche
  en recettes de la Saison de la découverte (Forge, Travail du cuir) : ligne
  « Exclues », comptes, absence de « (error) ».
- **Journal de taint :** `/console taintLog 1`, utiliser Non apprises et la
  fiche, revenir à Apprises, fabriquer, puis lire `Logs/taint.log`. Vérifier
  aussi la ligne « Dernière action bloquée » de `/cab debug`.
- **Métiers volumineux** (Forge, Travail du cuir) : fluidité du panneau, et de
  la fiche quand les sacs bougent ou quand on tape une recherche.
- **Combat :** changer de mode et ouvrir la fiche.
- **Métier lié, de guilde ou de PNJ, et mode manette :** fonctionnalité
  désactivée.
- **Marchand et banque ouverts :** lignes de la fiche.
- **Suivi des objectifs :** ouvrir une recette suivie pendant que la fiche est
  affichée.
- **Fermer puis rouvrir la fenêtre** pendant que la fiche est affichée.
- **Autre langue client** (ou langue CAB) : textes, et nom de la Saison dans
  `/cab debug`.
- **Les recettes de la section 9.3**, et le doublon de la 9.4 : existent-elles
  sur Forever ?

## 11. Pour l'audit

- `git diff v1.5.3..HEAD -- CraftAutoBuy` : tout le code de la version.
- `git log --oneline v1.5.3..HEAD` : les étapes de la section 2.
- `lua5.1 audit/1.6.0-alpha/harness/run.lua CraftAutoBuy` : le banc de test.
- `evidence/` : données du client, observations et captures en jeu, analyse de
  conception initiale.
- `reviews/` : résultats des deux revues.

Le dossier `audit/` sert au développement. Il est versionné sur cette branche
grâce à une exception `!/audit/` dans `.gitignore` ; on peut le retirer avant
la publication de la version finale.
