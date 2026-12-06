# Contre-audit indépendant de CraftAutoBuy 1.6.0-alpha

6 décembre 2026 · WoW Forever 1.60.1 · Build `71309` · Révision [039db58](https://github.com/aranud87/CraftAutoBuy/commit/039db58c3a13be3399552bb5644a5ff591be90e0)

## Avis sur la version alpha

Contre-audit du ZIP installable, de son dossier de preuves et du changement depuis la version 1.5.3.

**Avis de publication.** Le choix Apprises / Non apprises répond à la demande révisée. Je conserverais cette interface en alpha. Avant une version stable, je traiterais deux erreurs de chargement qui peuvent faire croire au joueur qu’une recette ou ses composants sont absents.

### Les constats qui changent la décision

| Priorité | Ce que le joueur peut voir | Preuve |
| --- | --- | --- |
| Haute | Après une lecture partielle, 4 recettes restent affichées alors que le jeu en fournit désormais 5. Revenir à Apprises puis à Non apprises ne suffit pas. | Reproduit en Lua 5.1 · [Détail des essais](#deux-chargements-peuvent-rester-incomplets) |
| Haute | Un premier survol trop précoce peut laisser la fiche sans produit ni composants, même après chargement et nouveau clic. | Reproduit en Lua 5.1 · [Détail des essais](#deux-chargements-peuvent-rester-incomplets) |
| Moyenne | En passant à la manette pendant le combat, le menu peut avoir retiré les radios alors que la fiche et le panneau restent à l’écran. | Intégration simulée · [Détail des scénarios](#quand-les-vues-se-désaccordent) |
| Moyenne | La fiche peut conserver l’ancien métier pendant une transition. Le compteur, le filtre de progression et la position de recherche ont aussi des cas de désynchronisation. | Scénarios et conditions · [Détail des scénarios](#quand-les-vues-se-désaccordent) |

### Ce qui tient

La préférence est enregistrée par personnage. Une installation neuve ou une ancienne valeur « Toutes » démarre sur Apprises. La vue Non apprises dispose de sa propre liste et de sa propre fiche. Son clic n’appelle aucun achat, retrait, apprentissage ou lancement de fabrication. Le retrait de « Toutes » respecte le choix du joueur.

Les archives correspondent au commit annoncé. Les 89 vérifications fournies passent, tout comme l’analyse syntaxique des 41 fichiers Lua. Les sept catégories saisonnières et les chiffres annoncés se reproduisent à partir des données de la build 71309.

### Ce que les essais établissent

Les défauts de cache sont déterministes lorsque l’API simulée tarde à répondre. Leur fréquence réelle sur Forever reste inconnue. Les quatre captures et les sorties en jeu proviennent de révisions antérieures. Aucun essai en jeu de ce contre-audit ne permet de certifier la fluidité, la superposition finale ou l’absence de taint.

[Révision distribuée](https://github.com/aranud87/CraftAutoBuy/commit/039db58c3a13be3399552bb5644a5ff591be90e0) · [Comparaison avec v1.5.3](https://github.com/aranud87/CraftAutoBuy/compare/v1.5.3...039db58c3a13be3399552bb5644a5ff591be90e0)

## Quelle version a été auditée ?

Un clone indépendant, les objets Git et les octets livrés permettent de relier chaque résultat à la bonne version.

### Concordance des livrables

| Pièce | Vérification indépendante | Résultat |
| --- | --- | --- |
| ZIP installable | Ensemble des chemins et contenu de chaque fichier comparés directement aux objets Git de CraftAutoBuy/. | 45 sur 45 identiques |
| ZIP d’audit | Même comparaison pour le sous-arbre audit/. Les entrées de dossiers du ZIP sont exclues du décompte. | 13 sur 13 identiques |
| RAPPORT.md séparé | Comparaison binaire avec le rapport du ZIP d’audit. | Identique |
| Point de départ | Le tag v1.5.3 et l’ancêtre commun avec l’alpha désignent 0e1a0c0. La branche distante 1.6.0-alpha désigne 039db58. | Filiation confirmée |

### Du prototype au ZIP examiné

**b52cbe9 → b988e97.** Trois modes puis corrections de la recherche, du compteur, de la note d’emplacement et du partage de la liste. **948ead5** retire « Toutes ». **481891a** exclut les catégories SoD.

**9b3b3eb → c482e0d.** Ajout de la fiche puis fermeture lors d’une ouverture ciblée et rafraîchissement des stocks. **941e662** ajuste la superposition avec Auctionator. **5aa9d30** ajoute le dossier d’audit. **039db58** ferme la fiche à la fermeture du métier et met à jour le rapport et les tests.

### Surface de changement

Sur CraftAutoBuy/ et le README racine, Git donne **20 fichiers, +2 081 / −8 lignes**. Avec le dossier d’audit et .gitignore, le total passe à 34 fichiers, +4 176 / −8. Le nouveau NativeRecipeFilter.lua représente 1 373 lignes. API.lua en ajoute 249, Core.lua 8 et les 12 fichiers de langues 31 chacun.

Le manifeste déclare Interface 16001, Version 1.6.0-alpha et une variable sauvegardée par personnage. Il charge le filtre après NativeCraft.lua. NativeUI.lua et les modules d’achat, de banque, de planification et de fabrication ont le même contenu qu’au tag. Les interactions avec ces modules passent surtout par Core, Sidebar et la vue de recherche.

### Méthode et intégrité

Les modules et les suites de tests ont été exécutés dans un dossier temporaire avec une simulation Lua. Le projet de travail, qui contenait déjà des modifications sur une autre branche, n’a servi ni de base de comparaison fonctionnelle ni de destination des essais. Aucun commit, push ou changement de branche. Les empreintes des trois pièces figurent dans la [liste des empreintes](#empreintes-sha-256-des-pièces-reçues).

[Historique de la branche](https://github.com/aranud87/CraftAutoBuy/compare/v1.5.3...039db58c3a13be3399552bb5644a5ff591be90e0) · [Manifeste du ZIP](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/CraftAutoBuy.toc) · [Rapport examiné](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/audit/1.6.0-alpha/RAPPORT.md)

## Deux chargements peuvent rester incomplets

Résultats reproduits avec les vrais modules API.lua et NativeRecipeFilter.lua du ZIP. Seules les réponses du client ont été simulées.

### 1. Une recette revenue dans l’API manque toujours à l’écran

**Scénario.** Le jeu de données comporte cinq recettes à afficher. Lors de l’ouverture, GetRecipeInfo ne renvoie temporairement rien pour la recette 101. CAB détecte une lecture partielle et fait une première lecture puis huit reprises, avec des délais de 0,2 s, 0,5 s puis six fois 1 s. Pendant ces essais, il peut déjà afficher le total partiel comme définitif.

**Résultat.** Une fois le budget de reprises épuisé, la réponse redevient valide. Après TRADE_SKILL_LIST_UPDATE et un aller-retour Apprises → Non apprises, le panneau et le menu indiquent encore 4. La lecture directe trouve 5. Sans recherche ni filtre, /cab debug indique alors 5 non apprises et 4 affichées. Un changement de source rétablit les cinq. La période totale programmée est d’environ 6,7 s, hors attente des images.

**Cas limite vérifié.** Si toutes les fiches de recettes manquent pendant la lecture, le panneau peut annoncer qu’il n’existe aucune recette non apprise. Si la liste d’identifiants elle-même reste vide ou indisponible pendant toutes les tentatives, le panneau peut rester sur « Chargement ».

**Critère de correction.** Signaler une liste partielle et permettre une nouvelle lecture après le retour des données. Dans le scénario ci-dessus, le total doit remonter à 5 sans imposer de changer de métier.

[API.lua L604–627](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/API.lua#L604-L627) · [NativeRecipeFilter.lua L166–190](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L166-L190) · [NativeRecipeFilter.lua L1016–1062](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L1016-L1062) · [NativeRecipeFilter.lua L1229–1243](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L1229-L1243)

### 2. Une fiche vide au premier survol peut le rester

**Scénario.** Le premier survol arrive alors que GetRecipeSchematic ne fournit aucun schéma. L’API CAB renvoie une table avec une liste de composants vide. Le panneau la mémorise pour cette recette comme une lecture réussie.

**Résultat.** Après retour du schéma, un événement d’objet, une mise à jour de la liste, un rafraîchissement de la fiche et un nouveau clic ne provoquent aucune relecture du schéma. Produit et composants restent absents. Une lecture directe de la même recette renvoie bien l’objet 1101 dans le scénario de test.

**Critère de correction.** Une réponse temporairement indisponible doit pouvoir être relue. Une vraie recette sans produit matériel ou sans composant doit aussi conserver sa présentation légitime.

[API.lua L709–745](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/API.lua#L709-L745) · [NativeRecipeFilter.lua L340–346](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L340-L346) · [NativeRecipeFilter.lua L807–817](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L807-L817) · [NativeRecipeFilter.lua L1216–1219](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L1216-L1219)

#### Deux autres délais de chargement observés

Une catégorie indisponible au premier scan reste « Sans catégorie » après son retour. Un échec de chargement de nom retire prématurément l’identifiant en attente. Un succès ultérieur peut laisser « Recette 101 » à l’écran alors que le nom est lisible. Dans les deux essais, la lecture directe donnait déjà la bonne valeur.

[API.lua L554–578](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/API.lua#L554-L578) · [NativeRecipeFilter.lua L1220–1228](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L1220-L1228)

## Quand les vues se désaccordent

Chaque ligne indique la condition nécessaire. Le changement de métier, la progression et les périphériques ont été simulés hors client.

| Situation | Résultat indépendant et portée |
| --- | --- |
| Manette pendant le combat | Avec la vraie Sidebar.lua et une fiche ouverte, la transition passe en mode manette. Après 30 images simulées sans autre événement, les radios CAB ont disparu, mais le panneau et la fiche restent visibles. RequestNativeRestore diffère son travail en combat. Un rafraîchissement ultérieur masque les deux. Aucune fabrication ni action bloquée observée. |
| Changement de métier en cours | Si le client signale que la source change et renvoie encore l’ancienne clé, la liste affiche « Chargement » tandis que la fiche précédente demeure. Une fois la nouvelle source prise en compte, la sélection peut être fermée. |
| Compteur en mode Apprises | Avec un cache antérieur et un nouveau sort connu signalé seulement par TRADE_SKILL_LIST_UPDATE, le menu indique 5. En ouvrant Non apprises, la vérification du grimoire ramène immédiatement le panneau à 4. NEW_RECIPE_LEARNED invalide correctement le cache quand il est émis. |
| Gain de compétence | Avec le filtre actif, la recette qui fait progresser passe de la 101 à la 102 dans l’API. Un seul LIST_UPDATE laisse la 101 affichée. SKILL_LINES_CHANGED corrige la vue. La séquence effectivement émise lors d’une montée de compétence sur Forever reste à observer. |
| Recherche agrandie en Apprises | Dans le modèle de la vue de recherche de la 1.5.3, défiler à la ligne 51, ouvrir Non apprises puis revenir avec la même recherche ramène à la ligne 1. Le curseur privé de la vue agrandie est perdu lorsque le cadre natif reprend sa place. |
| Sélection et recherche | Une recherche sans résultat, ou le filtre Fabricables, peut afficher 0/5 à gauche et conserver la fiche de la recette sélectionnée à droite. Ce comportement est reproduit. Le maintien de la sélection est une décision d’interface à prendre, sans exigence contraire dans la demande. |

### Deux précisions sur le suivi de la sélection

Le hook de sélection compare l’identifiant natif au dernier identifiant qu’il a observé. Si la fiche est déjà ouverte avant la première observation, cette première sélection native peut laisser la fiche affichée. Dans le test, la sélection 105 conserve la fiche, la suivante, 100, la ferme. L’ouverture ciblée via une nouvelle table contenant openRecipeID suit un autre chemin et ferme bien la fiche.

Lors d’un changement de langue CAB, menus et libellés sont retraduits. Les noms normaux de recettes et d’objets suivent les données localisées du client. Le compteur du menu est calculé à la création de sa description et peut attendre une réouverture pour refléter une lecture récente.

[Sidebar.lua L54–98](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/Sidebar.lua#L54-L98) · [Sidebar.lua L235–251](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/Sidebar.lua#L235-L251) · [NativeRecipeFilter.lua L1078–1108](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L1078-L1108) · [NativeRecipeFilter.lua L1146–1186](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L1146-L1186) · [NativeRecipeFilter.lua L1249–1278](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L1249-L1278) · [NativeSearchViewport.lua L138–179](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeSearchViewport.lua#L138-L179)

## Cadres, bulles et coût d’affichage

La relecture a porté sur la variante Camelot de Forever, sur le code partagé de la build 71309 et sur les chemins hérités de la 1.5.3.

### Pourquoi la superposition convient à cette version

Camelot propose les filtres de progression, de fabrication et d’emplacement. Après génération de la liste, il remet l’affichage natif des non apprises à faux. CAB insère deux radios dans le bon menu, sous contrôle du propriétaire, puis utilise ses propres nœuds, lignes et fiche. Le code distribué n’active pas le filtre non appris du jeu et n’injecte aucune recette dans son fournisseur de données.

Le champ de recherche et le bouton de réinitialisation reçoivent des hooks. Init et SelectRecipe sont observés après exécution. Le clic normal sélectionne une ligne CAB. Le Maj-clic demande le lien au client et l’insère dans la discussion. La fiche est en lecture seule et recouvre visuellement la zone des commandes. Le menu ignore les sources externes reconnues et le mode manette.

[Menu et réinitialisation Camelot](https://github.com/Gethe/wow-ui-source/blob/e52e9b1/Interface/AddOns/Blizzard_ProfessionsTemplates/Camelot/Blizzard_Professions.lua#L1-L25) · [NativeRecipeFilter.lua L398–434](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L398-L434) · [NativeRecipeFilter.lua L1161–1196](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L1161-L1196)

Même en mode Apprises, le module installe ses cadres et ses hooks à l’ouverture du métier si les dépendances sont disponibles. La lecture complète des non apprises attend le mode correspondant ou une demande de diagnostic. Le message de découverte est mémorisé par personnage.

### Deux nuances à la garantie sur les écritures natives

**Recherche agrandie.** Si elle était ouverte, le passage en Non apprises conduit le code hérité à restaurer le parent, les ancres, la taille et la molette du ScrollBox natif, ainsi que sa barre. La perte de position est propre au passage par cette vue agrandie. Le contrôle périodique s’exécute environ toutes les 0,1 s. Pendant le verrouillage de combat la restitution attend un passage hors combat. Le rapport d’Opus reconnaît déjà ces écritures.

**Infobulle partagée.** CAB appelle SetTooltipText(nil) sur son en-tête. Le vrai mixin Blizzard appelle ensuite Hide sur la bulle appropriée sans vérifier son propriétaire dans cette branche. Une bulle étrangère déjà visible peut donc disparaître au montage. Le bouchon du banc remplace cette méthode par une affectation. Aucun taint n’a été démontré par cette lecture.

[NativeSearchViewport.lua L56–72](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeSearchViewport.lua#L56-L72) · [NativeRecipeFilter.lua L921–924](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L921-L924) · [Mixin de l’en-tête](https://github.com/Gethe/wow-ui-source/blob/e52e9b1/Interface/AddOns/Blizzard_SharedXML/ListTemplates.lua#L89-L131)

Le confinement des erreurs varie selon le point d’entrée. Une erreur injectée dans le rendu masque le panneau et la fiche. Une erreur injectée dans la création des radios désactive le module, mais le panneau et la fiche restent affichés jusqu’au prochain rendu. Dans la sonde, LIST_UPDATE a rétabli la vue native.

### Combien de cadres sont inspectés ?

À chaque rendu d’une fiche ouverte, CAB recherche la strate et le niveau des cadres qu’elle doit couvrir. Sur une hiérarchie simulée de 3 100 enfants du schéma et 3 100 cadres indépendants sous UIParent, dix demandes de rafraîchissement groupées ont produit un seul passage. Parmi les cadres ajoutés, 2 999 enfants ont été parcourus et les 3 100 ancres de premier niveau ont été lues. Le schéma lui-même consomme une place dans la limite de 3 000.

La limite porte sur le parcours récursif. La boucle des enfants de UIParent reste proportionnelle au nombre de cadres, avec jusqu’à huit ancres examinées par enfant. La recherche d’une strate HIGH peut aussi faire passer la fiche devant une autre fenêtre. Ce décompte mesure du travail effectué. Il ne chiffre ni le temps d’image réel ni un ralentissement du client.

[NativeRecipeFilter.lua L753–805](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L753-L805) · [NativeRecipeFilter.lua L817–827](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L817-L827) · [Correctif Auctionator](https://github.com/aranud87/CraftAutoBuy/commit/941e662)

## Ce que couvre la liste des non apprises

Le client du personnage fournit les identifiants. L’index généré contribue au diagnostic, sans ajouter ses recettes au panneau.

### Critères effectivement appliqués

CAB part de GetAllRecipeIDs, conserve les recettes déclarées non apprises de la ligne ouverte si le contrôle de ligne est disponible, remonte les rangs et élimine les têtes déjà apprises ou connues du grimoire. Les entrées factices, de refonte, de récolte et des sept catégories saisonnières sont écartées. La liste présente des familles de rangs. Une même traduction peut correspondre à plusieurs sorts distincts.

La source, la clé du métier et son compteur sont revérifiés en fin de lecture. Une donnée de guilde, de métier lié, de PNJ ou de forge runique reconnue comme telle désactive l’affichage. La liste n’établit pas à elle seule qu’une recette est actuellement enseignée ou accessible au personnage. Les métiers hors Alchimie et Secourisme n’ont pas de relevé en jeu dans les pièces fournies.

### Saison de la découverte dans les données brutes

| Métier | Alchimie | Forge | Cuisine | Enchant. | Ingénierie | Cuir | Couture |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Catégorie | 2592 | 2593 | 2594 | 2595 | 2596 | 2597 | 2598 |
| Lignes | 15 | 66 | 7 | 37 | 28 | 80 | 54 |

La sélection des catégories 2592 à 2598 dans le SkillLineAbility complet de la build 71309 reproduit les **287 lignes** du CSV fourni. On trouve **285 sorts distincts**. Le sort 1213492 figure deux fois en Forge, et 461692 figure en Cuir et en Couture. Les sept catégories sont des racines sans enfant dans cette build. Le compteur « Exclues » dépend des recettes non apprises listées pour le personnage et des exclusions antérieures. Le total de Forge peut donc être inférieur aux 66 lignes de sa catégorie.

[Table des catégories 71309](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/audit/1.6.0-alpha/evidence/TradeSkillCategory-1.60.1.71309.csv) · [Extrait des 287 lignes](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/audit/1.6.0-alpha/evidence/season-of-discovery-recipes-1.60.1.71309.csv) · [Source SkillLineAbility et empreinte attendue](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/scripts/generate_recipe_index.py#L31-L41)

### Secourisme et recettes rangées hors des sept catégories

Les sorts **18630** et **470349** figurent dans la catégorie ordinaire 2530. Dans la base française Forever, les deux portent le nom « Bandage épais en étoffe runique ». Le premier demande deux étoffes runiques, le second deux bandages. La fiche du second porte le marqueur « Recette cachée si inconnue ». Le relevé du joueur affiche deux noms sans leurs ID. Ces données renforcent l’identification. L’obtention sur ce serveur reste ouverte.

[Sort 18630](https://www.wowhead.com/forever/fr/spell=18630/bandage-%C3%A9pais-en-%C3%A9toffe-runique) · [Sort 470349](https://www.wowhead.com/forever/fr/spell=470349/bandage-%C3%A9pais-en-%C3%A9toffe-runique)

Les quatre autres candidats relevés hors catégories SoD sont 428424, 435848, 435841 et 424641. Les sources Classic documentent également 1213622 et 1213626 (Enchantement, catégorie 2497), ainsi que 1213638 (Minage, catégorie 0), à l’époque de SoD. L’origine historique seule ne justifie pas leur retrait automatique de Forever. La conservation des identifiants évite de masquer la recette classique homonyme.

[Guide des métiers de SoD](https://www.wowhead.com/classic/guide/season-of-discovery/profession-changes-in-phase-6) · [Enchantement sacré](https://www.wowhead.com/classic/spell=1213622) · [Formule des Arcanes](https://www.wowhead.com/classic/spell=1213627) · [Fonte](https://www.wowhead.com/classic/spell=1213638) · [API.lua L604–703](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/API.lua#L604-L703)

## Fiche, recherche et diagnostic

Ces limites distinguent les données absentes, les choix de présentation et les écarts entre l’interface et le relevé de diagnostic.

### Ce qu’affiche réellement la fiche

Le schéma fournit, quand ils existent, l’objet de sortie, son rendement minimal et maximal et les emplacements de composants. Jusqu’à huit composants agrégés par identifiant sont affichés, puis une mention signale le surplus. Les quantités en sacs et les lignes de banque et de marchand sont relues lors d’un rendu. Les noms et les icônes disponibles peuvent alors se mettre à jour même si le schéma conservé reste inchangé.

Pour un emplacement avec plusieurs objets possibles, le code prend seulement le premier et peut le présenter comme requis. Un emplacement de type Basic est pris même si required vaut explicitement faux. Les deux cas ont été reproduits sur un schéma synthétique. Leur présence dans les recettes concernées de Forever reste à établir. Pour les composants, un comptage des sacs illisible est présenté comme zéro.

[API.lua L709–745](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/API.lua#L709-L745) · [NativeRecipeFilter.lua L724–740](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L724-L740) · [NativeRecipeFilter.lua L844–877](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L844-L877)

### Infobulles et place disponible

Le moteur Blizzard peut renvoyer false quand il ne dispose d’aucune information sur un objet. Sur la ligne d’un composant, CAB teste seulement la réussite de pcall. La sonde reproduit une bulle visible avec zéro ligne. Sur la ligne de recette, le nom de repli existe, même si le repli vers le sort peut être sauté. Le mixin natif de l’en-tête a aussi été exécuté dans le banc : il masque effectivement une bulle étrangère déjà visible au montage.

Lors d’une reconstruction native de la bulle, le client peut effacer les lignes CAB ajoutées après le peuplement initial. La fiche ne défile pas. Huit composants, une raison de désactivation et une longue source constituent un cas utile pour vérifier le bas de la fiche. Les captures n’établissent aucun débordement final.

[NativeRecipeFilter.lua L349–385](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L349-L385) · [NativeRecipeFilter.lua L587–608](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L587-L608) · [Retour et reconstruction des données de bulle](https://github.com/Gethe/wow-ui-source/blob/e52e9b1/Interface/AddOns/Blizzard_SharedXMLGame/Tooltip/TooltipDataHandler.lua#L241-L275)

### Pourquoi une recherche peut différer de celle du jeu

Le texte est comparé aux noms de recettes après normalisation des accents pris en charge et de la casse. Le client peut trouver un terme ailleurs. CAB reproduit la syntaxe de niveau d’objet, dont ~15 signifie 13 à 17. Les filtres d’emplacement donnent une note et Fabricables masque toutes les non apprises. En recherche, l’interface native peut conserver une racine sans recette directe, comme Alchimie, tandis que CAB n’insère que les catégories ayant des recettes retenues.

[NativeRecipeFilter.lua L202–230](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L202-L230) · [NativeRecipeFilter.lua L256–300](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L256-L300) · [Gestion des catégories natives en recherche](https://github.com/Gethe/wow-ui-source/blob/e52e9b1/Interface/AddOns/Blizzard_ProfessionsTemplates/Blizzard_Professions.lua#L906-L922)

### Comment interpréter /cab debug

Les chiffres « listées / apprises / non apprises » proviennent d’une nouvelle lecture. « Affichées » vient du dernier rendu et compte les recettes après filtres, même dans une catégorie repliée ou hors écran. « Apprises » est incrémenté avant le contrôle d’appartenance à la ligne pour les non apprises. Les rangs et identifiants repliés ne s’additionnent pas nécessairement aux exclusions pour reconstituer le total brut. Le diagnostic n’expose ni le caractère partiel de la lecture ni les ID des cinq noms exemples.

[API.lua L615–664](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/API.lua#L615-L664) · [NativeRecipeFilter.lua L1037–1052](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L1037-L1052) · [NativeRecipeFilter.lua L1315–1372](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L1315-L1372)

## Tests reproduits et angles morts

Essais du scénario fourni, contrôles historiques de la 1.5.3 et vérification des affirmations du rapport initial.

| Contrôle | v1.5.3 | ZIP 1.6.0-alpha |
| --- | --- | --- |
| Banc fourni avec l’alpha | Sans objet | 89 vérifications réussies. Le « boom » final est provoqué pour tester le confinement d’une erreur de rendu. |
| Syntaxe Lua 5.1 | 40 fichiers Lua dans le périmètre du lint | 41/41 fichiers Lua du ZIP acceptés par luac5.1 -p. |
| Luacheck 1.2.0 | 1 735 avertissements, 0 erreur | 1 994 avertissements, 0 erreur. Écart de +259, dont +217 alertes de globales et +42 lignes longues dans 9 langues. |
| Spécifications Lua locales de la 1.5.3 | 65/65 fichiers passent | 64/65. Le seul échec est un contrôle qui reconnaît les suffixes stables et bêta, mais ne reconnaît pas le suffixe alpha. |
| Tests Python 3.12 du même jeu local | 47 tests, tout passe | 47 exécutés. 9 échecs ou sous-tests en échec, dans les contrôles de langues. Deux clés utilisées par indirection sont signalées à tort comme inutilisées. |
| Traductions | 323 clés dans chacune des 12 langues | 354 clés dans chacune. Les deux aides sont lues via RADIO_HELP. La vérification ne juge pas la qualité idiomatique de chaque traduction. |

Les suites historiques proviennent d’un dossier de travail au commit exact du tag. Elles sont absentes des archives et du tag suivi. Le contrôle de packaging sur mini-addon isolé passe ses 10 vérifications du ZIP et ses 12 vérifications du script Windows. La comparaison binaire du véritable ZIP distribué figure dans la [comparaison des livrables](#concordance-des-livrables).

### Portée des 89 vérifications

Les tests chargent la localisation, les douze langues, RecipeIndex, API et NativeRecipeFilter. Ils exercent notamment les radios, le tri, les exclusions sur les données de test, la recherche, la fiche, le grimoire et la fermeture explicite. Core, Sidebar, NativeSearchViewport, le vrai marchand, Auctionator et le système sécurisé du client ne sont pas chargés par ce banc.

Le journal des écritures surveille SetPoint sur RecipeList. Les mesures suivies sont GetWidth et GetHeight. Le faux ScrollBox fabrique les lignes sans recyclage réel. Taille, habillage, molette et plusieurs effets de clic sont neutralisés. Le test manette appelle Refresh. Celui de fermeture envoie manuellement l’événement. Les autres sources externes ne bénéficient pas toutes de l’essai consacré aux métiers liés.

### Portée des revues antérieures

Les deux JSON contiennent respectivement 6 constats confirmés / 3 rejetés et 3 confirmés / 6 rejetés. La première revue regroupe plusieurs signalements du même défaut. Ses vérificateurs étayent la troncature en français et russe, la jugent probable en espagnol et portugais et discutent l’italien. Les « cinq langues » ne constituent pas cinq observations. Les pièces ne contiennent pas la liste originale des 28 remarques. Leur intégration une par une reste invérifiable à partir des deux JSON.

[Banc livré](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/audit/1.6.0-alpha/harness/run.lua) · [Simulation WoW](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/audit/1.6.0-alpha/harness/wow_stubs.lua) · [Première revue](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/audit/1.6.0-alpha/reviews/round1-initial-filter.json) · [Seconde revue](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/audit/1.6.0-alpha/reviews/round2-sheet-and-two-modes.json)

## Ce que montrent les essais du joueur

Les images sont utiles pour trancher les choix d’interface. Leur attribution aux révisions intermédiaires vient du relevé fourni.

| Révision | Pièce et observation | Conclusion permise |
| --- | --- | --- |
| b988e97 | Alchimie 196 listées, 85 apprises, 111 non apprises. Secourisme 32, 19, 13. Aucun texte de source pour les 124 non apprises de ces relevés. | Le client renvoyait des non apprises pour ces deux métiers et ce personnage. Huit ID d’Alchimie de l’index n’étaient ni connus ni listés. Leur disponibilité réelle reste inconnue. |
| b988e97 | Captures 01 à 03 : panneau à 111, ancien menu à trois modes, recherche « ALchimi » avec 2/111 côté CAB. | Le retrait de « Toutes » répond à un problème visuel observé. La différence de recherche est réelle. |
| c482e0d | Capture 04 : 96 non apprises en Alchimie et texte Coût / Gains sur la fiche. L’écart 111 − 15 = 96 est cohérent avec les données SoD. | Preuve du défaut initial de superposition et du nombre affiché par cette révision. |
| 941e662 | Le relevé rapporte que le joueur a confirmé la correction avec Auctionator. | Confirmation visuelle rapportée pour cette révision. |
| 039db58 | Fermeture de la fiche sur TRADE_SKILL_CLOSE vérifiée en Lua. Les pièces ne contiennent ni capture, ni /cab debug, ni journal de taint de ce commit. | Le ZIP final est identifié avec certitude. Son rendu réel et les actions protégées restent à valider. |

### La capture qui permet de dater le constat Auctionator

![Capture 04 de la révision c482e0d. Les lignes Coût et Gains d’Auctionator recouvrent les composants de la fiche.](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/audit/1.6.0-alpha/evidence/screenshots/04-fiche-avec-bug-auctionator.png?raw=true)

La fiche de « Potion de régénération majeure » apparaît à droite. Les lignes Coût / Gains traversent la zone des composants. Le compteur « Non apprises (96) » est visible à gauche.

Cette image précède le changement de strate. La confirmation ultérieure du joueur est un témoignage distinct. Aucune des quatre images ne montre le dernier commit.

[Relevés du joueur et chronologie](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/audit/1.6.0-alpha/evidence/en-jeu.md) · [Capture 04 en taille originale](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/audit/1.6.0-alpha/evidence/screenshots/04-fiche-avec-bug-auctionator.png)

## Vérifications décisives sur 039db58

Les essais ci-dessous donnent un résultat attendu et un moyen d’écarter un faux diagnostic. Aucun n’a été exécuté sur le personnage dans ce contre-audit.

| Essai | Résultat à relever |
| --- | --- |
| Alchimie puis Forge ou Travail du cuir | Ouvrir Non apprises, effacer la recherche et les filtres natifs. Relever build, ligne de métier, compteurs et exclusions après stabilisation. Sur le même personnage, à progression inchangée, 96 en Alchimie et 15 exclusions SoD constituent la référence historique. |
| Secourisme et homonymes | Sur le client frFR, relever les ID du nom exact, leur catégorie et le drapeau appris. Comparer les composants, puis vérifier une source d’apprentissage effective avant de conclure à l’obtention. |
| Apprentissage et changement rapide | Sous Non apprises, apprendre une recette et contrôler sa disparition, le menu et la fiche. Passer rapidement à un autre métier avec une fiche ouverte. Une fiche du métier précédent ne devrait plus rester lisible pendant le chargement. |
| Recherche et fabrication | Défiler au milieu d’une recherche Apprises agrandie, alterner les deux modes puis revenir. Noter la ligne en haut. Revenir aux Apprises, sélectionner une recette connue et vérifier les commandes visibles, avec puis sans Auctionator. |
| Combat, manette et sources externes | Vérifier le passage de souris à manette en combat, la sortie de combat et le retour souris. Contrôler simultanément menu, fiche et panneau. Refaire le contrôle sur source liée, de guilde ou de PNJ si disponible. |
| Fiche et cycle de fenêtre | Tester une recette à nombreux composants, vérifier banque et marchand lors de leur mise à jour, fermer la fiche avec sa croix, fermer la fenêtre, puis réouvrir. Ouvrir une recette suivie depuis les objectifs. Contrôler visuellement la sélection et la possibilité de quitter la fiche. |
| Fluidité et actions bloquées | En Forge ou Travail du cuir, comparer la saisie et les mises à jour de sacs avec fiche fermée puis ouverte. Relever les temps d’image si possible. Confronter la ligne « Dernière action bloquée » au journal de taint de la session lorsque celui-ci est disponible. |

### Identifier les lignes du bandage

À exécuter facultativement dans la discussion avec le Secourisme ouvert, en une seule commande. Elle lit les informations et imprime les identifiants, sans ouvrir de recette.

```text
/run for _,id in ipairs(C_TradeSkillUI.GetAllRecipeIDs() or {}) do local r=C_TradeSkillUI.GetRecipeInfo(id) if r and r.name=="Bandage épais en étoffe runique" then print(id,r.categoryID,tostring(r.learned)) end end
```

### Reproduire le contrôle livré

```sh
lua5.1 audit/1.6.0-alpha/harness/run.lua CraftAutoBuy
```

Commande à lancer dans un répertoire temporaire contenant les deux ZIP extraits. Les sections consacrées aux [chargements incomplets](#deux-chargements-peuvent-rester-incomplets) et aux [états de l’interface](#quand-les-vues-se-désaccordent) décrivent les essais indépendants supplémentaires.

### Empreintes SHA-256 des pièces reçues

| Fichier reçu | SHA-256 |
| --- | --- |
| `CraftAutoBuy-1.6.0-alpha.zip` | `1b0b2ba0ca8ab248c2b5fd2e84e843fd755f4e4e200758c13a143e7646dde59f` |
| `CraftAutoBuy-1.6.0-alpha-audit.zip` | `bd69f2a7b98851527643925727de9c869873e1a8d7a7ea7487d43bbaaec08781` |
| `RAPPORT.md` | `e4a4c0ae528d710ddac0bf81b1d1cffbfcd54a9ed17a41673aa74af05d7d0028` |
