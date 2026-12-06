# Contrôles Python de localisation (contre-audit Codex)

Ces contrôles ont été lancés par Codex avec le contrôleur et les tests privés
de la 1.5.3 : `scripts/check_locales.py` et `tests/test_locales.py`. Ils ne
sont pas dans ce dépôt.

| Commit | Suite complète | `test_locales.py` seul |
| --- | --- | --- |
| `039db58` | 47 méthodes, 9 échecs | 8 méthodes, 9 échecs |
| `aae0c1d` | 47 méthodes, OK | 8 méthodes, OK |

**Cause des 9 échecs.** Le contrôleur ne voyait pas les deux aides des radios,
lues par `L[RADIO_HELP[value]]`. Il signalait donc
`NATIVE_RECIPES_LEARNED_HELP` et `NATIVE_RECIPES_UNLEARNED_HELP` comme
inutilisées, et ces deux lignes s'ajoutaient à la sortie attendue de chaque
scénario. Le commit `69e8aa9` les lit directement (`radioHelp`), ce qui résout
les 9 échecs.

## Fichiers

- `controles-langues-039db58-aae0c1d.md` : l'explication de Codex, inchangée.
- `039db58-tests-python-sortie.txt` : la sortie brute sur `039db58`.
  - Ce dépôt est public : le dossier temporaire Windows, qui contient le nom
    du compte, est remplacé par `%TEMP%\`.
  - Ce n'est donc pas une copie octet pour octet, contrairement à ce
    qu'indique l'explication de Codex, qui la désigne sous son nom d'origine
    `CraftAutoBuy-039db58-tests-python-sortie-originale.txt`.
  - sha256 de l'original non expurgé :
    `13a40203ed3f34850e067a58b3000da7806a771480c60cc4893b9c64136cb2f4`.

## Encore ouvert

D'après le contre-audit, une spécification Lua locale de la 1.5.3 échoue
(64/65) : elle reconnaît les suffixes de version stable et bêta, mais pas
`-alpha`. Elle aussi est absente du dépôt. Il faut l'adapter de son côté pour
accepter `1.6.0-alpha`, la version demandée pour cette branche.
