# Architecture

Les agents ne s'appellent jamais entre eux : l'orchestrateur leur fournit une perception, publie
leurs décisions sur Kafka, et tout le reste (indicateurs, historique, pont, scène) lit le bus. C'est
ce qui permet d'enregistrer un run complet, de le rejouer sans LLM et de calculer les indicateurs sans
toucher à la simulation. Schémas détaillés et dimensionnement :
[`Architecture_Mondes-Vivants_Creme-solaire.pdf`](Architecture_Mondes-Vivants_Creme-solaire.pdf).

## Composants et flux

```mermaid
flowchart LR
    subgraph Hote["Hôte (GPU)"]
        OLL["Ollama<br/>qwen3 1.7b / 4b / 8b<br/>bge-m3 (embeddings)"]
    end

    subgraph Sim["Processus de simulation (sim.run)"]
        ORC["Orchestrateur asyncio<br/>horloge simulée, ordonnanceur<br/>(synchrone, asynchrone, autonome)"]
        AG["Agents<br/>LLM par palier + agents à règles"]
        RTR["Routeur LLM<br/>sortie JSON imposée,<br/>relance puis repli, coûts"]
        RAG["Mémoire (RAG)<br/>corpus, souvenirs,<br/>mémoire collective"]
        IND["Service d'indicateurs"]
        ECR["Écrivain d'historique"]
    end

    subgraph Infra["Docker"]
        K[("Kafka (KRaft)<br/>7 topics sim.*")]
        R[("Redis<br/>état courant")]
    end

    CH[("ChromaDB<br/>index de recherche")]
    PQ[("Parquet<br/>runs/&lt;run_id&gt;/")]
    DDB["DuckDB<br/>requêtes sur l'historique"]
    PONT["Pont FastAPI<br/>WebSocket + REST"]
    GD["Scène Godot 4<br/>3D low-poly"]

    ORC -- "Perception" --> AG
    AG -- "Decision" --> ORC
    AG --> RTR --> OLL
    AG --> RAG
    RAG --> CH
    RAG -. "embeddings" .-> OLL
    ORC -- "publie les événements" --> K
    ORC -- "état du monde" --> R
    K --> IND -- "indicateur.valeur" --> K
    K --> ECR --> PQ
    PQ --> DDB
    K --> PONT
    R --> PONT
    PQ -- "rejeu sans LLM" --> PONT
    PONT <-- "WebSocket" --> GD
    PONT -- "sim.control<br/>(injections, pause, arrêt)" --> K
    K -- "sim.control, relevé avant chaque jour" --> ORC
```

## Flux d'événements (topics Kafka)

Une partition par topic (ordre total, rejeu exact), rétention de 7 jours : l'historique durable est
en Parquet. La création automatique des topics est désactivée ; `python -m bus.topics` les crée.

| Topic | Producteur | Consommateurs | Contenu |
| --- | --- | --- | --- |
| `sim.world.events` | orchestrateur, agents à règles | indicateurs, écrivain, pont | horloge (pas, fin de jour), plan de la ville, météo, stocks, perturbations |
| `sim.agent.decisions` | orchestrateur (pour chaque agent) | indicateurs, écrivain, pont | décision : action, sens, motif, justification, sources, coût ; déplacements, souvenirs, notoriété |
| `sim.agent.messages` | orchestrateur (pour chaque agent) | écrivain, pont | messages entre agents : sur place, réseaux, direct |
| `sim.indicators` | service d'indicateurs | écrivain, pont | convergence, information mutuelle, adoption, avec leurs `caused_by` |
| `sim.control` | pont | orchestrateur, écrivain | injections, pause, reprise, arrêt |
| `sim.incidents` | orchestrateur, routeur LLM | écrivain, pont | sorties invalides, relances, replis, violations temporelles |
| `sim.dlq` | consommateurs | écrivain | événements non conformes à leur schéma |

Contrat complet (enveloppe, 16 types, JSON Schema) : [`docs/evenements/`](../evenements/README.md),
généré depuis `bus/events.py`.

## Où vit chaque donnée

| Donnée | Besoin | Stockage |
| --- | --- | --- |
| Flux d'événements | écriture continue, ordre garanti, rétention courte | Kafka |
| État courant du monde (lieux, porteurs, stocks) | lectures et écritures fréquentes, éphémère | Redis, sans persistance |
| Historique des runs | volume cumulé, requêtes analytiques, conservation | Parquet par run, interrogé avec DuckDB |
| Corpus, souvenirs, mémoire collective | recherche par similarité filtrée par date et rôle | ChromaDB (index seulement : le texte des souvenirs est aussi publié sur Kafka) |
| Configuration d'un run | validée au chargement | `configs/*.yaml`, copiée dans `runs/<run_id>/manifest.json` |
| Secrets et adresses des services | jamais versionnés | `.env` |

## Deux horloges

Chaque événement porte `sim_time_occurred` (moment simulé du fait), `sim_time_processed` (moment
simulé où l'émetteur a fini de le traiter) et `wall_time_emitted` (heure réelle d'émission). Le temps
simulé se compte en minutes entières depuis le jour 1 à 00:00. Un agent ne lit que ce dont le délai
de livraison est écoulé, et toute recherche dans la mémoire filtre sur sa date simulée ; les
violations sont comptées, jamais silencieuses.
