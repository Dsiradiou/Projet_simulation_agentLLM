# Rapport technique — Mondes vivants, sujet 04 ÉPHÉMÈRE

Projet de 5ᵉ année IABD, EIGSI Casablanca, en binôme. Encadrant : Sohaib Baroud.

**En bref.** Nous simulons un été de 90 jours autour du lancement d'une crème solaire fictive, avec
des habitants tenus par des LLM de trois tailles et des agents à règles. Au run de soutenance
(60 agents dont 42 LLM, mode autonome, graine 42), la mode part 16 jours plus tôt qu'avec des règles
seules, plafonne plus bas, puis recule par lassitude et non par oubli. Les agents ne s'accordent pas
sur un sens unique du produit : chaque rôle tenu par un LLM garde sa propre lecture, ce que la
baseline à règles ne produit pas. Le run tourne en 46 minutes sur un portable, sans incident, et se
rejoue à l'identique sans aucun appel LLM. Ces écarts reposent sur une graine par condition : ce sont
des tendances, à confirmer sur d'autres graines.

## 1. Question et cadre

La question du sujet 04 : comment une tendance naît, culmine et s'éteint, et comment évolue le
**sens** que chaque groupe lui donne. Trois cadres guident les règles et la lecture des résultats :
le seuil d'adoption individuel (Granovetter), la diffusion par influence externe et imitation (Bass),
et l'abandon d'un signe quand il se diffuse trop (Berger et Le Mens). Le sens est une catégorie
fermée — `efficace`, `tendance`, `banal`, `depasse` — pour être mesurable (B1).

## 2. Le monde

- **Produit** : une crème solaire identique pour tous, de la marque fictive **Vaelys** (ingrédient
  nacrelle, indice Halo 4 sur une échelle inventée). Noms validés par un test de contamination
  (0 % de reconnaissance) et lus dans la configuration, jamais en dur. Produit strictement
  cosmétique : aucune allégation de santé.
- **Ville** : lieux de 7 types (pharmacie, plage, piscine, réseaux sociaux, centre commercial,
  terrain de sport, domicile), taille et plan urbain choisis ou tirés avec la graine ; chaque
  habitant vit dans un quartier et fréquente les lieux proches.
- **Monde à règles** : météo saisonnière, stocks par point de vente avec ruptures et réassorts,
  flacons qui s'épuisent selon l'usage, marque concurrente au calendrier fixe (promotion au jour 21,
  article au jour 45), réseau social (abonnés, proches).
- **Population** : rôles LLM répartis en trois paliers selon le rôle et l'expérience (pharmaciens :
  `qwen3:8b` ; créateurs, journalistes, responsable de marque, habitués : `qwen3:4b` ; baigneurs
  occasionnels et sceptiques : `qwen3:1.7b`), plus des agents à règles (fidèles à une autre marque,
  vendeurs, marque concurrente, météo). Le nombre d'agents est un paramètre (C2).
- **Notoriété et lassitude** : au jour 1, 20 % des habitants connaissent le produit ; les autres le
  découvrent par exposition. Sans exposition, la notoriété décroît (oubli) ; la lassitude monte quand
  le produit se répète autour de l'agent. Mêmes règles en C0 et en C1.

## 3. Architecture

Détail, schéma et flux : [`architecture/architecture.md`](architecture/architecture.md) ; contrat
d'événements : [`evenements/`](evenements/README.md) ; justification des choix :
[`choix-techniques.md`](choix-techniques.md).

- Un orchestrateur `asyncio` fait avancer l'horloge simulée, fournit à chaque agent une
  **perception** et publie sa **décision** ; les agents ne lisent ni Kafka ni Redis.
- Tout fait observable est un événement Pydantic versionné sur l'un des 7 topics Kafka ; un
  événement non conforme part dans `sim.dlq` sans arrêter la simulation (F4).
- Un service d'indicateurs, un écrivain d'historique (Parquet) et un pont FastAPI lisent le bus ; la
  scène Godot n'affiche que ce que le pont lui envoie.

## 4. Les agents LLM

- **Prompt par rôle** (consignes, budget de parole, phrase de lassitude), contexte de 2 048 tokens.
- **Sortie imposée** par le paramètre `format` d'Ollama : `justification`, `action` et `sens` fermés,
  `message` facultatif avec son canal, réveils choisis en mode autonome. Une relance, puis repli sur
  une règle ; chaque incident est publié et compté (A4).
- **Appel sur déclencheur** : un agent ne réfléchit que s'il a un motif ; sinon il garde sa décision.
  C'est le principal levier de coût.
- **Mémoire (RAG)** : trois sources — corpus fictif de 37 documents, souvenirs personnels, mémoire
  collective des faits publics de la veille — sélectionnées par un score (pertinence, rétention,
  importance, nouveauté, proximité, moins la redondance pondérée par la lassitude). Toute recherche
  filtre sur la date simulée et le rôle (C6) ; chaque décision publie ses sources (F2).
- **Dérives** détectées par heuristiques et comptées (autre alphabet, personne inventée,
  incohérence action/sens, mention de santé).

## 5. Le temps

Trois modes, choisis par `simulation.mode` ; seul le modèle de temps change entre eux (C5).

| Mode | Principe | Usage |
| --- | --- | --- |
| Synchrone | tous décident à 10:00 sur l'état de la veille | référence, reproductible à graine égale |
| Asynchrone | chacun décide quand une place se libère pour son modèle ; l'heure simulée suit le temps de calcul | étude des agents rapides et lents (C4) |
| Autonome | chacun se réveille à ses heures, relève ses messages, ne réfléchit que sur motif ; un message est lisible 15 min après son envoi | run de soutenance |

Chaque événement porte deux horloges (C3) : `sim_time_occurred` et `sim_time_processed` en minutes
simulées, `wall_time_emitted` en temps réel. En mode autonome, l'avance est conservatrice : un réveil
n'est traité que quand aucune réflexion en cours ne peut encore produire un message lisible avant lui.
Les violations temporelles sont comptées.

## 6. Protocole du run de soutenance

| | C1 : LLM | C0 : règles |
| --- | --- | --- |
| Run | `20261217-160036-soutenance-60ag-s42` | `20261217-165125-baseline-soutenance-60ag-s42` |
| Agents | 60, dont 42 tenus par un LLM | les mêmes 60, rôles LLM décidés par règles |
| Monde | 90 jours, mode autonome, graine 42, plan radioconcentrique | identique (E1) |
| Durée réelle | 46 min | 17 s |

Même monde et même graine : mêmes agents, seuils, quartiers, météo et perturbations. Seule la façon
de décider change.

## 7. Fiabilité et coût (C1)

| Mesure | Valeur |
| --- | --- |
| Incidents, relances, replis | 0 |
| Violations temporelles (C6) | 0 |
| Événements publiés et archivés | 14 897 ; 1 953 indicateurs |
| Rejeu sans LLM | bilan recalculé identique |
| Réveils / décisions / appels LLM | 13 858 / 1 903 / 1 401 (10 % des réveils) |
| Appels par modèle (durée médiane) | 1.7b : 762 (1,3 s) ; 4b : 514 (3,3 s) ; 8b : 125 (2,8 s) |
| Tokens | 2,18 M en entrée, 151 k en sortie (≈ 1 560 et 108 par appel) |
| Temps de calcul LLM | 2 777 s, dont 816 s (29 %) de chargement de modèles, 82 bascules |
| Dérives | 62 décisions sur 1 401 (4,4 %) : 23 alphabet, 21 personne inventée, 16 incohérence, 2 mention de santé |
| Mémoire | 1 857 souvenirs ; 21 % des prompts réduits (54 % au 8b, 16 % au 1.7b) |

## 8. Résultats

### 8.1 Une mode en quatre temps

![Porteurs du produit chaque jour, C1 contre C0](resultats/figures/adoption-c1-c0.png)

- **Latence (J1 à J13)** : la notoriété reste sous le seuil de découverte ; presque personne
  n'achète.
- **Décollage (J14 à J22)** : de 6 à 31 porteurs ; 10 porteurs à J16 en C1 contre J32 en C0.
  Découverte médiane au jour 15 contre 30.
- **Plateau (J22 à J69)** : 27 à 41 porteurs ; ni la promotion concurrente (J21) ni l'article
  concurrent (J45, 79 décisions ce jour-là) ne font fuir les porteurs. Pic de 41 à J69, contre 49 à
  J47 en C0.
- **Déclin (J69 à J90)** : de 41 à 26 porteurs (−37 %). C'est la lassitude (0,58 en fin de run) qui
  fait reculer la mode, pas l'oubli : 2 oublis seulement, notoriété de 0,94 dès J31. La mode recule
  dans les usages, pas dans les esprits. Le déclin final est comparable en C0 (15 porteurs perdus
  contre 16).

Une partie du départ précoce est mécanique : les innovateurs LLM (seuils les plus bas) peuvent
acheter dès leur première décision.

### 8.2 Le sens : pas de consensus, une lecture par rôle

![Sens donné au produit à J90, par rôle tenu par un LLM](resultats/figures/sens-par-role.png)

| Indicateur | C1 | C0 |
| --- | --- | --- |
| Convergence globale `1 − H / log 4` | 0,14 | 0,28 |
| Convergence, rôles LLM seuls | 0,06 | 0,55 |
| Information mutuelle rôle × sens, rôles LLM | 0,28 (p = 0,02) | 0,18 (p = 0,13) |
| Information mutuelle rôle × sens, toute la population | 0,37 (p = 0,005) | 0,48 (p = 0,005) |
| Écart au jour 1 (Jensen-Shannon) | 0,23 | 0,39 |

Le sens ne converge pas : il se segmente par rôle. Avec les LLM, les baigneurs le trouvent
« efficace » (8 sur 17), les habitués « tendance » (6 sur 8), les sceptiques « banal » (6 sur 8) ; le
lien rôle × sens devient significatif dès J15. Avec les règles, ces mêmes rôles finissent presque
tous « tendance » ou « dépassé », et « efficace » n'apparaît jamais. **Nuance** : sur toute la
population, le lien est plus fort en C0, porté par les fidèles et les vendeurs, à règles dans les
deux runs ; le résultat porte sur les rôles tenus par un LLM.

### 8.3 Qui parle

180 messages en C1 (127 sur place, 49 sur les réseaux, 4 directs) contre 305 en C0. Trois
pharmaciens (8b) envoient 47 % des messages ; le palier 1.7b n'en envoie que 3 pour 762 décisions,
mais en lit 642. Des leaders d'opinion émergent des rôles et des budgets de parole, sans règle qui
les désigne ; le bouche-à-oreille sur place compte plus que les réseaux.

## 9. Limites

- **Une graine par condition** : les écarts C1/C0 sont des tendances.
- **318 informations manquées** (dont 45 messages distincts de pharmaciens) : le 8b garde sa phase
  pour la VRAM, et certains messages calculés après le passage de leur destinataire arrivent trop
  tard. Comptées et citées dans `horloge.fin_jour`.
- **Le 8b voit moins de mémoire** : 54 % de ses prompts sont réduits et un tiers de ses décisions
  perd un souvenir.
- **Inventions** : 21 personnes inventées et 2 mentions de santé, détectées et comptées, à relire.
- **L'oubli joue peu** tant que les porteurs n'oublient pas et que l'adoption reste élevée.
- `rag.analyse` ne lit pas encore les runs autonomes.

## 10. Exigences de l'énoncé

| Exigence | Où la voir |
| --- | --- |
| A4 tolérance aux pannes d'agent | `llm/routeur.py`, `sim.incidents`, bilan du run |
| A5 modèle selon le rôle | `configs/default.yaml` (`llm.modeles`), `agents/roles.py` |
| B1 sens partagé fermé, B2 à B4 indicateurs et trace | `llm/sortie.py`, `indicators/`, `indicators.trace` |
| C2 nombre d'agents paramétrable | section `population` des configurations, interface de paramétrage |
| C3 deux horloges, C4 asynchrone, C5 comparaison, C6 pas de futur | `bus/events.py`, `sim/orchestrateur.py`, `replay.horloges` |
| D2, D3 visualisation, inspection, injections | `godot/`, `bridge/`, `docs/pont.md` |
| E1 baseline C0 | `agents/regles.py`, `configs/baseline*.yaml`, `replay.comparaison` |
| E3 rejeu sans LLM | `replay/`, `python -m replay.rejeu <run_id> --verifier` |
| E4 mesure du coût | coûts par appel dans chaque `agent.decision`, totaux du bilan |
| F2 sources, F3 stockages, F4 schémas versionnés, F6 traçabilité | `rag/`, `docs/architecture/`, `docs/evenements/`, `caused_by` |

## 11. Reproduire

```powershell
# rejouer le run de soutenance, sans Kafka ni LLM
.venv\Scripts\python -m replay.rejeu 20261217-160036-soutenance-60ag-s42 --verifier
.venv\Scripts\python -m replay.comparaison 20261217-160036-soutenance-60ag-s42 20261217-165125-baseline-soutenance-60ag-s42
.venv\Scripts\python -m indicators.rapport 20261217-160036-soutenance-60ag-s42 20261217-165125-baseline-soutenance-60ag-s42
```

Analyse détaillée du run : [`resultats/analyse-resultats-soutenance_2026-12-17.pdf`](resultats/analyse-resultats-soutenance_2026-12-17.pdf).
Les figures sont produites par [`resultats/figures/graphes.js`](resultats/figures/graphes.js) à
partir des courbes de l'analyse.
