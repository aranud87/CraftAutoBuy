# Réponse au contre-audit Codex de 039db58

Le contre-audit est dans `contre-audit-codex-039db58.md`. Ce document reprend
chaque constat et indique, pour chacun :
- ce qui a changé, ou la décision prise ;
- où se trouve le changement ;
- le test du banc qui le reproduit.

`RAPPORT.md` reste la description de `039db58`, la version que Codex a
auditée : ses numéros de ligne renvoient à ce commit. Ici, les numéros de ligne
renvoient au commit de ce document.

| Commit | Contenu |
| --- | --- |
| `69e8aa9` | Corrections du contre-audit. |
| `aae0c1d` | Test : une erreur dans le menu masque le panneau (2e processus du banc). |
| `57aa9ff` | Résultats des contrôles Python de Codex (`controles-python/`). |
| (ce commit) | Corrections issues de la revue de `69e8aa9`, et ce document. |

Le banc de test (`lua5.1 audit/1.6.0-alpha/harness/run.lua CraftAutoBuy`)
passe de 89 à 119 vérifications. Il lance aussi la variante `menu-error` dans
un second processus. Chaque scénario du contre-audit y est reproduit. Les tests
qu'il ajoute échouent sur `039db58` et passent maintenant. Les tests ajoutés
après la revue (section 3) échouent aussi sur `57aa9ff`.

## 1. Constats de priorité haute

### 1.1 Une lecture partielle restait définitive (corrigé)

- **Relectures** (`ensureData`, `NativeRecipeFilter.lua:204`) :
  - une lecture incomplète est refaite après 0,2 / 0,5 / 1 s (8 fois) ;
  - puis toutes les 5 s pendant deux minutes ;
  - puis toutes les 30 s ;
  - seulement tant que le panneau est affiché.
- **Nouveau cycle immédiat** (`kickReread`) : une mise à jour de la liste
  (TRADE_SKILL_LIST_UPDATE) ou un retour sur Non apprises (`SetMode`) en
  relance un.
- **Affichage** : pendant ce temps, le panneau affiche
  `NATIVE_RECIPES_PARTIAL` (« Le jeu n'a pas encore fourni toutes les
  recettes : CAB continue la lecture. »). Si rien n'a pu être lu, il affiche
  « Chargement… », jamais « aucune recette ».
- **Reconstruction** : une relecture qui donne le même contenu ne reconstruit
  pas la liste (`contentSignature`).
- **Tests** :
  - « partial read: … » (7 vérifications) : mise à jour de la liste, relecture
    tardive sans événement, aller-retour Apprises → Non apprises ;
  - « all records unreadable » ;
  - « slow retries find a recipe after two minutes ».

### 1.2 Une fiche vide au premier survol le restait (corrigé)

- **API** : `API.ReadUnlearnedRecipeDetails` marque `complete` seulement
  quand le client a fourni un schéma (`API.lua:744`).
- **Cache** : `recipeDetails` (`NativeRecipeFilter.lua:384`) ne garde que les
  lectures complètes.
- **Relance** : une fiche affichée sans schéma redemande une seconde plus tard
  (`retryDetailsLater`).
- **Tests** : « sheet without schematic: … » (2 vérifications).

## 2. Constats de priorité moyenne

| Constat | Réponse | Test |
| --- | --- | --- |
| Manette pendant le combat | `Sidebar.lua:254` : le rappel de transition d'InputUtil appelle `NativeRecipeFilter.Refresh()` tout de suite, en combat aussi. Seuls des cadres CAB sont touchés. Un menu ouvert sans entrées, en mode manette ou sur une source externe, programme aussi un rendu (`modifyMenu`). | « gamepad: menu, panel and sheet agree ». Le chemin Sidebar n'est pas chargé par le banc. |
| Changement de métier en cours | `renderSheet(childKey, source)` (l.881) : la fiche reste masquée tant que la source n'est pas `own`. Elle se ferme si la recette n'existe pas dans le nouveau métier. | « source changing: sheet hidden ». En jeu, un changement de source remet aussi à zéro la sélection native, ce qui ferme la fiche. |
| Compteur en mode Apprises | `radioLabel` (l.1231) applique `refreshRecords` avant de compter, si une mise à jour de la liste est arrivée depuis la lecture. | « learned mode: count after a spellbook change » |
| Gain de compétence | `refreshRecords` (l.159) relit à chaque mise à jour de la liste l'état qui change avec le niveau : gain de compétence, difficulté relative, désactivation et sa raison. Il retire les recettes apprises entre-temps (drapeau ou grimoire), via la nouvelle fonction `API.ReadUnlearnedRecipeState` (`API.lua:719`). | « skill-up filter follows a list update » |
| Recherche agrandie en Apprises | `NativeSearchViewport.lua:174-200` : en quittant la vue agrandie parce que le panneau la couvre, elle note sa position. Au retour, avec la même recherche et le même métier, elle la reprend. Sinon rien ne change par rapport à la 1.5.3. | Non couvert : le banc ne charge pas ce fichier. À vérifier en jeu. |
| Sélection et recherche (0/5 à gauche, fiche à droite) | **Décision : conservé.** La fiche native garde aussi la recette sélectionnée quand la recherche la masque (`Init` reprend la recette du schéma). | — |

**Suivi de la sélection.** Le hook `SelectRecipe` (l.1394) ferme maintenant
la fiche à chaque appel. Blizzard n'appelle cette méthode que pour une
nouvelle sélection :
- la liste ne déclenche OnRecipeSelected que si la recette change
  (`Blizzard_ProfessionsRecipeList.lua:145-153`) ;
- les autres appels sont des sélections explicites : suivi des objectifs,
  notification de nouvelle recette.

Le cas où la fiche s'ouvre avant toute sélection observée n'existe donc plus.
Test : « native selection closes the sheet ».

## 3. Autres constats

| Constat | Réponse |
| --- | --- |
| Catégorie indisponible au premier scan | Le résultat est marqué `categoriesPending` (`API.lua:673`, `701`) et relu, au lieu de rester « Sans catégorie ». Il n'y a pas de note « incomplet » : les recettes, elles, sont toutes listées. |
| Échec de chargement d'un nom | SPELL_DATA_LOAD_RESULT ne retire l'identifiant en attente qu'en cas de succès. `namesPending` déclenche les relectures. Test : « name arrives after a failed load ». |
| Infobulle étrangère masquée par l'en-tête | `SetTooltipText(nil)` n'est plus appelé : le mixin `ListHeaderMixin` masque alors la bulle sans vérifier son propriétaire. |
| Erreur dans la création des radios | `failed`, puis `hideFeature()` tout de suite. Test : variante `menu-error`. |
| Coût de `coverLayer` | Le parcours des enfants de `UIParent` est plafonné à 3000. Les données d'objet ne relancent un rendu de la fiche que pour ses propres objets (`showsItem`, l.1307). Le parcours reste fait à chaque rendu de la fiche ouverte. |
| Strate HIGH devant une autre fenêtre | **Conservé** pour couvrir un addon en HIGH ou DIALOG. Après la revue, les strates FULLSCREEN et au-dessus (bulles, menus) ne sont plus jamais suivies (l.823). |
| Emplacement Basic avec `required == false` | Exclu (`API.lua:761`). Un emplacement obligatoire à plusieurs objets possibles affiche toujours son premier objet : c'est une limite connue. |
| Quantité en sac illisible présentée comme 0 | Affichée « ? » (`bagCountText`). Test : « unreadable bag count shown as ? ». |
| Setter de bulle qui renvoie false | `tooltipSet(owner, …)` (l.396) se repose sur la valeur de retour. Après la revue, il reprend le propriétaire de la bulle avant le repli, sinon la bulle de repli n'était jamais affichée. Tests : « failed result tooltip … », « failed item tooltip … ». |
| Reconstruction de bulle qui efface les lignes CAB | Après la revue, les lignes et l'icône de la fiche ont un `UpdateTooltip` (l.518, l.736). `GameTooltip_OnUpdate` l'appelle au lieu de sa propre reconstruction ; c'est le schéma de Blizzard. Test : « UpdateTooltip redraws CAB lines ». |
| `/cab debug` | « Apprises » ne compte que la ligne de métier ouverte. Les exemples portent leur identifiant de recette. Une lecture partielle a sa ligne (`DEBUG_NATIVE_RECIPES_PARTIAL`). « Affichées » compte toujours les recettes après filtres. |
| Recherche : racines natives conservées en recherche | Limite documentée, inchangée. |
| Clés de langue lues par indirection | `radioHelp` lit les deux aides directement. Les 9 échecs Python sont résolus : 47 tests OK sur `aae0c1d` (`controles-python/`). |
| Liste des 28 remarques de vérification du rapport | Jointe : `reviews/round3-report-verification.json`. |

Deux nouvelles clés existent dans les 12 langues : `NATIVE_RECIPES_PARTIAL`
et `DEBUG_NATIVE_RECIPES_PARTIAL`.

## 4. Revue des corrections

Une revue adversariale de `69e8aa9` a vérifié que chaque constat est
réellement corrigé et cherché des régressions : 4 angles, puis des
vérificateurs chargés de réfuter. Résultat brut :
`reviews/round4-counter-audit-fixes.json`.

**Confirmés et corrigés dans ce commit :**
1. **Bulles reconstruites par le client** (TOOLTIP_DATA_UPDATE) : la
   relecture sur GET_ITEM_INFO_RECEIVED ne suffisait pas. Corrigé avec
   `UpdateTooltip` (voir la section 3).
2. **Repli d'une bulle jamais affiché** : un setter qui échoue masque la
   bulle et lui retire son propriétaire. Corrigé avec `tooltipSet(owner, …)`.
3. **Strate d'une bulle reprise par la fiche** : une bulle ancrée à un cadre
   de la page faisait passer la fiche en TOOLTIP. Corrigé : FULLSCREEN et
   au-dessus ne sont plus suivis.
4. **GET_ITEM_INFO_RECEIVED non filtré** : chaque objet reçu relançait un
   rendu, et un parcours `coverLayer` si la fiche était ouverte. Corrigé :
   seuls les objets de la fiche comptent.

**Rejetés :**
- Plafond des relectures à 2 minutes alors que la note dit « CAB continue la
  lecture ». Rejeté comme voulu, mais corrigé quand même : relecture toutes les
  30 s ensuite, la note reste donc vraie.
- Champs absents de `contentSignature` : déclencheur absent de ce client.
- Fermeture de la fiche quand Blizzard resélectionne après un changement de
  source : comportement voulu.
- Course des bulles sur l'objet : couverte de toute façon par `UpdateTooltip`.

## 5. Encore ouvert

- **Spécification Lua locale de la 1.5.3** (64/65) : elle n'accepte pas le
  suffixe `-alpha`. Elle est hors dépôt et à adapter de ton côté.
- **Validation en jeu de la version finale**, en particulier :
  - `/cab debug` sur 2 ou 3 métiers ;
  - un journal de taint pendant une fabrication, après avoir utilisé Non
    apprises et la fiche ;
  - la position de la recherche agrandie ;
  - la manette en combat ;
  - la fluidité en Forge ou en Travail du cuir.
- **Recettes de l'époque de la Saison de la découverte dans des catégories
  ordinaires** (`RAPPORT.md`, 9.3 et 9.4). Codex confirme que 18630 et 470349
  ont le même nom français. L'obtention de 470349 sur Forever reste à établir
  (commande `/run` fournie dans le contre-audit).

## 6. Vérification de 0aaf19a par Codex

La vérification de Codex est dans `verification-codex-0aaf19a.md`. Son
verdict : les deux défauts prioritaires sont corrigés, et la révision peut
servir d'alpha de test. Elle laisse un cas voisin ouvert et quelques limites.
Elles sont traitées dans `4455291`. La revue adversariale de ce commit
(`reviews/round5-4455291.json`) a relevé une régression sur les états
illisibles, corrigée dans le commit suivant. Le banc passe de 119 à 128
vérifications. Les nouveaux tests échouent sur `0aaf19a`, celui des états
illisibles aussi sur `4455291`, et tous passent maintenant.

| Point | Réponse | Test |
| --- | --- | --- |
| **Recette ajoutée à `GetAllRecipeIDs` sans changement de source** (point principal) | Chaque lecture garde l'inventaire des identifiants lus (`result.inventory`). À chaque mise à jour de la liste, `refreshRecords` (`NativeRecipeFilter.lua:159`) le compare à la liste actuelle via `API.RecipeInventoryChanged` (`API.lua:721`) : un identifiant ajouté ou retiré, ou un compte différent, provoque une relecture complète immédiate. En mode Apprises, le menu n'affiche plus de compte tant que la liste n'a pas été relue. | « a recipe ID added without a source change is shown », « learned mode: no count after the list changed », « the added recipe appears when Unlearned opens » |
| État illisible au moment de la mise à jour | La recette garde son ancien état, et la fiche ouverte reste ouverte. Seuls les états sont redemandés plus tard (`retryStatesLater` : 0,5 s puis de plus en plus espacé, 10 fois au plus), sans relecture complète. Une première version de cette correction (`4455291`) relisait toute la liste dans la même image : la recette disparaissait et sa fiche se fermait. La revue de `4455291` l'a relevé, et c'est corrigé. | « failed state read on a settled cache: list, sheet and reads unchanged », « the state is read again later, without a full read » |
| Texte « Où l'apprendre » arrivé après le schéma | Si une lecture complète en cache n'a pas de source, `recipeDetails` (l.394) redemande seulement le texte, à chaque survol ou rendu (`API.ReadRecipeSourceText`, `API.lua:734`). | « a late source text is shown » |
| Coût des relectures avec une catégorie introuvable | `kickReread` (l.210) ne relance un cycle immédiat que pour des recettes manquantes ou un inventaire changé. Les noms, catégories et états en attente gardent leurs relectures minutées. Des mises à jour de liste fréquentes ne relisent donc plus tout. | « list updates with only a category pending: no full read » |
| Bulle d'un composant restée sur « Objet 2589 » | Les lignes d'objet de la fiche (composants et objet fabriqué) ont aussi un `UpdateTooltip` (l.701). | « reagent tooltip redraws once item data exists » |
| Rafraîchissement par BankTransferUI, banque ouverte | **Voulu** : ouvrir la banque change les quantités en banque de la fiche, qui est redessinée une fois via `ns.Refresh`. | — |
| Signet de défilement repris après fermeture de la fenêtre | **Décision : remis en haut.** Le `OnHide` de la vue de recherche (`NativeSearchViewport.lua:227`) efface la position conservée. Elle ne sert plus que pour un aller-retour Apprises ↔ Non apprises, fenêtre ouverte. | Non couvert : le banc ne charge pas ce fichier. |
| Emplacement à plusieurs composants possibles | Limite connue, inchangée : le premier objet est affiché. | — |
| Banc sous Windows natif | Le second processus (`menu-error`) met maintenant le chemin de l'interpréteur entre guillemets et utilise `NUL` sous Windows, `/dev/null` ailleurs. | — |
| Lien cassé vers la sortie Python brute | Le fichier porte maintenant le nom auquel renvoie l'explication de Codex (`controles-python/CraftAutoBuy-039db58-tests-python-sortie-originale.txt`). Les chemins Windows y restent expurgés, comme l'explique le LISEZMOI. | — |

**Toujours ouvert :**
- la spécification Lua locale `tests/localization_spec.lua:231`, qui refuse
  le suffixe `-alpha` ;
- la validation en jeu de la version finale (section 5) ;
- l'obtention réelle de 470349 et des autres recettes de l'époque de la
  Saison de la découverte classées ailleurs.

## 7. Validation en jeu et passage en 1.6.0-beta

Validation en jeu sur `18449a9`, addon identique jusqu'à `274472c`
(`evidence/en-jeu.md`, sections 6 à 9) :

| Vérification | Résultat |
| --- | --- |
| `/cab debug`, Alchimie en Apprises puis en Non apprises, sans recherche ni filtre | 196 listées = 85 apprises + 96 non apprises + 15 Saison de la découverte. **96 non apprises, 96 affichées.** Aucune lecture partielle. |
| `/cab debug`, Herboristerie, fenêtre fermée | 2 recettes non apprises propres à Forever. L'état « closed » est correct. |
| Fabrication après usage de Non apprises et de la fiche (`taintLog=1`) | Fabrication réussie. Aucune action bloquée selon CAB, et aucun nouveau `taint.log` : au niveau 1, le jeu n'écrit que les actions bloquées. |
| Position de la recherche agrandie (Apprises → Non apprises → Apprises) | Position retrouvée. |
| Manette en combat | **Non vérifié en jeu** (pas de manette). Vérifié en simulation seulement. |

La version passe en **`1.6.0-beta`**, dans le `.toc` et les deux README. La
branche reste `1.6.0-alpha`, et ce dossier garde son nom `audit/1.6.0-alpha`
pour l'historique. Aucun tag ni aucune publication n'a été fait. La
spécification Lua locale qui refusait le suffixe `-alpha`
(`tests/localization_spec.lua:231`) reconnaît le suffixe bêta, d'après le
contre-audit.

**Restent ouverts :**
- la manette en combat, à vérifier en jeu ;
- les recettes de l'époque de la Saison de la découverte rangées dans des
  catégories ordinaires, dont 470349 en Secourisme, homonyme de 18630 : leur
  obtention sur Forever reste à établir ;
- un emplacement à plusieurs composants possibles affiche son premier objet ;
- la fluidité en Forge ou Travail du cuir n'a pas été mesurée.

**Décision du joueur (après la bêta) : sélection après réouverture.**
Le joueur pensait que la 1.5.3 gardait la recette sélectionnée après fermeture
et réouverture de la fenêtre. L'analyse du code de la build 71309 montre que
non :
- `ProfessionsMixin:OnHide` appelle `CraftingPage:Reset()`. À la réouverture,
  `Init` sélectionne `FindFirstRecipe`, c'est-à-dire le premier favori, ou à
  défaut la première recette.
- Ni la 1.5.3 ni la 1.6.0-beta ne restaurent la sélection. La restauration CAB
  (1.3.2 à 1.5.0) a été retirée en 1.5.1 pour cause de taint (`Sidebar.lua:37-38`).
- Seule la fiche des recettes non apprises, propre à la 1.6.0, se ferme
  désormais à la fermeture de la fenêtre.

Les deux corrections possibles ont été jugées trop coûteuses pour un confort :
- restaurer la recette apprise, avec un risque de taint ;
- garder la fiche non apprise, qui ferait se comporter différemment les deux
  modes à la réouverture.

Le comportement de la 1.6.0-beta reste donc tel quel.
