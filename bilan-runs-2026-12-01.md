# Bilan des runs du 1er décembre 2026

Cinq runs LLM lancés depuis l'interface de paramétrage Godot, entre 11 h 57 et 13 h 30. Tous ont
la graine 42 et la version du monde `2026-11-10b`. Le run `20261201-005534-demo-visuel-s42` de la
nuit n'est pas compté ici (lancé par Claude, arrêté au jour 29 faute de mémoire vive).

Vérifications faites : `bilan.json` et `sortie.log` de chaque run, `replay.rejeu --verifier` sur les
cinq, `replay.comparaison` et `indicators.rapport` (rapports complets écrits dans
`docs/mesures/comparaison_2026-12-01_1611.md` et `docs/mesures/indicateurs_2026-12-01_1611.md`),
lecture des incidents dans le Parquet et du code concerné.

## Les cinq runs

| # | Run | Mode | Agents (LLM) | Ville | Jours | Porteurs fin (pic) | Incidents | Rejeu | Durée |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | `115718` | asynchrone | 119 (84) | moyenne, linéaire | 40 | 93 (J39, 95) | 30 | **écart** | 26 min |
| 2 | `123244` | asynchrone | 59 (41) | moyenne, étoile | 45 | 29 (J34, 31) | 36 | **écart** | 18 min |
| 3 | `125156` | synchrone | 59 (41) | auto (moyenne), hippodamien | 40 | 19 (J40) | 0 | fidèle | 10 min |
| 4 | `130859` | synchrone | 60 (42) | grande, radioconcentrique | 40 | 13 (J40) | 0 | fidèle | 8 min |
| 5 | `131748` | asynchrone | 60 (42) | grande, radioconcentrique | 40 | 35 (J39, 36) | 22 | **écart** | 12 min |

Les runs 4 et 5 ne diffèrent que par le mode : c'est la seule paire directement comparable.

## Ce qui marche

- **Lancement depuis l'interface** : les cinq runs sont partis du menu Godot, avec leur variante
  `herite_de` écrite dans `runs/lancements/`, et sont tous allés au bout de leur durée.
- **Aucune perte d'événement** : publiés = enregistrés dans tous les runs (de 1 425 à 4 600
  événements), idem pour les indicateurs.
- **Pas d'information du futur (C6)** : 0 violation temporelle partout. En asynchrone, les
  informations manquées sont comptées comme prévu (45, 20, 13).
- **Couche LLM solide (A4, règle 5)** : 0 sortie invalide, 0 relance, 0 repli sur 1 984 appels.
  Aucun incident ne vient d'un agent.
- **Rejeu sans LLM (E3)** : fidèle pour les deux runs synchrones.
- **Coût mesuré (E4)** : appels, tokens et durées par modèle dans chaque bilan. Environ 1 500 tokens
  en entrée et 110 en sortie par appel.
- **Règle 10 (appel sur déclencheur)** : de 72 % (run 1) à 94 % (run 4) des décisions sont
  conservées sans appel.
- **Différenciation par rôle** : l'information mutuelle rôle × sens est significative
  (p ≤ 0,01) dans 4 runs sur 5. Le run 4, avec très peu d'adoption, fait exception.
- **Commerce** : 0 rupture et 0 achat manqué. Les réassorts suivent les ventes.
- **Passage à 119 agents** : le run 1, à la taille de référence, tient en 26 min pour 40 jours,
  sans incident d'agent.

## Ce qui ne marche pas

### 1. Mémoire collective cassée en mode asynchrone (bug, prioritaire)

Les 88 incidents des runs asynchrones (30 + 36 + 22) sont tous de la même nature :
`mémoire collective : DuplicateIDError: Expected IDs to be unique`. Ils sont publiés par
l'orchestrateur, environ un par soir à partir du jour 8.

**Cause** (`sim/orchestrateur.py`, `_publier`) : en asynchrone, chaque événement passe **deux fois**
par `_publier`. La première fois, il est mis dans le tampon de la journée. La seconde, il est
republié à la fin du jour. Les deux passages l'ajoutent à `_publics_du_jour`. Chaque fait public
apparaît donc en double dans le même `upsert` ChromaDB (`rag/collectif.py`, `consigner`), qui
refuse **tout le lot**.

**Conséquences** :
- Les jours où il y a un message ou une perturbation, toute la mémoire collective de la journée est
  perdue. C'est presque tous les jours après le jour 8 : les agents des runs 1, 2 et 5 ont
  fonctionné quasiment sans mémoire collective.
- Les autres jours, les résumés par lieu passent, mais avec des nombres d'avis comptés deux fois.
- Les runs asynchrones d'aujourd'hui ne sont donc **pas comparables** aux runs synchrones (C5) :
  le RAG n'y est pas le même.
- Le mode asynchrone n'avait pas été relancé depuis l'arrivée de la mémoire collective
  (4 nov.), et aucun test ne couvre ce cas.

**Correction proposée** : n'ajouter l'événement à `_publics_du_jour` qu'une fois, au moment où il
est réellement publié (après le test du tampon). Ajouter un test asynchrone avec la mémoire
collective.

### 2. Le rejeu ne retrouve pas le bilan des runs asynchrones (bug, E3)

`replay.rejeu --verifier` échoue sur les runs 1, 2 et 5 : `decisions_conservees` diffère
exactement du nombre d'incidents (3 567 contre 3 537, 1 994 contre 1 958, 1 991 contre 1 969).

**Cause** (`replay/bilan.py`, ligne 87) : tout incident sans `caused_by` est compté comme l'échec
d'un agent. Ici, les incidents viennent de l'orchestrateur (`agent_id` vide) et n'ont empêché aucune
décision. Le rejeu les retranche à tort.

**Correction proposée** : ne compter un échec que si l'incident porte un `agent_id`. Ce défaut
n'est révélé que par le bug 1, mais il réapparaîtrait avec n'importe quel incident d'orchestrateur
(par exemple une panne d'embedding).

### 3. Le responsable de marque disparaît des populations réduites (interface)

Quand l'interface répartit environ 60 agents (`parametrage.gd`, `repartir`, arrondi par défaut
puis plus forts restes), le `responsable_marque` (1 sur 120 dans la base) tombe à **0** dans les
runs 2 à 5. `configs/dev.yaml` en garde un. Le journaliste ne tient qu'à un fil (1).

**Correction proposée** : garantir au moins 1 à tout rôle présent dans la configuration de base,
ou afficher un avertissement dans l'interface.

### 4. Les outils de comparaison mélangent les runs de l'interface

Tous les runs lancés depuis l'interface s'appellent `interface`. `replay.comparaison` les regroupe
donc comme cinq graines d'une même configuration (« moyenne ± écart-type »), alors qu'ils ont des
populations, des villes et des modes différents. Dans `indicators.rapport`, les colonnes du tableau
« Jour par jour » portent toutes le même libellé tronqué (`nterface-s42`).

**Correction proposée** : nommer la variante d'après son contenu (mode, taille, plan, nombre
d'agents) ou son horodatage, et libeller les colonnes par un identifiant distinctif.

## Ce qu'il faut améliorer

### Dynamique de la mode

- **40 jours, c'est trop court pour voir une mode éphémère.** Dans les cinq runs, le pic tombe aux
  jours 34 à 40, et le déclin mesuré après le pic est de 0 à 2 porteurs. La montée est visible, la
  retombée jamais. Cela confirme la recommandation du 20 nov. : 90 jours pour les campagnes. Pour
  une démonstration courte, il faudrait accélérer le monde (seuils, rayon), pas raccourcir le run.
- **Démarrage très lent en synchrone.** Dans les runs 3 et 4, aucune décision du jour 2 au jour 10.
  Le run 4 n'a aucun porteur jusqu'au jour 19. Dans le run 3, le seul porteur abandonne au jour 12,
  et la diffusion repart de zéro. Pendant dix jours, la scène ne montre rien.
- **Le hasard du premier jour décide de tout.** Les runs 4 et 5 ont la même configuration, à part
  le mode. Le run 4 n'a aucun porteur au jour 1, le run 5 en a un. On finit à 13 porteurs contre 35,
  avec 15 déclenchements par message contre 219. Avec un seul run par mode, on ne peut pas attribuer
  l'écart au mode (C5). Il faut plusieurs graines par condition, et un tirage reproductible des
  innovateurs ne suffit pas : la réponse du LLM au jour 1 varie.
- **Ville « grande » à 60 agents : trop peu dense.** 60 est le minimum (conseillé : 400). Dans le
  run 4, seuls 26 agents sur 60 découvrent le produit et 11 agents LLM ne décident jamais. À
  réserver aux populations nombreuses, ou à signaler plus fortement dans l'interface.

### Sens partagé (B1)

- **Le sens ne converge pas, il se disperse.** La convergence baisse dans tous les runs : de
  0,42–0,77 au jour 1 à 0,09–0,27 en fin de run. Au jour 1, presque tous disent « banal ». En fin
  de run, efficace, tendance et banal se partagent la population. C'est le contraire de l'émergence
  d'un sens commun. C'est peut-être un vrai résultat, mais il faut le relire avec la mémoire
  collective réparée et sur 90 jours avant de conclure.
- **Une part de la différence entre rôles vient des règles** : les vendeurs restent « banal », les
  fidèles basculent vers « tendance ». Sur les seuls rôles LLM (X10), l'information mutuelle n'est
  significative que dans 2 runs sur 5 (runs 1 et 5).
- **Dérives des LLM** (heuristiques, borne basse) : de 2 % à 8 % des décisions. Le run 1 en a 46 sur
  853 : 23 inventions de personne, 14 problèmes de langue, 9 incohérences. Les inventions de
  personne méritent un exemple dans le rapport, et peut-être une consigne de prompt.

### Coût et temps

- **Le chargement des modèles pèse de 30 % à 50 % du temps réel** (480 s sur 1 575 pour le run 1,
  229 s sur 454 pour le run 4). Le mode asynchrone bascule presque chaque jour (36 bascules en
  40 jours, contre 18 à 22 en synchrone). Piste : sauter la phase 8b les jours où aucun agent du
  grand palier n'est déclenché, ou la regrouper.
- **Prompts réduits** : 114 décisions sur 853 dans le run 1 (13 %), avec surtout des souvenirs (94)
  et des faits collectifs (58) retirés. Le constat ouvert grandit avec la population.
- **Estimation pour une campagne** : à 119 agents, environ 40 s par jour simulé. Un run de référence
  de 120 agents sur 90 jours devrait prendre de 1 h à 1 h 30 (la charge monte avec l'adoption). Cela
  tient sur une nuit, avec 16 Go de RAM, à condition de fermer Godot.

### Détails

- La promotion concurrente du jour 45 tombe le dernier jour du run 2 et déclenche les 59 agents
  sans effet mesurable. Le calendrier (jours 21 et 45) ne tient pas compte de la durée.
- L'oubli reste rare (1 à 4 par run), comme prévu tant que l'adoption monte.
- Les cinq runs ont la graine 42 : l'interface permet de la changer, à utiliser pour comparer.

## À faire, par ordre de priorité

1. ~~Corriger le double ajout aux faits publics en asynchrone (bug 1)~~ : **corrigé le 1er déc.**
   (`_publier` ne retient un fait qu'à sa publication réelle). Test
   `test_async_day_records_each_public_fact_once`, qui échouait avant la correction.
2. ~~Corriger le comptage des échecs dans le rejeu (bug 2)~~ : **corrigé le 1er déc.** Test
   `test_an_orchestrator_incident_removes_no_decision_from_the_replayed_bilan`. Les runs 1, 2 et 5
   se rejouent désormais à l'identique (`--verifier`). Leur mémoire collective reste perdue : on ne
   peut pas la rattraper après coup.
3. ~~Relancer un run asynchrone court pour vérifier~~ : **fait** avec
   `20261201-165147-interface-s42` (59 agents, 15 jours, asynchrone) : 0 incident, rejeu fidèle,
   21 résumés de la mémoire collective sur 21 justes, contre 0 sur 40 dans le run 5 (comptés en
   double). Limite : ce run n'a eu ni message ni perturbation, le cas qui plantait (doublon
   d'identifiant) n'y est couvert que par le test unitaire. Un run court avec une perturbation
   injectée le couvrirait en conditions réelles.
4. ~~Garantir un responsable de marque dans les populations réparties par l'interface~~ : **fait
   le 2 déc.** Tout rôle présent dans la base garde au moins un agent quand le total le permet.
5. ~~Donner un nom distinctif aux runs de l'interface~~ : **fait le 2 déc.** Un champ « Nom du
   run » est repris dans le `run_id`. Vide, le nom est tiré des réglages (`async-llm-60ag-grande`),
   et les runs d'une même condition se regroupent dans `replay.comparaison`. Reste à faire :
   les libellés tronqués des colonnes de `indicators.rapport`.
6. Décider avec le binôme : 90 jours pour les campagnes, et plusieurs graines par condition (les
   runs d'aujourd'hui montrent qu'un run seul ne prouve rien).
7. Ensuite seulement, lancer les campagnes (C0 à C3, synchrone contre asynchrone). Les runs
   asynchrones faits avant la correction 1 sont à exclure.
8. Pistes de coût : éviter la phase 8b les jours sans agent du grand palier ; suivre la part des
   prompts réduits.
