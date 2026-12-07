"""Réveils du mode autonome (étape 16 ter, décidé le 7 déc.).

Chaque jour, un agent se réveille `consultations` fois dans la plage d'activité de son rôle
(section `rythmes`) : les heures sont d'abord réparties régulièrement dans la plage (au milieu de
parts égales), puis décalées chacune d'au plus `ecart_min` minutes et ramenées dans la plage. Le
rythme dépend du rôle, jamais d'une catégorie sociale (A5).

Les tirages passent par un générateur propre à l'agent et au jour, à part de ses autres tirages :
le mode autonome ne change rien aux tirages des modes synchrone et asynchrone, et deux runs de
même graine se réveillent aux mêmes heures.
"""

import random

from agents.roles import Role
from sim.config import RythmeRole, RythmesConfig
from sim.domaine import MINUTES_PAR_JOUR, debut_du_jour


def generateur_reveils(seed: int, jour: int, agent_id: str) -> random.Random:
    """Générateur des réveils d'un agent pour un jour (une chaîne : stable d'un processus à
    l'autre, contrairement à `hash()`)."""
    return random.Random(f"{seed}:rythme:{jour}:{agent_id}")


def heures_de_reveil(rythme: RythmeRole, ecart_min: int, rng: random.Random) -> tuple[int, ...]:
    """Minutes du jour (0 à 1439) des réveils, strictement croissantes."""
    n = rythme.consultations
    largeur = rythme.fin - rythme.debut
    heures = []
    for i in range(n):
        centre = rythme.debut + round((i + 0.5) * largeur / n)
        decale = centre + rng.randint(-ecart_min, ecart_min)
        heures.append(min(rythme.fin, max(rythme.debut, decale)))
    heures.sort()
    for i in range(1, n):  # deux réveils à la même minute n'en font qu'un : on garde le compte
        heures[i] = max(heures[i], heures[i - 1] + 1)
    return tuple(min(h, MINUTES_PAR_JOUR - 1) for h in heures)


class Rythmes:
    """Réveils de chaque agent, jour par jour."""

    def __init__(self, config: RythmesConfig, seed: int) -> None:
        self.config = config
        self.seed = seed

    def a_un_rythme(self, role: Role) -> bool:
        return role in self.config.roles

    def reveils(self, agent_id: str, role: Role, jour: int) -> tuple[int, ...]:
        """Réveils de l'agent ce jour-là, en minutes simulées depuis le jour 1 à 00:00."""
        rythme = self.config.roles[role]
        rng = generateur_reveils(self.seed, jour, agent_id)
        minute0 = debut_du_jour(jour)
        return tuple(minute0 + h for h in heures_de_reveil(rythme, self.config.ecart_min, rng))
