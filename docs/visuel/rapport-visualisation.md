# Visualisation : ville vivante et modes d'observation

Bilan du travail du 1er décembre 2026 (nuit du 30 nov. au 1er déc.). Il fait passer la scène Godot de
la maquette au rendu décrit par l'**atlas « une ville vivante »** et le **cahier des spécifications
visuelles**, rangés dans ce dossier : `atlas-ville-vivante.png` et `specifications-visuelles.docx`.

**Règle suivie du début à la fin** (cahier §2 et §10) : la scène reste de la **représentation**.
Aucune fonction ajoutée ne change la simulation, ses règles, ses décisions ou ses résultats. La scène
dessine ce que le pont lui envoie. Quand elle calcule quelque chose elle-même (le trajet d'un agent
dans les rues), la légende le dit.

## 1. Lancer la visualisation le matin

Prérequis : Docker Desktop démarré. Il était arrêté cette nuit et je l'ai relancé ; s'il ne démarre
pas tout seul avec Windows, il faut l'ouvrir à la main. **Le pont ne tourne plus** : Windows a manqué
de mémoire vive pendant la nuit, et Claude Code a arrêté le pont et le run de démonstration (voir §4).
Il faut donc relancer le pont.

> Mémoire vive : Docker Desktop redémarre aussi les conteneurs d'un autre projet (`saas_editor_*` :
> backend, frontend, Grafana, Prometheus…). Sur une machine à 16 Go, les arrêter avant une
> démonstration laisse de la place à Ollama, au run et à Godot (`docker stop $(docker ps -q --filter
> name=saas_editor)`). Je ne les ai pas touchés.

```powershell
cd C:\Users\Siradiou\projet_parcours_S9
docker compose up -d --wait                       # Kafka et Redis
.venv\Scripts\python -m bus.topics                # topics (déjà présents : sans effet)
.venv\Scripts\python -m bridge                    # le pont, dans un terminal à part
```

Puis, dans un second terminal, l'une des deux façons de lancer la scène :

```powershell
# a) Rejouer le run de démonstration enregistré cette nuit (ville hippodamienne, 60 agents, 30 jours)
& "C:/Users/Siradiou/Downloads/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64.exe" --path godot -- --rejeu 20261201-005534-demo-visuel-s42 --vitesse 1

# b) Ouvrir la scène et choisir un run à rejouer, ou lancer une nouvelle simulation
& "C:/Users/Siradiou/Downloads/Godot_v4.7.2-stable_win64.exe/Godot_v4.7.2-stable_win64.exe" --path godot
```

Dans la scène :

| Action | Comment |
| --- | --- |
| Changer de mode d'observation | boutons du panneau de gauche, ou touches **1** (vue globale), **2** (suivi), **3** (interactions) |
| Suivre un agent | cliquer sur un agent, puis « Suivre » dans sa fiche (ou touche 2) ; « Vue globale » ou **Échap** pour revenir |
| Visiter les quartiers | « Quartier suivant ▸ » : la caméra passe de quartier en quartier et allume les lieux que ses habitants fréquentent |
| Liens entre agents | interrupteur « Réseau » : agents qui se sont parlé depuis le début du run (message direct, ou parole entendue dans un lieu) |
| Réglages d'affichage | cases Trajets, Destinations, Historique (et sa période), Regroupements, Messages, Bulles ; densité détaillée ou minimale |
| Se déplacer | molette (zoom), clic droit (rotation), flèches ou ZQSD ; clic sur la mini-carte pour recentrer |
| Masquer l'interface | touche **H** |
| Rejouer un autre run, injecter une perturbation | panneau « Pilotage » en bas à gauche (replié : cliquer sur ▸) |
| Nouvelle simulation | « ⚙ Paramètres » ; la base `demo-visuel.yaml` donne la ville hippodamienne |

Options de lancement ajoutées (après `--`) : `--vue global|suivi|interactions`, `--plan-proche`
(caméra rapprochée au démarrage).

## 2. Ce qui a été fait

### 2.1 Rendu : direction artistique d'été (cahier §3 et §4)

- **Palette** : herbe vive, sable clair, mer en trois bandes (large, lagon turquoise, hauts-fonds)
  avec une ligne d'écume ; routes gris bleuté avec trottoirs clairs et marquage blanc en tirets.
- **Lumière** : soleil chaud, ombres douces, ombres visibles jusqu'à 220 m (vue globale), couleurs
  un peu plus vives et contrastées.
- **Brume corrigée** : la brume de la météo restait active même à densité nulle et délavait toute la
  vue de loin. Elle ne s'active plus que les jours qui en ont (nuageux, pluie, orage, canicule).
- **Lieux** : chaque lieu porte une **enseigne à la couleur de son type** (pharmacie verte, plage
  jaune, piscine bleue, réseaux sociaux magenta, centre commercial orange, terrain de sport vert
  clair, domicile crème), de taille constante à l'écran, donc lisible en vue globale, plantée sur une
  balise de la même couleur.
- **Littoral** : palmiers le long de la plage, phare rayé rouge et blanc, ponton, voiliers et
  barques. Le tirage est fixe, donc le rejeu montre la même côte.
- Les **quatre plans** (radioconcentrique, hippodamien, en étoile, linéaire) restent tous
  disponibles. Le plan hippodamien, recommandé pour la première version (§4.1), a sa configuration
  de démonstration : `configs/demo-visuel.yaml`.

### 2.2 Agents et déplacements (cahier §5)

| Exigence du cahier | Réalisation |
| --- | --- |
| Agent lisible depuis la caméra globale | personnage 3D de près ; de loin, un **marqueur** à la couleur de son sens flotte au-dessus de lui et grossit avec le recul |
| Adoption distincte de la couleur du sens | le porteur a un **flacon** au-dessus de la tête et son marqueur est **cerclé d'or** : sens et adoption ne se confondent jamais |
| Animation de marche, immobile distinct | marche le long du trajet, arrêt à l'arrivée ; état « immobile / en marche / arrivé » dans la fiche |
| Trajet physique | l'agent **marche par les rues** : graphe tiré des routes du plan et de la promenade, plus court chemin (A*) ; ruban **cyan** pendant la marche, effacé à l'arrivée |
| Destination | **anneau cyan** et losange flottant sur le lieu visé, tant que l'agent marche |
| Historique | les 30 derniers parcours de chaque agent ; en **tirets bleus** ; période au choix (1, 3, 7 jours, tout) ; pour l'agent suivi, ou pour tous (au plus 3 jours, pour rester lisible) |
| Regroupement sans cacher les personnages | **anneau violet** au sol autour d'un lieu où sont au moins 3 agents, avec le nombre de présents et leurs sens |
| Sélection | **halo cyan qui pulse** sous l'agent, fiche détaillée |
| Pas 120 étiquettes permanentes | identifiant seulement dans la fiche, à la sélection |

**Ce que la simulation donne, et ce que la scène calcule.** La simulation publie un lieu par jour
pour chaque agent (`agent.deplacement`, à 08:00), pas de chemin. Le trajet dans les rues est donc
**calculé par la scène**, et la légende le dit (« Trajet en cours (calculé) »). C'est conforme au
§7 (« à afficher si un déplacement est enregistré ou calculable »). Le quartier d'un agent n'est pas
publié non plus : la fiche montre le premier quartier (domicile) où on l'a vu.

### 2.3 Trois modes d'observation (cahier §6)

- **1 Vue globale** : toute la ville, tous les agents (marqueurs), les trajets du moment en trait
  fin. Les détails sont dans la fiche, à la sélection.
- **2 Suivi d'un agent** : la caméra se rapproche et suit l'agent sélectionné. Seul son trajet est
  appuyé, son historique s'affiche. La fiche donne identifiant, rôle, palier, quartier, lieu actuel,
  destination, état de déplacement, puis la dernière décision et ses sources. Retour rapide :
  bouton « Vue globale » ou Échap.
- **3 Interactions** : regroupements (anneaux violets et compteurs) et messages. Les trajets sont
  masqués pour laisser la place aux échanges.
- **Changer de mode n'interrompt ni le run ni le rejeu.**
- En plus : **vue quartier** (« Quartier suivant ») et **vue réseau** (qui a parlé avec qui).
- **Horloge d'affichage** (ajoutée le 8 déc., `lecteur.gd`) : la simulation publie une journée quand
  elle l'a finie de calculer (en modes asynchrone et autonome, les décisions arrivent d'un bloc à la
  fin du jour). Appliquées dès réception, elles donnaient de longues immobilités puis tout le monde
  bougeant en même temps. La scène garde désormais les événements et les montre à leur heure simulée,
  autour de chaque événement visible à vitesse normale, les heures sans événement en accéléré, nuit comprise (affichage adaptatif, 17 déc. ; le bandeau affiche l'heure montrée, suivie de » en accéléré). En
  direct, elle a environ un jour de retard sur le calcul (une journée n'est montrée que complète), et
  la durée d'une journée suit le rythme du run. En mode autonome, l'agenda des lieux (8 déc.) étale les
  déplacements sur la journée (départ au premier réveil, retour le soir) ; dans les modes synchrone et
  asynchrone, tout le monde part encore à 08:00 (`HEURE_DEPLACEMENT`).

### 2.4 Déplacement physique et transmission d'information (cahier §7)

Deux codes visuels, **jamais mélangés** :

| Phénomène | Représentation | Condition |
| --- | --- | --- |
| Déplacement physique | au **sol** : ruban cyan (en cours), tirets bleus (passés), anneau de destination | un `agent.deplacement` reçu |
| Transmission | en **l'air** : arc **doré** parcouru par une impulsion, vers chaque destinataire d'un message direct ou vers l'écran des réseaux ; **onde** au sol pour une parole dite dans un lieu | un `agent.message` reçu, jamais autrement |
| Présence dans un lieu | anneau violet et compteur | état courant des agents |
| Adoption | flacon et cercle d'or | état réel de l'agent (`porteur`) |

Vue réseau : la simulation ne publie pas le graphe social (abonnés, proches). La scène ne montre donc
que les **liens observés** : un message direct relie l'émetteur à ses destinataires ; une parole dite
dans un lieu relie l'orateur à ceux qui s'y trouvaient (c'est à eux que la simulation la remet). Les
liens s'épaississent quand ils se répètent. Les publications des réseaux n'en créent pas : leurs
abonnés ne sont pas connus de la scène.

### 2.5 Interface d'observation (cahier §8, §9 et §12)

- **Bandeau** : « Jour n / durée » (la durée vient du pont, voir 2.6), icône et température, état du
  run, paramètres, pause, reprise, arrêt.
- **Panneau des indicateurs** (inchangé) : sens partagé, porteurs, convergence, écart entre rôles,
  dérives, courbe.
- **Modes et réglages** : les trois modes, quartier suivant, réseau, et les réglages du §12 (trajets,
  destinations, historique et sa période, regroupements, messages, bulles, densité).
- **Légende** : couleur de chaque sens, porteur, trajet en cours (calculé), parcours passés,
  destination, message transmis, regroupement, lien.
- **Mini-carte** : rues, lieux à la couleur de leur type, agents à la couleur de leur sens, champ de
  la caméra ; un clic recentre la caméra.
- **Journal à l'heure simulée** : chaque ligne commence par « J12 08:30 ». C'est le temps simulé
  qui est affiché, jamais l'heure de réception (C3).
- Les panneaux sont **ancrés aux coins** de la fenêtre et suivent sa taille. Le pilotage est replié
  au départ. Touche H pour tout masquer.

### 2.6 Pont

Le pont ajoute `duree_jours`, la durée prévue du run lue dans son manifeste, à `pont.instantane`,
`pont.nouveau_run` et `pont.rejeu`. Elle sert au bandeau « Jour n / durée ». C'est documenté dans
`docs/pont.md` et testé dans `tests/test_pont.py`.

### 2.7 Couleurs

Le sens « banal » passe du **gris** à l'**orange** de la légende de l'atlas : le gris se confondait
avec les routes. Le cahier laisse ce choix « à confirmer » (§13) ; à valider par le binôme.

## 3. Ce qui reste différent de l'image, et pourquoi

- **L'image est une illustration générée** : le cahier le dit lui-même (« image conceptuelle, non
  issue de la scène Godot »). Avec les kits libres (Kenney, KayKit), on obtient la même direction
  (low-poly, été, mer, ville lisible), pas sa densité de détails peints.
- **« Tendance : Vaelys »** : la scène n'écrit jamais le nom de la marque (règle du projet : il vient
  de `config.monde` et n'est pas transmis à Godot). Le regroupement affiche le lieu, le nombre de
  présents et leurs sens.
- **« Accélérer »** : en direct, le rythme est celui des modèles ; en rejeu, la vitesse se choisit au
  lancement (panneau Pilotage ou `--vitesse`). Il n'y a pas de bouton pour accélérer un rejeu en
  cours (le pont envoie le flux à la vitesse demandée au départ).
- **Graphe social** : non publié par la simulation, d'où la vue réseau « liens observés » (2.4).
- **Run de démonstration incomplet** : il s'est arrêté au jour 29 sur 30 (manque de mémoire, §4). Il
  est rejouable tel quel ; pour un run complet, relancer
  `.venv\Scripts\python -m sim.run --config configs/demo-visuel.yaml` (environ 15 min avec les
  modèles), de préférence sans autre application lourde ouverte.

## 4. Vérifications

- Tests de la scène (`godot/tests/test_monde.gd`, lancés par `pytest -m godot`) : tous réussis.
  Ajouts : trajet par les rues et non à travers les pâtés de maisons, découpe du graphe aux
  croisements, effacement du trajet à l'arrivée, transmissions et liens, regroupement et ses
  présents, intensité des trajets selon le mode, suivi, retour à la vue globale, visite des
  quartiers, densité minimale, mini-carte, heure simulée du journal.
- Tests Python hors services : 318 réussis (`pytest -m "not integration and not ollama and not
  godot"`), dont le nouveau test du pont ; ruff sans remarque.
- **Fluidité** (outil `godot/outils/charge.gd`, sans pont) : 120 agents qui changent **tous** de lieu
  chaque seconde, avec des messages, dans une grande ville (18 lieux), RTX 5060 : **52 images/s** en
  moyenne (40 au plus bas) en plan hippodamien, **56** (55 au plus bas) en radioconcentrique. C'est le
  pire cas ; un rejeu réel est plus calme.
- Captures de contrôle : les quatre plans, la maquette à sept zones (runs d'avant la ville), et le run
  de démonstration (ci-dessous).
- **Incident de la nuit** : vers 01 h 10, Windows a manqué de mémoire vive (environ 2,5 Go libres sur
  15 : Ollama, le run, Kafka, Godot et les conteneurs d'un autre projet). Claude Code a arrêté deux
  tâches de fond : le pont et le run de démonstration (au jour 29 sur 30, déjà enregistré jusque-là).
  Je ne les ai pas relancés. Les dernières captures ont donc été faites avec un outil qui rejoue un
  run exporté sans pont (`godot/outils/rejouer_fichier.gd`).

### Captures (run de démonstration, ville hippodamienne)

| | |
| --- | --- |
| ![Vue globale](captures/vue-globale.jpg) Vue globale, jour 22 | ![Suivi](captures/suivi.jpg) Suivi d'un agent en marche |
| ![Interactions](captures/interactions.jpg) Interactions : regroupements, messages | ![Réseau](captures/reseau.jpg) Vue réseau : qui a parlé avec qui |
| ![Quartier](captures/quartier.jpg) Quartier suivant : lieux fréquentés | ![Charge](captures/charge-120-agents.jpg) 120 agents, grande ville radioconcentrique |

### Outils ajoutés (`godot/outils/`)

- `charge.gd` : mesure de fluidité, N agents tous en mouvement dans une ville exportée de
  `sim.ville` (mode d'emploi en tête du fichier).
- `rejouer_fichier.gd` : rejoue un run exporté en JSON lignes, sans pont ni Kafka, et enregistre une
  capture (vue, agent suivi, réseau, historique, quartier au choix).

## 5. Commits

| Commit | Contenu |
| --- | --- |
| `8ec124b` | Rendu : palette d'été, rues, enseignes, littoral, brume corrigée, mise à l'échelle de la fenêtre |
| `982bb68` | Déplacements par les rues, couche des tracés, trois modes d'observation, interface, tests |
| `089d3d3` | Pont : durée du run (`duree_jours`), documentation et test |
| `75b0601` | Finitions (vue réseau, sélection de loin, suivi), outils de charge et de capture |
| suivant | Documentation : ce rapport, captures, atlas et cahier rangés ici, configuration de démonstration, README, CLAUDE.md, journal de bord et son PDF |

## 6. À décider par le binôme

- Confirmer les couleurs (banal en orange, cahier §13).
- Durée de l'historique affichable : 30 parcours par agent, au plus 3 jours pour tous les agents à la
  fois (cahier §13, « politique de conservation »).
- Publier ou non le graphe social dans `monde.plan` (nouvelle version de schéma) pour une vraie vue
  réseau, au lieu des seuls liens observés.
- Faut-il un bouton « Accélérer » en rejeu ? Il demanderait au pont de changer la vitesse d'un flux
  en cours (nouveau message de contrôle du rejeu).
