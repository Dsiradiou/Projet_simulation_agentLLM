# Mondes vivants — Sujet 04 ÉPHÉMÈRE

Simulation multi-agents pilotée par LLM de la viralité d'une tendance. Projet de 5A IABD, EIGSI
Casablanca, en binôme, 8 semaines. Soutenance devant jury avec démonstration en direct.

Contexte détaillé (monde, acteurs, architecture, plan d'expériences) : `docs/contexte-projet.md`.
Énoncé complet et grille d'exigences : `docs/enonce/Mondes-Vivants_Projet-5A-IABD.html`.
Schémas d'architecture : `docs/architecture/Architecture_Mondes-Vivants_Creme-solaire.pdf`.

## Méthode de travail

Le projet avance **étape par étape**, selon le plan de `docs/journal/journal-de-bord.html`.

1. Une étape à la fois. Ne jamais commencer l'étape suivante sans confirmation explicite.
2. Les questions ouvertes sont posées au moment où elles bloquent, puis tranchées par le binôme.
3. À la fin de chaque étape : compléter le journal de bord (`docs/journal/journal-de-bord.html`),
   régénérer `journal-de-bord.pdf` à la racine (`docs/journal/build.ps1`) et mettre à jour l'état
   du projet dans `README.md`.
4. Après confirmation de fin d'étape : un commit clair et concis qui résume l'étape.

## Le monde

Un été simulé (90 jours, 1 pas = 1 jour) autour du lancement d'une **crème solaire** identique pour
tous, par une **marque fictive** : **Vaelys**, à l'ingrédient **nacrelle**, indice **Halo 4** (sur
une échelle inventée de 1 à 5), choisis le 18 oct. après un test de contamination
(`python -m llm.contamination`).

- **Nom de marque** : jamais en dur dans le code ni dans les prompts. Toujours `config.monde`
  (`brand_name`, `ingredient`, `indice_protection`). Objectif : empêcher les agents de s'appuyer
  sur des marques réelles. Tout nouveau nom fictif passe d'abord le test de contamination.
- **7 zones** : `pharmacie`, `plage`, `piscine`, `reseaux_sociaux`, `centre_commercial`,
  `terrain_sport`, `domicile`.
- **Sens partagé (exigence B1)** : catégories **fermées**, jamais de texte libre pour ce champ.
  Valeurs : `efficace`, `tendance`, `banal`, `depasse`.
- Aucune allégation médicale ou de santé dans le corpus : le produit est strictement cosmétique.

## Pile technique

| Rôle | Choix |
| --- | --- |
| Inférence LLM | Ollama sur l'hôte (GPU), modèles `qwen3:1.7b`, `qwen3:4b`, `qwen3:8b` |
| Embeddings | modèle d'embeddings Ollama (RAG) |
| Bus d'événements | Apache Kafka, un broker, mode KRaft, sous Docker |
| État courant | Redis |
| Historique des runs | Parquet interrogé avec DuckDB |
| Base de connaissances | ChromaDB |
| Orchestration | Python 3.12 `asyncio`, écrit à la main (pas de framework multi-agents) |
| Visualisation | Godot 4.x en 3D low-poly, rendu léger, relié par un pont FastAPI (WebSocket + REST) |

Machine de développement : HP Omen 16, RTX 5060 (8 Go de VRAM), Ryzen 9 8945HX, 16 Go de RAM (15,1 Go visibles par Windows) : lancer les longs runs depuis un terminal séparé, la mémoire vive est la ressource la plus juste.
**Les trois modèles ne tiennent pas ensemble en VRAM** : `1.7b` et `4b` restent chargés, `8b` est
chargé par phase. Grouper les appels par palier avant de les émettre. Mesuré (étape 3) : charger
le `8b` décharge les deux autres, et un aller-retour de palier coûte environ 13 s. Réglages
Ollama et mesures de référence : `README.md` et `docs/mesures/`.

## Règles qui s'appliquent à tout le code

Ces règles viennent des exigences notées de l'énoncé. Les respecter à chaque fois.

1. **Deux horloges (C3)**. Chaque événement porte `sim_time_occurred`, `sim_time_processed` et
   `wall_time_emitted`. Ne jamais confondre temps simulé et temps réel.
2. **Pas d'information du futur (C6)**. Un agent ne lit que ce dont le délai de livraison est
   écoulé. Toute requête RAG filtre sur `date_sim <= sim_time` de l'agent. Les violations sont
   détectées et comptées, pas silencieuses.
3. **Schémas versionnés (F4)**. Tout événement est validé par un modèle Pydantic portant
   `schema_version`. Un événement non conforme part dans `sim.dlq` sans arrêter la simulation.
4. **Tolérance aux pannes d'agent (A4)**. Sortie LLM invalide : une relance, puis repli sur une
   règle. Chaque incident est publié sur `sim.incidents` et compté, jamais avalé.
5. **Sortie structurée**. Les agents répondent en JSON imposé via le paramètre `format` d'Ollama :
   `action`, `sens` (catégorie fermée), `message` facultatif, `justification` courte.
6. **Rejeu sans LLM (E3)**. Tout run écrit un journal suffisant pour être rejoué à l'identique,
   sans aucun appel LLM, en reproduisant la même visualisation et les mêmes indicateurs.
7. **Mesure du coût (E4)**. Chaque appel journalise modèle, tokens en entrée et en sortie, durée.
   Chaque run totalise appels, tokens et temps.
8. **Traçabilité (F6)**. Tout indicateur affiché doit pouvoir remonter aux événements bruts qui
   l'ont produit : propager `caused_by` dans les événements.
9. **Nombre d'agents au lancement (C2)**. Jamais en dur : paramètre de configuration.
10. **Appel LLM sur déclencheur, pas à chaque pas**. Un agent dont la situation n'a pas changé
    conserve sa décision précédente. C'est le principal levier de budget.

## Attribution des modèles (exigence A5)

Le palier dépend du **rôle et de l'expérience** du profil, **jamais d'une catégorie sociale**
(âge, sexe, revenu, origine). Les seuils d'adoption hétérogènes sont des paramètres individuels
tirés dans une distribution, pas des attributs sociaux.

| Palier | Rôles | Nb | Modèle |
| --- | --- | --- | --- |
| Grand | pharmaciens, conseillers | 6 | `qwen3:8b` |
| Moyen | créateurs de contenu, journalistes, responsable de marque, habitués du soin solaire | 26 | `qwen3:4b` |
| Petit | baigneurs occasionnels, sceptiques pragmatiques | 52 | `qwen3:1.7b` |
| Règles | fidèles à une autre marque, vendeurs, marque concurrente, météo | 36 | aucun |

Une **seule famille de modèles** (Qwen3) : seule la taille varie entre profils, sinon la
comparaison demandée par A5 n'isole plus rien.

## Structure du dépôt

```
sim/         orchestrateur, horloge simulée, ordonnanceur
agents/      profils LLM et agents à règles
llm/         client Ollama, routeur par palier, schémas de sortie, comptage des coûts
bus/         producteurs et consommateurs Kafka, schémas d'événements
rag/         indexation ChromaDB, récupération filtrée, évaluation
indicators/  entropie du sens, adoption, traçabilité
bridge/      pont FastAPI vers Godot
replay/      écriture et relecture des journaux de run
corpus/      corpus fictif du monde (documents écrits par le binôme)
godot/       projet Godot
runs/        sorties de runs (non versionné)
configs/     configurations de runs en YAML, validées par sim/config.py
tests/       tests pytest
docs/        contexte, décisions, rapport, journal de bord
```

## Commandes

Depuis la racine, avec l'environnement `.venv` (Python 3.12) :

| Action | Commande |
| --- | --- |
| Installer | `.venv\Scripts\python -m pip install -r requirements.lock` puis `pip install -e . --no-deps` |
| Infrastructure | `docker compose up -d --wait` puis `.venv\Scripts\python -m bus.topics` |
| Benchmark Ollama | `.venv\Scripts\python -m llm.benchmark` (résultats dans `docs/mesures/`) |
| Mesure couche LLM | `.venv\Scripts\python -m llm.validation` (résultats dans `docs/mesures/`) |
| Run LLM (tranche) | `.venv\Scripts\python -m sim.run --config configs/tranche.yaml` |
| Run factice (sans LLM) | `.venv\Scripts\python -m sim.run --factice --jours 5` |
| Run asynchrone (C4) | `.venv\Scripts\python -m sim.run --config configs/dev-asynchrone.yaml` (C0 : `baseline-dev-asynchrone.yaml`) |
| Run autonome (16 ter) | `.venv\Scripts\python -m sim.run --config configs/dev-autonome.yaml` (C0 : `baseline-dev-autonome.yaml` ; réveils choisis : `-choix`) |
| Baseline C0 (sans LLM) | `.venv\Scripts\python -m sim.run --config configs/baseline.yaml [--graine 7]` |
| Comparer des runs | `.venv\Scripts\python -m replay.comparaison <run_id> <run_id> ...` |
| Console en direct | `.venv\Scripts\python -m bus.console` (avant le run, second terminal) |
| Rejeu sans LLM | `.venv\Scripts\python -m replay.rejeu <run_id>` (`--verifier` : bilan identique ?) |
| Pont FastAPI | `.venv\Scripts\python -m bridge` (puis `python -m bridge.client`) ; référence `docs/pont.md` |
| Scène Godot | `<GODOT_BIN> --path godot` (direct) ou `-- --rejeu <run_id> --vitesse 2` (`--vue suivi\|interactions`, `--plan-proche`, `--pilotage`) ; test : `pytest -m godot` |
| Lancer depuis la scène | pont + scène : interface de paramétrage (« Nouvelle simulation », `-- --parametrage`) ; agents, taille et plan de la ville |
| Évaluation du RAG | `.venv\Scripts\python -m rag.evaluation --modeles bge-m3` ; `--annoter <run_id>` ; `--noter <csv>` |
| Ce que le modèle a vu | `.venv\Scripts\python -m rag.analyse <run_id> ...` (souvenirs et passages restés dans le prompt) |
| Calibrage de la mémoire | run `configs/dev-calibrage.yaml` (journal des candidats), puis `.venv\Scripts\python -m rag.calibrage <run_id>` (sans LLM) |
| Historique (DuckDB) | `.venv\Scripts\python -m replay.historique --requete <nom>` ou `--sql "..."` |
| Indicateurs | `.venv\Scripts\python -m indicators.rapport <run_id> ...` ; `indicators.trace <run_id> --variation` |
| Deux horloges (C5) | `.venv\Scripts\python -m replay.horloges <run_id> ...` |
| Doc des événements | `.venv\Scripts\python -m bus.export_schemas` (après toute modif de `bus/events.py`) |
| Tests | `.venv\Scripts\python -m pytest` (`-m "not integration and not ollama and not godot"` sans services) |
| Lint et format | `.venv\Scripts\python -m ruff check .` et `ruff format .` |
| Journal PDF | `powershell -ExecutionPolicy Bypass -File docs/journal/build.ps1` |

Dépendances : les directes sont déclarées avec une version exacte dans `pyproject.toml`. Après tout
ajout, régénérer le verrou avec `pip freeze --exclude-editable > requirements.lock` (encodage ASCII).
Une dépendance n'est ajoutée qu'à l'étape qui l'utilise.

## Conventions

- Python 3.12, `ruff` pour le formatage et le lint, annotations de type sur les fonctions
  publiques, Pydantic pour tout ce qui traverse Kafka.
- Noms de domaine en **français** (`zone`, `sens`, `agent`, `porteur`), noms techniques en anglais.
- Les secrets vivent dans `.env`, jamais versionné. `.env.example` sans valeurs est committé.
- `runs/`, `.venv/`, `.env` et les données Docker sont dans `.gitignore`.
- Chaque run est identifié par un `run_id` et une graine explicite, pour la reproductibilité.
- Tout paramètre de simulation vient de `configs/*.yaml` via `sim.config.load_config`. Les
  services et les clés viennent de `.env` via `sim.settings.load_settings`.
- Événements : un type = une classe de `bus/events.py`, publiée avec `bus.producer`, lue avec
  `bus.consumer` (qui envoie les messages non conformes dans `sim.dlq`). Changer la forme d'un
  payload impose d'incrémenter son `schema_version` et de régénérer `docs/evenements/`.
- Temps simulé : minutes entières depuis le jour 1 à 00:00 (`sim.domaine`), jamais de flottant.
- Reproductibilité : tout tirage aléatoire d'un agent passe par `sim.run.agent_rng(seed,
  agent_id)` ; les publications d'un jour sont triées par identifiant d'agent ; ne jamais
  départager ni ordonner par `event_id` (tiré au hasard) ni par l'ordre d'un `set`. Un test
  compare deux runs de même graine dans deux processus distincts.
- Un agent ne lit ni Kafka ni Redis : l'orchestrateur lui fournit une `Perception` et publie
  sa `Decision` (`agents/base.py`), ainsi que les incidents qu'elle porte (`Decision.incidents`).
- Couche LLM : schéma de sortie dans `llm/sortie.py`, appels via `llm.routeur.Routeur` (modèle
  du palier lu dans `llm.modeles`), prompts dans `agents/prompts.py` (marque toujours lue dans
  `config.monde`). Toute tentative, même ratée, compte dans le coût de la décision.
- Historique : un run est enregistré par `replay.ecrivain` (lecteur Kafka lancé par
  `sim.run.executer_run`) et rejoué par `replay.rejeu` depuis Parquet, jamais en rappelant un
  modèle. L'ordre exact entre topics vient des en-têtes Kafka `producteur`/`seq` posés par
  `EventProducer` ; trier avec `bus.producer.ordre_publication`. Tout nouveau compteur de
  `Bilan` doit pouvoir être recalculé par `replay.bilan.bilan_depuis` (sinon le rejeu diverge).
- Pont : processus séparé, ne parle à la simulation que par Kafka, Redis et Parquet ; il n'écrit
  que sur `sim.control` (et, pour lancer un run, sa configuration dans `runs/lancements/`).
  L'orchestrateur relève `sim.control` avant chaque jour : une injection devient une
  `monde.perturbation` (avec `caused_by`) au début du jour suivant, pause et arrêt s'appliquent
  entre deux jours. Toute route ou message `pont.*` ajouté se documente dans
  `docs/pont.md`.
- Scène Godot (`godot/`, maquette A retenue le 18 oct.) : elle n'a aucune logique de simulation,
  elle applique les messages du pont (`scripts/monde.gd`). Modèles 3D : kits CC0 seulement, rangés
  par kit dans `godot/assets/` avec leur licence, crédités dans `godot/LICENCES.md`. Tout nouveau
  type de message affiché se teste dans `godot/tests/test_monde.gd`.
- RAG (étape 12) : corpus dans `corpus/documents/` (règles dans `corpus/README.md` : gabarits
  `{marque}`…, aucune allégation de santé, faits seulement pour les documents datés). Toute
  recherche filtre sur la date (`jour <= jour de l'agent`, C6) et le rôle ; les souvenirs d'un
  agent ne viennent que de jours passés. Chaque décision publie ses `sources` (F2). Embeddings :
  `bge-m3`, choisi sur mesure. Un nouveau document s'accompagne d'une question dans
  `corpus/evaluation/reference.yaml`.
- Les noms de topics viennent de l'énumération `bus.topics.Topic`, jamais d'une chaîne en dur.
  La création automatique de topics est désactivée sur le broker.

## Constats ouverts

Les défauts constatés et pas encore réglés sont listés, avec l'étape prévue pour les régler, dans
`docs/contexte-projet.md` (section 9, « Constats ouverts »). Les relire au début de chaque étape.

## Population et configurations (décidé le 18 oct.)

- `configs/default.yaml` : la référence, 120 agents sur 90 jours, dans une ville (taille auto, plan tiré
  avec la graine, depuis le 10 nov.).
- `configs/dev.yaml` : 60 agents sur 60 jours, mêmes proportions, pour les essais de développement.
- `configs/tranche.yaml` : la tranche verticale (4 agents, 5 jours).
- Une population réduite de soutenance sera ajoutée à l'étape 18 (C8).
- Une variante déclare `herite_de: default.yaml` et ne précise que ce qui change ; la population
  est alors remplacée en entier.

## Le monde vivant (étape 11)

- Réseau social (`reseau`) : une publication « réseaux » ne touche que les abonnés de son auteur ;
  les messages directs visent les proches (`contacts`). Graphe tiré avec la graine du run.
- Routines (`routines`) : déplacements du matin par règles, selon le rôle et le temps
  (`sim/routines.py`), publiés à 08:00 avec la météo pour cause.
- Déclencheurs (`declencheurs`) : en plus des messages et perturbations, exposition aux porteurs,
  météo marquée et relance (`relance_jours`, motif appelé « lassitude » avant l'étape 16). Chaque
  décision publie son `motif` ; le bilan les compte.
- Budget de parole (`agents.messages_par_semaine`) : c'est le rôle qui décide de parler ; budget
  épuisé, le schéma JSON n'autorise plus que `message: null`.

## Règles du monde et baseline (étape 13)

- Météo saisonnière (`sim/meteo.py`, section `meteo`) : montée puis plateau, pas de rentrée
  (décision du 19 oct.) ; conditions et indice UV toujours cohérents.
- Commerce (`sim/commerce.py`) : stock par point de vente ; un nouveau porteur, ou un porteur dont
  le flacon est fini (16 journées d'usage ordinaire, 2 par jour à la plage et à la piscine : X4),
  doit acheter ; en rupture, l'achat échoue (décision publiée avec
  `porteur: false`). Achats dans un ordre tiré avec la graine. Les vendeurs commandent selon les
  ventes de la semaine. Le motif `flacon_vide` déclenche une décision sans délai de réflexion.
- Les perturbations ont des effets mécaniques (`reagir`) : vague de chaleur, orage, rupture de
  stock, promotion concurrente. Elles agissent avant la météo du jour.
- Agents à règles (`agents/regles.py`) : fidèles et vendeurs (`AgentAuSeuil`), marque concurrente
  (`AgentConcurrent`, calendrier jours 21 et 45), baseline C0 (`AgentRegleC0` : seuil + Bass +
  déclin) quand `agents.moteur: regles`. Une même graine donne les mêmes agents, zones, seuils et
  météo en C0 et en C1 : seule la décision change (E1).
- Comparer des runs : `python -m replay.comparaison <run_id>...` (courbes, pic, déclin, dispersion).

## Indicateurs d'émergence (étape 14)

- Sens partagé (décidé le 20 oct.) : **convergence** `1 − H / log 4` (globale, par rôle, par zone)
  et **information mutuelle** rôle × sens normalisée, avec p-valeur par permutation
  (`indicators/calcul.py`). Les deux se lisent ensemble.
- `indicators.service` : consommateur lancé par `sim.run`, qui publie les indicateurs à chaque
  `horloge.fin_jour` ; chaque valeur cite ses décisions (`caused_by`). Le même code sert au calcul
  après coup (`indicators.rapport`) et à la trace (`indicators.trace`, F6/B4).
- Dérives des décisions LLM (`indicators/derives.py`) : heuristiques, taux = borne basse.
- Run témoin B3 : `simulation.diffusion: false` (aucun message remis, part de porteurs masquée) ;
  `configs/temoin*.yaml`.

## Mode asynchrone (étape 15, décidé le 24 oct.)

- `simulation.mode: asynchrone` ; réglages dans `simulation.asynchrone` (`sim/orchestrateur.py`,
  `sim/horloge.HorlogePhase`). Une décision porte deux heures : perception (`sim_time_occurred`)
  et fin de l'appel (`sim_time_processed`).
- Le 8b garde sa phase (1.7b et 4b, puis 8b, ordre alterné) ; l'heure de chaque phase repart de
  08:30 et le chargement d'un modèle n'y compte pas. Agents à règles : heure tirée dans la matinée.
- Une perception à l'heure s ne voit que ce qui est daté de s ou avant, quelle que soit la phase
  qui l'a calculé (C6). Ce qui était livré avant le passage d'un agent mais calculé après lui est
  une information manquée : comptée (`Bilan.informations_manquees`) et citée par
  `horloge.fin_jour` 1.1.
- Une décision par agent et par jour, délai de réflexion inchangé : seul le modèle de temps change
  entre les deux modes (C5). Les événements d'une journée sont publiés à sa fin, triés par heure.
- Hypothèse du binôme (C5), formulée avant de mesurer : les agents rapides (petits modèles,
  règles) donnent le ton ; l'adoption monte plus vite au début ; le résultat principal tient
  dans les deux modes.
- Deux runs asynchrones LLM de même graine diffèrent (latences réelles) ; le rejeu reste exact.
  La baseline C0 asynchrone, sans latence, reste reproductible.
- Mesuré le 24 oct. : l'hypothèse tient pour la baseline, pas pour les agents LLM (le 1.7b décide le
  plus tard à cause de sa file, les 4b et 8b sont les voix) ; le sens par rôle tient dans les deux
  modes. Analyse des heures : `python -m replay.horloges <run_id>...`.

## Interface de paramétrage et zones multiples (étape 15 bis, décidé le 27 oct.)

- Zones multiples (`zones` dans la configuration, 1 à 4 par type) : de vrais lieux distincts. Un
  type présent une fois garde son nom (`plage`), plusieurs fois il est numéroté (`plage_1`…) ; le
  nom du type seul vise tous ses exemplaires (`sim.domaine.concerne`). `Zone` reste le vocabulaire
  fermé des types ; `agent.zone` et le champ `zone` des événements portent un lieu (`Lieu`).
- Chaque agent a un lieu habituel par type répété (`Agent.lieu_de`), tiré avec un générateur à part :
  un monde à une zone par type garde exactement ses tirages. Prompts et RAG ne voient que le type.
- Commerce : chaque exemplaire d'un type de point de vente a son stock ; les quantités configurées
  valent pour un type et se partagent entre ses exemplaires (même offre totale).
- `monde.plan` ouvre chaque run (lieux du monde) ; la scène construit son décor d'après lui.
- Le pont peut lancer un run (`bridge/lancement.py`, `POST /lancements`) : il écrit une variante
  `herite_de` dans `runs/lancements/`, la valide, démarre `sim.run` dans un processus à part ; il ne
  pilote ensuite le run que par `sim.control`. Un seul run lancé par le pont à la fois.
- Le menu Godot (`scripts/parametrage.gd`) est construit d'après `GET /parametres` : il ne connaît
  ni les rôles ni les règles ; le palier reste fixé par le rôle (A5). La répartition d'un total
  garde au moins un agent à chaque rôle présent dans la base (2 déc.).
- Nom du run (2 déc.) : champ facultatif repris dans le `run_id` (`<nom>.yaml` dans
  `runs/lancements/`) ; vide, il est tiré des réglages (`async-llm-60ag-grande`). Des runs de même
  nom sont comparés comme des graines d'une même condition.
- Effets de météo (`scripts/meteo.gd`) : ambiance par condition de `monde.meteo` ; un orage est une
  pluie précédée le même jour d'une perturbation `orage`. Effets légers (particules CPU, brume) ;
  nuages à l'horizon, jamais entre la caméra plongeante et la ville.

## Mémoire, oubli et lassitude (étape 16, première partie, décidé le 4 nov.)

- Trois sources pour le prompt d'un agent LLM : corpus, souvenirs personnels, mémoire collective
  (`rag.collectif`, faits publics du jour consignés le soir, lisibles le lendemain dans la portée
  sociale ; rien dans le témoin). Quotas `rag.passages` / `rag.souvenirs` / `rag.collectif`.
- Choix par score (`rag/selection.py`, réglages `rag.memoire`) : pertinence, rétention (demi-vie
  allongée par l'importance, remise à 1 quand le souvenir est montré), importance, nouveauté,
  proximité, moins la redondance pénalisée par la lassitude, le tout multiplié par la notoriété.
  Filtres d'abord (date, rôle, auteur, rétention), doublons écartés.
- Bilan hebdomadaire par règle (`Recuperateur.consolider`), daté du dernier jour de la semaine.
  Épisodes et bilans sont publiés en `agent.souvenir` : ChromaDB n'est que l'index de recherche.
- Notoriété A et lassitude L (`agents/notoriete.py`, sections `oubli` et `lassitude`) : mises à jour
  par l'orchestrateur au passage de chaque agent, mêmes règles en C0 et en C1 (E1), tirages avec un
  générateur à part. Sous le seuil, plus de relance ni d'appel ; un porteur n'oublie pas ; un agent qui
  a oublié sort du sens partagé et est compté à part (`oubli`). Passages du seuil publiés en
  `agent.notoriete` et recomptés par le rejeu.
- Comparaison : `configs/dev-sans-oubli.yaml`. Mesuré le 4 nov. : la lassitude fait reculer la mode,
  l'oubli ne joue presque pas et la découverte est immédiate.
- Calibré le 10 nov. (M1, `docs/mesures/oubli-calibrage_2026-11-10.md`) : seuil de découverte 0,3 et
  seuil d'oubli 0,15 (hystérésis, plus de sauts autour du seuil), habituation aux expositions
  ambiantes répétées (rayon, porteurs vus), renforts réduits. Découverte médiane au jour 14 en C0 ;
  l'oubli reste rare tant que l'adoption sature (un porteur n'oublie pas).
- Poids du score gardés (décidé le 2 déc.) après calibrage hors ligne sur un run C1 : aucun autre jeu ne fait
  nettement mieux sans annuler la rétention et l'importance (`docs/mesures/calibrage-memoire_2026-12-02_1446.md`).
- Premier contact (X2, décidé le 10 nov.) : `agents.innovateurs` (0,1) ; parmi les rôles LLM, les
  seuils d'adoption les plus bas peuvent acheter dès la première décision, les autres non (schéma
  JSON sans « acheter » ni « appliquer », phrase du prompt, repli et baseline C0 alignés). Mêmes
  innovateurs en C0 et en C1 (E1). Version du monde `2026-11-10b`.
- Indicateurs ajoutés le 10 nov. : écart au jour 1 (`ecart_jour_1`, Jensen-Shannon, X1) et groupe
  `roles_llm` (sens des seuls rôles tenus par un LLM en C1, X10), aussi dans `indicators.rapport` et
  `replay.comparaison` ; recalculés après coup pour les runs antérieurs.

## Ville à taille et plan urbain (décidé le 10 nov.)

- Section `ville` (`taille`, `plan`, `demi_distance`), à la place de `zones` (les deux s'excluent).
  `default.yaml` : `auto` et `hasard` (décidé le 10 nov.) ; `ville: null` garde le monde à sept zones
  (`tranche.yaml`, trop petite pour une ville ; `dev-sept-zones.yaml` pour comparer). Code : `sim/ville.py`.
- Taille `petite` / `moyenne` / `grande` (8, 12, 18 lieux, `LIEUX_PAR_TAILLE`) ou `auto` d'après le
  nombre d'agents (hors météo) ; chaque taille impose un minimum d'agents (`AGENTS_PAR_TAILLE`), pour
  qu'aucun lieu ne reste vide. Plans réels : `radioconcentrique`, `hippodamien`, `etoile` (éventail
  depuis le front de mer), `lineaire` ; `hasard` le tire avec la graine (campagnes).
- La ville agit sur la simulation : chaque agent habite un quartier (`domicile_k`, réparti rôle par
  rôle), fréquente les lieux attribués à son quartier (chaque lieu en sert au moins un), et les
  routines atténuent l'attrait d'un lieu avec sa distance (`2^(−d / demi_distance)`, mêmes tirages).
  Mêmes ville et quartiers en C0 et en C1 (E1).
- Géométrie et attribution calculées en Python, publiées dans `monde.plan` 1.1 (`payload.ville`) et
  dans Redis ; Godot dessine lieux et routes à leurs positions, sans logique.
- Remplissage du décor (19 nov., `decor.gd`, `_remplir`) : immeubles, maisons tournées vers la rue,
  squares, parkings, lampadaires, voitures et promenade du front de mer comblent les vides. Décor
  seul, tirage fixe par plan (même scène en rejeu) ; ni la simulation ni `monde.plan` ne changent.
- Mesuré le 10 nov. (C0, 3 graines, 30 jours) : aucun lieu vide ; à 120 agents, une paire d'agents sur
  deux se croise contre 95 % avec sept zones, et l'adoption est nettement plus lente. Le calibrage de
  l'oubli tient avec la ville (C0, 5 graines, 90 jours).
- Version du monde (`VERSION_MONDE` dans `sim/run.py`, `monde_simulation` du manifeste) : à changer
  quand une règle change la dynamique. Les anciens runs restent rejouables mais sont exclus des
  campagnes ; `replay.comparaison` et `indicators.rapport` signalent un mélange de versions.

## Visualisation : ville vivante et modes d'observation (1er déc.)

- Référence : atlas et cahier des spécifications visuelles dans `docs/visuel/` ; bilan et
  correspondance exigence par exigence dans `docs/visuel/rapport-visualisation.md`.
- Toujours de la représentation : aucune de ces fonctions ne change la simulation ni `monde.plan`.
  Ce que la scène calcule elle-même est dit dans la légende (trajets par les rues).
- Horloge d'affichage (`lecteur.gd`, 8 déc.) : entre le pont et la scène, les événements sont gardés et
  montrés à leur `sim_time_occurred`, jamais au-delà de la dernière fin de jour reçue. Affichage adaptatif (17 déc.) :
  chaque événement visible ouvre une fenêtre à vitesse normale (15 min avant, 30 après), le reste défile 40 fois
  plus vite, nuit comprise (» après l'heure) ; une journée garde sa durée totale.
  En direct, environ un jour de retard sur le calcul ; durée d'une journée affichée réglée sur le rythme
  du run, rattrapage au-delà d'un jour de retard. Le bandeau donne l'heure simulée montrée.
- Déplacements (`rues.gd`) : graphe des routes du plan et de la promenade, plus court chemin (A*) ;
  la simulation ne connaît qu'un lieu par jour. Sans ville, ligne droite.
- Deux codes visuels jamais mélangés (§7) : déplacement au sol (ruban cyan, tirets bleus pour
  l'historique, anneau de destination), transmission en l'air (arc doré, onde), seulement quand un
  `agent.message` existe. Vue réseau : liens entre agents qui se sont parlé (message direct, ou parole
  dite dans un lieu, remise aux présents) ; le graphe social n'est pas publié. Tout est sur la couche `traces.gd`, séparée du décor et des habitants.
- Modes (`monde.definir_vue`) : `global`, `suivi` (caméra sur l'agent sélectionné), `interactions`
  (regroupements d'au moins 3 présents, sans trajets) ; « Quartier suivant » d'après
  `ville.quartiers`. Changer de mode n'interrompt pas le run.
- Couleurs : sens (`Decor.COULEURS_SENS`, banal en orange depuis le 1er déc.), type de lieu
  (`Decor.COULEURS_TYPE`), tracés (`Traces.COULEUR_*`) ; la légende les reprend.
- Le pont donne `duree_jours` (manifeste) pour le bandeau « Jour n / durée ».
- `configs/demo-visuel.yaml` : 60 agents, plan hippodamien (format recommandé §4.1), 30 jours.

## Mode autonome (étape 16 ter, décidé le 7 déc.)

- `simulation.mode: autonome` ; réglages dans `simulation.autonome`, réveils par rôle dans `rythmes`
  (`sim/rythmes.py`, générateur à part : les autres modes gardent leurs tirages). Le rythme dépend du
  rôle, jamais d'une catégorie sociale (A5) ; un rôle présent sans rythme bloque le lancement.
- Chaque agent se réveille à ses heures, relève sa boîte et ne réfléchit que s'il a un motif (règle 10).
  Sa réflexion dure le temps de son propre appel (`minutes_par_seconde`), sans l'attente du GPU ni les
  chargements. Le 8b garde sa phase, comme en asynchrone (informations manquées comptées).
- Tout message, propos sur place compris, est lisible 15 min après son envoi ; l'état des autres se voit
  avec le même délai. Avance conservatrice : un réveil à w n'est traité que quand toute réflexion en
  cours a dépassé w − 15 min (C6). Décisions appliquées dans l'ordre des heures, publiées triées en fin
  de jour.
- Au moins 3 h entre deux réflexions, au plus 3 par jour (`Agent._peut_reflechir`). Un message direct
  ou sur place passe outre le délai de réflexion en jours, une publication non. Notoriété et lassitude
  mises à jour au premier réveil du jour ; une réflexion acceptée consomme la (re)découverte.
- Souvenirs datés à la minute ; graine d'appel selon le rang du réveil (au premier, celle des autres
  modes). `horloge.fin_jour` 1.2 compte les réveils, recalculés par le rejeu.
- Mesuré le 7 déc. (`docs/mesures/autonome_2026-12-07.md`) : coût égal au synchrone (705 appels pour
  9 240 réveils), sens par rôle inchangé, diffusion plus rapide une fois lancée ; démarrage C1 à
  mesurer sur plusieurs graines ; 179 informations manquées dues à la phase du 8b.
- Tirage des réveils (décidé le 8 déc.) : `rythmes.tirage`, `regulier` par défaut (heures réparties
  dans la plage, décalées d'au plus `ecart_min`) ou `poisson` (rythme propre à chaque agent, facteur
  log-normal de moyenne 1 tiré une fois, `dispersion` ; réveils d'un processus de Poisson dans la
  plage, au moins un par jour). Mêmes graine, plafonds d'appels et autres réglages ; variantes
  `configs/dev-autonome-poisson.yaml` et `baseline-dev-autonome-poisson.yaml`.
- Agenda des lieux (décidé le 8 déc., `rythmes.agenda`, vrai par défaut ; mode autonome seul) : chacun
  dort à son domicile, part à son premier réveil vers un lieu tiré par les routines de son rôle (météo,
  distance), peut en changer à ses réveils suivants (reste avec `routines.stabilite`, jamais s'il a un
  `poste` : pharmaciens, vendeurs) et rentre dans l'heure avant la fin de sa plage (`retour_max_min`).
  Agenda tiré au début du jour (`Routines.agenda`, générateur par agent et par jour), connu de toutes
  les phases ; lieu à une heure : `_JourneeAuto.etat_a`. Un propos sur place va aux présents à son heure ;
  l'usage du flacon suit le lieu où l'agent a passé le plus de temps. Version du monde `2026-12-08`.
  `agenda: false` redonne le déplacement unique de 08:00 (`baseline-dev-autonome-sans-agenda.yaml`).
- Réveils choisis par l'agent (décidé le 11 déc., `rythmes.choix_agent`, faux par défaut) : au jour 1,
  un réveil tiré dans la plage du rôle (`Rythmes.reveil_libre`) ; à chaque réflexion, l'agent donne
  `reveils_aujourdhui` (0 à `reveils_max`, gardés seulement à partir de la fin de sa réflexion + 15 min)
  et `reveils_demain` (1 à `reveils_max`), gardés les jours suivants tant qu'il ne réfléchit pas.
  Agents à règles, C0 et replis : `programme_par_regle` (rythme du rôle ±1 selon `variation_d_interet`,
  plafonné à `reveils_max`). Seule une perturbation dans son lieu le réveille plus tôt ; un flacon vide
  attend. L'agenda des lieux garde les heures du rythme du rôle (E1). File de réveils modifiable en
  cours de journée (`_phase_autonome`, génération par agent). `agent.decision` 1.6 publie les deux
  listes en minutes du jour. Variantes `dev-autonome-choix.yaml`, `baseline-dev-autonome-choix.yaml`.

## Décisions encore ouvertes

Ne pas les trancher seul : demander avant de coder autour.

- Le système d'exploitation et la configuration de la machine de la collaboratrice.
- **Mode autonome dans les campagnes** : quelles configurations et combien de graines ; garder les
  informations manquées du 8b comme coût du mode ou recalculer le 8b plus tôt.
