# CraftAutoBuy

**Version 1.7.3 pour WoW Forever 1.60.1, build 71427.**

Le panier et les achats depuis une recette tiennent compte de l’arrondi
des remises du marchand. Par exemple, il peut afficher 23 cuivres les cinq
eaux et en facturer 90 pour vingt. Le devis accepté reste le plafond. CAB
vérifie la quantité reçue et le débit avant de valider un montant réduit.
En cas de doute, il peut acheter paquet par paquet. Si un achat reste
à vérifier, contrôle tes sacs et ton argent avant de saisir `/cab reconcile`.

Au premier lancement sur ce build, CAB actualise les recettes et leurs
composants en arrière-plan, même si les fenêtres de métier restent fermées.
Ton catalogue reste visible pendant la lecture. Une fois la lecture terminée,
CAB réutilise le catalogue enregistré. Il est donc normal qu’aucune fenêtre
de progression ne s’affiche au prochain `/reload`.

Le **panier** rassemble les articles de toutes les pages du marchand. Dans
le menu **Filtre** d’un métier, choisis **Non apprises** pour consulter les
recettes qui te manquent. Si tes sacs se remplissent en cours de fabrication,
libère de la place, vérifie la quantité restante et clique sur **Créer** pour
reprendre le lot.

À la réouverture d’un métier, Blizzard sélectionne la recette. Si la sélection
automatique diffère de ton projet en pause, resélectionne sa recette pour
reprendre, ou saisis `/cab stop` pour abandonner le projet. Pendant une
recherche qui dépasse la liste visible sans excéder environ 150 recettes,
CraftAutoBuy fait défiler la liste native dans son propre cadre : après une
fabrication, la liste reste à la même ligne. Pour une recherche plus longue,
en mode manette, ou à la première fabrication qui suit l’ouverture d’une
recette par un lien, elle peut encore revenir en haut.
CraftAutoBuy regroupe les mises à jour des compteurs de la liste filtrée.
De brèves saccades peuvent encore survenir pendant la fabrication, même avec la recherche vide.

Lorsque deux modes d’achat sont possibles, **Acheter** ouvre leur devis :
**Acheter sans utiliser la banque** tient compte des sacs seuls ;
**Acheter le complément** tient aussi compte du stock bancaire connu.
Les quantités réellement achetées, y compris les lots du vendeur, sont indiquées
pour chaque choix. **Annuler** et **Échap** ne déclenchent aucun achat.
Après un complément, les composants bancaires restent à récupérer avant de fabriquer.

Sur les deux pages de métier, l’infobulle de **Créer** ou **Acheter** suit les
changements de quantité et de devis sous le pointeur. Si l’action ou le devis
changent entre l’appui et le clic, CAB peut refuser le clic. Attends une seconde
sans cliquer et relis le détail. Un achat de recette est limité par le montant
total et la quantité par article du devis validé. Le prix de chaque unité peut
varier si une offre change pendant la visite.
L’infobulle du prix détaille aussi les fournitures nécessaires aux recettes
intermédiaires. Dans la fenêtre du métier, un changement de recette ou de
quantité entre l’affichage et le clic demande une nouvelle validation.

Pour une transmutation à recharge comme Fer en Or, CAB propose au plus une fabrication quand elle est prête. Sous le nom du métier, sa fiche indique la recharge qui suit une fabrication, avec la durée que donne le jeu. Tant que sa recharge est connue et en cours, elle compte pour zéro, même si tu consultes un autre métier. Cela vaut aussi pour les intermédiaires. Le métier ouvert fournit le nombre de charges des recettes qui en ont. CAB retient ces recharges pour ce personnage, y compris après un `/reload` ou une reconnexion. Une recharge qu’il n’a pas notée (lancée sans lui, partagée avec une autre recette, ou perdue lors d’un arrêt brutal du jeu) n’est connue qu’une fois son métier ouvert : ouvre-le avant de te fier à **Max** ou au devis d’achat.

**[Télécharger et mettre à jour CraftAutoBuy sur CurseForge](https://www.curseforge.com/wow/addons/craftautobuy)**

Dans l’onglet CAB, l’icône du thé de dorépine affiche **4** pour les quatre thés produits par fabrication. Les recettes à rendement variable affichent une fourchette.

Le champ de quantité définit l’objectif final du projet. Le bouton
**Créer × N** indique la taille du lot qui partira au prochain clic.
Pour un intermédiaire, l’infobulle indique la recette et le nombre de
fabrications du prochain lot.
Pour une recette avec un emplacement facultatif, la fenêtre native conserve
les commandes du jeu et les composants que tu y as choisis. Depuis l’onglet
CAB, le projet utilise les composants obligatoires du schéma de base.
GitHub héberge le code source, les signalements et les notes de version ; les
téléchargements de l'addon prêt à installer sont proposés sur CurseForge.

CraftAutoBuy initialise automatiquement le catalogue des recettes au premier
lancement. Une fenêtre de progression accompagne la lecture en arrière-plan ;
tu peux la masquer et continuer à jouer pendant le chargement.

CraftAutoBuy ajoute un catalogue de recettes fabricables dans la fenêtre des
métiers de **World of Warcraft: Forever 1.60.1**. Il calcule les possibilités
avec les composants en sacs, la banque personnelle connue, les fournitures PNJ
et les recettes intermédiaires apprises.

L'onglet **CraftAutoBuy**, à droite de la fenêtre, regroupe les recettes des
métiers connus. L'onglet **Stock** affiche les sacs et la banque en parallèle,
avec les composants par défaut et une option pour consulter tous les objets.
Les commandes d'achat et de fabrication sont également disponibles dans la
fenêtre habituelle du métier courant.

## L'onglet CAB v2

La liste CAB regroupe les recettes fabricables de tous les métiers connus,
avec deux filtres toujours visibles :

- **Banque**, activé par défaut : prend en compte le stock personnel mémorisé.
  En le décochant, les recettes devenues non fabricables disparaissent de leur
  métier. Si une fabrication reste possible sans banque, la recette reste
  affichée avec sa nouvelle quantité. Le relevé bancaire continue à être conservé.
- **Progression**, désactivé par défaut : en le cochant, seules les recettes
  à la fois fabricables et capables de faire progresser le métier restent
  affichées dans les sections de métier : difficultés orange, jaune ou verte
  selon le jeu. Les recettes de difficulté grise sont exclues. Une chance de
  progression ne garantit pas un point à chaque fabrication. Cette règle
  native s'applique à tous les métiers, sans exclusion manuelle de recettes.

La section **Favoris** reprend les favoris du jeu parmi les recettes apprises
d'objets simples prises en charge par CAB. Les enchantements, les recettes
avec niveaux de qualité et celles sans objet produit ne sont pas inclus.
Ces favoris restent visibles même sans composants ou sans gain de compétence ; leur quantité et leur couleur
suivent la prise en compte de la banque. Une recette non réalisable apparaît
en gris. Les ajouts et retraits se font depuis les favoris natifs du métier.
La recherche s'applique aussi aux favoris. Elle ignore la casse, les accents,
et les espaces et tabulations ordinaires tapées avant ou après le texte. Elle
traite l'apostrophe droite et l'apostrophe typographique de la même façon, et
rapproche des touches du clavier les caractères des noms du jeu : l'espace
insécable devient une espace, les tirets demi-cadratin et cadratin un trait
d'union, et plusieurs espaces de suite comptent pour une.

La liste utilise un seul niveau de sections : **Favoris**, puis un en-tête
par métier, par exemple **Alchimie** ou **Cuisine**. Les recettes apparaissent
directement sous leur métier, sans catégories ni sous-catégories imbriquées.
Chaque en-tête se réduit ou se développe individuellement ; **Tout réduire**
et **Tout développer** agissent sur ces sections principales. Les métiers
sans recette visible sont masqués.

Les filtres, les sections repliées, la dernière recette sélectionnée et la
position dans la liste sont mémorisés par personnage, puis restaurés à la
réouverture, après `/reload` et à la reconnexion, lorsque les recettes sont
encore disponibles. L'absence de données natives de favoris pendant leur
chargement n'est pas interprétée comme une suppression définitive.
Si ces informations ne sont pas encore disponibles après la mise à jour,
ouvre le métier correspondant une première fois pour les actualiser.
CAB mémorise par personnage les favoris déjà lus, indépendamment du catalogue
et de la langue du client : ils réapparaissent quand le catalogue est
reconstruit métiers fermés, et un retrait vu par cette version ne revient pas,
même si un ancien catalogue est restauré. Si tu alternes avec une version
antérieure de CAB, un favori changé sous cette autre version n'est repris ici
qu'à la prochaine ouverture du métier concerné avec cette version. D'ici là,
cette version affiche l'ancien état, et l'autre version le retrouve après
chaque session de celle-ci.
Tant que CAB n'a mémorisé aucun favori, même un favori qu'il ne liste pas,
une ligne grise en tête de liste rappelle d'ouvrir une fois les métiers qui
n'ont pas encore été lus. Quand rien n'est fabricable, ce rappel suit le
message de liste vide, sauf si celui-ci nomme déjà les métiers à ouvrir.

Le filtre Banque ne retire aucun composant et ne permet pas la fabrication
directe depuis la banque. Les fournitures PNJ et les intermédiaires connus
restent pris en compte dans les deux positions de ce filtre. Même avec Banque
décoché, racheter des fournitures déjà connues en banque demande de confirmer
le devis pour le projet en cours.

## Recettes non apprises dans la fenêtre du métier

Le menu **Filtre** de la liste native des recettes commence par
**Recettes : Apprises / Non apprises**. Le choix est mémorisé pour ton
personnage et vaut pour tous ses métiers.

- **Apprises** (par défaut) : la liste de Blizzard reste telle quelle.
- **Non apprises** : un panneau CAB recouvre la liste avec les recettes du
  métier ouvert que tu n’as pas encore apprises. La recherche et le bouton
  **Filtre** restent utilisables au-dessus. Le **✕** de l’en-tête revient aux
  recettes apprises.

Les recettes non apprises viennent de la liste que le jeu fournit pour ton
personnage : CAB n’ajoute pas de recettes d’une autre faction ou d’une autre
classe tirées de son index. Le client liste encore les recettes de la Saison
de la découverte de WoW Classic, que Forever ne propose pas : CAB les écarte. Elles sont rangées par catégorie, dans le même ordre
que la liste native, et suivent la recherche (nom ou niveau d’objet, par
exemple `~25`) ainsi que le filtre **Gain de compétence**. Pour un texte, la
recherche de CAB ne porte que sur le nom des recettes, alors que celle du jeu trouve aussi des
recettes dont le nom ne contient pas le texte cherché. Avec le filtre des recettes fabricables, le panneau est vide puisqu’une
recette non apprise ne peut pas être fabriquée ; les filtres d’emplacement ne
s’y appliquent pas.

Survole une recette non apprise pour voir l’objet fabriqué et ses composants ;
**Maj-clic** la lie dans la discussion. Un clic affiche sa fiche à la place de
celle du métier : l’objet fabriqué, les composants avec la quantité dans tes
sacs, en banque et chez les marchands connus, et l’endroit où l’apprendre quand
le jeu l’indique. Une recette non apprise ne peut pas être fabriquée : la fiche
recouvre aussi les boutons de fabrication. Son **✕** la ferme ; elle se ferme
aussi quand tu reviens aux recettes apprises ou quand le jeu sélectionne une
autre recette, par exemple depuis un lien dans la discussion.

Le panneau appartient à CAB : il ne modifie pas la liste de Blizzard et
fonctionne aussi en combat. Le filtre est désactivé en mode manette et pour les
métiers liés, de guilde ou de PNJ ; la liste de Blizzard s’affiche alors. Le
bouton de réinitialisation du menu **Filtre** revient aussi à **Apprises**.

`/cab debug` indique ce que le jeu liste pour le métier ouvert : recettes
apprises, non apprises et exclues.

## Transferts dans la banque personnelle

Le bouton **Déposer les composants**, à gauche de la recherche de la banque
personnelle native, dépose les composants des sacs ordinaires dans l'ordre du
sac à dos puis des sacs équipés, avant les sacs spécialisés.

Le bouton **Récupérer les composants en banque**, en bas de la fiche recette
de l'onglet CAB, retire les composants disponibles en banque qui manquent pour
la recette et la quantité déjà sélectionnées. Son infobulle détaille les
composants à récupérer, avec les intermédiaires connus calculés par CAB.
Banque fermée, il indique **Banque non ouverte** en grisé. Il reste désactivé
si aucun composant correspondant n'est à retirer.

Le dépôt suit uniquement le marqueur natif **Composant d'artisanat**, sans se
limiter aux métiers connus. Un poisson cru marqué par le jeu peut donc être
déposé même s'il est comestible. Un objet non marqué, comme le jus de melon,
reste dans les sacs même si une recette l'utilise. Si le marqueur ne peut pas
encore être vérifié, l'objet reste également sur place.
La récupération explicite depuis une fiche CAB peut toujours retirer un
ingrédient demandé par cette recette, même sans ce marqueur natif.
Les piles dont la nature reste inconnue sont laissées sur place et signalées.
La récupération reste limitée à la recette apprise affichée dans CAB ; elle
ne nécessite pas de catalogue de recettes non apprises.

Les déplacements se font un par un, avec vérification des quantités avant
le suivant. **Arrêter**, fermer la banque, entrer en combat ou commencer une
incantation interrompt l'opération. Les objets déjà transférés restent à leur
destination. Aucun achat ni aucune fabrication ne démarre après un retrait.
La commande `/cab stop` interrompt également le transfert. Si la banque ne
contient qu’une partie des ingrédients du lot, la fiche permet de retirer la
partie disponible. Si, après ce retrait, il manque encore des composants
qu’aucun marchand connu ne vend, l’infobulle le signale et le message de fin
le rappelle au lieu d’annoncer un transfert terminé. Le retrait ne dépasse
jamais la liste que le bouton affichait au moment du clic : si elle s’est
allongée entre-temps, le premier clic ne déplace rien, le bouton montre la
nouvelle liste et attend un second clic. À la fin d’un retrait, CAB indique ce
que la fiche demande encore en banque ; rien de plus ne part sans nouveau clic.
Le bouton actif devient **Arrêter** pendant le transfert. Changer la recette
ou la quantité annule la récupération en cours ; un nouveau clic est nécessaire.
Une opération non confirmée demande une vérification de l'inventaire avant
un nouveau clic. Les boutons de fabrication CAB et natifs sont bloqués pendant
le transfert.

Les commandes sont intégrées aux fenêtres existantes. Un addon qui remplace
la banque peut masquer le bouton de dépôt natif. Les banques de compte et de
guilde sont exclues. Les interactions avec les addons qui remplacent la banque
ou les sacs peuvent dépendre de leur propre interface.

## Installation

1. Ferme le jeu, puis extrais le dossier **CraftAutoBuy** du ZIP dans
   `World of Warcraft/_forever_/Interface/AddOns/`.
2. Le fichier doit se trouver à cet emplacement :
   `Interface/AddOns/CraftAutoBuy/CraftAutoBuy.toc`.
3. Relance le jeu et active CraftAutoBuy dans la liste des addons.
4. À la connexion, CAB tente de lire les recettes des métiers connus en
   arrière-plan. À la première initialisation, une petite fenêtre de progression
   s'affiche. Elle laisse le jeu utilisable et se ferme automatiquement à la fin.
   Si les données du jeu ne sont pas encore disponibles, CAB indique les métiers
   en attente. Tu peux toujours ouvrir un métier pour actualiser ses recettes.

Aucune dépendance n'est nécessaire. Le dossier de l'addon doit conserver son
nom **CraftAutoBuy**, notamment pour charger son icône.

Le bouton **Masquer**, la croix et **Échap** masquent cette fenêtre pour la
session en cours ; la lecture continue en arrière-plan et tu peux jouer
normalement. La fenêtre ne se réaffiche pas lorsque l'initialisation du
catalogue est complète. Elle sert à suivre le chargement, sans confirmation
obligatoire ni tutoriel.

Cette initialisation ne déclenche aucun achat ni aucune fabrication. Les
composants de l'onglet **Stock** apparaissent après la première lecture des
recettes. L'affichage **Tous** peut consulter les objets en sacs sans attendre
ce catalogue. La banque est indépendante : l'initialisation ne lit pas une banque
fermée et ne remplace pas la première visite nécessaire pour en mémoriser le
contenu.

Sur **Forever 1.60.1**, interface **16001**, CAB utilise un index complet pour
la lecture en arrière-plan. Les builds **70938**, **71037** et **71091** utilisent
l’index d’origine. Les builds **71139** et **71309** utilisent l’index qui ajoute
le sort **1294289** aux recettes à vérifier en Travail du cuir. Les builds
**71346** et **71427** utilisent la même liste de sorts. CAB conserve un
profil distinct par build pour actualiser les composants quand ils changent.
CAB consulte le grimoire et la fiche de fabrication du personnage avant d’afficher une recette.
Sur un build plus récent encore non vérifié de la même version et de la même
interface, CAB peut déjà retrouver une partie de tes recettes,
métiers fermés. Le rappel indique le numéro du build et les métiers dont le
catalogue est encore provisoire. Ouvre une fois chaque métier indiqué. CAB lit
alors toute sa liste, y compris les recettes ajoutées par la mise à jour, sans
que tu aies à les sélectionner une par une.

## Acheter puis fabriquer

Dans les composants, la première quantité est le stock réellement présent en
sacs ; le nombre après `/` reste le besoin d'une fabrication. Les sources sont
séparées : **banque en bleu**, **marchand en jaune**, avec le besoin **À acheter**
pour le lot sélectionné. Dans la fenêtre du métier, si le jeu ramène la quantité
à une fabrication après un lot, **À acheter** indique aussitôt ce qui manque
pour cette fabrication. Les recettes de la liste conservent leur compteur de
fabrications possibles. Les quantités ne sont plus mélangées entre parenthèses.

Tu peux acheter les fournitures PNJ manquantes **avant** de récupérer les autres
ingrédients en banque. Le devis tient compte du stock bancaire connu pour éviter
de racheter ce qui s'y trouve déjà. Après cet achat, récupère les composants
nécessaires puis lance la fabrication par un nouveau clic ; l'achat seul ne
fabrique rien.

Si une recette demande des fournitures de plusieurs vendeurs, **Acheter ici**
achète uniquement les composants disponibles chez le marchand ouvert. Le prix
affiché concerne cet achat ; les besoins auprès des autres vendeurs restent
visibles sur la recette. Rends-toi chez le vendeur suivant puis clique à nouveau.
Changer de vendeur ne déclenche aucun achat et un achat partiel ne lance pas
la fabrication.

1. Sélectionne une recette dans le métier habituel ou dans l'onglet CAB.
2. Choisis la **quantité** souhaitée. **Max** remplit seulement cette quantité
   avec le maximum calculé : il n'achète rien et ne fabrique rien. Le calcul
   s’arrête à **1 000 fabrications de la recette choisie**. Dans l’onglet CAB,
   ce plafond vaut aussi pour la quantité saisie à la main.
3. Le clic sur une recette de CAB active son métier avec son sort du grimoire,
   y compris dans les favoris. Passer à une autre recette du même métier ne le
   rouvre pas. Consulter CAB, restaurer une sélection ou changer un filtre
   n'active aucun métier. Si les données restent indisponibles, le bouton
   **Charger le métier** reste proposé ; tu peux aussi ouvrir l'onglet du métier
   à droite, puis revenir dans CAB. Cette activation ne déclenche aucun achat
   ni aucune fabrication et reste bloquée en combat ou pendant une opération.
4. Si des fournitures PNJ manquent, le bouton affiche **Acheter** ou
   **Acheter ici**. Avec l'achat automatique activé, ouvre un marchand qui les
   vend et clique dessus. Le devis porte sur les fournitures de ce vendeur pour
   la quantité choisie.
5. Une fois les ingrédients en sacs, clique sur **Créer × N**. Pour une recette
   limitée à une fabrication par clic, le bouton affiche **Créer × 1** et le
   projet conserve le reste à réaliser. Les charges lisibles du métier actif
   sont prises en compte dans le maximum calculé. Pour des recettes qui se
   convertissent en boucle, comme les transmutations d'essences, ce maximum
   vient d'une recherche bornée : il peut rester sous le maximum réel, jamais
   au-dessus.

**L'achat et la fabrication demandent deux clics distincts.** La réception des
composants ne lance jamais une fabrication. Ouvrir le marchand, consulter une
recette ou activer un réglage n'achète rien.

Si la recette nécessite des intermédiaires connus, ils sont fabriqués avant le
résultat final. **Chaque recette différente demande un nouveau clic.** Par
exemple, un clic peut fabriquer les deux huiles de bouche-noire, puis le clic
suivant le breuvage de respiration aquatique. Les fournitures nécessaires aux
intermédiaires sont incluses dans le calcul et le devis.
Les recettes intermédiaires prises en compte appartiennent au même métier
que la recette choisie.

## Lire les composants

Le détail indique **stock réel en sacs / requis par fabrication**, sans y
ajouter la banque, les achats à venir ou les recettes intermédiaires. Le
compteur des recettes conserve son calcul global, qui réserve les matières
partagées une seule fois.

La liste des composants défile si elle dépasse la place disponible dans CAB.
Dans la fenêtre native, une longue liste passe sur une colonne défilante pour
garder les noms et les sources lisibles, sans recouvrir les coûts ni les boutons.

Sous chaque composant, les indications de source sont séparées :

- **Banque : n**, en bleu : stock personnel connu de ce composant.
- **Marchand : oui**, en jaune : fourniture PNJ reconnue, hors marchand ou pendant le
  chargement de son inventaire.
- **Vendu par ce PNJ / Non vendu par ce PNJ** : disponibilité chez le marchand
  actuellement ouvert, après lecture de ses articles.
- Une quantité marchande indique un stock limité.
- **À acheter : n** : quantité manquante à acheter pour le lot sélectionné,
  intermédiaires compris. Le marchand peut imposer des paquets et donc vendre
  davantage ; le devis détaille alors le surplus.

L'infobulle peut indiquer le dernier vendeur observé. C'est un historique,
pas une garantie de disponibilité actuelle chez ce vendeur ou dans la zone.

Dans les listes, **vert** signifie que les sacs, les achats PNJ et les
intermédiaires connus suffisent ; **bleu** signifie qu'un retrait en banque
est nécessaire. Des fioles en banque ne rendent pas une recette bleue si elles
peuvent être achetées et que les autres matières sont disponibles en sacs.
Les chevrons de progression reprennent les indications de gain de compétence
du jeu ; ils sont distincts de ces couleurs de disponibilité. Le bouton d'action
tient aussi compte du marchand ouvert, du coût et des prérequis de la recette.

## Banque et onglet Stock v2

Ouvre ta banque une première fois pour que CraftAutoBuy enregistre son contenu.
L'onglet **Stock** permet ensuite de consulter les quantités observées, même
loin de la banque. La recherche s'applique aux sacs et à la banque ; elle suit
les mêmes règles que celle de la liste CAB.

- **Composants**, sélectionné par défaut, affiche les ingrédients des recettes
  apprises prises en charge par CAB. Le menu **Métier** peut limiter cette vue
  à Cuisine, Alchimie ou un autre métier connu. Un ingrédient utilisé par
  plusieurs métiers apparaît dans chacun. Ce filtre ne classe pas les ingrédients
  de toutes les recettes non apprises.
- **Tous** montre aussi les autres objets en sacs et dans le relevé bancaire,
  sans dépendre du catalogue des métiers. Le menu Métier est alors désactivé ;
  son choix précédent est conservé pour le retour aux composants.
- L'affichage classique garde deux listes indépendantes. **Inventaire**
  aligne chaque objet sur une ligne commune **Objet / Sacs / Banque / Total**,
  avec un défilement commun. **0** signifie absence connue ; **?** indique une
  quantité inconnue ou à vérifier. Le total n'est affiché que si les deux
  quantités sont connues. Les piles d'un même objet sont additionnées.

Les résumés de capacité indiquent les emplacements totaux, occupés et libres
pour chaque source. Ils comptent tout le contenu, même lorsque les filtres
n'en montrent qu'une partie. Une pile de vingt objets occupe une seule place.
Les places libres des sacs spécialisés sont distinguées des places utilisables
pour n'importe quel objet. La capacité de banque fermée provient du relevé
mémorisé ; une capacité non lue reste inconnue.

Le volet **Capacité et possibilités d'extension** détaille les sacs équipés et
les emplacements bancaires encore déblocables lorsque ces données sont connues.
La taille de sac saisie sert uniquement à comparer un remplacement : le gain
affiché additionne les gains de tous les sacs ordinaires équipés plus petits
que cette taille, hors sac à dos et sacs spécialisés. Deux sacs identiques
sont comptés séparément. Si le type d'un sac plus petit est inconnu, le gain
reste à vérifier. Cette
comparaison ne promet pas qu'un sac de cette taille est possédé ou disponible
chez un marchand. Elle ne remplace, n'achète et ne déplace aucun objet.

Le côté Banque présente aussi le nombre de sacs équipés et leurs tailles.
La même taille saisie calcule leur gain de remplacement, séparément du gain
possible dans les emplacements encore verrouillés (nombre à débloquer x taille).
Le stockage initial de banque n'est pas un sac à remplacer. Les données restent
mémorisées banque fermée ; une lecture inconnue n'est pas affichée comme zéro.

Les filtres, le mode d'affichage et la disposition de Stock sont mémorisés par
personnage. Stock reste une vue de consultation, même pendant une fabrication.

La banque est mémorisée pour ce personnage et conservée après `/reload` ou
reconnexion. Les banques de guilde, de compte et des autres personnages ne sont
pas incluses. Avant toute première lecture, l'addon demande d'ouvrir la banque.
Une lecture incomplète conserve les informations précédentes avec une indication
de vérification nécessaire ; rouvre la banque pour actualiser le relevé.
Si « Lecture de la banque en cours… » revient à chaque visite, regarde si tu
as retiré un sac de banque qui contenait des composants. Si son emplacement
est resté vide et que la quantité d’un de ces composants en banque a baissé,
CAB peut attendre de pouvoir relire cet emplacement avant d’autoriser les
transferts. À la banque, équipe un sac, même vide, dans ce même emplacement.

Avec le filtre **Banque** activé, quand la quantité choisie nécessite des
composants en banque, tu peux aller les récupérer. Si les sacs et les achats
permettent une autre solution, **Acheter** demande de confirmer le nouveau devis,
les lots et le surplus. Quand les deux modes sont possibles, la fenêtre propose
**Acheter sans utiliser la banque** ou **Acheter le complément**, avec les
quantités réellement achetées et leur prix. Ce choix concerne seulement le projet en cours ; il
n'est pas une préférence permanente. Annuler cette confirmation ne dépense rien.
Avec Banque décoché, le calcul reste sans banque, mais cette confirmation est
également demandée avant de racheter des fournitures déjà connues en banque.
L'autorisation porte sur le projet courant et ne s'étend pas aux autres projets.

Ce choix ne remplace pas une matière de base manquante qui ne peut être ni
achetée ni fabriquée avec les composants disponibles. Aucun objet n'est retiré
automatiquement de la banque.

## Coût, lots et marchand

Le coût sous les composants porte sur les **fournitures PNJ manquantes**, y
compris celles des intermédiaires. Les objets déjà possédés ne sont pas valorisés.
Chez le marchand, le devis utilise ses prix et remises actuels. Ailleurs, les
derniers prix observés donnent une estimation ; un prix inconnu reste signalé.

Un clic sur **Acheter** ou **Acheter ici** peut acheter plusieurs composants
différents. Les commandes sont envoyées successivement et leur réception est
vérifiée. Si des fournitures restent à acheter ailleurs, le panier et le devis
sont limités au vendeur ouvert. L'argent doit couvrir ce panier avant le premier
achat ; chaque vendeur supplémentaire demande un nouveau clic.

Chaque article conserve sa propre taille de lot. Deux fioles nécessaires,
vendues par cinq à 20 cuivre, font acheter cinq fioles pour 20 cuivre : les
trois restantes restent en sacs. Il n'existe pas de règle universelle qui
arrondirait tous les composants par cinq.

Le clic fixe les quantités et le montant maximal autorisés pour la phase
d'achat. Les prix, stocks et composants sont revérifiés avant les commandes
suivantes. Un changement peut suspendre le reste du panier ; les achats déjà
effectués sont conservés. La quantité demandée n'est jamais réduite silencieusement.

Si un achat n'est pas confirmé, l'addon évite d'envoyer une commande en double.
Attends cinq secondes après le dernier achat, puis vérifie tes sacs et ton argent.
Si la commande reste en attente, utilise
`/cab reconcile` pour identifier l’article, sa quantité et le prix de l’ordre.
Une livraison tardive reste possible. Si les composants sont arrivés
entre-temps, CAB l’indique et demande de rouvrir le marchand avant tout nouvel
achat. Sinon, après vérification, tu peux confirmer la levée du blocage. Un
nouvel achat exige ensuite un nouveau clic.

## Feu, forge et outils

Les prérequis manquants apparaissent en rouge. **Acheter** peut acheter
les fournitures même sans le feu de cuisine, la forge, l'enclume ou l'outil
nécessaire. Rejoins ensuite le lieu adapté ou récupère l'outil, puis clique sur
**Créer × N**. Arriver sur place ne lance aucune fabrication.

## Arrêter ou changer de recette

Pendant un lot, **Arrêter** peut demander au jeu d’interrompre l’incantation
si CAB reconnaît celle de la recette. Une demande ne confirme pas l’arrêt.
Si le sort continue, utilise **Échap**. Tu gardes les objets déjà fabriqués.

Dans la première seconde après **Créer**, un deuxième clic peut tomber sur
**Arrêter**. Avant le premier début signalé, le projet reste suivi. Si CAB
reconnaît la barre de la recette, il peut demander l’arrêt en gardant le
projet. Si le début a été signalé et que la fin manque encore, mais que la
barre est illisible, ce clic garde le suivi sans interrompre le sort.
Entre deux incantations ou après cette seconde, **Arrêter** peut abandonner
le suivi sans interrompre le lot. S’il continue, appuie sur **Échap**.

Pendant un achat ou une confirmation, le bouton affiche **Annuler**. Une commande
déjà envoyée au marchand peut encore arriver. Le projet en pause reste disponible si
Blizzard choisit une autre recette à la réouverture du métier.

Pendant un achat du panier, **Arrêter** vise d’abord cet achat et garde le
projet. En combat, le clic est sans effet. Tant que l’infobulle promet de
conserver le projet ou signale le combat, le clic ne l’abandonne pas. Le
survol continu prolonge cette protection une seconde après le changement du
texte. Si le pointeur sort puis revient, la marge est de 0,5 s à partir du
changement du texte ou du départ si l’ancien texte était encore visible.

Pour passer directement de **Créer** à **Acheter** ou inversement, espace les
clics d’au moins une demi-seconde. Après **Arrêter**, **Annuler** ou un clic
refusé pour changement de devis, attends une seconde sans cliquer avant de
créer ou d’acheter. Une nouvelle tentative trop rapide peut prolonger cette
attente. Une demande d’arrêt d’une incantation reconnue reste possible.

Un combat, une interruption ou la fermeture du métier peut mettre un projet en
pause. Rétablis les conditions nécessaires puis utilise le bouton d'action
pour reprendre ; aucune reprise de fabrication ne se déclenche toute seule.

Chaque fabrication d’un lot doit être confirmée deux fois : par le jeu, qui la
signale réussie, et par ses objets arrivés dans les sacs. CraftAutoBuy ne lance
aucune fabrication sans ton clic. Avant de proposer de reprendre un lot, il le
garde ouvert dans ces cas :
- une incantation de la recette a commencé sans être signalée réussie ni
  échouée ;
- plus d’objets de la recette sont arrivés que les succès signalés n’en
  expliquent, courrier, banque ou échange compris (sans succès signalé, rien
  n’est compté comme fabriqué) ;
- un lot incomplet vient d’être signalé fini par le jeu : il reste ouvert un
  court instant après la fin de sa dernière incantation, et un succès ou un
  début d’incantation de la même recette arrivé dans les 30 secondes, avant
  qu’un nouveau clic sur **Créer** soit accepté, le rouvre. Une fabrication de
  cette recette lancée hors de CraftAutoBuy dans ce délai peut aussi compter
  dans le projet. CAB annule alors les commandes de composants du projet qui
  ne sont pas encore parties. Vérifie le nouveau besoin avant de racheter.

CAB relit aussi les sacs au clic et avant les commandes de composants du
projet. Une hausse inexpliquée peut remettre le dernier lot en attente, même
si les objets viennent de la banque. Un gain masqué par une sortie, une
fabrication sans aucun signal ou une livraison après le début du lot suivant
peuvent encore échapper à ces contrôles.

Si les sacs sont pleins, le jeu peut signaler un échec silencieux de
l’incantation puis la fin du lot. Quand la file de fabrication est vide,
qu’aucune incantation ne continue et que les comptes concordent, CAB
conserve la quantité restante. Libère de la place, vérifie cette quantité
et clique sur **Créer** pour reprendre. Rien ne redémarre tout seul.

Quand le jeu a signalé la fin du lot, la page affiche « Lot terminé. Attente des
dernières confirmations de la fabrication… » (sans ce signal, le message de la
fabrication reste affiché) ; si rien n’arrive dans les 45 secondes,
« Confirmation absente. Vérifie tes sacs, puis clique sur Arrêter ou saisis
/cab stop pour abandonner ce projet. ». Quand des objets en trop gardent le lot
ouvert, la page affiche « Objets reçus en trop. Vérifie tes sacs, puis clique
sur Arrêter ou saisis /cab stop pour abandonner ce projet. » dès que le jeu a
signalé la fin du lot (sans ce signal, après les 45 secondes) ; le survol du
statut indique leur nombre et l’ancien reste estimé. Si aucune ligne
de statut ne l’affiche à ce moment-là (page native, fenêtre fermée), la
discussion le dit une fois : quelques secondes après ta dernière incantation si
le jeu a signalé la fin du lot, sinon dès les 45 secondes écoulées, même pendant
une autre incantation.
Quand la quantité restante est incertaine, vérifie tes sacs et abandonne le
projet. Si **Créer** et **Max** sont grisés et que la quantité est vide,
clique dans la case entre les flèches, tape la quantité voulue et valide
avec **Entrée**. Cette validation ne lance rien. Quitter le champ ou changer de
page ne valide pas cette quantité. Un clic séparé reste nécessaire pour
acheter ou fabriquer. Un rechargement efface cette protection. Si le reste
est certain, CAB propose ce reste.
Pendant un achat du panier, ces messages rappellent
d’abord qu’**Arrêter** ou /cab stop arrêterait l’achat, sans abandonner le
projet. Rouvrir le métier ne suffit pas. Avant d’abandonner, saisis `/cab debug`.
Il affiche les compteurs de ce lot, jusqu’à deux résumés et les 32 dernières
entrées du journal. Si une relance est refusée, le lot qui peut encore recevoir
un succès tardif et le dernier refus gardent chacun leur résumé.
Fais-en une capture avant tout `/reload` et avant de relancer une fabrication,
en faisant défiler la discussion vers le haut si tout n’y tient pas : elle aide
à comprendre quelle confirmation a manqué, sans garantir de départager toutes
les causes. Vérifie tes sacs avant de cliquer à nouveau sur **Créer** ou
**Acheter**.

## Réglages et langues

Saisis **`/cab`** pour ouvrir les réglages :

- **Achat automatique**, activé par défaut : autorise les achats nécessaires
  au clic sur Acheter, avec un marchand adapté ouvert.
- **Ouvrir les métiers chez les vendeurs de fournitures**, désactivé par
  défaut : ouvre CAB à la prochaine visite d'un marchand qui vend des
  fournitures de craft reconnues. Le contenu du marchand est utilisé, pas son
  titre. Activer l'option chez un vendeur déjà ouvert attend la visite suivante.
- **Langue** : suit le client en mode Automatique, ou utilise le paquet choisi.
  Le changement est immédiat, y compris dans les fenêtres déjà ouvertes.
  CAB mémorise le choix pour ce personnage.

Dans la section **Transmutations**, l’**Alerte de transmutation**, le son et
la **Fenêtre de transmutations** sont activés par défaut. Tu peux régler
chacun séparément. À la fin d’une recharge suivie, le bandeau s’affiche une
fois pendant dix secondes. Le son, s’il est activé, retentit à son apparition.
Si la recharge se termine pendant ton absence, l’alerte s’affiche à la
reconnexion. Sur un personnage qui connaît l’Alchimie, la fenêtre reste
visible quand CAB est fermé. Elle affiche l’icône de la transmutation et
le temps restant ou **Prêt**. Clique sur l’icône pour ouvrir la fiche dans CAB,
même pendant la recharge. Survole l’icône pour lire l’infobulle de la recette,
ou le petit sac à droite pour voir les quantités nécessaires à une fabrication
et leur disponibilité en sacs ou en banque. Un **?** indique une quantité
inconnue. La ligne
**Marchand** apparaît si CAB connaît une source ou si le marchand ouvert
propose le composant. **Stock à vérifier** signale que l’offre du marchand
ouvert reste à confirmer pour une fourniture connue.
Déverrouille la fenêtre pour la déplacer ou pour tirer la poignée de son coin
inférieur droit. Cette poignée règle combien de recettes se placent côte à
côte. La hauteur suit le nombre de lignes, et près du bas de l’écran la
fenêtre remonte pour les montrer. Si les lignes dépassent la hauteur de
l’écran, une barre de défilement apparaît et la molette fait défiler des
lignes entières.
CAB mémorise le nombre de colonnes, la position, le verrouillage et
l’opacité par personnage. Le
catalogue peut afficher les transmutations apprises avant l’ouverture de
l’Alchimie. **Inconnu** indique qu’aucune disponibilité n’a encore été
confirmée. Ouvre ton Alchimie pour la vérifier. Le partage des recharges entre
transmutations est vérifié séparément pour chaque build. Après la fabrication d’une
barre d’arcanite sur les builds Forever 71037 et 71091, les autres recettes apprises
qui partagent sa recharge affichent le même décompte. Fer en Or et Mithril en
Vrai-argent ont chacun leur propre minuteur.

Le mode automatique indique la langue reconnue, par exemple **Automatique
(Français détecté)**. L'anglais sert de repli si la langue est indisponible ou
non détectée, ainsi que pour un texte isolé manquant. Un tel texte ne change
pas l'indication de la langue reconnue.

Les douze paquets fournis sont : français, anglais américain et britannique,
allemand, italien, espagnol d'Espagne et d'Amérique latine, portugais brésilien,
russe, coréen, chinois simplifié et traditionnel. Les noms des recettes, objets
et métiers restent ceux du client WoW, indépendamment de la langue de CAB.

L'interface CAB est prévue pour le clavier et la souris. En mode d'interface
manette, les onglets CAB et Stock sont masqués et les commandes natives du jeu
sont restituées.

## Panier chez les marchands

Chez n’importe quel marchand, le panier s’ouvre avec la fenêtre du marchand,
dans sa propre fenêtre, dans le même cadre que celle du marchand (sans
portrait), à droite de celle-ci. Le bouton **Panier**, placé sous la fenêtre du
marchand, sous le bouton **CraftAutoBuy**, l’ouvre ou la referme, comme son
bouton de fermeture ; fermée, elle le reste jusqu’à la fin de la visite. Pour
qu’elle ne s’ouvre plus d’elle-même, décoche **Ouvrir le panier chez les
marchands** dans le menu du bouton **CraftAutoBuy** : seul le bouton **Panier**
l’ouvre alors, à partir de la visite suivante. Quand le métier est visible,
le panier raccourcit sa liste puis remonte si nécessaire pour dégager les
commandes. Si tu l’as déplacé, il retrouve ta position à la fermeture du métier.
Un double clic sur le titre rétablit le placement automatique.

Sous la liste, la zone du compte rendu et des messages a la hauteur de son
texte, avec toujours une ligne gardée pour le message juste au-dessus du total :
un message d’une ligne qui apparaît ou disparaît pendant la saisie ne déplace pas
la liste.
La fenêtre se déplace par sa barre de titre et garde sa place pour ce
personnage ; un double clic sur la barre la remet à côté du marchand. Elle se
ferme avec le marchand. Sur l’onglet **Rachat**, elle se masque et le bouton
**Panier** est grisé.
Le panier ne dépend d’aucun métier, d’aucune recette ni d’aucun projet : il
sert aussi pour l’eau, la nourriture ou une recette.
Exceptions : un achat, un transfert ou une fabrication de CraftAutoBuy en
cours. Pendant le lot d’une fabrication lancée par CraftAutoBuy, entre deux
objets compris, **Acheter** reste grisé (« Attente de la confirmation de la
fabrication en cours. »). Si une confirmation manque à la fin du lot (le
signal du jeu ou les objets reçus), le projet garde la fabrication en attente
et ne la relance pas de lui-même. Le
panier achète alors normalement, sauf une ligne portant sur l’objet attendu, qui
bloque tout le panier : remets-la à 0 pour acheter le reste, ou abandonne le
projet avec **Arrêter** ou `/cab stop`. Pendant cette attente, **Acheter** reste
aussi grisé pendant une incantation ou une canalisation (« Attends la fin de ton
incantation. »), et encore 5 secondes après si le jeu n’a pas signalé la fin du
lot. Si la barre a été vue, le délai part du premier relevé libre. Quand un lot
rouvert attend un objet encore en commande dans le panier, CAB arrête la suite
de cet achat et vérifie le lot déjà envoyé. Tant que la fabrication attend sa confirmation, toute arrivée de l’objet
fabriqué dans les sacs (achat dans la boutique native, courrier, échange, lot
d’un achat arrivé en retard) compte comme une livraison de cette fabrication,
dans la limite des fabrications que le jeu a signalées réussies. Un même
arrivage peut donc servir aux deux vérifications. Vérifie tes sacs.

Le panier liste toutes les offres du marchand, toutes pages comprises, avec le
prix du marchand (« 25 pc les 5 », « 2 pa l’unité »). Chaque ligne commence à
0. Saisis un nombre d’**objets** : **400** achète 400 objets, quel que soit ton
stock. Les boutons **−** et **+** avancent d’un paquet du marchand ; une quantité
qui n’est pas un multiple du paquet (7 pour un paquet de 5) est refusée avec les
deux choix possibles. Le panier affiche le total de chaque ligne, le total en
pièces, le nombre d’emplacements supplémentaires et, entre parenthèses, les
emplacements libres que ses objets peuvent occuper (en rouge s’ils ne
suffisent pas) : les piles déjà entamées sont remplies d’abord, les sacs
spécialisés et le sac de composants ne reçoivent que ce qu’ils acceptent (une bourse
d’herbes placée dans l’emplacement du sac de composants ne reçoit que des
herbes). Si le prix, la place, le stock du marchand,
ton argent ou la limite d’un objet unique ne permettent pas tout le panier,
**Acheter** reste grisé et la raison s’affiche au-dessus.

Un seul clic sur **Acheter** achète tout le panier, lot par lot, dans la limite
autorisée par le jeu à chaque achat (par exemple 20 fioles). Chaque lot attend
sa livraison dans les sacs et son paiement avant le suivant. CAB réserve
aussi l’argent des composants de recette reçus avant leur débit. Si les
emplacements ordinaires manquent, il essaie de commander en premier les
articles qui ont le moins de choix de rangement. Le jeu choisit l’emplacement
final. Un achat peut donc s’arrêter faute de place.

Le reste est revérifié avant chaque achat. Si l’offre change ou si le reste ne
tient plus, l’achat s’arrête avec son bilan. Vérifie les quantités et le nouveau
total. En cas de prix révisé, attends une seconde puis clique à nouveau si tu
acceptes le nouveau devis. Rien ne repart à la fin du délai.

**Achat direct ou rachat chez le marchand.** Pendant que tu prépares un
achat dans la fenêtre du marchand, le bouton du panier reste grisé. Si CAB
observe la commande, il compare les sacs et le solde. Une erreur affichée
par le jeu ne suffit pas à identifier la commande refusée.

Si tes sacs sont pleins et que tu as déjà 18 fioles sur 20, le paquet de
cinq ne tient pas. Quand les deux lectures des sacs concordent et qu’aucun
objet n’est verrouillé, CAB laisse acheter les autres articles qui tiennent.
Il attend cinq secondes avant de reproposer les fioles si tu libères une case.

Quand un autre addon demande une fraction de paquet, CAB réserve l’argent
et la place pour les paquets entiers. Il compare ensuite la quantité livrée
et le montant payé. Il garde la commande en attente si le prix est illisible
ou si le paiement reste ambigu.

En cas de doute, le panier attend. Pour une recette, les autres articles
restent accessibles si l’argent et la place suffisent aussi pour la commande
en attente. Si un rachat est mal identifié, plusieurs articles peuvent être
retenus. Une liste de rachat périmée ou un prix illisible peuvent empêcher
toute nouvelle commande. Cinq secondes après le dernier achat, vérifie tes sacs et ton argent
avant de saisir `/cab reconcile`. Une commande peut encore arriver. N’accepte
la levée de la retenue qu’après vérification. La commande de discussion
permet aussi de revoir une réserve pour un paiement tardif de composants.
La confirmation ne déclenche aucun achat.

Un apport du même article par une autre voie et une dépense indépendante
peuvent ensemble imiter une livraison. Vérifie les quantités avant de relancer.
Un `/reload` ou une déconnexion efface le suivi des achats externes et
des réserves de session. Évite de les utiliser pour débloquer un achat.

En cas d’attente, `/cab debug` indique combien d’achats externes restent en
cours, le montant réservé aux composants et l’article attendu par CAB.
Le dernier achat externe observé porte un numéro, un
identifiant d’objet si disponible et un état. Les codes `funds` et `space`
indiquent un achat jugé impossible, `invalid-index` un index de rachat
invalide, `pending` une attente, `late` une attente prolongée, `confirmed`
une livraison déduite des observations et `released` une levée manuelle.
Un numéro inchangé ne prouve rien sur un clic que CAB n’aurait pas vu.

Pendant un achat du panier, et pendant les 5 secondes d’attente de son dernier
lot, la grille de la boutique et ses boutons (pages, réparation) sont couverts
et assombris, et l’onglet **Rachat** arrête l’achat. Un objet du marchand
déposé directement dans un
sac n’est pas suivi : attends qu’il arrive avant de cliquer sur **Acheter**.

**Échap**, un pas du personnage, la fermeture du marchand, celle du panier,
l’onglet **Rachat**, le combat ou `/cab stop` arrêtent l’achat. Une zone de
saisie qui prend le clavier (la discussion ouverte par Entrée) ou un achat
préparé ou fait dans la boutique native l’arrêtent aussi avant le lot suivant.
Si ouvrir la discussion vient d’arrêter le panier, le premier `/cab stop` de
cette saisie garde le projet. Relis le message avant de renouveler la commande. Un clic sur
**Acheter** pendant que le personnage se déplace n’achète rien. Si aucun lot n’est en route, le panier redevient modifiable tout de
suite. Sinon, il affiche « Achat en cours d’arrêt · vérification du dernier lot »
et attend ce lot. Le bilan décrit les objets reçus et le reste au moment de
l’arrêt. Si tu modifies une quantité, relis le total actuel avant d’acheter.
Le reste est
proposé dans le panier chez le même marchand, et seul un nouveau clic l’achète.
Une ligne du reste que tu modifies, même à 0, ne revient pas à la visite
suivante.
Un autre marchand commence toujours avec un panier vide. Hors achat, Échap
garde son rôle habituel.

Si un lot reste à vérifier après cinq secondes, CAB conserve la commande et
son montant, même après `/reload`. Il attend les objets et le débit avant tout
nouvel achat. Si CAB reconnaît une livraison tardive, rouvre le marchand
pour continuer. Un achat du même article dans la fenêtre du marchand ou par
un autre addon peut empêcher CAB de distinguer les livraisons.

Attends cinq secondes après le dernier achat, puis vérifie tes sacs et ton
argent. Si le doute persiste, ouvre `/cab reconcile`. La confirmation lève la
retenue sans acheter. Le bilan conserve le lot à vérifier à part. Il ne
l’ajoute pas au reste et ne chiffre plus le reste de sa ligne. Si tu veux
encore acheter cet article, saisis toi-même la quantité. Une commande en
route peut encore arriver. Si la situation a changé entre-temps, la
confirmation peut être refusée. Vérifie de nouveau avant de réessayer.

Les offres payables en jetons ou en objets, celles que le jeu demande de
confirmer (150 po ou plus par paquet), les offres en double et les achats livrés
hors des sacs restent dans la fenêtre du marchand, avec leur raison dans
l’infobulle. Le panier n’est pas proposé en interface manette.

## Commandes de discussion

| Commande | Effet |
|---|---|
| `/cab config` | Ouvre les réglages, comme `/cab` ou `/cab options`. |
| `/cab scan` | Relit les recettes du métier que tu as ouvert. |
| `/cab stop` | Arrête l’action en cours. Si l’ouverture de la discussion vient d’arrêter le panier, le premier arrêt garde le projet. |
| `/cab reconcile` | Examine une commande ou un paiement à confirmer. Attends cinq secondes après le dernier achat et vérifie tes sacs et ton argent. La confirmation ne commande rien. |
| `/cab debug` | Affiche les versions, le métier, la recette et les compteurs du catalogue et des recettes non apprises. Indique aussi les achats en attente, l’argent réservé et le dernier achat externe observé, le cas échéant. Après une fabrication, affiche aussi les confirmations en attente, jusqu’à deux résumés et 32 entrées. Le journal est effacé au rechargement ou à la déconnexion. |
| `/cab vendor <ID>` | Active ou désactive le classement de l’objet comme fourniture de marchand pour ton personnage. Remplace `<ID>` par le numéro entier positif de l’objet. CAB indique le nouveau classement dans la discussion. Un autre nombre (décimal, nul, négatif ou trop grand) ne change rien et n’affiche rien. |

## Licence

Copyright (c) 2026 aranud87. Distribué sous [licence MIT](LICENSE).
