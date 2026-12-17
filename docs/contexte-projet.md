# Contexte du projet — Mondes vivants, sujet 04 ÉPHÉMÈRE

Ce document rassemble les décisions prises avant le début du développement, et leurs raisons.
Il est destiné à être lu par un humain ou par Claude Code quand une décision de conception doit
être reprise. Les instructions permanentes, elles, sont dans `CLAUDE.md` à la racine.

État au 16 octobre 2026 : conception terminée, développement non commencé.

---

## 1. Le sujet et son cadre théorique

Sujet 04 ÉPHÉMÈRE : simuler la **viralité d'une tendance**, c'est-à-dire sa montée, son pic et son
déclin, et surtout l'évolution du **sens** que les groupes lui attribuent.

Trois articles servent de cadre et de point de comparaison.

### Granovetter (1978), *Threshold Models of Collective Behavior*

Chaque acteur a un **seuil** : la proportion d'autres personnes qui doivent déjà avoir agi pour
qu'il agisse à son tour. Ce qui compte n'est pas la moyenne des seuils mais leur **distribution** :
deux groupes de préférences moyennes identiques peuvent produire des issues opposées. On ne peut
donc pas déduire les dispositions individuelles du résultat collectif.

*Conséquence pour le projet* : les seuils d'adoption des agents sont **hétérogènes** et tirés dans
une distribution paramétrable. C'est un levier d'expérience, et un des points où le LLM peut se
distinguer d'une baseline.

### Bass (1969), *A New Product Growth Model for Consumer Durables*

Modèle agrégé de diffusion avec deux coefficients : **p** (innovation, influence externe comme la
publicité) et **q** (imitation, bouche-à-oreille). Produit une courbe cumulée en S et une courbe de
ventes en cloche, avec un pic si q > p.

*Conséquence pour le projet* : c'est la **baseline naturelle** pour l'exigence E1. Il faut ajuster
p et q sur les runs et montrer ce que la simulation LLM fait que cette courbe ne reproduit pas.

### Berger & Le Mens (2009), *How adoption speed affects the abandonment of cultural tastes*

Plus un goût est adopté vite, plus il est abandonné vite : une montée rapide est lue comme le signe
d'une mode passagère, ce qui dissuade les adoptants potentiels et détourne les adoptants actuels.
Le déclin n'est donc pas symétrique de la montée.

*Conséquence pour le projet* : hypothèse directement testable. Faire varier la vitesse de montée
entre configurations et observer le déclin.

---

## 2. Comment le monde a été choisi

Six mondes ont été comparés (plateforme de vidéos courtes, lancement produit, écosystème de
développeurs, pratique d'entreprise, scène musicale, quartier). Critères : cycle complet réalisable
dans le budget d'appels, sens qui évolue réellement, corpus RAG écrivable, baseline Bass possible,
lisibilité dans Godot, risque que le LLM récite des connaissances réelles.

Le **lancement d'un produit de consommation** a été retenu (25/35), derrière le monde « entreprise »
(31/35) mais préféré pour sa simplicité de mesure et la facilité de la baseline Bass.

Douze produits ont ensuite été comparés. La **crème solaire** a été retenue pour trois raisons :

1. **Saisonnalité** : elle donne un cycle montée, pic, déclin sans avoir à l'inventer.
2. **Produit identique pour tous** : Bass et Granovetter s'appliquent directement, contrairement à
   un produit personnalisé où il n'y a plus d'objet commun qui circule.
3. **Usage visible en public** (plage, piscine, terrain de sport), donc imitation observable et
   proportion de porteurs affichable à l'écran.

**Piège identifié** : si le déclin s'explique uniquement par la fin de l'été, la baseline à règles
le reproduit et le LLM n'apporte rien (E1 tombe). Deux parades obligatoires : donner **la même
saisonnalité** à la baseline, et montrer un déclin d'usage **en cours de saison**.

**Marque** : une piste a d'abord été envisagée autour d'une marque réelle, puis abandonnée. Une
marque réelle ferait réciter au LLM ce qu'il sait d'elle, et l'énoncé impose un monde fictif et
neutre. Le nom sera inventé, sans parenté phonétique avec une marque connue, et validé par un test
de contamination : demander à un LLM sans contexte ce qu'il sait du nom choisi.

---

## 3. Les zones

| Zone | Ce qui s'y passe | Sens qui s'y forme |
| --- | --- | --- |
| `pharmacie` | Lancement, conseil, rupture de stock | fiable, recommandé |
| `plage` | Application, réapplication, regards | geste de statut ou geste obligé |
| `piscine` | Exposition prolongée, groupes d'amis | routine de groupe |
| `reseaux_sociaux` | Avis, démonstrations, polémiques | tendance ou marketing |
| `centre_commercial` | Promotions, concurrence | banal |
| `terrain_sport` | Usage fonctionnel, résistance à la sueur | efficace ou inadapté |
| `domicile` | Rachat ou abandon, décision privée | dépassé |

Une zone « lycée / campus » figurait dans une version antérieure. Elle a été **retirée** : le monde
se concentre sur l'été, donc hors période scolaire.

Il n'y a pas de marché de seconde main pour un cosmétique. Le signal d'abandon est donc le
**non-rachat** ou le passage à un produit concurrent, pas la revente.

---

## 4. Le sens partagé (exigence B1)

L'énoncé demande de définir « en termes observables » ce que « contexte commun » signifie. Ici :
**le sens que chaque groupe attribue au produit, et le degré auquel ce sens est partagé**.

Trois avis indépendants ont convergé sur la même base de mesure :

1. Chaque action d'agent déclare un `sens` parmi des **catégories fermées** imposées par un schéma
   JSON. Les catégories fermées limitent aussi la récitation de connaissances réelles et
   raccourcissent les réponses.
2. Pour chaque groupe on calcule la **distribution** des sens sur une fenêtre glissante.
3. Le degré de partage se mesure par une **entropie normalisée** : `C = 1 − H / log K`, proche de 1
   quand le groupe converge sur un seul sens.

Trois formulations étaient candidates :

| Formulation | Avantage | Limite |
| --- | --- | --- |
| Accord modal (part du sens dominant) | Simple, lisible à l'écran | Ignore la dispersion des autres sens |
| Entropie normalisée | Mesure fine, facile à justifier | Un peu moins intuitive |
| Information mutuelle groupe-sens | Détecte la convergence **entre** groupes, donc la vraie émergence | Plus lourde à expliquer au jury |

**Décision du 20 oct.** : deux mesures complémentaires, calculées sur le dernier sens déclaré par
chaque habitant (`indicators/calcul.py`). La **convergence** `C = 1 − H / log 4`, globale, par rôle
et par zone ; l'**information mutuelle** rôle × sens normalisée par `H(sens)`, avec un test de
permutation (200 tirages) pour sa p-valeur. La convergence seule confond un consensus avec un
défaut commun (au jour 1 de la baseline, tous sur « banal ») ; l'information mutuelle dit si les
groupes pensent encore différemment. Mesuré à l'étape 14 : entre la baseline et son témoin, la
convergence finit presque au même niveau (0,79 contre 0,68) ; ce qui les distingue est la p-valeur
de l'information mutuelle (0,01 contre 0,44) et le changement du sens dominant. Une mesure de
déplacement du sens par rapport au jour 1 reste à discuter (question ouverte).

**Preuve demandée (B3)** : comparer un run avec diffusion à un run témoin **sans diffusion**, où
chaque agent reste sur son sens initial. L'indicateur doit y rester plat. Prévoir aussi un test de
permutation des sens.

---

## 5. Les acteurs

| Acteur | Nb | Palier | Déclencheur d'appel LLM |
| --- | --- | --- | --- |
| Pharmaciens, conseillers | 6 | Grand | Question reçue, communiqué, rupture de stock |
| Créateurs de contenu beauté | 6 | Moyen | Tendance perçue, publication planifiée |
| Journalistes beauté | 3 | Moyen | Communiqué ou polémique |
| Responsable de la marque | 1 | Moyen | Bilan hebdomadaire des indicateurs |
| Habitués du soin solaire | 16 | Moyen | Message d'un proche, avis lu |
| Baigneurs occasionnels | 36 | Petit | Exposition à un porteur ou à un message |
| Sceptiques pragmatiques | 16 | Petit | Pression de l'entourage |
| Fidèles à une autre marque | 22 | Règles | Loyauté fixe, seuil de changement |
| Vendeurs et caissiers | 12 | Règles | Stock, promotions, rayonnage |
| Marque concurrente | 1 | Règles | Calendrier scripté |
| Météo et saison | 1 | Règles | Horloge : indice UV, chaleur, affluence |

Total : 120 agents, dont 84 LLM (70 %) et 36 à règles (30 %).

**Pourquoi ce découpage.** Les LLM servent là où le sens se négocie par la conversation. Les règles
portent la mécanique (stocks, promotions, météo, loyauté), qu'un LLM résoudrait plus lentement sans
rien apporter. Cette répartition est aussi le levier de sobriété demandé par E5.

---

## 6. Architecture

Voir le PDF `Architecture_Mondes-Vivants_Creme-solaire.pdf` pour les schémas. En résumé :

```
Godot 4  <--WebSocket-->  Pont FastAPI
                               |
                        Apache Kafka (bus)
                          |         |        |
              Orchestrateur    Indicateurs   Écrivain d'historique
                   |
     Ollama / ChromaDB / Redis / DuckDB+Parquet
```

Les agents ne s'appellent **jamais** directement : tout passe par des événements Kafka. C'est ce
qui permet d'enregistrer un run complet, de le rejouer et de calculer les indicateurs sans toucher
à la simulation.

### Où vit chaque donnée (exigence F3)

| Donnée | Besoin | Stockage |
| --- | --- | --- |
| Flux d'événements | Écriture continue, ordre garanti, rétention courte | Kafka |
| État courant du monde | Lectures et écritures très fréquentes, éphémère | Redis |
| Historique des runs | Volume cumulé, requêtes analytiques, conservation longue | Parquet + DuckDB |
| Base de connaissances | Recherche par similarité avec filtres | ChromaDB |
| Journal de rejeu | Un fichier par run, lecture séquentielle | JSONL ou Parquet |

### Topics Kafka

`sim.world.events`, `sim.agent.messages`, `sim.agent.decisions`, `sim.indicators`, `sim.control`,
`sim.incidents`, `sim.dlq`.

### Enveloppe commune des événements

`event_id`, `schema_version`, `run_id`, `type`, `sim_time_occurred`, `sim_time_processed`,
`wall_time_emitted`, `source_agent_id`, `zone`, `payload`, `caused_by`.

### Budget de VRAM (8 Go)

| Poste | Estimation |
| --- | --- |
| `qwen3:1.7b` | ~1,4 Go |
| `qwen3:4b` | ~2,5 Go |
| `qwen3:8b` | ~5,2 Go |
| Embeddings | ~0,3 Go |
| Cache de contexte | ~0,5 à 1 Go |
| Windows + Godot | ~1 à 1,5 Go |

Phase A (petit + moyen + embeddings) ≈ 6,2 Go : tient avec marge. Phase B (grand + embeddings)
≈ 7,2 Go : tient de justesse, parallélisme limité. D'où l'ordonnancement par palier.

### Alternatives écartées

| Alternative | Raison du rejet |
| --- | --- |
| Tous les agents sur des API gratuites | ~1 000 requêtes/jour contre ~2 000 appels par run, et dix runs minimum |
| Un seul grand modèle pour tous | Contraire à E5, trop lent sur 8 Go ; sert uniquement de référence |
| Familles de modèles différentes selon les profils | Ajoute un facteur de variation non isolé, brouille A5 |
| Framework multi-agents (LangGraph, CrewAI, AG2) | Masque l'horloge et les appels, complique C3, C4, C6 |
| PostgreSQL pour tout | Plus lourd ; Parquet et DuckDB suffisent et se transportent |
| Godot relié directement à Kafka | Pas de client Kafka natif pour Godot ; le pont sert aussi D2 et D3 |
| Ollama dans Docker | Le passage du GPU sous Windows ajoute de la complexité sans bénéfice |
| Colibrì (moteur d'inférence en C qui lit les experts d'un modèle MoE sur le SSD) | Étudié le 20 oct. à la suggestion d'un tiers. Ne s'applique qu'aux grands modèles MoE : nos Qwen3 sont denses et tiennent déjà en VRAM. Plus lent que notre 8b même dans le meilleur cas (~30 tok/s pour Qwen3.6-35B-A3B sur RTX 3070, ~1 tok/s au-delà de 284B, soit ~2 min par décision), 20 Go de RAM recommandés contre 16 Go ici, autre famille de modèles (brouille A5), sortie JSON imposée non documentée (risque A4/B1), projet de recherche. Usage possible hors simulation seulement : juge de référence ou test de contamination plus exigeant |

---

## 7. Le RAG et la mémoire (exigences F1, F2, A1)

Trois sources, interrogées avec une seule question formée à partir de la situation du jour (messages
reçus, événements, motif). Organisation proposée par le binôme et décidée le 4 nov. (étape 16, première
partie) ; détail dans `rag/selection.py`, `rag/base.py`, `rag/collectif.py`.

- **Corpus du monde** (`corpus/documents/`, 37 documents fictifs) : fiche produit, communiqués, avis,
  articles, conseils, notes internes. Filtré par date simulée (C6) et par rôle.
- **Souvenirs personnels** (`memoires-<run_id>`) : un épisode par décision LLM (ce qu'il a reçu,
  décidé, dit), avec une importance (1, plus les messages reçus, plus 2 par moment marquant). À sa
  première décision d'une nouvelle semaine, l'agent reçoit le **bilan hebdomadaire** de chaque semaine
  passée, calculé par règle (consolidation). Jours passés seulement.
- **Mémoire collective** (`collectif-<run_id>`) : les faits publics du jour (publications « réseaux »,
  propos de zone, perturbations, résumé par lieu), consignés le soir, lisibles à partir du lendemain dans
  la portée sociale de chacun. Ni messages directs, ni rien dans le run témoin.

**Sélection** : une dizaine de candidats par source après des filtres stricts (date, rôle, auteur,
rétention), puis un score, des doublons écartés, et un quota par source (3 passages, 3 souvenirs, 2 faits
publics) :

`score = [α·pertinence + β·rétention + γ·importance + δ·nouveauté + ε·proximité − λ·L·redondance] × accès(A)`

La rétention vaut 2^(−âge/h), la demi-vie (7 jours) étant allongée par l'importance ; l'âge se compte depuis
le dernier rappel. Sous 0,1, un souvenir n'est plus proposé mais reste en base (F6). L est la lassitude de
l'agent, A sa notoriété du produit (une porte : elle ne change pas l'ordre). Quand le prompt déborde du
contexte, la réduction retire d'abord les messages anciens, puis les faits publics, les souvenirs et les
passages, chacun jusqu'à un plancher.

**Notoriété A et lassitude L** (`agents/notoriete.py`) : A(j) = A(j−1)·2^(−1/h) + renforts (h individuelle,
10 ± 3 jours) ; sous le seuil 0,2, l'agent n'est plus relancé, et une exposition qui le fait remonter
déclenche une décision. Un porteur n'oublie pas. L(j) = L(j−1)·(1 − récupération) + taux·exposition ; elle
pénalise la redondance, ajoute une phrase au prompt et, en C0, peut faire abandonner un porteur. Mêmes règles
en C0 et en C1 (E1), désactivables par `oubli.actif` et `lassitude.actif`.

**Stockage et traçabilité** : ChromaDB n'est que l'index de recherche. Le texte des souvenirs et des
bilans est publié (`agent.souvenir`), comme les passages du seuil de notoriété (`agent.notoriete`) ;
chaque décision publie ses sources (F2). Le rejeu recalcule tout sans LLM (E3).

**Évaluation (F2)** : sur un échantillon d'une trentaine de décisions, annoter la pertinence des passages
retrouvés (`rag.evaluation --annoter`), avec le contrôle C6 de toutes les sources du run ; ce que le modèle
a vraiment vu : `rag.analyse`.

---

## 8. Plan d'expériences (E1, E2, E4, E5)

| Configuration | Composition | Rôle | Runs |
| --- | --- | --- | --- |
| C0 : règles seules | 120 agents à règles | Baseline de E1 | ≥ 5, idéalement 20 |
| C1 : mixte | 84 LLM sur 3 paliers + 36 règles | Configuration principale | ≥ 5 |
| C2 : tout grand modèle | Tous les agents LLM sur `qwen3:8b` | Référence de E5 | ≥ 5 |
| C3 : tout petit modèle | Tous les agents LLM sur `qwen3:1.7b` | Borne basse du coût | ≥ 5 |

Mêmes scénarios et mêmes graines entre configurations, sinon la comparaison ne vaut rien.

**Dimensionnement estimé** (hypothèses, à remplacer par un benchmark réel) : ~2 155 appels par run,
soit environ 47 minutes en séquentiel, 25 à 55 minutes avec du parallélisme.

**Dimensionnement mesuré** (benchmark du 16 octobre, `docs/mesures/benchmark_2026-10-16_1143.md`) :
latence médiane en séquentiel 0,76 s (1.7b), 1,49 s (4b), 2,14 s (8b). Avec les mêmes 2 155
appels : environ 41 minutes en séquentiel, environ 25 minutes avec le meilleur parallélisme de
chaque palier, plus environ 13 s par aller-retour vers le palier grand.

**Suivi des expériences** : ClearML a été étudié et jugé **pertinent mais facultatif**. Il servirait
à suivre les runs (E1, E2, E4) et à référencer les traces de rejeu (E3), en restant **hors de la
boucle de simulation** : il observe, il ne pilote pas. Un simple dossier de runs avec des fichiers
JSON et un script de comparaison peut suffire sur 8 semaines. Le jury ne note pas l'outil mais ce
qu'il permet de démontrer.

---

## 9. Risques identifiés

| Risque | Parade |
| --- | --- |
| VRAM saturée, rechargements fréquents | Ordonnancement par palier, contexte court, parallélisme progressif |
| Petits modèles qui cassent le JSON ou sortent du rôle | Schéma imposé, validation, une relance, repli sur règle, incidents comptés |
| Bridage thermique du portable | Secteur, profil de performance, pauses entre runs, températures consignées |
| Connaissances réelles du LLM sur les crèmes solaires | Marque, ingrédient et indice fictifs, catégories fermées, test de contamination |
| Incohérence temporelle | Délai de livraison, filtre de date dans le RAG, violations comptées |
| Quota d'API tombé pendant la démonstration | Cœur 100 % local, et rejeu (E3) comme filet |
| Saisonnalité qui explique tout | Même saisonnalité dans la baseline, déclin mesuré en cours de saison |
| Allégations de santé dans le corpus | Produit strictement cosmétique, aucune promesse médicale |

### Constats ouverts, à régler aux étapes indiquées

Constatés en cours de développement (mesures ou runs), pas encore corrigés. Relire cette table au
début de chaque étape ; retirer une ligne quand le constat est réglé, en le notant dans le journal
des décisions.

| Constat | Origine | Étape | Piste |
| --- | --- | --- | --- |
| Le 8b répond « tendance » 24/38 au benchmark, 14/24 à la mesure de la couche LLM : biais de prior. Non retrouvé à l'étape 14 : les 3 pharmaciens disent « efficace » avec et sans diffusion | Étapes 3, 6 et 14 | 16 | Vérifier sur 5 graines et sur la population complète (6 profils 8b) |
| Dérives des agents LLM, détectées et comptées depuis l'étape 14 (`indicators/derives.py`) : 36 décisions sur 870 en C1 (4,1 %), 7 sur 406 dans le témoin. Autre alphabet surtout au 1.7b (24 sur 755, 3,2 %), personnes inventées seulement quand des noms circulent (13), une invention médicale (« effets secondaires »), 2 incohérences action/sens, aucun ton d'assistant | Étape 14, runs `20261024-154113-dev-s42` et `20261024-161305-temoin-dev-s42` | 16 | Comparer le taux entre configurations (C1 à C3, A5) sur 5 graines ; renforcer la consigne si une taille de modèle dérive nettement plus |
| Le chargement des modèles pèse lourd : 46,6 s sur 64,6 s dans la tranche ; un tiers d'un run C1 de 60 jours (498 s sur 1 525 s, 56 bascules de palier) | Étapes 7 et 14 | 16 | Décidé le 4 nov. (X5) : accepté, campagnes lancées la nuit ; 596 s sur 1 789 s dans le run C1 du 4 nov. |
| Le serveur d'Ollama s'arrête sous charge (« llama-server process has terminated », erreur CUDA), une fois par run de 15 jours, pendant un calcul d'embedding avec les modèles de langage chargés ; en mode asynchrone (1.7b, 4b et bge-m3 en même temps), 6 relances d'embedding sur 60 jours contre 0 en synchrone (étape 15) | Étape 12, runs `20261018-181555-dev-s42` et `20261018-183042-dev-s42` | 17 | Relance de l'embedding ajoutée (comptée dans le bilan) ; décidé le 4 nov. (R2) : garder la relance et présenter l'incident. La mémoire collective ajoute des embeddings chaque soir : aucune relance sur les deux runs C1 du 4 nov. |
| Coût du RAG : +77 % de tokens d'entrée par appel (1 438 contre ~815) et +40 % de durée sur 15 jours ; 35 % des prompts ramenés sous le budget de contexte | Étape 12, même run | 16 | Décidé le 4 nov. (X9) : C1 avec et sans RAG, une graine |
| Durée d'un run C1 : 60 agents sur 60 jours en 25 min (870 appels) à l'étape 14, 30 min avec la mémoire (étape 16) ; projection d'environ 1 h 15 pour 120 agents sur 90 jours, à multiplier par 5 runs et plusieurs configurations (E2) | Étapes 13, 14 et 16 | 16 | Décidé le 4 nov. (X5, X6) : tout en dev (60 × 60), un run C1 de référence en 120 × 90, campagnes la nuit ; le temps de chargement est accepté |
| Lisibilité à 120 agents : les zones fréquentées deviennent des foules où les pastilles de sens se masquent. Une jauge des sens devant chaque zone existe depuis l'étape 14 | Étape 10, `docs/visuel/scene/direct-population.png` | 18 | Population de démonstration réduite (C8) |
| L'adoption sature encore. Avec la lassitude (étape 16), C0 passe de 57 à 43 porteurs sur 60 au jour 90 (5 graines) et C1 de 53 à 44 au jour 60 (une graine) : la mode recule après son pic, sans déclin franc | Étapes 11, 13 et 16, `docs/mesures/memoire-c0_2026-11-04.md` | 16 | Décidé le 4 nov. (X3) : observer sur 90 jours avec oubli et lassitude ; comparer à la courbe de Bass |
| Premier contact (X2) réglé le 10 nov. : seuls les innovateurs (10 % des rôles LLM aux seuils les plus bas) achètent à leur première décision. En C0 (5 graines, 90 jours, ville) : 2,8 porteurs à la première décision sur 42 au lieu de 10, 6,6 porteurs au jour 30 au lieu de 26, pic de même hauteur mais au jour 62 en moyenne au lieu du jour 47 : **en 60 jours (runs dev), le pic risque de tomber après la fin du run** | 10 nov. | 16 | Contrôle C1 dev à lancer ; envisager des runs dev de 90 jours pour les campagnes (X6) |
| Prompts réduits : 69 % à l'étape 14 ; depuis l'étape 16, 38 % des décisions perdent un fait public (26 % sans lassitude, dont la phrase allonge le prompt) et 35 % des décisions du 8b perdent un passage. `rag.analyse` ne compte pas encore les faits publics ni les bilans | Étapes 14, 15 ter et 16, `docs/mesures/rag_2026-11-04_2152.md` | 16 | Quotas 3/3/2 gardés (M4) ; revoir si les campagnes le confirment ; compléter `rag.analyse` |
| Le « tendance » des agents à règles vient de leur règle (adopter par imitation donne « tendance ») : en C1, 14 des 21 « tendance » finaux sont des fidèles et des vendeurs | Étape 14, même run | 16 | Groupe `roles_llm` ajouté le 10 nov. (X10) dans les indicateurs et les comparaisons ; reste à justifier la règle dans le rapport |
| Mode asynchrone, rythme réel : le 1.7b décide le plus tard (10:42 en médiane contre 10:15 pour le 8b), car une trentaine d'agents se partagent 2 places ; les appels durent 70 % de plus qu'en synchrone (1.7b et 4b se partagent la carte graphique) | Étape 15, `docs/mesures/horloges_2026-10-24_1838.md` | 16 | Mesurer sur 5 graines ; parallélisme du palier petit gardé à 2 (X8, 4 nov.) |
| Mode asynchrone : 42 informations manquées (22 messages, dont 14 de pharmaciens), plus que les 29 lectures du jour même ; plus de personnes inventées qu'en synchrone (32 contre 13, une graine) | Étape 15, run `20261024-180558-dev-asynchrone-s42` | 16 | Décidé le 4 nov. (X7) : comparer les modes sur 5 graines, avec un témoin asynchrone (C5) |
| L'oubli reste rare après le calibrage du 10 nov. (2,2 oublis en C0 sur 90 jours, sans sauts autour du seuil) : un porteur n'oublie pas et 90 % des agents sont porteurs au pic. Calibrage contrôlé en C0 seulement | Étape 16, `docs/mesures/oubli-calibrage_2026-11-10.md` | 16 | Contrôle C1 fait le 10 nov. (`20261110-101324-dev-s42`) : découverte médiane au jour 11, toujours aucun oubli ; l'oubli jouera avec un vrai déclin (saturation, X3) |
| Avec les graines des campagnes (42, 7, 1, 2, 3), le plan tiré au hasard donne linéaire, étoile et trois fois hippodamien : jamais radioconcentrique. Sans gêne pour C0 contre C1 à graine égale, mais aucun plan ne se compare aux autres sur 5 graines | 10 nov., `docs/mesures/ville_2026-11-10.md` | 16 | Si l'effet du plan devient une question : une petite campagne à plan fixé par série |
| Dans la ville, les prompts sont plus souvent réduits : 219 décisions sur 705 (31 %) perdent un fait public, contre 88 (12 %) avec sept zones ; la mémoire collective fait un résumé par lieu, et la ville en a 12 (18 dans une grande ville) | 10 nov., runs `20261110-113342-dev-s42` et `20261110-101324-dev-s42` | 16 | Mesurer en campagne (120 agents) ; si la part monte, ne garder que les résumés des lieux fréquentés par l'agent |
| Mode autonome : 179 informations manquées en C1 (46 messages, dont 25 de pharmaciens), dues à la phase du 8b ; le décollage plus précoce (hypothèse, point 1) n'est vu qu'en C0, la seule graine C1 démarrant plus tard pour une raison étrangère au mode | Étape 16 ter, run `20261207-213444-dev-autonome-s42` | 16 | Trancher la place du mode dans les campagnes (plusieurs graines en C1) ; garder les informations manquées comme coût du mode ou recalculer le 8b plus tôt |
| Réveils choisis par l'agent (`rythmes.choix_agent`) : les modèles prennent presque toujours le minimum (un réveil le lendemain, aucun le jour même, sauf le 8b) ; le 1.7b ne choisit que des heures rondes du matin, le 4b place 48 % de ses réveils avant 06:00 (le prompt ne donne pas la plage du rôle). Réveils divisés par deux, mais +28 % d'appels, 81 % de prompts réduits (19 % sans), 305 informations manquées (179) | 11 déc., run `20261211-113622-dev-autonome-choix-s42`, `docs/mesures/reveils-choisis_2026-12-17.md` | 16 | Une seule graine en C1 ; à trancher : donner la plage du rôle dans le prompt, raccourcir la consigne, ou garder la variante hors des campagnes |
| Des tests du RAG (`test_agent_remembers_an_exchange_several_days_later`, `test_prompt_stays_within_the_context_budget`, et le 4 nov. `test_retrieval_prefers_documents_not_yet_read` : « Error finding id », erreur interne de ChromaDB) échouent parfois dans la suite complète, jamais seuls ; le 10 nov., deux échecs **sans** les tests Ollama (`test_agent_remembers…` et `test_agent_reads_collective_memory_and_the_control_run_writes_none`), pendant qu'un run C1 tournait | Étapes 13, 15 et 16 | 17 | Décidé le 4 nov. (R3) : chercher l'état partagé avec les tests Ollama (client, index, délai) |

---

## 10. Clés API

Le cœur du projet n'a besoin d'**aucune clé** : Ollama tourne en local. Les clés servent de renfort
et de plan B. Quotas relevés en octobre 2026, à revérifier car ils changent souvent.

| Fournisseur | Où créer la clé | Limites gratuites constatées |
| --- | --- | --- |
| Groq | console.groq.com, rubrique API Keys | 30 req/min, 1 000 req/jour, 8 000 tokens/min sur certains modèles |
| Google AI Studio | aistudio.google.com, « Get API key » | Variables par modèle, remise à zéro à minuit heure du Pacifique |
| GitHub Models | Jeton d'accès personnel avec `models:read` | 15 req/min et 150/jour sur les modèles « low » |
| OpenRouter | openrouter.ai, rubrique Keys | 20 req/min, 50 req/jour sans achat de crédits — **écarté** |
| Mistral (Experiment) | La Plateforme, plan gratuit | Non précisées ; **les requêtes peuvent servir à l'entraînement** |

Chaque membre du binôme crée sa propre clé. Les clés vivent dans `.env`, jamais versionné, jamais
dans un prompt ni une capture d'écran. En cas de fuite : révoquer immédiatement.

---

## 11. Journal des décisions

| Date | Décision |
| --- | --- |
| 7 oct. | Sujet 04 retenu. Trois articles synthétisés. |
| 7 oct. | Monde « lancement d'un produit de consommation » retenu parmi six candidats. |
| 13 oct. | Zones détaillées, produit encore indéterminé parmi douze candidats. |
| 14 oct. | Produit **commun** (non personnalisé) : crème solaire. Marque fictive, nom à définir. |
| 14 oct. | Zone lycée/campus retirée : le monde se concentre sur l'été. |
| 14 oct. | 11 rôles d'acteurs définis, trois paliers de modèles Qwen3 plus agents à règles. |
| 16 oct. | Architecture arrêtée : Ollama, Kafka, Redis, ChromaDB, DuckDB+Parquet, pont FastAPI, Godot. |
| 16 oct. | Prototype antérieur abandonné, développement repris de zéro étape par étape. |
| 16 oct. | Python 3.12. Scène Godot en 3D low-poly sur rendu léger : bâtiments distincts par zone, plage avec sable et mer, personnages animés. Modèles 3D gratuits, choisis par le binôme sur maquettes. |
| 16 oct. | Dépendances : pip + `requirements.lock`. Configuration des runs en YAML validée par Pydantic. |
| 16 oct. | Kafka 4.3.1 et Redis 8.8.3 sous Docker. Une partition par topic (ordre total, rejeu), rétention 7 jours, création automatique des topics désactivée. Redis sans persistance. Client Kafka : aiokafka. |
| 16 oct. | Ollama 0.40.4 réglé (3 modèles chargés, 4 requêtes parallèles, contexte 2048, cache q8_0). Benchmark : latences proches des hypothèses, sorties de ~110 tokens au lieu de ~70, JSON invalide uniquement par troncature à 160 tokens. |
| 16 oct. | Contrat d'événements v1.0 : 12 types sur les 7 topics, JSON validé par Pydantic, documentation générée depuis le code. Temps simulé en minutes entières. 7 actions d'agent fermées. Un événement par fait observable. |
| 17 oct. | Orchestrateur synchrone : barrière quotidienne (décisions à 10:00 sur l'état de la veille), ordre des paliers alterné d'un jour à l'autre (bascules divisées par deux), délais de livraison zone 0 / direct 2 h / réseaux 6 h, parallélisme petit 2 / moyen 4 / grand 4. |
| 17 oct. | À traiter à l'étape 11 : un message « réseaux » touche aujourd'hui toute la population, ce qui redéclenche tous les agents chaque jour (7 560 appels par run au lieu de ~2 155). Limiter la diffusion aux abonnés. |
| 18 oct. | Couche LLM : schéma JSON imposé à Ollama (justification d'abord, sens et action fermés, message facultatif avec canal ; déplacements laissés aux règles). Une relance, puis repli « seuil + continuité » (avis de la veille, sinon seuil de Granovetter individuel, loi normale bornée 0,35 ± 0,15). Porteur déduit de l'action. Modèle de chaque palier en configuration (C2/C3 sans code). |
| 7 déc. | **Mode autonome (étape 16 ter)**, décidé par le binôme : réveils par rôle (2 à 6 consultations par jour, section `rythmes`), message lisible 15 min après son envoi (propos sur place compris), 3 h entre deux réflexions et 3 par jour au plus, réponse sans délai en jours à un message direct ou sur place, notoriété mise à jour au premier réveil, 8b gardé dans sa phase. Hypothèse C5 retenue avant la mesure : décollage et pic plus tôt, rôles qui consultent le plus donnent le ton, appels sous 1,5 fois le synchrone, sens par rôle inchangé. |
| 7 déc. | **Mesures du mode autonome (lot 5)** : un défaut trouvé et corrigé (une découverte relue comme redécouverte à chaque réveil : 69 décisions de trop sur 70 en C0). C0 sur 5 graines : pic au jour 44 contre 52 en synchrone. C1 (graine 42) : 705 appels contre 689 et 672, même sens par rôle, montée de 5 à 30 porteurs en 11 jours contre 17 à 19, mais démarrage plus tardif (deux réponses du LLM différentes au jour 11). Points 3 et 4 confirmés, 1 en partie, 2 non. Détail : `docs/mesures/autonome_2026-12-07.md`. |
| 11 déc. | **Réveils choisis par l'agent** (`rythmes.choix_agent`, faux par défaut) : chaque réflexion donne `reveils_aujourdhui` et `reveils_demain`, gardés jusqu'à la réflexion suivante ; jour 1 au hasard dans la plage du rôle ; réveils du jour gardés à partir de la fin de la réflexion + 15 min (C6) ; règles, C0 et replis : rythme du rôle ±1 selon l'intérêt, au plus 4 ; seule une perturbation dans son lieu réveille plus tôt ; agenda des lieux sur le rythme du rôle (E1). `agent.decision` 1.6. Mesuré le 17 déc. : `docs/mesures/reveils-choisis_2026-12-17.md`. |
| 2 déc. | **Poids du score de la mémoire gardés** (1 / 1 / 1 / 1 / 0,5 / 1) après calibrage hors ligne (672 décisions, une graine) : la nouveauté est le poids le plus utile (33 % de textes déjà vus sans elle, 8 % avec) ; les jeux classés premiers mettent à zéro la rétention et l'importance, que les critères ne mesurent pas. Rejeu : `--verifier` n'attend plus les compteurs de réduction du prompt pour les runs antérieurs à `agent.decision` 1.5, et le signale. |
| 2 déc. | **Troisième mode de temps ajouté au plan (étape 16 ter, avant les campagnes)**, pas encore codé : agents autonomes, chacun avec son réveil, sur un agenda à événements discrets sans pas d'un jour. Les modes synchrone et asynchrone ne changent pas (C5). À trancher au début de l'étape : rythme par rôle, délai minimum d'un message, délai entre deux réflexions et plafond d'appels, hypothèse, place dans les campagnes. Proposition : `docs/presentations/presentation-technique_2026-12-02.pdf`, section 11. |
| 4 nov. | **Mémoire (étape 16, première partie)**, proposée par le binôme : trois sources (corpus, souvenirs, mémoire collective), score `[α·pertinence + β·rétention + γ·importance + δ·nouveauté + ε·proximité − λ·L·redondance] × accès(A)`, filtres stricts, doublons écartés, quotas 3/3/2 ; rétention des souvenirs avec rappel ; **notoriété A** (20 % connaissent le produit au jour 1, un porteur n'oublie pas, les agents qui ont oublié sortent du sens partagé et sont comptés à part) et **lassitude L** ; motif « lassitude » renommé « relance ». Questionnaire M1 à M9 : valeurs à calibrer à l'étape 16, renfort des porteurs vus plafonné à 0,3, bilan hebdomadaire par règle, événement `agent.souvenir`, C0 sur 5 graines et C1 sur une graine. Mesuré : la lassitude fait reculer la mode, l'oubli ne joue presque pas. |
| 4 nov. | Réponses du binôme pour la suite : X1 écart du sens au jour 1 (Jensen-Shannon) ; X2 remesurer d'abord (fait : l'écart reste) ; X3 observer sur 90 jours ; X4 durée du flacon selon l'usage ; X5 accepter le chargement des modèles, campagnes la nuit ; X6 tout en dev, une graine en référence ; X7 5 graines avec un témoin asynchrone ; X8 palier petit à 2 ; X9 C1 avec et sans RAG, une graine ; X10 sens des seuls agents LLM ; R1 pannes minimales du plan ; R2 garder la relance et présenter l'incident ; R3 chercher l'état partagé des tests instables ; S1 démonstration à environ 36 agents ; S2 rejeu, puis un court run en direct. |
| 4 nov. | Projet en discussion, **pas encore tranché** : remplacer le nombre de zones par type par une **taille de ville** (petite, moyenne, grande) et un **plan urbain** (étoile, anneaux…), la carte étant peuplée automatiquement. Questions ouvertes : effet sur la simulation ou visuel seul, lien avec le nombre d'agents, plans proposés, migration des configurations, ville fixée pour les campagnes, moment de le faire. |
| 27 oct. | **Souvenirs dans le prompt (étape 15 ter)** : 40 % des souvenirs n'étaient jamais montrés en C1, retirés en premier par la réduction du prompt. Souvenirs compacts ; ordre de réduction : messages au-delà de 5, puis le troisième souvenir, puis les passages jusqu'à un seul (le binôme répartit les pertes plutôt que de sacrifier les passages : 20 % des décisions en perdaient un, 45 % au 8b). Mesure de ce que le modèle voit : `rag.analyse`. |
| 27 oct. | **Rejeu coupé dans Godot, réglé** : le pont fermait la connexion juste après la dernière rafale et Godot perdait les derniers messages (519 sur 581), dont `pont.fin_rejeu`, d'où « pont injoignable ». Désormais le client ferme après `pont.fin_rejeu` (le pont attend 30 s). Aussi : un lancement depuis le menu repasse la scène en direct si elle était en rejeu, et le run lancé par le pont est détaché de son terminal. Un run de 119 agents a été perdu au jour 18 en arrêtant le pont lancé comme tâche de fond (arrêt de toute l'arborescence) : ne pas arrêter ainsi un pont dont un run tourne. |
| 24 oct. | Mode asynchrone (étape 15) : l'heure simulée d'une phase suit le temps réel de calcul (15 min par seconde), hors chargements ; deux phases de modèles conservées pour la VRAM (1.7b et 4b, puis 8b), chacune depuis 08:30 ; perception datée (rien de ce qui est daté après le passage, C6) ; **informations manquées** comptées et citées (`horloge.fin_jour` 1.1) ; agents à règles à une heure tirée entre 08:30 et 12:00 ; une décision par agent et par jour. Hypothèse « les rapides donnent le ton » : vraie pour la baseline (courbe avancée de 3 à 4 jours sur 5 graines), pas pour les agents LLM, où le délai de réflexion domine, où le 1.7b décide le plus tard (file d'attente) et où ce sont les 4b et 8b qui parlent. Le sens par rôle est le même dans les deux modes. |
| 24 oct. | Indicateurs d'émergence (étape 14) : **convergence** `1 − H / log 4` et **information mutuelle** rôle × sens avec test de permutation (formule décidée le 20 oct.), publiées chaque fin de jour par un service Kafka (`horloge.fin_jour` 1.0, `indicateur.valeur` 1.1), traçables jusqu'aux messages (`indicators.trace`) ; dérives des agents LLM comptées ; **run témoin** sans diffusion ; jauges par zone et courbe dans Godot ; consigne d'accueil d'un produit nouveau par rôle. Runs de 60 jours : les échanges doublent l'adoption (83 % contre 43 % pour C1), mais le sens des agents LLM est presque le même sans eux (Q2). Constats réglés : incohérences et alphabet du 1.7b, inventions (détectées et comptées), lisibilité des sens dans la scène. |
| 20 oct. | **Colibrì** (inférence MoE depuis le SSD) étudié et **écarté** pour la simulation : modèles denses déjà en VRAM, plus lent, mémoire vive insuffisante, autre famille (A5), JSON imposé incertain. Détail dans les alternatives écartées (section 6). |
| 19 oct. | Agents à règles et baseline (étape 13) : météo saisonnière à règles (montée puis plateau, **pas de rentrée**, décision du binôme), commerce par point de vente (achats, ruptures, réassort commandé selon les ventes), flacon de 12 jours et motif `flacon_vide` (agent.decision 1.3), effets mécaniques des perturbations, fidèles, vendeurs, calendrier de **Zelvane**. Baseline **C0** (`configs/baseline.yaml`) : seuil + Bass + déclin, même monde et même graine que C1. Comparaison C0 (5 graines) contre C1 sur 30 jours : C1 démarre beaucoup plus haut (22 porteurs au jour 1 contre ~4), culmine plus bas (49 contre ~55), connaît un creux en cours de saison, et finit sur un sens « efficace » majoritaire (33 sur 60) quand C0 reste « tendance » (~48 sur 60). Constats réglés : météo incohérente, perturbations sans effet. |
| 18 oct. | Corpus et RAG (étape 12) : 37 documents fictifs rédigés par Claude, à relire par le binôme (faits seulement pour les documents datés, aucune allégation de santé, gabarits `{marque}`…) ; concurrent **Zelvane**. Embeddings **bge-m3**, choisi sur mesure contre qwen3-embedding:0.6b et nomic-embed-text (40 questions françaises : 100 % de réussite au rang 4, MRR 0,89, 633 Mo de VRAM). ChromaDB embarqué ; 4 passages filtrés par date et rôle, avec préférence pour le non-lu, et 3 souvenirs par décision ; sources publiées (agent.decision 1.2). Le sens « depasse » est proposé au modèle sous le mot **demode** (17 « dépassé » sur 23 allaient avec appliquer ou acheter : lu « dépasse ») ; **budget de prompt** dans le contexte de 2 048 tokens (le plus long atteignait 2 046). Évaluation : jeu de référence automatique et annotation de 30 décisions par le binôme. |
| 18 oct. | Le monde (étape 11) : marque **Vaelys**, ingrédient **nacrelle**, indice **Halo 4** (échelle inventée de 1 à 5), après un test de contamination (0 % sur les trois modèles, aucune marque réelle). Réseau social (6 abonnements par agent pondérés par l'audience du rôle, 4 proches), routines de déplacement par règles selon rôle et météo, déclencheurs exposition / météo marquée / lassitude, motif publié avec chaque décision (schémas 1.1, 1.0 toujours lus), budget de messages par rôle, prompts par rôle avec consigne contre les inventions, 4 nouvelles perturbations. **Délai de réflexion** de 3 jours (± 1, tiré par agent) : les messages font 89 % des décisions sans lui (projection 7 000 appels), 210 appels au lieu de 593 sur 15 jours avec lui. Configurations : default (120 × 90), dev (60 × 60), héritage `herite_de`. Constats réglés : diffusion à toute la population, parole selon le modèle, personnages flous, monde figé. |
| 18 oct. | Scène Godot : trois maquettes CC0 comparées (station balnéaire, îlots, quartier ; ~210 Mo de VRAM chacune) ; le binôme retient **A, station balnéaire** (modèles Kenney). Godot 4.7.2, rendu Mobile. La scène applique les messages du pont, en direct comme en rejeu : pastille de sens, flacon de porteur, bulles, écran des réseaux, zones signalées, fiche d'agent au clic, injection et commandes. |
| 18 oct. | Pont FastAPI dans son propre processus (Kafka, Redis, Parquet seulement) : WebSocket en direct ou en rejeu, inspection d'un agent, injections et commandes. Une injection devient une perturbation au début du jour simulé suivant, perçue par tous ou par une zone ; pause, reprise et arrêt entre deux jours. Démonstration : une polémique injectée se propage du pharmacien au baigneur et au créateur en deux jours. |
| 18 oct. | Historique et rejeu : un lecteur Kafka lancé par le run écrit chaque run en Parquet (`runs/<run_id>/evenements/`), le rejeu relit directement le Parquet (sans Kafka, sans LLM), DuckDB interroge tous les runs. Ordre exact entre topics par en-têtes Kafka `producteur`/`seq`. Preuve : affichage direct et rejeu identiques ligne à ligne, bilan recalculé identique. Constat « réponses LLM non reproductibles à graine égale » réglé par le rejeu (deux runs de même graine observés différents). |
| 18 oct. | Tranche verticale : 3 agents LLM (un par palier) + 1 agent à seuil, 5 jours, de bout en bout par Kafka et Redis, lus par un client console. 11 appels, 0 incident, 65 s dont 47 s de chargement de modèles. Le client console lit sans groupe Kafka et n'écrit jamais sur le bus. |
| 18 oct. | Mesure sur les vrais modèles : 72/72 réponses valides au premier coup. Le 8b envoie un message à chaque décision, le 1.7b jamais : propension à parler liée à la taille du modèle, à corriger à l'étape 11 (prompts par rôle, budget de messages) et à mesurer à l'étape 14. |

---

## 12. Prochaines étapes de développement

1. Mesurer la machine : benchmark par modèle, séquentiel puis parallèle. Remplace les latences
   supposées et alimente E4.
2. Monter l'infrastructure : `docker-compose.yml` (Kafka KRaft + Redis), environnement Python,
   structure du dépôt, `.gitignore`.
3. Première tranche verticale : 3 agents LLM (un par palier) et 1 agent à règles, 5 pas, événements
   publiés sur Kafka et lus par un client console.
4. Brancher Godot via le pont, avec une scène minimale.
5. Écrire le corpus fictif et indexer le RAG, tester la récupération filtrée par date.
6. Indicateurs, écrivain d'historique, lecteur de rejeu.
