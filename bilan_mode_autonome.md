# Bilan du mode autonome (étape 16 ter)

7 décembre 2026. Étape terminée en six lots et trois commits sur `main` :

| Commit | Contenu |
| --- | --- |
| `8200533` | Lots 1 à 4 : le mode autonome |
| `98986de` | Lot 5 : correctif et mesures |
| `89307c9` | Lot 6 : documentation |

Détail des mesures : `docs/mesures/autonome_2026-12-07.md`. Récit de l'étape : section 16 ter de
`journal-de-bord.pdf`.

## En bref

Le mode autonome fonctionne. Chaque agent se réveille plusieurs fois par jour à ses propres heures,
lit ses messages le jour même et ne voit jamais le futur. Il coûte autant d'appels LLM que le
synchrone, et le sens que chaque rôle donne au produit ne change pas. Les mesures ont trouvé un
défaut, corrigé et couvert par un test. Les modes synchrone et asynchrone sont restés identiques
tout au long de l'étape.

## Les lots

### Lots 1 à 4 : le mode (commit `8200533`)

Réglages choisis par le binôme le 7 déc. :

| Réglage | Valeur |
| --- | --- |
| Rythme de chaque rôle (section `rythmes`) | une plage d'activité et 2 à 6 consultations par jour selon le rôle ; réveils décalés d'au plus 30 min, avec un générateur à part |
| Délai minimum d'un message | 15 min pour tout message, propos sur place compris ; l'état des autres se voit avec le même délai |
| Plafonds de réflexion | au moins 3 h entre deux réflexions, au plus 3 par jour |
| Délai de réflexion en jours | gardé ; un message direct ou un propos sur place y passe outre, une publication non |
| Notoriété et lassitude | mises à jour au premier réveil du jour |
| Le 8b | il garde sa phase, comme en asynchrone ; les informations manquées sont comptées |

Ce qui a été construit :

- un agenda de réveils, avec une avance conservatrice : un réveil à l'heure w n'est traité que quand
  toute réflexion en cours a dépassé w − 15 min. Aucun agent ne peut donc voir le futur (C6) ;
- une réflexion dure le temps de l'appel de l'agent, sans l'attente du GPU ;
- des souvenirs datés à la minute ;
- `horloge.fin_jour` 1.2, qui compte les réveils, recalculés par le rejeu ;
- le mode est pris en charge par le pont, le menu Godot et `replay.horloges`.

### Lot 5 : mesures et tests (commit `98986de`)

**Hypothèse (C5)**, écrite avant toute mesure : la mode décolle et culmine plus tôt ; les rôles qui
consultent le plus donnent le ton ; il y a moins de 1,5 fois les appels du synchrone ; le sens par
rôle tient.

**Défaut trouvé et corrigé.** En C0, le motif « redécouverte » déclenchait 64 à 88 décisions par run,
pour 1 à 10 oublis seulement.
- Cause : la marque « vient de découvrir le produit » restait levée toute la journée. Chaque réveil
  suivant la relisait comme une redécouverte, et l'agent redécidait sans délai : 69 décisions de trop
  sur 70 pour la graine 42.
- Correctif : une réflexion acceptée consomme cette marque (`agents/base.py`). Un test le couvre.
- Le premier run C1 autonome, lancé avant le correctif, a été arrêté et supprimé.

**Baseline C0** : 3 modes × 5 graines (42, 7, 1, 2, 3), 60 agents, 60 jours.

| Mode | Porteurs au jour 30 | Pic moyen | Décisions |
| --- | --- | --- | --- |
| Synchrone | 6,6 ± 5,9 | jour 52 | 638 |
| Asynchrone | 10,2 ± 9,0 | jour 48 | 672 |
| Autonome | 19,2 ± 22,9 | jour 44 | 988 |

**C1** : run `20261207-213444-dev-autonome-s42`, comparé à deux runs C1 synchrones de même graine.

| Mesure | Synchrone (2 runs) | Autonome |
| --- | --- | --- |
| Appels LLM | 689 et 672 | 705 |
| Durée réelle | 1 483 et 1 382 s | 1 403 s |
| Réveils | – | 9 240 |
| Messages lus le jour même | 0 | 220 |
| Délai médian de lecture | 48 h | 22 h |
| De 5 à 30 porteurs | 19 et 17 jours | 11 jours |
| Information mutuelle rôle × sens, fin (p) | 0,26 (0,010) et 0,40 (0,005) | 0,32 (0,005) |
| Informations manquées | – | 179 |

**Verdict sur l'hypothèse :**

| Point | Verdict |
| --- | --- |
| 1. Décolle et culmine plus tôt | En partie. Oui en C0. En C1, une fois lancée, la montée est 1,5 à 2 fois plus rapide, mais le démarrage est plus tardif : au jour 11, deux réponses du LLM diffèrent. Il faut plusieurs graines pour conclure. |
| 2. Les rôles qui consultent le plus donnent le ton | Non confirmé. Les créateurs dominent, comme déjà en synchrone. |
| 3. Moins de 1,5 fois les appels du synchrone | Confirmé : 1,02 à 1,05 fois. |
| 4. Le sens par rôle tient | Confirmé : mêmes majorités dans chaque rôle. |

### Lot 6 : documentation (commit `89307c9`)

- journal de bord (section 16 ter) et PDF ;
- README (trois modes d'exécution) ;
- CLAUDE.md (règles du mode autonome et décision ouverte) ;
- contexte du projet (journal des décisions, constat ouvert).

## Bilan des tests

| Contrôle | Résultat |
| --- | --- |
| Suite complète (Kafka, Redis, Ollama, Godot) | **383 tests réussis**, dont 377 sans Ollama ni Godot et 6 avec |
| Tests propres au mode | 43 tests : 30 de rythmes (`tests/test_rythmes.py`, 9 fonctions, dont des cas paramétrés) et 13 du mode (`tests/test_autonome.py`) |
| Test ajouté au lot 5 | `test_une_decouverte_n_appelle_qu_une_reflexion` : échoue sans le correctif, réussit avec |
| Lint et format | `ruff check` et `ruff format --check` propres |
| Reproductibilité C0 | 3 runs autonomes de graine 42, dans 3 processus : même flux de 5 268 événements |
| Modes existants | synchrone et asynchrone : même empreinte d'événements avant et après le mode autonome et le correctif |
| Rejeu sans LLM (E3) | fidèle pour le C0 dans les trois modes et pour le run C1 autonome |
| Règles du mode, vérifiées sur les événements du C1 | livraison toujours ≥ 15 min après l'émission ; aucune lecture avant la livraison ; ≥ 184 min entre deux réflexions ; au plus 3 par jour |
| Robustesse du run C1 | 0 incident, 0 relance, 0 repli, 0 violation temporelle |

Les tests de `tests/test_autonome.py` couvrent :
- un propos lu et répondu le jour même, jamais avant 15 min ;
- une longue réflexion qui retarde ce qu'elle produit ;
- l'état des autres vu avec le délai minimum ;
- un message du 8b calculé après le passage d'un agent, compté comme information manquée ;
- les plafonds de 3 h et de 3 réflexions par jour ;
- une publication qui ne contourne pas le délai de réflexion en jours ;
- une découverte qui n'appelle qu'une réflexion ;
- la graine d'appel, inchangée au premier réveil ;
- un souvenir du matin utilisable le soir, jamais avant son heure ;
- la baseline autonome : règles du mode respectées, horloges analysées, résultat identique dans
  deux processus.

## À trancher avant les campagnes

- **La place du mode autonome dans les campagnes** : quelles configurations et combien de graines.
  En C1, plusieurs graines sont nécessaires pour vérifier le point 1 de l'hypothèse.
- **Les 179 informations manquées**, dues à la phase du 8b (25 des 46 messages viennent des
  pharmaciens) : les garder comme coût du mode, ou recalculer le 8b plus tôt.
