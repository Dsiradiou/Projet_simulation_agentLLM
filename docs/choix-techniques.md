# Choix techniques

Pour chaque choix structurant : les options envisagées, la décision retenue et les mesures qui
l'appuient. Les mesures citées sont dans [`docs/mesures/`](mesures/) ; l'historique complet des
décisions est dans [`contexte-projet.md`](contexte-projet.md) (section 11) et dans le journal de
bord. Machine de référence : portable, RTX 5060 (8 Go de VRAM), 16 Go de RAM.

## 1. Inférence : Ollama en local, trois tailles d'une même famille

| Options envisagées | Décision |
| --- | --- |
| API gratuites (Groq, Google AI Studio, GitHub Models) pour tous les agents ; un seul grand modèle pour tous ; familles différentes selon les profils ; inférence locale par paliers | **Ollama sur l'hôte, Qwen3 1.7b, 4b et 8b**, palier attribué selon le rôle et l'expérience, jamais selon une catégorie sociale (A5) |

- Les API gratuites plafonnent vers 1 000 requêtes par jour, contre environ 2 000 appels par run et
  plusieurs runs par configuration : elles restent un plan B, jamais le chemin principal.
- Une seule famille de modèles : seule la taille varie, sinon la comparaison entre paliers (A5) mêle
  deux facteurs.
- Benchmark du 16 oct. (`benchmark_2026-10-16_1143.md`) : latence médiane 0,76 s (1.7b), 1,49 s (4b),
  2,14 s (8b) ; JSON invalide uniquement par troncature, d'où un plafond de sortie relevé.
- Les trois modèles ne tiennent pas ensemble en 8 Go : 1.7b et 4b restent chargés, le 8b a sa phase.
  Un aller-retour de palier coûte environ 13 s ; au run de soutenance, 29 % du temps sert à charger
  des modèles (816 s sur 2 777 s, 82 bascules). Accepté (décision X5 du 4 nov.).
- Ollama hors Docker : le passage du GPU sous Windows ajoutait de la complexité sans bénéfice.
- Colibrì (MoE lu depuis le SSD) étudié le 20 oct. et écarté : modèles denses déjà en VRAM, plus
  lent, autre famille de modèles.

## 2. Sortie structurée, relance et repli

| Options envisagées | Décision |
| --- | --- |
| Texte libre analysé après coup ; JSON demandé dans le prompt ; JSON imposé par le paramètre `format` d'Ollama | **Schéma JSON imposé** : `action` et `sens` en catégories fermées, `message` facultatif, `justification` courte. Une relance, puis repli sur une règle (avis de la veille, sinon seuil individuel) ; chaque incident est publié sur `sim.incidents` (A4) |

- Mesure de la couche LLM du 18 oct. (`couche-llm_2026-10-18_1131.md`) : 72 réponses valides sur 72
  au premier essai.
- Run de soutenance : 1 401 appels, 0 incident, 0 relance, 0 repli, aucune réponse tronquée (au plus
  214 tokens sur 320).
- Le sens partagé est une catégorie fermée (`efficace`, `tendance`, `banal`, `depasse`) : sans elle,
  ni entropie ni information mutuelle ne seraient calculables (B1).

## 3. Appel au LLM sur déclencheur, pas à chaque pas

| Options envisagées | Décision |
| --- | --- |
| Chaque agent appelle le modèle chaque jour ; appel seulement sur motif | **Appel sur motif** (message reçu, perturbation, exposition, météo marquée, relance, flacon vide), avec un délai de réflexion en jours ; sans motif, l'agent garde sa décision |

- Étape 11 : sur 15 jours, 210 appels avec le délai de réflexion contre 593 sans ; sans lui, les
  messages déclenchaient 89 % des décisions (projection : 7 000 appels par run).
- Run de soutenance : 13 858 réveils, 1 401 appels LLM (10 %), 0,37 appel par agent LLM et par jour.

## 4. Bus d'événements : Kafka

| Options envisagées | Décision |
| --- | --- |
| Appels directs entre composants ; Redis Pub/Sub ; Kafka | **Kafka 4.3.1 en mode KRaft, un broker, une partition par topic**, 7 topics, schémas Pydantic versionnés, file `sim.dlq` pour les messages non conformes (F4) |

- Une partition par topic garantit l'ordre ; les en-têtes `producteur`/`seq` donnent l'ordre exact
  entre topics, ce qui rend le rejeu identique ligne à ligne.
- Le bus découple : indicateurs, historique, pont et console lisent sans toucher à la simulation.
- Run de soutenance : 14 897 événements publiés et archivés, aucun perdu ; 1 953 indicateurs.

## 5. Stockage : Redis, Parquet + DuckDB, ChromaDB

| Options envisagées | Décision |
| --- | --- |
| PostgreSQL pour tout ; JSONL par run ; Parquet par run interrogé avec DuckDB | **Redis** pour l'état courant (sans persistance), **Parquet** pour l'historique d'un run, **DuckDB** pour les requêtes sur tous les runs, **ChromaDB** embarqué comme index de recherche (F3) |

- Parquet et DuckDB se transportent avec le dépôt : un run copié se rejoue et s'interroge sans
  serveur.
- Rejeu sans LLM (E3) : le bilan recalculé depuis le Parquet est identique à celui du run
  (`replay.rejeu --verifier`), y compris pour le run de soutenance.

## 6. Embeddings du RAG : bge-m3

| Options envisagées | Décision |
| --- | --- |
| `qwen3-embedding:0.6b`, `nomic-embed-text`, `bge-m3` | **bge-m3** |

- Évaluation du 18 oct. (`embeddings_2026-10-18_1807.md`, 40 questions en français) : 100 % de
  réussite au rang 4, MRR 0,89, 633 Mo de VRAM.
- Toute recherche filtre sur la date simulée et le rôle (C6) ; chaque décision publie ses sources
  (F2).

## 7. Orchestration écrite à la main

| Options envisagées | Décision |
| --- | --- |
| LangGraph, CrewAI, AG2 ; orchestrateur `asyncio` écrit à la main | **Orchestrateur `asyncio` maison** |

- Les frameworks multi-agents masquent l'horloge et les appels : ils compliquent les deux horloges
  (C3), le mode asynchrone (C4) et le contrôle du futur (C6), ainsi que l'ordonnancement par palier
  qu'impose la VRAM.

## 8. Trois modèles de temps

| Options envisagées | Décision |
| --- | --- |
| Synchrone seul ; asynchrone (file par modèle) ; agents autonomes à leurs heures | **Les trois**, choisis par `simulation.mode` ; même délai de réflexion, seul le modèle de temps change (C5) |

- Synchrone : reproductible à graine égale, sert de référence.
- Asynchrone (24 oct., `horloges_2026-10-24_1838.md`) : la baseline démarre 3 à 4 jours plus tôt ;
  chez les agents LLM, le délai de réflexion domine et le sens par rôle reste le même.
- Autonome (7 déc., `autonome_2026-12-07.md`) : coût égal au synchrone (705 appels pour 9 240
  réveils), sens par rôle inchangé ; c'est le mode du run de soutenance. Son coût : des
  informations manquées dues à la phase du 8b (318 au run de soutenance), comptées et citées.

## 9. Monde fictif contrôlé

| Options envisagées | Décision |
| --- | --- |
| Marque réelle ; marque fictive choisie à l'intuition ; marque fictive validée par un test | **Vaelys, ingrédient nacrelle, indice Halo 4**, après un test de contamination ; noms lus dans `config.monde`, jamais en dur |

- Test du 18 oct. (`contamination_2026-10-18_1702.md`) : 0 % de reconnaissance sur les trois
  modèles, aucune marque réelle citée.

## 10. Visualisation : Godot derrière un pont

| Options envisagées | Décision |
| --- | --- |
| Godot relié directement à Kafka ; tableau de bord web ; Godot derrière un pont FastAPI | **Godot 4 en 3D low-poly, relié par un pont FastAPI** (WebSocket et REST) qui ne parle à la simulation que par Kafka, Redis et Parquet |

- Godot n'a pas de client Kafka natif ; le pont sert aussi l'inspection d'un agent, les injections et
  le lancement d'un run depuis la scène (D2, D3).
- La scène n'a aucune logique de simulation : elle affiche les messages du pont, en direct comme en
  rejeu, d'où un rejeu visuel identique.
