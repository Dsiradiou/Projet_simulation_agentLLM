# Mode autonome : explications pour la soutenance (étape 16 ter)

Notes de préparation, 8 décembre 2026. Mesures de référence : `docs/mesures/autonome_2026-12-07.md`
et `docs/bilans/bilan-mode-autonome_2026-12-07.md`.

---

## 1. Le point à présenter aux profs

### Le problème de départ

Il y avait deux modes de temps, synchrone et asynchrone. Dans les deux, un message envoyé un jour
n'est lu que le lendemain au plus tôt. Une rumeur ne peut donc pas circuler dans la journée, ce
qui n'est pas réaliste pour un sujet sur la viralité.

### Ce qu'on a construit

Un troisième mode, **autonome** :

- **Agenda de réveils.** Chaque agent se réveille plusieurs fois par jour, selon le rythme de son
  rôle. Par exemple, un créateur de contenu se réveille 6 fois entre 8 h et 23 h, un sceptique 2 fois.
- **Messages le jour même.** Un message devient lisible 15 minutes après son envoi.
- **Budget d'appels plafonné.** Il faut au moins 3 h entre deux réflexions, et au plus 3
  réflexions par jour. Un réveil sans rien de nouveau ne coûte aucun appel au modèle.

### Comment on garantit qu'aucun agent ne voit le futur (C6)

C'est le cœur technique, à mettre en avant. On utilise une **simulation à événements discrets avec
avance conservatrice** :

- Un réveil à l'heure *w* n'est traité que lorsque toutes les réflexions en cours ont dépassé
  *w* − 15 min.
- Comme un message met 15 min à arriver, rien de ce qui reste à calculer ne peut atteindre cet agent
  avant *w*.
- La durée d'une réflexion est le temps de calcul propre à l'agent. L'attente du GPU n'est pas
  comptée.

On l'a vérifié sur les événements du run C1, sans aucune violation : chaque message est livré au
moins 15 min après son envoi, aucune lecture n'a lieu avant la livraison, il y a toujours au moins
184 min entre deux réflexions et jamais plus de 3 par jour.

### La démarche : l'hypothèse écrite avant de mesurer (C5)

| Hypothèse | Verdict |
|---|---|
| 1. La mode décolle et culmine plus tôt | **En partie.** C'est net en C0 (5 graines) : 19 porteurs au jour 30 contre 7, pic au jour 44 contre 52. En C1, une fois lancée, la diffusion va 1,5 à 2 fois plus vite, mais le départ est plus tardif. |
| 2. Les rôles qui consultent le plus donnent le ton | **Non confirmé.** Les créateurs dominent déjà en synchrone. |
| 3. Moins de 1,5 fois les appels du synchrone | **Confirmé.** ×1,02 à ×1,05 (705 appels contre 689), pour la même durée réelle. |
| 4. Le sens par rôle tient | **Confirmé.** Mêmes majorités dans chaque rôle, information mutuelle significative (p = 0,005). |

### Ce qui montre la rigueur (à dire explicitement)

- **Un défaut trouvé par la mesure, pas par les tests.** Les « redécouvertes » déclenchaient de 64
  à 88 décisions alors qu'il n'y avait que 1 à 10 oublis. Il a été diagnostiqué, corrigé et couvert
  par un test qui échoue sans le correctif. Le run C1 lancé avant le correctif a été jeté.
- **Aucune régression.** Les modes synchrone et asynchrone gardent exactement la même empreinte
  d'événements avant et après la nouvelle étape.
- **Reproductibilité.** Trois processus avec la même graine donnent le même flux de 5 268
  événements, et le rejeu sans LLM est fidèle.
- **Honnêteté sur le C1.** Le départ tardif ne vient pas du mode. Jusqu'au jour 10, les runs sont
  identiques. Au jour 11, deux réponses du LLM diffèrent : en synchrone, le pharmacien et l'habitué
  recommandent le produit, en autonome ils l'ignorent. Une seule graine ne permet pas de séparer
  l'effet du mode de la variabilité du LLM.

### Les limites, à annoncer avant qu'on les pose

- **Une seule graine en C1.** Le point 1 de l'hypothèse se tranchera dans les campagnes.
- **179 informations manquées**, qui portent sur 46 messages. Le 8b garde sa phase à part pour des
  raisons de VRAM, donc ses messages arrivent « en retard ». C'est un coût de la contrainte
  matérielle, mesuré et non caché.
- **Un biais possible dans le résultat C0.** En autonome, le C0 prend 1,55 fois plus de décisions
  (988 contre 638). Le décollage plus précoce peut donc venir en partie des occasions de décider en
  plus, et pas seulement des messages plus rapides. Un prof attentif peut le relever.

---

## 2. Les termes : réveil, messages, *w*

### Un « réveil », c'est quoi ?

Un **réveil** est un moment de la journée simulée où un agent « regarde ce qui se passe », comme
quelqu'un qui consulte son téléphone. Entre deux réveils, l'agent ne lit rien et ne fait rien.

Chaque rôle a une plage horaire et un nombre de réveils par jour (section `rythmes` de
`configs/default.yaml`) :

| Rôle | Plage | Réveils par jour |
|---|---|---|
| créateur de contenu | 08:00 – 23:00 | 6 |
| journaliste | 08:00 – 21:00 | 4 |
| responsable de marque | 08:30 – 20:00 | 4 |
| pharmacien | 08:30 – 19:30 | 3 |
| habitué du soin | 08:00 – 21:00 | 3 |
| vendeur | 09:00 – 20:00 | 3 |
| baigneur occasionnel | 09:00 – 21:00 | 2 |
| sceptique | 09:00 – 22:00 | 2 |
| fidèle à une autre marque | 09:00 – 21:00 | 2 |
| marque concurrente | 10:00 | 1 |

Les heures exactes sont tirées avec la graine : la plage est découpée en parts égales, chaque
réveil tombe au milieu d'une part, décalé d'au plus 30 min. Un sceptique peut ainsi se réveiller à
12:10 et à 18:40.

Dans les deux autres modes, chaque agent passe **une seule fois par jour**. Ici, il passe
plusieurs fois.

### Que se passe-t-il à un réveil ?

À chaque réveil, la simulation prépare pour l'agent sa **perception**, c'est-à-dire ce qu'il sait à
cet instant :

- les messages qui lui sont arrivés depuis son dernier réveil ;
- ce qu'il voit autour de lui : qui porte la crème dans son lieu, la météo, une perturbation (orage,
  rupture de stock…) ;
- ses souvenirs et la mémoire collective, seulement ceux datés d'avant cette minute.

Ensuite, deux cas :

- **Rien de nouveau** : l'agent garde sa décision précédente. **Aucun appel au LLM.**
- **Un déclencheur** (un message reçu, un flacon vide, un orage…) : l'agent **réfléchit**,
  c'est-à-dire qu'un appel au LLM produit une décision (acheter, ignorer, recommander, envoyer un
  message…).

La réflexion est limitée : au moins 3 h entre deux réflexions, et au plus 3 par jour. C'est
pourquoi le run C1 a 9 240 réveils pour seulement 936 décisions : 9 réveils sur 10 ne coûtent rien.

### Quels messages sont envoyés aux agents ?

Les messages sont produits par les décisions des agents eux-mêmes : quand un agent réfléchit, il
peut choisir de parler. Il y a trois canaux :

| Canal | Qui le reçoit | Exemple |
|---|---|---|
| **Message direct** | ses proches (`contacts`) | « Essaie Vaelys, elle tient bien à l'eau » |
| **Propos sur place** | les personnes présentes dans le même lieu (plage, pharmacie…) | le pharmacien conseille un client |
| **Publication réseaux** | ses abonnés | le créateur poste une vidéo |

Dans tous les cas, un message n'est **lisible que 15 min après son envoi**. Un message envoyé à
10:40 est livré à 10:55, et le destinataire ne le lit qu'à son **prochain réveil après 10:55**.

Nuance (décision B) : le message direct et le propos sur place peuvent déclencher une réflexion
tout de suite. La publication réseaux, elle, attend le délai de réflexion habituel, en jours. On ne
réagit pas à chaque post vu passer.

Même délai pour l'état des autres : à 11:00, un agent voit qui portait la crème à 10:45.

### Le « w »

**w, c'est simplement l'heure d'un réveil** (*w* pour *wake*). Par exemple, « le réveil du
sceptique à w = 11:00 ».

### Un second tirage des réveils : `poisson` (décidé le 8 déc.)

Le tirage `regulier` est très régulier : un créateur se réveille à peu près toutes les 2 h 30, 6
fois chaque jour, comme tous les autres créateurs. L'activité réelle est plutôt irrégulière et en
rafales. D'où une option, `rythmes.tirage: poisson` :

- **Rythme propre à chaque agent** : tiré une fois pour le run, autour de celui de son rôle
  (facteur log-normal de moyenne 1, réglage `dispersion: 0.5`). Dans un même rôle, il y a des
  agents très actifs et des discrets.
- **Réveils de Poisson** : l'attente jusqu'au réveil suivant est tirée au hasard (loi
  exponentielle). Le nombre de réveils change d'un jour à l'autre, et des réveils peuvent être
  rapprochés ou espacés. Il y a au moins un réveil par jour.

Ce qui ne change pas : la graine (même tirage d'un run à l'autre, en C0 comme en C1), les
plafonds de réflexion (donc le budget d'appels LLM), les plages horaires et le nombre moyen de
consultations de chaque rôle. `regulier` reste le défaut : les runs du 7 déc. restent valables.

---

## 3. L'avance conservatrice en détail, avec des exemples

### L'idée de base : deux horloges

Le mode autonome fait tourner deux horloges en même temps, et c'est ce qui rend la partie délicate.

- **L'heure simulée** : l'heure dans le monde des agents (10:00, 11:00…).
- **Le temps réel** : les secondes que l'ordinateur passe à calculer, surtout les appels au LLM sur
  la carte graphique.

L'ordinateur ne calcule pas les agents dans l'ordre de l'heure simulée. Un petit modèle (1.7b)
répond en 1 seconde, le 8b en 4 secondes, et plusieurs calculs tournent en même temps. Il faut
donc une règle qui garantit que **ce qu'un agent voit à 11:00 est exactement ce qui existe à 11:00
dans le monde**, ni plus ni moins.

### Brique 1 : la durée d'une réflexion en heure simulée

Quand un agent réfléchit, on mesure le temps de calcul de son appel au LLM, puis on le convertit
(réglage `simulation.autonome.minutes_par_seconde`) :

> **1 seconde de calcul = 15 minutes simulées**

| Agent | Modèle | Calcul réel | Durée simulée |
|---|---|---|---|
| sceptique | 1.7b | 1 s | 15 min |
| journaliste | 4b | 2 s | 30 min |
| pharmacien | 8b | 4 s | 1 h |

Un pharmacien qui se réveille à 10:00 et réfléchit 4 s émet donc sa décision et son éventuel
message à **11:00**.

### Brique 2 : le délai de 15 min d'un message

Un message émis à 11:00 est **livré à 11:15**. Le destinataire le lit à son premier réveil après
11:15.

### Brique 3 : la borne qui grandit pendant le calcul

Pendant qu'une réflexion tourne, on ne connaît pas encore sa fin. On sait seulement qu'elle **ne
finira pas avant** ce qu'elle a déjà consommé. Chaque seconde de calcul écoulée repousse ce
plancher de 15 min.

Exemple : le pharmacien démarre à 10:00.

```
temps réel écoulé :   0 s     1 s     2 s     3 s     4 s (fini)
plancher de la fin : 10:00   10:15   10:30   10:45   → fin réelle 11:00
```

À 2 s, on ne sait pas s'il finira à 10:31 ou à 12:00, mais on sait qu'il ne finira **pas avant
10:30**.

### La règle

> Un réveil à l'heure **w** n'est traité que lorsque **toutes les réflexions encore en cours** ont
> un plancher **au-delà de w − 15 min**.

La raison : si une réflexion finit au plus tôt après w − 15, son message est livré au plus tôt
après w. Il ne peut donc rien changer à ce que l'agent voit à w. Tant qu'une réflexion pourrait
encore finir avant w − 15, elle pourrait envoyer un message qui doit être lu à w, et il faut
l'attendre.

Voici cinq situations concrètes.

### Exemple 1 : il faut attendre, et un message arrive

- Le pharmacien (8b) se réveille à **10:00** et réfléchit pendant **2,67 s**, soit 40 min.
- Le sceptique se réveille à **w = 11:00**. Il faut donc que toute réflexion en cours ait un
  plancher au-delà de **10:45**.

```
temps réel  plancher pharmacien   au-delà de 10:45 ?   réveil du sceptique
  0 s           10:00                  non              en attente
  1 s           10:15                  non              en attente
  2 s           10:30                  non              en attente
  2,67 s     FINI : 10:40         (réflexion terminée)
```

Le pharmacien a fini à 10:40 et envoie au sceptique « Je vous la conseille ». Le message est livré
à 10:55. On traite alors le réveil de 11:00 : **le sceptique voit le message**. ✔

**Sans la règle**, l'ordinateur aurait traité le sceptique à 0 s, boîte vide, et le message daté
de 10:55 aurait été « raté ». La simulation aurait été fausse.

### Exemple 2 : on peut avancer avant la fin du calcul

Même situation, mais le pharmacien réfléchit longtemps : **6 s**, soit une fin à 11:30.

```
temps réel  plancher pharmacien   au-delà de 10:45 ?   réveil du sceptique
  0 s           10:00                  non              en attente
  3 s           10:45                  non (égal)       en attente
  3,1 s         10:46                  OUI              → traité maintenant
  6 s        FINI : 11:30
```

À 3,1 s, on sait que le pharmacien finira **au plus tôt à 10:46**, donc que son message arrivera
**au plus tôt à 11:01**. Il ne peut pas concerner le réveil de 11:00. On traite le sceptique
**pendant que le pharmacien calcule encore**.

Le message, émis à 11:30, est livré à 11:45 : le sceptique le lira à son réveil suivant. C'est
correct, car à 11:00 ce message n'existe pas encore dans le monde. ✔

### Exemple 3 : les réveils proches tournent en parallèle

- Le créateur se réveille à **10:00** et réfléchit (4b).
- Le journaliste se réveille à **w = 10:10** et doit attendre un plancher au-delà de **9:55**.

Le plancher du créateur vaut **déjà 10:00** au départ, qui est au-delà de 9:55. Le journaliste est
traité **tout de suite**, et les deux appels partagent la carte graphique.

C'est **à cela que servent les 15 min de délai**. Sans délai minimum, il faudrait que toute
réflexion en cours ait dépassé w lui-même, et les agents passeraient presque un par un. Les 15 min
donnent une marge qui permet de calculer plusieurs agents à la fois **sans jamais tricher sur le
temps**.

### Exemple 4 : l'attente du GPU ne compte pas

La carte graphique ne prend que 2 appels du 1.7b à la fois. Trois baigneurs A, B et C se réveillent
à 9:30 :

```
temps réel  0 s ─────── 1 s ─────── 2 s
GPU place 1 :  A calcule  │
GPU place 2 :  B calcule  │
en file     :  C attend   │  C calcule
```

C a passé 1 s à attendre et 1 s à calculer :

- **compté** : 1 s de calcul, soit 15 min, donc fin à **9:45** ;
- **non compté** : la seconde d'attente.

Sinon C « réfléchirait 30 min » simplement parce que A et B occupaient la carte, ce qui ne dit rien
de C. De même, le **chargement du 8b** (environ 13 s) n'est pas compté : sinon chaque pharmacien
réfléchirait plus de 3 heures simulées à cause du matériel.

Pendant que C attend, son plancher reste à 9:30. Il peut donc retenir d'autres réveils. C'est
voulu : on préfère attendre que risquer une erreur, d'où le mot « conservatrice ».

### Exemple 5 : l'ordre réel n'est pas l'ordre simulé

- Le pharmacien (8b) se réveille à **10:00** : 2,67 s de calcul, fin à **10:40**.
- Le sceptique (1.7b) se réveille à **11:00**, après le pharmacien : 1 s de calcul, fin à **11:15**.

Si le sceptique a démarré une fois le pharmacien fini, l'ordre est simple. Mais si le pharmacien
vient d'une phase plus tardive ou d'un calcul plus lent, la décision du sceptique peut être
**finie en temps réel avant** celle du pharmacien.

Les décisions terminées sont donc mises **en attente**, puis appliquées **dans l'ordre de l'heure
simulée** (10:40, puis 11:15), dès qu'on est sûr qu'aucune autre décision ne peut encore se glisser
avant. Le monde évolue ainsi dans l'ordre simulé, quel que soit l'ordre de fin des calculs.

### Le cas du 8b et les « informations manquées »

Le 8b ne tient pas en mémoire avec les deux autres modèles, donc il calcule **dans sa propre
phase**, avant ou après les autres. Pendant la phase du 1.7b et du 4b, les réflexions du 8b
n'existent pas encore, et la règle ne peut pas les attendre.

Si un pharmacien envoie un message livré à 10:55 et qu'un sceptique s'est déjà réveillé à 11:00
dans la phase précédente, le sceptique ne l'a pas vu à 11:00. Il le lira à son réveil suivant.

Ce n'est **pas une triche** : personne ne voit le futur. C'est un **retard** dû au matériel. Il est
**compté** (179 informations manquées dans le run C1, sur 46 messages distincts) plutôt que caché.

### La vérification

Après le run C1, on a relu tous les événements pour contrôler les règles :

| Règle | Constaté |
|---|---|
| Un message est livré au moins 15 min après son envoi | toujours |
| Personne ne lit un message avant sa livraison | jamais violé |
| Au moins 3 h (180 min) entre deux réflexions d'un agent | le plus court écart est de 184 min |
| Au plus 3 réflexions par jour | toujours respecté |

---

## 4. À dire aux profs en 30 secondes

> « Chaque agent se réveille plusieurs fois par jour à ses propres heures. Il lit les messages
> arrivés (15 minutes après leur envoi) et ne réfléchit avec le LLM que si quelque chose a changé.
> Chaque réflexion a une durée simulée proportionnelle à son temps de calcul. Pour traiter le réveil
> d'un agent à 11:00, on attend que chaque calcul encore en cours soit assuré de finir après 10:45.
> Ce qu'il produira ne pourra donc arriver qu'après 11:00. On ne montre jamais à un agent un monde
> incomplet, et grâce à cette marge de 15 minutes, plusieurs agents peuvent quand même réfléchir en
> parallèle sur le GPU. On l'a vérifié sur tous les événements du run : aucune lecture avant
> livraison. »

---

## 5. Pistes d'amélioration proposées (8 déc., non tranchées)

1. **Séparer les deux causes du décollage en C0** : variante autonome plafonnée à une décision par
   jour, pour isoler l'effet de la lecture le jour même de celui des décisions supplémentaires.
2. **Mesurer le bruit propre au LLM** : 2 ou 3 répétitions par mode à graine fixe, pour comparer
   l'effet du mode à la variabilité du LLM (les deux runs synchrones de graine 42 donnent déjà 19 et
   17 jours de 5 à 30 porteurs).
3. **Faire varier le délai de lecture** (15 min, 2 h, 6 h, 24 h) : une courbe « délai → jour du
   pic », gratuite en C0, qui fait le pont entre l'autonome et le synchrone.
4. **Statistiques sur 5 graines** : médiane et étendue plutôt que moyenne ± écart-type (la graine
   2 donne un écart-type de 22,9 pour une moyenne de 19,2) ; test non paramétrique ou bootstrap.
5. **Informations manquées du 8b** : variante où le 8b passe en premier dans la journée, pour
   chiffrer le gain en informations manquées et le coût en chargements.
6. **Démo Godot** : vérifier si la scène anime les heures dans la journée (arcs de message, agents
   qui bougent à leurs heures de réveil). C'est l'argument visuel du mode.
7. **Rejeu enregistré du run C1 autonome** pour la soutenance, plutôt qu'un run en direct de 23 min.
8. Ranger `docs/bilans/bilan-mode-autonome_2026-12-07.md` dans `docs/mesures/`.
9. Tests instables (ChromaDB, pont) : à régler à l'étape 17 (R3), avant les campagnes de nuit.
