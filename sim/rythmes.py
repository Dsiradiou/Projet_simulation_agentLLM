"""Réveils du mode autonome (étape 16 ter, décidé le 7 déc.).

Chaque jour, un agent se réveille dans la plage d'activité de son rôle (section `rythmes`). Deux
tirages, au choix de la configuration (`rythmes.tirage`) :

- `regulier` (7 déc.) : `consultations` réveils, d'abord répartis régulièrement dans la plage (au
  milieu de parts égales), puis décalés chacun d'au plus `ecart_min` minutes et ramenés dans la
  plage ;
- `poisson` (8 déc.) : chaque agent tire une fois pour tout le run un rythme propre, autour de
  celui de son rôle (facteur log-normal de moyenne 1, `dispersion`) ; ses réveils du jour sont
  ceux d'un processus de Poisson de ce rythme dans la plage (intervalles exponentiels). Nombre de
  réveils et écarts varient d'un jour à l'autre, et d'un agent à l'autre dans un même rôle ; en
  moyenne, un rôle garde `consultations` réveils par jour. Un jour sans réveil tiré en reçoit un,
  tiré dans la plage : chaque agent passe au moins une fois par jour (notoriété, flacon vide).

Le rythme dépend du rôle et d'un tirage individuel, jamais d'une catégorie sociale (A5). Les
tirages passent par des générateurs propres à l'agent, à part de ses autres tirages : le mode
autonome ne change rien aux tirages des modes synchrone et asynchrone, deux runs de même graine se
réveillent aux mêmes heures, en C0 comme en C1 (E1). Le budget d'appels LLM ne dépend pas du
tirage : un réveil ne coûte un appel que si l'agent a un motif de décider, dans les plafonds de
`simulation.autonome`.
"""

import random

from agents.roles import Role
from sim.config import RythmeRole, RythmesConfig, Tirage
from sim.domaine import MINUTES_PAR_JOUR, debut_du_jour


def generateur_reveils(seed: int, jour: int, agent_id: str) -> random.Random:
    """Générateur des réveils d'un agent pour un jour (une chaîne : stable d'un processus à
    l'autre, contrairement à `hash()`)."""
    return random.Random(f"{seed}:rythme:{jour}:{agent_id}")


def facteur_de_rythme(seed: int, agent_id: str, dispersion: float) -> float:
    """Rythme propre d'un agent, en multiple de celui de son rôle : log-normal de moyenne 1,
    tiré une fois pour le run avec un générateur à part."""
    if dispersion == 0:
        return 1.0
    rng = random.Random(f"{seed}:rythme_agent:{agent_id}")
    return rng.lognormvariate(-(dispersion**2) / 2, dispersion)


def _croissantes(heures: list[int]) -> tuple[int, ...]:
    """Trie ; deux réveils à la même minute n'en font qu'un, décalé d'une minute : on garde le
    compte."""
    heures.sort()
    for i in range(1, len(heures)):
        heures[i] = max(heures[i], heures[i - 1] + 1)
    return tuple(min(h, MINUTES_PAR_JOUR - 1) for h in heures)


def heures_de_reveil(rythme: RythmeRole, ecart_min: int, rng: random.Random) -> tuple[int, ...]:
    """Tirage regulier : minutes du jour (0 à 1439) des réveils, strictement croissantes."""
    n = rythme.consultations
    largeur = rythme.fin - rythme.debut
    heures = []
    for i in range(n):
        centre = rythme.debut + round((i + 0.5) * largeur / n)
        decale = centre + rng.randint(-ecart_min, ecart_min)
        heures.append(min(rythme.fin, max(rythme.debut, decale)))
    return _croissantes(heures)


def heures_poisson(rythme: RythmeRole, facteur: float, rng: random.Random) -> tuple[int, ...]:
    """Tirage poisson : réveils d'un processus de Poisson de `consultations × facteur` réveils
    par plage en moyenne ; au moins un. Minutes du jour, strictement croissantes."""
    largeur = rythme.fin - rythme.debut
    if largeur == 0:  # plage d'un instant (marque concurrente) : rien à tirer
        return heures_de_reveil(rythme, 0, rng)
    taux = rythme.consultations * facteur / largeur  # réveils par minute
    heures = []
    t = float(rythme.debut)
    while True:
        t += rng.expovariate(taux)
        if t > rythme.fin:
            break
        heures.append(int(t))
    if not heures:
        heures.append(rng.randint(rythme.debut, rythme.fin))
    return _croissantes(heures)


class Rythmes:
    """Réveils de chaque agent, jour par jour."""

    def __init__(self, config: RythmesConfig, seed: int) -> None:
        self.config = config
        self.seed = seed
        self._facteurs: dict[str, float] = {}

    def a_un_rythme(self, role: Role) -> bool:
        return role in self.config.roles

    def facteur(self, agent_id: str) -> float:
        """Rythme propre de l'agent (tirage poisson), en multiple de celui de son rôle."""
        if agent_id not in self._facteurs:
            self._facteurs[agent_id] = facteur_de_rythme(
                self.seed, agent_id, self.config.dispersion
            )
        return self._facteurs[agent_id]

    def reveils(self, agent_id: str, role: Role, jour: int) -> tuple[int, ...]:
        """Réveils de l'agent ce jour-là, en minutes simulées depuis le jour 1 à 00:00."""
        rythme = self.config.roles[role]
        rng = generateur_reveils(self.seed, jour, agent_id)
        if self.config.tirage is Tirage.POISSON:
            heures = heures_poisson(rythme, self.facteur(agent_id), rng)
        else:
            heures = heures_de_reveil(rythme, self.config.ecart_min, rng)
        minute0 = debut_du_jour(jour)
        return tuple(minute0 + h for h in heures)
