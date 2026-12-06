# CraftAutoBuy 1.6.0-alpha · Vérification des correctifs après le contre-audit

**Révision examinée** `0aaf19aacee0f1a10b124a7e3bb9c640cca78e32` · **Comparaison** `039db58` · **Client visé** WoW Forever 1.60.1, build 71309 · **6 décembre 2026**

## Verdict

**Les deux défauts prioritaires de la première alpha sont corrigés dans leurs scénarios d’origine.** Une recette dont la fiche était illisible finit par apparaître. Une fiche ouverte avant l’arrivée de son schéma finit par afficher son produit et ses composants. La position de recherche et le passage à la manette pendant le combat ont également été vérifiés avec les vrais modules de l’addon dans une simulation.

**Je retiendrais cette révision comme alpha de test.** Un cas voisin reste ouvert pour l’objectif « afficher toutes les recettes manquantes ». Si le client fournit d’abord une liste d’identifiants apparemment complète, puis y ajoute un identifiant sans changer de source, le panneau peut continuer de présenter l’ancienne liste comme complète. Le défaut est reproductible en simulation. Les pièces ne montrent pas si Forever produit cette séquence en jeu. [Comparaison des deux révisions](https://github.com/aranud87/CraftAutoBuy/compare/039db58c3a13be3399552bb5644a5ff591be90e0...0aaf19aacee0f1a10b124a7e3bb9c640cca78e32)

## Le point à transmettre à Claude

Au premier affichage, `GetAllRecipeIDs()` fournit cinq recettes non apprises valides. Une sixième devient disponible sur la même ligne de métier, avec le même compteur de source. L’essai émet uniquement `TRADE_SKILL_LIST_UPDATE`.

| Observation | Résultat dans la simulation |
| --- | --- |
| Après l’événement | Le panneau conserve 5 recettes. Le filtre vérifie l’état des identifiants déjà mémorisés. |
| Après 160 secondes simulées, puis Apprises → Non apprises | Toujours 5. Le filtre n’a pas rappelé `GetAllRecipeIDs()` pendant cette séquence. |
| Lecture directe des recettes | 6. |
| Après un changement de source | Le panneau passe à 6. |

La différence avec le défaut corrigé est précise. Si un identifiant **figure déjà** dans l’inventaire mais que ses données sont illisibles, CAB sait que sa lecture est partielle et réessaie. Si l’identifiant **manque à l’inventaire initial** et que toutes les entrées présentes sont lisibles, CAB considère son cache comme complet. Un simple événement de liste ne réarme alors pas la lecture des identifiants. Le même mécanisme existait dans la révision précédente.

**Critère de vérification en jeu.** Sur un métier ouvert, sans recherche ni filtre, comparer « non apprises » et « affichées » dans `/cab debug` après stabilisation. En cas d’écart, conserver le relevé avant de changer de métier, puis comparer au retour. Pour un test automatisé, ajouter un ID à la liste simulée après une première lecture complète et vérifier que le panneau rejoint le compte direct sans changement de métier. [Rafraîchissement des recettes connues du cache et condition de relecture](https://github.com/aranud87/CraftAutoBuy/blob/0aaf19aacee0f1a10b124a7e3bb9c640cca78e32/CraftAutoBuy/NativeRecipeFilter.lua#L159-L229) · [Traitement de l’événement de liste](https://github.com/aranud87/CraftAutoBuy/blob/0aaf19aacee0f1a10b124a7e3bb9c640cca78e32/CraftAutoBuy/NativeRecipeFilter.lua#L1346-L1355)

## Correctifs effectivement vérifiés

| Constat du premier audit | Résultat sur `0aaf19a` |
| --- | --- |
| Recette listée, mais illisible pendant les premières tentatives | Le panneau passe de 4 à 5 après rétablissement de `GetRecipeInfo`, y compris sans nouvel événement. Le banc couvre la récupération après plus de deux minutes. L’affichage signale la lecture partielle. |
| Schéma absent au premier survol | Une horloge de test respectant le délai du client confirme la reprise. Dans le scénario, la fiche est encore vide vers 0,69 s puis affiche le produit 1101 et le composant 2589 vers 1,17 s. Deux lectures du schéma ont suffi. |
| Catégorie, nom, progression et grimoire | Une catégorie provisoirement inconnue rejoint ensuite le bon groupe. Un premier échec de chargement du nom n’empêche plus sa récupération. Si l’API répond lors de la mise à jour, la progression, le retrait d’une recette connue et le compteur du menu reflètent le nouvel état. |
| Manette pendant le combat | Avec le vrai `Sidebar.lua`, fenêtre et fiche ouvertes, le passage à la manette masque le panneau et la fiche à l’image suivante. La sonde n’ouvre pas le menu et ne force aucun rafraîchissement. Sur `039db58`, les deux restaient visibles après 30 images simulées. |
| Position de recherche agrandie | Sur `039db58`, l’aller-retour Apprises → Non apprises → Apprises ramenait la ligne 51 à la ligne 1. Sur `0aaf19a`, la ligne 51 et le décalage 1 000 sont retrouvés pour le même métier et la même recherche, y compris si la restitution a attendu la fin du combat. Changer de recherche ou de métier ramène à la ligne 1 dans la sonde. |
| Sélection et changement de source | La première sélection native observée ferme désormais la fiche. Pendant une transition de métier, la fiche de l’ancienne source est masquée. Garder la fiche sélectionnée quand une recherche donne zéro résultat est un choix explicite de présentation. |
| Bulles d’aide | Avec les méthodes de reconstruction d’infobulle de la build 71309, les lignes CAB restent présentes après la mise à jour simulée. L’installation préserve la bulle d’un autre propriétaire. Si le client refuse un résultat ou un objet, le repli rend le bon texte au bon propriétaire. |
| Garde-fous et diagnostic | Une erreur injectée à la création du menu masque le panneau dans la variante dédiée. Le banc vérifie aussi la quantité en sac illisible affichée « ? » et le refus de suivre une strate TOOLTIP. Les exemples de `/cab debug` donnent désormais les ID, utiles pour les deux bandages homonymes. |

Les essais de manette et de vue agrandie complètent le banc livré, qui ne charge ni Sidebar ni NativeSearchViewport. Ils utilisent du code de production avec des réponses client simulées. [Gestion de la transition manette](https://github.com/aranud87/CraftAutoBuy/blob/0aaf19aacee0f1a10b124a7e3bb9c640cca78e32/CraftAutoBuy/Sidebar.lua#L243-L257) · [Restauration du défilement](https://github.com/aranud87/CraftAutoBuy/blob/0aaf19aacee0f1a10b124a7e3bb9c640cca78e32/CraftAutoBuy/NativeSearchViewport.lua#L163-L200)

## Autres limites, avec leurs conditions

- **Progression et source d’apprentissage.** Si l’unique mise à jour de la liste tombe au moment où la lecture d’état échoue, l’ancien gain de compétence reste affiché après un retour silencieux de l’API. Une nouvelle mise à jour le corrige. Si seul le texte « Où l’apprendre » arrive après la mise en cache d’un schéma complet, le texte peut rester absent malgré les événements d’objet et un nouveau clic. La lecture directe le retrouvait dans la sonde. Aucun texte de source n’avait été observé pour les deux métiers historiques du dossier. [Lecture d’état et de schéma](https://github.com/aranud87/CraftAutoBuy/blob/0aaf19aacee0f1a10b124a7e3bb9c640cca78e32/CraftAutoBuy/API.lua#L719-L748) · [Cache des détails](https://github.com/aranud87/CraftAutoBuy/blob/0aaf19aacee0f1a10b124a7e3bb9c640cca78e32/CraftAutoBuy/NativeRecipeFilter.lua#L384-L391)
- **Rafraîchissements lorsque la banque est ouverte.** L’événement d’un objet étranger à la recette produit zéro rendu de fiche dans la sonde avec banque fermée. Banque personnelle ouverte, le vrai BankTransferUI déclenche un rafraîchissement CAB général qui redessine une fois la fiche. Le filtre direct sur l’ID fonctionne, mais il existe cette deuxième voie. Lorsque le schéma est encore inconnu, le filtre laisse aussi passer les arrivées d’objets par conception. [Chemin banque](https://github.com/aranud87/CraftAutoBuy/blob/0aaf19aacee0f1a10b124a7e3bb9c640cca78e32/CraftAutoBuy/BankTransferUI.lua#L373-L397) · [Filtrage des événements d’objet](https://github.com/aranud87/CraftAutoBuy/blob/0aaf19aacee0f1a10b124a7e3bb9c640cca78e32/CraftAutoBuy/NativeRecipeFilter.lua#L1307-L1334)
- **Coût des relectures.** Avec 105 recettes affichées et une catégorie durablement introuvable, dix événements de liste espacés de trois images provoquent dix réinventaires et 2 200 appels simulés à `GetRecipeInfo`. Ces chiffres mesurent le travail effectué dans cette condition. La fluidité en Forge ou Travail du cuir reste à mesurer sur le client. Le plafond de 3 000 enfants de `UIParent` borne l’inspection des ancres, après la collecte des enfants. [Relectures](https://github.com/aranud87/CraftAutoBuy/blob/0aaf19aacee0f1a10b124a7e3bb9c640cca78e32/CraftAutoBuy/NativeRecipeFilter.lua#L200-L233) · [Parcours des cadres](https://github.com/aranud87/CraftAutoBuy/blob/0aaf19aacee0f1a10b124a7e3bb9c640cca78e32/CraftAutoBuy/NativeRecipeFilter.lua#L809-L861)
- **Infobulle d’un composant au premier survol.** Si les données d’objet arrivent pendant que le pointeur reste immobile sur le composant, la fiche actualise le nom, mais la bulle peut conserver « Objet 2589 ». Un nouveau survol affiche les détails complets. La sonde a rejoué les notifications de mise à jour et le gestionnaire natif de la build 71309. Les lignes de composants disposent de OnEnter et OnLeave, tandis que les lignes de recettes et l’icône du résultat disposent aussi de UpdateTooltip. [Lignes de composants](https://github.com/aranud87/CraftAutoBuy/blob/0aaf19aacee0f1a10b124a7e3bb9c640cca78e32/CraftAutoBuy/NativeRecipeFilter.lua#L643-L689)
- **Fermeture de la fenêtre pendant une recherche couverte.** À la réouverture avec le même métier et exactement le même texte, le signet de défilement peut être repris. La sonde retrouve la ligne 51. Il s’agit d’un choix de continuité à préciser si la fermeture doit remettre la recherche en haut.
- **Portée du contenu.** Un emplacement obligatoire avec plusieurs composants possibles présente encore le premier objet. La disponibilité réelle sur Forever des recettes d’époque SoD classées ailleurs reste ouverte, dont le sort 470349 en Secourisme. La révision fournit les mêmes quatre captures intermédiaires. Le dossier ne contient ni nouveau relevé en jeu sur ce commit, ni journal de taint après fabrication.

## Résultats des contrôles

| Contrôle sur la révision finale | Résultat |
| --- | --- |
| Banc livré, Lua 5.1.5 sous WSL | **119/119**, `ALL PASSED` dans le processus principal. La variante `menu-error` lancée séparément passe **117/117**. Les deux chemins partagent 115 vérifications. |
| Même banc final contre le code plus ancien | Sur `039db58`, quatre échecs avant interruption à la ligne 380. Sur `57aa9ff`, un échec avant interruption à la ligne 479. Une garde ajoutée uniquement dans une copie de la sonde permet d’isoler les sept dernières assertions. Six échouent sur `57aa9ff`, le contrôle positif sur l’objet concerné passait déjà. Les sept passent sur `0aaf19a`. |
| Syntaxe Lua et analyse statique | **41/41** fichiers acceptés par le compilateur. Luacheck 1.2.0 donne **1 987 avertissements, zéro erreur**, contre 1 994 sur `039db58`. |
| Suite Python historique de la 1.5.3 | **47/47** avec Python 3.12.0. Contrôleur de langues réussi sur **12 packs, 356 clés, 41 fichiers Lua**. Les neuf échecs précédents restent résolus. |
| Spécifications Lua historiques de la 1.5.3 | **64/65 fichiers** passent. L’unique échec est le contrôle de version dans `tests/localization_spec.lua:231`, qui ne reconnaît pas le suffixe `-alpha`. |
| Scripts de packaging | Sur mini-addon de contrôle, 10 vérifications du ZIP et 12 du script Windows passent. Le vrai ZIP de cette alpha a été vérifié séparément ci-dessous. |

Le banc embarqué est reproductible sur Linux/WSL. Le lancement automatique du second processus utilise `/dev/null` et une commande shell qui ne protège pas un chemin d’interpréteur contenant des espaces. Cela concerne le lancement du banc sur Windows natif. Les suites historiques privées ont été exécutées hors dépôt. [Banc de test distribué](https://github.com/aranud87/CraftAutoBuy/blob/0aaf19aacee0f1a10b124a7e3bb9c640cca78e32/audit/1.6.0-alpha/harness/run.lua)

## Intégrité de l’archive et des preuves

La branche distante et le clone indépendant désignaient tous deux `0aaf19aacee0f1a10b124a7e3bb9c640cca78e32` lors du contrôle. Depuis `039db58`, quatre commits ont été ajoutés. Le diff du seul dossier installable porte sur 16 fichiers, avec 275 ajouts et 82 suppressions de lignes.

| Archive contrôlée | Fichiers et vérification | SHA-256 |
| --- | --- | --- |
| GitHub Codeload au commit complet | 70 fichiers. Chaque chemin et chaque contenu correspondent à l’arbre Git. | `6e0c4b2a411b6f30fafacc6cf36a542cd589a077ce6638526d58cac51f21f32f` |
| ZIP installable reconstruit en UTC | 45 fichiers sous `CraftAutoBuy/`, manifeste `Interface 16001`, version `1.6.0-alpha`. Chacun correspond à son objet Git. **L’empreinte est exactement celle annoncée par Claude.** | `7e6d29d92495cd35629e296009937ef6ef599a87131acf7ec8c73388d6ffeea5` |

Avec le même Git 2.56.1 pour Windows, la reconstruction en heure locale donne `d22cb1755321a572b92ebb9eaf15ae6f62e645b6d732706485304e2d27619c06`. L’entrée du dossier porte 03:56:44 au lieu de 02:56:44 en UTC. Les 45 contenus extraits sont identiques dans les deux cas. Il a suffi de fixer le fuseau pour reproduire exactement l’empreinte demandée.

```sh
TZ=UTC git archive --format=zip -o CraftAutoBuy-1.6.0-alpha-0aaf19a.zip 0aaf19aacee0f1a10b124a7e3bb9c640cca78e32 CraftAutoBuy
lua5.1 audit/1.6.0-alpha/harness/run.lua CraftAutoBuy
```

Le fichier des 28 remarques historiques est bien présent, avec 9, 7 et 12 remarques dans ses trois sections. Un renvoi documentaire reste cassé dans l’explication des échecs Python au chemin de la « sortie brute ». Le journal publié a été renommé et ses chemins personnels ont été remplacés par `%TEMP%`, comme l’explique le LISEZMOI. Les résultats restent lisibles. [Journal public au bon chemin](https://github.com/aranud87/CraftAutoBuy/blob/0aaf19aacee0f1a10b124a7e3bb9c640cca78e32/audit/1.6.0-alpha/controles-python/039db58-tests-python-sortie.txt) · [Précision sur la copie publique](https://github.com/aranud87/CraftAutoBuy/blob/0aaf19aacee0f1a10b124a7e3bb9c640cca78e32/audit/1.6.0-alpha/controles-python/LISEZMOI.md)

L’analyse et les essais ont été effectués sur des copies temporaires, sans intervention dans le jeu ni sur le dépôt de travail. [Archive source examinée](https://codeload.github.com/aranud87/CraftAutoBuy/zip/0aaf19aacee0f1a10b124a7e3bb9c640cca78e32) · [Réponse de Claude](https://github.com/aranud87/CraftAutoBuy/blob/0aaf19aacee0f1a10b124a7e3bb9c640cca78e32/audit/1.6.0-alpha/REPONSE-CONTRE-AUDIT.md)

