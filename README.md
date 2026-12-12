# CraftAutoBuy

**[Download on CurseForge / Télécharger sur CurseForge](https://www.curseforge.com/wow/addons/craftautobuy)**

Crafting planner and inventory overview for **World of Warcraft: Forever**.
Version **1.7.1-beta.r3** supports Forever 1.60.1 build **71346**, like 1.6.1-beta.
It fixes the merchant basket staying blocked after a CAB craft whose last
confirmation is missing, and a job left in that state now says how to end it.
CraftAutoBuy does not automatically start another crafting batch. If a
confirmation is missing, check your bags before clicking Craft or Buy again.

**Still in beta.** On both profession pages, the tooltip follows the quantity
while you type. If the action changes during a click, check the new quote and
wait a second without clicking. A late craft event can cancel orders that
haven’t been sent yet. Check for deliveries already on their way. When the
basket shows **Stopping purchase · checking the last lot**, wait for the result.
In the first second after **Craft**, if a cast has started and has no end
signal yet, **Stop** keeps tracking it even if the spell bar cannot be read.
Between casts or after that second, **Stop** may end tracking while the batch
continues. Press Escape if needed. Capture `/cab debug` before abandoning a
job with missing confirmations. If you have unexplained extra items, check your
bags, abandon the job and start a new one for the amount you still need.

CAB can read your learned recipes while your profession windows are closed.
When you update on build 71346, your saved catalogue stays visible while CAB
checks your spellbook once for recipes you have learned or forgotten. Later
logins reuse the refreshed catalogue. Earlier supported builds keep their recipe data.

**New in 1.7.0-beta: the merchant basket.** At any merchant, a large window
framed like the merchant window (without the portrait) opens beside it and lists
every offer on every page. The **Basket** button under the merchant window
closes or reopens it; untick **Open the basket at merchants** in the
**CraftAutoBuy** button's menu to open it only with that button, from the next
visit. Type how many items you want (in items, by whole
merchant packs), check the line totals, the total and the bag slots needed and
free, then click
**Buy** once: CAB buys lot by lot, waits for each delivery and its payment, and stops at the
first Escape or step. A stop with a lot on its way keeps checking that lot,
then offers the rest at the same merchant; nothing is bought without a new
click. Offers paid with tokens or items, or that the game asks to confirm,
stay in the native window.

When you reopen a profession, Blizzard selects the recipe. When a search is
longer than the visible list but no longer than about 150 recipes, CraftAutoBuy
scrolls the native recipe list inside its own frame, so the list stays on the
same row after crafting. A longer search, gamepad mode, or the first craft after
opening a recipe from a link can still bring the list back to the top.
CraftAutoBuy groups count updates for filtered recipes. Brief pauses can still
occur during crafting, including when the search field is empty.

**New in 1.6.0-beta:** the **Filter** menu of the native recipe list starts
with **Recipes: Learned / Unlearned**. **Learned**, the default, leaves
Blizzard's list unchanged. **Unlearned** covers the list with the recipes of the
open profession that you have not learned yet, as the game lists them for your
character, without the Classic Season of Discovery recipes that the client
still lists but Forever does not offer. Hover over an unlearned recipe to see
its reagents, or click it to show its details in place of the recipe sheet;
Shift-click links it in chat. Unlearned recipes cannot be crafted. The choice
is saved per character. The filter is off in gamepad mode and for linked,
guild or NPC professions. The reset button of the Filter menu returns to
**Learned**.

On a newer Forever **1.60.1** build with the same interface, CAB can show a
provisional catalogue while your profession windows are closed. It displays the
build number and lists the professions to open. Open each one once and CAB reads
its full recipe list, including newly added recipes, without clicking through them.

Deposit crafting reagents at your personal bank or withdraw the materials for
a selected recipe from its CAB tab. Clicking a recipe can open its profession.
At a vendor, choose whether to use your bank stock and check the quantities and
price before buying. In the profession window, **To buy** updates when the game
resets the craft quantity to one after a batch.

In the CAB tab, the recipe icon shows how many items one craft produces when it makes more than one. Recipes with a variable yield show a range.
**Craft × N** shows how many executions the next click will request. For
intermediate recipes, the tooltip names the recipe and the number of crafts in the next batch.
In the CAB tab, **Max** fills in the planned quantity, up to **1,000 crafts**
of the selected recipe. The same cap applies when you type the quantity.

For a transmute with a cooldown, such as Iron to Gold, CAB offers at most one craft when it is ready. In the CAB tab, a line under the profession name shows the cooldown that follows a craft, with the duration given by the game. While its known cooldown is running, it counts as zero even when you view another profession. This also applies to intermediate crafts. Recipes with charges use the charge count reported by the open profession. CAB remembers these cooldowns for the character, including after a `/reload` or a new login. A cooldown CAB did not note (started without it, shared with another recipe, or lost when the game closed abruptly) is only known once its profession is open: open it before relying on **Max** or the purchase quote.

The ready alert, its sound, and the floating window are on by default. You can change them in **`/cab` → Transmutations**. The alert appears once per completed cooldown, including when a tracked cooldown finishes while you are logged out. For characters who know Alchemy, the window shows each transmutation’s icon and its time remaining or **Ready**, even when CAB is closed. Hover over the icon for the recipe and over the small bag for the reagents needed for one craft and their availability in your bags, bank or at vendors. Unlock the window to move it or to drag the handle in its bottom-right corner. The handle sets how many recipes sit side by side. The height follows the rows, and near the bottom of the screen the window moves up to show them. If the rows are taller than the screen, a scroll bar appears and the mouse wheel scrolls whole rows. The number of columns, position, lock and opacity are saved per character. Shared transmutation cooldowns are verified separately for each build. After you make an Arcanite Bar on Forever builds 71037 and 71091, the other learned recipes that share its cooldown show the same countdown. Iron to Gold and Mithril to Truesilver each keep their own timer. Open Alchemy to check a cooldown marked **Unknown**.

## Download and updates

Get the ready-to-install addon and its updates from
**[CurseForge](https://www.curseforge.com/wow/addons/craftautobuy)**.
This GitHub repository hosts the source code, issue tracker and release notes.

- **CAB catalogue:** craftable recipes across your professions, favorites,
  search, bank and skill progression filters.
- **Plan, buy, craft:** account for vendor supplies and learned intermediate
  recipes. Purchases and crafting happen when you click their action buttons.
- **Stock v2:** bags and personal bank side by side, Components/All and profession
  filters, aligned inventory totals, storage capacity and bag upgrade estimates.
- **Preferences:** display settings and scroll positions saved per character;
  twelve supported languages.

Open your bank once to record its contents, then consult that snapshot away
from the bank. Bag upgrade estimates are simulations and do not move items.
If **Reading bank contents…** persists across visits after you removed a bank
bag that held reagents, equip a bag in that same slot. An empty bag is enough
for CAB to read the slot again.

| Chat command | What it does |
|---|---|
| `/cab config` | Opens the settings, just like `/cab`. |
| `/cab scan` | Rereads the recipes in your open profession window. |
| `/cab debug` | Shows versions, selection, catalogue and unlearned recipe counts. After a craft, it also shows pending confirmations, up to two summaries and 32 log entries. A late success stays with the original batch even after a refused retry. Reloading or logging out clears the log. |
| `/cab vendor <itemID>` | Toggles whether CAB treats that item as a vendor supply for this character. Enter the item's positive whole-number ID; any other number changes nothing. |

[Documentation (French)](CraftAutoBuy/README.md) ·
[Release notes](https://github.com/aranud87/CraftAutoBuy/releases) ·
[Report a bug](https://github.com/aranud87/CraftAutoBuy/issues)

## Français

**[Téléchargement et mises à jour sur CurseForge](https://www.curseforge.com/wow/addons/craftautobuy)**

CraftAutoBuy facilite la préparation des crafts et la consultation du stock
dans **World of Warcraft: Forever**. La version **1.7.1-beta.r3** prend en charge
le build **71346** de Forever 1.60.1, comme la 1.6.1-beta. CAB retrouve vos
recettes apprises même quand les métiers sont fermés. À la mise à jour sur ce
build, votre catalogue reste visible pendant que CAB relit une fois le grimoire
pour tenir compte des recettes apprises ou oubliées. Les connexions suivantes
réutilisent ce catalogue. Les anciens builds pris en charge conservent leurs
données de recettes. La 1.7.1-beta.r3 corrige le panier bloqué après une
fabrication lancée par CAB dont une confirmation manque ; un projet dans ce cas
dit désormais comment en sortir. CraftAutoBuy ne lance aucune fabrication sans
votre clic : si une confirmation manque, vérifiez vos sacs avant de cliquer à
nouveau sur Créer ou Acheter.

**Encore en bêta.** Dans les deux fenêtres de métier, l’infobulle suit la
quantité saisie. Si l’action change pendant un clic, vérifiez le nouveau devis
et attendez une seconde sans cliquer. Un signal tardif de fabrication peut
annuler les commandes qui ne sont pas encore parties. Vérifiez les livraisons
en route. Si le panier indique **Achat en cours d’arrêt · vérification du dernier
lot**, attendez le bilan. Si la barre de sort est illisible, **Arrêter** peut
abandonner le suivi sans interrompre le sort. Appuyez sur Échap s’il continue.
En cas de confirmation manquante, capturez `/cab debug` avant tout abandon. En
cas d’excédent inexpliqué, vérifiez vos sacs, abandonnez le projet et créez-en
un pour la quantité encore nécessaire.

**Nouveauté de la 1.7.0-beta : le panier chez les marchands.** Chez n’importe
quel marchand, une grande fenêtre au même cadre que celle du marchand (sans
portrait) s’ouvre à côté d’elle et liste toutes les offres, toutes pages
comprises. Le bouton **Panier** sous la fenêtre du marchand la ferme ou la
rouvre ; décochez **Ouvrir le panier chez les marchands** dans le menu du bouton
**CraftAutoBuy** pour ne l’ouvrir que par ce bouton, à partir de la visite
suivante.
Saisissez le nombre d’objets voulus (par paquets entiers du marchand), vérifiez
les totaux, le total, les emplacements nécessaires et libres, puis cliquez une
seule fois sur **Acheter** : CAB achète lot par lot, attend chaque livraison
et son paiement, et s’arrête au premier Échap ou au premier pas. Un arrêt avec un lot en route
continue de vérifier ce lot, puis propose le reste chez le même marchand ;
rien n’est acheté sans un nouveau clic. Les offres payables en jetons ou en
objets, ou que le jeu demande de confirmer, restent dans la fenêtre native.

À la réouverture d’un métier, Blizzard sélectionne la recette. Pendant une
recherche qui dépasse la liste visible sans excéder environ 150 recettes,
CraftAutoBuy fait défiler la liste native dans son propre cadre : après une
fabrication, la liste reste à la même ligne. Pour une recherche plus longue,
en mode manette, ou à la première fabrication qui suit l’ouverture d’une
recette par un lien, elle peut encore revenir en haut.
CraftAutoBuy regroupe les mises à jour des compteurs de la liste filtrée.
De brèves saccades peuvent encore survenir pendant la fabrication, même avec la recherche vide.

**Nouveauté de la 1.6.0-beta :** le menu **Filtre** de la liste native des
recettes commence par **Recettes : Apprises / Non apprises**. **Apprises**, le
choix par défaut, laisse la liste de Blizzard inchangée. **Non apprises**
recouvre la liste avec les recettes du métier ouvert que vous n’avez pas encore
apprises, telles que le jeu les indique pour votre personnage, sans les
recettes de la Saison de la découverte de WoW Classic que le client liste encore
mais que Forever ne propose pas. Survolez une
recette non apprise pour voir ses composants, ou cliquez dessus pour afficher
sa fiche à la place de celle du métier ; Maj-clic la lie dans la discussion.
Une recette non apprise ne peut pas être fabriquée.
Le choix est mémorisé par personnage. Le filtre est désactivé en mode manette
et pour les métiers liés, de guilde ou de PNJ. Le bouton de réinitialisation
du menu Filtre revient à **Apprises**.

Sur un nouveau build de Forever **1.60.1** qui conserve la même interface,
CAB peut afficher un catalogue provisoire quand vos métiers sont fermés.
Il indique le numéro du build et les métiers à ouvrir. Ouvrez chacun une fois
pour que CAB lise toute sa liste, nouveautés comprises, sans que vous ayez
à sélectionner les recettes une par une.

Déposez les composants à la banque personnelle ou retirez les ingrédients
d’une recette depuis sa fiche CAB. Un clic sur la recette peut ouvrir son
métier. Chez le marchand, choisissez si le devis tient compte de la banque
et vérifiez les quantités et le prix avant l’achat. Dans la fenêtre du métier,
**À acheter** se met à jour quand le jeu ramène la quantité à une fabrication
après un lot.

Dans l’onglet CAB, l’icône de la recette affiche le nombre d’objets produits par fabrication quand il dépasse un. Si la quantité varie, l’icône indique une fourchette.
Le bouton **Créer × N** affiche le nombre de fabrications du prochain clic.
Pour un intermédiaire, l’infobulle indique la recette et le nombre de fabrications du prochain lot.
Dans l’onglet CAB, **Max** remplit la quantité prévue, jusqu’à **1 000 fabrications**
de la recette choisie. Ce plafond vaut aussi pour la quantité saisie à la main.

Pour une transmutation à recharge comme Fer en Or, CAB propose au plus une fabrication quand elle est prête. Sous le nom du métier, sa fiche indique la recharge qui suit une fabrication, avec la durée que donne le jeu. Tant que sa recharge est connue et en cours, elle compte pour zéro, même si vous consultez un autre métier. Cela vaut aussi pour les intermédiaires. Le métier ouvert fournit le nombre de charges des recettes qui en ont. CAB retient ces recharges pour ce personnage, y compris après un `/reload` ou une reconnexion. Une recharge qu’il n’a pas notée (lancée sans lui, partagée avec une autre recette, ou perdue lors d’un arrêt brutal du jeu) n’est connue qu’une fois son métier ouvert : ouvrez-le avant de vous fier à **Max** ou au devis d’achat.

L’alerte, le son et la fenêtre flottante sont activés par défaut. Vous pouvez les régler dans **`/cab` → Transmutations**. L’alerte apparaît une fois par recharge terminée, y compris à la reconnexion si une recharge suivie a expiré pendant votre absence. Sur un personnage qui connaît l’Alchimie, la fenêtre affiche l’icône de chaque transmutation et le temps restant ou **Prêt**, même quand CAB est fermé. Survolez l’icône pour voir la recette et le petit sac pour connaître les composants requis pour une fabrication et leur disponibilité en sacs, en banque ou chez un marchand. Déverrouillez la fenêtre pour la déplacer ou pour tirer la poignée de son coin inférieur droit. Cette poignée règle combien de recettes se placent côte à côte. La hauteur suit le nombre de lignes, et près du bas de l’écran la fenêtre remonte pour les montrer. Si les lignes dépassent la hauteur de l’écran, une barre de défilement apparaît et la molette fait défiler des lignes entières. Le nombre de colonnes, la position, le verrouillage et l’opacité sont mémorisés par personnage. Le partage des recharges de transmutation est vérifié séparément pour chaque build. Après la fabrication d’une barre d’arcanite sur les builds Forever 71037 et 71091, les autres recettes apprises qui partagent sa recharge affichent le même décompte. Fer en Or et Mithril en Vrai-argent ont chacun leur propre minuteur. Ouvrez l’Alchimie pour vérifier une recharge indiquée **Inconnu**.

- **Catalogue CAB :** recettes fabricables de vos métiers, favoris, recherche
  et filtres Banque/Progression.
- **Préparer, acheter, fabriquer :** fournitures PNJ et recettes intermédiaires
  connues prises en compte. Les achats et crafts se lancent au clic.
- **Stock v2 :** sacs et banque personnelle en parallèle, filtres Composants/Tous
  et métier, inventaire aligné avec totaux, capacités et simulations de sacs.
- **Préférences :** affichage et défilement mémorisés par personnage,
  douze langues disponibles.

Ouvrez la banque une première fois pour enregistrer son contenu et consulter
ce relevé à distance. Les simulations de sacs ne déplacent aucun objet.
Si « Lecture de la banque en cours… » persiste à chaque visite après le retrait
d’un sac de banque qui contenait des composants, équipez un sac dans le même
emplacement. Un sac vide suffit pour que CAB puisse relire cet emplacement.

| Commande de discussion | Effet |
|---|---|
| `/cab config` | Ouvre les réglages, comme `/cab`. |
| `/cab scan` | Relit les recettes de votre métier ouvert. |
| `/cab debug` | Affiche les versions, la sélection, les compteurs du catalogue et des recettes non apprises. Après fabrication, affiche aussi les confirmations en attente, jusqu’à deux résumés et 32 entrées. Un succès tardif reste associé au lot initial même si une relance a été refusée. Le journal est effacé au rechargement ou à la déconnexion. |
| `/cab vendor <ID>` | Active ou désactive le classement de l’objet comme fourniture de marchand pour ce personnage. Remplacez `<ID>` par le numéro entier positif de l’objet ; un autre nombre ne change rien. |

GitHub reste consacré au code source, aux signalements et aux changelogs.
Pour installer l'addon ou le mettre à jour, utilisez CurseForge.

[Documentation complète](CraftAutoBuy/README.md) ·
[Notes de version](https://github.com/aranud87/CraftAutoBuy/releases) ·
[Signaler un problème](https://github.com/aranud87/CraftAutoBuy/issues)
