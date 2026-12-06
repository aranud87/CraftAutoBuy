# CraftAutoBuy · Explication des neuf échecs Python de localisation

Le journal d’origine sur `039db58` contient **47 méthodes de test exécutées et 9 échecs**, tous dans `test_locales.py`. En relançant uniquement ce fichier, Python indique **8 méthodes, 9 échecs**. Une méthode teste deux langues avec `subTest` et produit deux entrées distinctes.

Sur cette version, le contrôleur lancé contre l’addon intact produit exactement ces deux diagnostics parasites :

```text
ERROR: enUS.lua: unused key NATIVE_RECIPES_LEARNED_HELP
ERROR: enUS.lua: unused key NATIVE_RECIPES_UNLEARNED_HELP
```

Le code utilisait les deux traductions par `L[RADIO_HELP[value]]`. Le contrôleur historique repère les accès directs de la forme `L.NOM_DE_CLE` et quelques cas particuliers. Il manquait cet accès indirect. [Code audité à 039db58](https://github.com/aranud87/CraftAutoBuy/blob/039db58c3a13be3399552bb5644a5ff591be90e0/CraftAutoBuy/NativeRecipeFilter.lua#L1156-L1179)

## Décomposition exacte dans l’ordre du journal

Le témoin sur l’addon intact attend un code de retour 0 (`tests/test_locales.py:48`). Les huit autres scénarios modifient une copie temporaire et attendent une seule ligne d’erreur précise (`tests/test_locales.py:55`). Dans chacun, le contrôle détecte bien l’erreur introduite, puis la comparaison de la sortie complète échoue parce qu’elle contient également les deux alertes parasites.

| N° | Méthode de test | Périmètre | Attendu et observé sur 039db58 |
| --- | --- | --- | --- |
| 1 | `test_addon_command_cannot_disappear` | koKR | Le test retire le / de /cab dans AUTO_BUY_DISABLED. La commande altérée est bien détectée. |
| 2 | `test_current_release_passes` | Addon intact | Le contrôle doit réussir sans aucune erreur. Code de retour 1 au lieu de 0, uniquement les deux clés HELP. |
| 3 | `test_duplicate_toc_entry_is_rejected` | TOC | Le test ajoute une deuxième entrée Locales/esES.lua. Le doublon est bien détecté. |
| 4 | `test_english_must_load_before_other_packs` | TOC | Le test échange les positions des fichiers enUS et frFR. Le mauvais ordre de chargement est bien détecté. |
| 5 | `test_explicit_line_break_count_is_preserved` | esES | Le test retire un saut de ligne de BANK_OVERRIDE_PROMPT. Le saut de ligne manquant est bien détecté. |
| 6 | `test_missing_translation_is_rejected_in_french_and_another_locale` | frFR | Le test supprime ACTION_BLOCKED_COMBAT de la copie française. Le pack français incomplet est bien détecté. |
| 7 | `test_missing_translation_is_rejected_in_french_and_another_locale` | deDE | Le test supprime la même clé de la copie allemande. Le pack allemand incomplet est bien détecté. La copie française est encore incomplète à cause du sous-test précédent. |
| 8 | `test_pack_present_on_disk_must_be_loaded_by_toc` | esMX | Le test retire Locales/esMX.lua du TOC tout en gardant le fichier sur disque. Le pack absent du TOC est bien détecté. |
| 9 | `test_placeholder_order_is_checked_even_with_same_types_and_count` | itIT | Le test modifie l’ordre des paramètres de format dans CRAFTING_BATCH. L’ordre des paramètres est bien détecté comme incorrect. |

**Pourquoi le cas allemand affiche quatre lignes.** Les sous-tests français et allemand utilisent la même copie temporaire. Lorsque l’assertion française échoue à la ligne 86, l’instruction de restauration à la ligne 87 est sautée. Le sous-test allemand reçoit alors son diagnostic attendu, celui de la mutation française encore présente et les deux faux positifs anglais. Les packs français et allemand de l’addon distribué contiennent bien la clé.

## Vérification après le correctif

Le commit `69e8aa9` rend les deux références explicites dans le code Lua. Sur la branche `1.6.0-alpha` au commit `aae0c1d`, j’ai repris le même contrôleur et la même suite Python historique, dans une copie temporaire. [Accès directs aux deux traductions](https://github.com/aranud87/CraftAutoBuy/blob/aae0c1dd29b30e3ec14508127655cf09ceac252d/CraftAutoBuy/NativeRecipeFilter.lua#L1231-L1234)

| Exécution (Python 3.12.0) | 039db58 | aae0c1d |
| --- | --- | --- |
| Suite locale complète | 47 méthodes, 9 échecs | 47 méthodes, OK |
| `test_locales.py` seul | 8 méthodes, 9 échecs | 8 méthodes, OK |

Sortie du contrôleur sur la branche corrigée :

```text
Locale audit: 12 complete pack(s), 356 English reference keys, 41 Lua files checked; no missing, duplicate or unused keys
```

Les neuf échecs de ce journal sont résolus. Les sept scénarios additionnels évoqués dans la question ne révèlent aucune autre traduction à corriger.

## Pièce originale

[Sortie brute intégrale du contre-audit sur 039db58](CraftAutoBuy-039db58-tests-python-sortie-originale.txt). Le fichier reproduit le journal d’origine octet pour octet, y compris les traces et les sorties des tests d’index de recettes mêlées au début.

Les commandes ci-dessous supposent que le contrôleur et les tests privés de la 1.5.3 ont été copiés avec l’addon, comme lors du contre-audit. Ils ne sont pas distribués dans les deux ZIP.

```sh
python -B scripts/check_locales.py
python -B -m unittest discover -s tests -p "test_locales.py" -v
python -B -m unittest discover -s tests -p "test_*.py"
```
