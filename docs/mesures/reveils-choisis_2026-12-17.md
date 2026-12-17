# Réveils choisis par l'agent : mesures (11 et 17 déc. 2026)

Variante du mode autonome `rythmes.choix_agent: true` (étape 16 ter, décidée le 11 déc.).
Comparaisons brutes : `comparaison_2026-12-11_1132.md` (C0, 5 graines) et
`comparaison_2026-12-11_1418.md` (C1, graine 42).

## C0, 5 graines (42, 7, 1, 2, 3), 60 agents, 60 jours

Règle des réveils : rythme du rôle ±1 selon l'intérêt (`programme_par_regle`), plafonné à 4.
Moins de réveils, diffusion plus précoce : au jour 30, 28,0 ± 22,5 porteurs avec les réveils choisis
contre 12,2 ± 15,4. Pic moyen de même hauteur (48,8 contre 49,8) ; au jour 60, 45,2 ± 3,4 contre
36,4 ± 10,0. La dispersion entre graines reste forte (pics entre J23 et J60 dans les deux séries) :
l'écart de démarrage est à confirmer.

## C1, graine 42, 60 agents, 60 jours

| | Réveils du rôle (`20261207-213444-dev-autonome-s42`) | Réveils choisis (`20261211-113622-dev-autonome-choix-s42`) |
| --- | --- | --- |
| Version du monde | 2026-11-10b (sans agenda des lieux) | 2026-12-08 (avec agenda) |
| Réveils | 9 240 | 4 645 |
| Appels LLM | 705 | 902 (+28 %) |
| Tokens en entrée / en sortie | 1 072 766 / 75 781 | 1 451 018 / 130 570 |
| Prompts réduits | 19 % | 81 % |
| Durée | 1 403 s | 2 309 s |
| Pic (jour, porteurs) | J59, 41 | J51, 47 |
| Premier décollage (≥ 5 porteurs) | J23 | J10 |
| Informations manquées | 179 | 305 |
| Incidents, replis, violations temporelles | 0, 0, 0 | 0, 0, 0 |
| Rejeu `--verifier` | identique | identique |

Les deux runs ne simulent pas le même monde (l'agenda des lieux est arrivé entre les deux) :
les écarts de diffusion ne s'attribuent pas aux seuls réveils choisis.

## Ce que les modèles choisissent (programme du lendemain, run C1)

| Palier | Décisions | Réveils demain (moyenne) | Réveils aujourd'hui (moyenne) | Heures pile ou demie | Avant 06:00 | Heures les plus choisies |
| --- | --- | --- | --- | --- | --- | --- |
| petit (1.7b) | 518 | 1,01 | 0,02 | 100 % | 0 % | 08:00, 10:00, 07:00 |
| moyen (4b) | 305 | 1,01 | 0,04 | 43 % | 48 % | 02:15, 03:15, 04:15, 01:30 |
| grand (8b) | 79 | 1,32 | 0,72 | 87 % | 11 % | 10:00, 11:00, 14:30 |
| règles (fidèles, vendeurs…) | 387 | 1,97 | 1,19 | 5 % | — | — |

Lecture :

- Les modèles prennent presque toujours le minimum autorisé : un réveil le lendemain, aucun le jour
  même. Les agents se réveillent donc deux fois moins, mais réfléchissent plus souvent (chaque réveil
  avec motif conduit à un appel), d'où 28 % d'appels en plus.
- Le 1.7b choisit des heures rondes du matin ; le 8b varie davantage et seul garde des réveils le
  jour même.
- Le 4b place près de la moitié de ses réveils en pleine nuit (02:15, 03:15…), sans rapport avec la
  plage de son rôle, que le prompt ne donne pas.
- La consigne des réveils allonge le prompt : 81 % des prompts sont réduits contre 19 %.

Analyse faite sur le Parquet du run (lecture seule, sans appel LLM).
