"""Interface commune des agents, à règles ou LLM, telle que l'orchestrateur la voit.

Un agent ne lit jamais Kafka ni Redis lui-même : l'orchestrateur lui donne une `Perception`
(ce qu'il peut savoir à ce moment simulé, et rien d'autre) et publie sa `Decision`.
"""

import random
from abc import ABC, abstractmethod
from dataclasses import dataclass, field
from uuid import UUID

from agents.notoriete import EtatProduit
from agents.roles import Palier, Role, palier_du_role
from bus.events import (
    AgentMessage,
    Envelope,
    LlmCall,
    Moteur,
    Motif,
    NatureIncident,
    NatureSouvenir,
    Retraits,
    WeatherPayload,
)
from sim.config import AutonomeConfig, DeclencheursConfig
from sim.domaine import Action, Canal, Sens, Zone


@dataclass(frozen=True)
class Perception:
    """Ce qu'un agent sait au moment de décider. Construite par l'orchestrateur, qui garantit
    qu'elle ne contient que des informations déjà disponibles (C6)."""

    jour: int
    minute: int
    zone: str  # lieu où il se trouve (« plage », ou « plage_2 » s'il y en a plusieurs)
    messages: tuple[AgentMessage, ...] = ()  # messages livrés depuis la dernière décision
    evenements: tuple[Envelope, ...] = ()  # perturbations du monde survenues depuis
    meteo: WeatherPayload | None = None
    # Part de porteurs dans sa zone, état de la veille ; None dans le run témoin sans diffusion.
    part_porteurs_zone: float | None = 0.0
    flacon_vide: bool = False  # son flacon est fini (étape 13) : il doit racheter pour continuer
    achat_rate: bool = False  # la veille, il a voulu acheter mais le rayon était vide
    promotion_concurrente: bool = False  # le concurrent est en promotion (fait public du monde)
    # Début de l'étape 16 : ce qui remet le produit en tête (notoriété) ou en lasse.
    porteurs_vus: int = 0  # autres porteurs dans sa zone (état de la veille) ; 0 dans le témoin
    rayon: bool = False  # le produit est en rayon là où il se trouve
    notoriete: float = 1.0  # A après la mise à jour du jour (1 sans oubli)
    lassitude: float = 0.0  # L après la mise à jour du jour (0 sans lassitude)
    niveau_lassitude: int = 0  # 0 à 3 : phrase de lassitude du prompt
    reveil: int = 0  # mode autonome : rang du réveil dans la journée (0 pour le premier)
    # Réveils choisis (11 déc.) : ses réveils encore prévus aujourd'hui et son programme du
    # lendemain, en minutes du jour ; None quand l'agent ne choisit pas ses réveils.
    reveils_prevus: tuple[int, ...] | None = None
    programme: tuple[int, ...] | None = None


@dataclass(frozen=True)
class MessageIntent:
    """Message que l'agent veut envoyer. L'orchestrateur fixe sa date de livraison."""

    canal: Canal
    contenu: str
    destinataires: tuple[str, ...] = ()


@dataclass(frozen=True)
class IncidentAgent:
    """Incident survenu pendant une décision (relance, repli...). L'agent ne publie rien lui-même :
    l'orchestrateur le publie sur `sim.incidents`, rattaché à la décision (A4, F6)."""

    nature: NatureIncident
    detail: str
    tentative: int = 0


@dataclass(frozen=True)
class SouvenirRetenu:
    """Souvenir enregistré pendant une décision (épisode, ou bilan d'une semaine passée).
    L'orchestrateur le publie en `agent.souvenir`, rattaché à la décision (M7, décidé le 4 nov.)."""

    source: str
    nature: NatureSouvenir
    jour: int
    texte: str
    importance: int


@dataclass(frozen=True)
class Decision:
    action: Action
    sens: Sens
    justification: str
    porteur: bool
    moteur: Moteur
    palier: Palier | None = None
    appel_llm: LlmCall | None = None
    messages: tuple[MessageIntent, ...] = ()
    deplacement: Zone | None = None  # type de zone : il gagne son lieu habituel de ce type
    caused_by: tuple[UUID, ...] = field(default=())  # événements de la perception utilisés
    incidents: tuple[IncidentAgent, ...] = ()
    sources: tuple[str, ...] = ()  # passages du corpus et souvenirs montrés au modèle (RAG)
    retraits: Retraits | None = None  # agents LLM : ce que la réduction du prompt a retiré
    souvenirs: tuple[SouvenirRetenu, ...] = ()  # ce que l'agent a retenu (étape 16)
    # Réveils choisis (mode autonome, 11 déc.), en minutes du jour : le reste de la journée, puis
    # le lendemain et les jours suivants. None : l'orchestrateur les fixe par règle.
    reveils_aujourdhui: tuple[int, ...] | None = None
    reveils_demain: tuple[int, ...] | None = None


# Actions qui font d'un agent un porteur. Au premier contact, seuls les innovateurs peuvent les
# choisir (X2, décidé le 10 nov.).
ACTIONS_D_ADOPTION = frozenset({Action.ACHETER, Action.APPLIQUER})


def porteur_apres(action: Action, porteur_avant: bool) -> bool:
    """L'agent utilise-t-il le produit après cette action ? Acheter ou appliquer en fait un
    porteur, abandonner l'en retire ; les autres actions ne changent rien."""
    if action in ACTIONS_D_ADOPTION:
        return True
    if action is Action.ABANDONNER:
        return False
    return porteur_avant


class Agent(ABC):
    def __init__(self, agent_id: str, role: Role, zone: str, rng: random.Random) -> None:
        self.agent_id = agent_id
        self.role = role
        self.palier: Palier | None = palier_du_role(role)
        self.zone = zone
        # Ses lieux habituels quand un type de zone a plusieurs exemplaires (sa plage, sa
        # pharmacie) ; un type absent n'en a qu'un, qui porte son nom.
        self.lieux: dict[Zone, str] = {}
        self.rng = rng
        self.derniere_decision: Decision | None = None
        # Comptes suivis sur les réseaux ; None : reçoit toutes les publications (agents de test).
        self.abonnements: tuple[str, ...] | None = None
        self.contacts: list[str] = []  # proches (messages directs)
        # Notoriété et lassitude (début de l'étape 16) ; None : le produit est toujours en tête.
        self.produit: EtatProduit | None = None
        # Déclencheurs supplémentaires (configuration) ; None : seulement messages et perturbations.
        self.declencheurs: DeclencheursConfig | None = None
        self.motif: Motif | None = None  # motif du jour, fixé par `doit_decider`
        # Mode autonome (étape 16 ter) : délai minimum entre deux réflexions et plafond par jour,
        # posés par l'orchestrateur ; None ailleurs, où l'agent passe une fois par jour.
        self.autonome: AutonomeConfig | None = None
        # Réveils choisis par l'agent (11 déc.) : nombre maximal par jour, posé par
        # l'orchestrateur ; None quand les réveils suivent le rythme du rôle.
        self.reveils_max: int | None = None
        self._derniere_reflexion: int | None = None  # minute du dernier déclenchement
        self._reflexions_du_jour: tuple[int, int] = (0, 0)  # (jour, réflexions ce jour-là)
        self._part_vue = 0.0  # part de porteurs autour de lui lors de sa dernière décision
        self._jour_decision = 0
        self._delai = 0  # délai de réflexion tiré après la dernière décision
        self._meteo_forte_veille = False
        # Journées d'usage ordinaire restant dans son flacon (étape 13) ; la plage et la piscine
        # en consomment plus (X4, 10 nov.). None : pas de commerce simulé.
        self.flacon: float | None = None
        # Premier contact (X2, 10 nov.) : seul un innovateur (seuil d'adoption parmi les plus bas
        # des rôles LLM, `agents.innovateurs`) peut acheter dès sa première décision ; les autres
        # découvrent d'abord. Vrai par défaut : aucune contrainte (agents à règles, tests).
        self.innovateur = True

    def peut_adopter(self) -> bool:
        """Peut-il devenir porteur aujourd'hui ? Pas à sa première décision s'il n'est pas un
        innovateur."""
        return self.innovateur or self.derniere_decision is not None

    def lieu_de(self, zone: Zone) -> str:
        """Le lieu où il va quand il se rend dans une zone de ce type."""
        return self.lieux.get(zone, zone.value)

    @property
    def porteur(self) -> bool:
        """Il utilise le produit : sa dernière décision le dit, et son flacon n'est pas fini."""
        if self.derniere_decision is None or not self.derniere_decision.porteur:
            return False
        return self.flacon is None or self.flacon > 0

    @property
    def sens(self) -> Sens | None:
        return self.derniere_decision.sens if self.derniere_decision else None

    def doit_decider(self, perception: Perception) -> bool:
        """Déclencheur (règle 10 de CLAUDE.md) : sans changement de situation, l'agent garde sa
        décision précédente et ne coûte aucun appel. Appelé une fois par jour pour chaque agent,
        après la mise à jour de sa notoriété ; le motif retenu est gardé dans `motif` et publié
        avec la décision (F6)."""
        self.motif = self._motif(perception)
        if self.motif is not None and self.autonome is not None:
            if not self._peut_reflechir(perception):
                self.motif = None  # ses messages attendent son prochain réveil
            else:
                jour, n = self._reflexions_du_jour
                self._reflexions_du_jour = (
                    perception.jour,
                    n + 1 if jour == perception.jour else 1,
                )
                self._derniere_reflexion = perception.minute
                if self.produit is not None:
                    # La notoriété n'est mise à jour qu'au premier réveil du jour : une
                    # (re)découverte appelle cette réflexion-ci, pas une à chaque réveil (lot 5).
                    self.produit.transition = None
        return self.motif is not None

    def _peut_reflechir(self, p: Perception) -> bool:
        """Mode autonome : au moins `reflexion_min_min` depuis sa dernière réflexion, et pas plus de
        `appels_max_jour` réflexions dans la journée (décidé le 7 déc.)."""
        assert self.autonome is not None
        jour, n = self._reflexions_du_jour
        if jour == p.jour and n >= self.autonome.appels_max_jour:
            return False
        dernier = self._derniere_reflexion
        return dernier is None or p.minute - dernier >= self.autonome.reflexion_min_min

    def _motif(self, p: Perception) -> Motif | None:
        d = self.declencheurs
        m = p.meteo
        forte = bool(d and m and (m.conditions == "canicule" or m.indice_uv >= d.meteo_uv_fort))
        meteo_nouvelle, self._meteo_forte_veille = forte and not self._meteo_forte_veille, forte
        if self.produit is not None:  # oubli (étape 16) : qui n'y pense pas n'y réfléchit pas
            if not self.produit.connu:
                return None
            if self.produit.decouvre and self.derniere_decision is not None:
                return Motif.REDECOUVERTE  # sans délai de réflexion, comme un flacon vide
        if self.derniere_decision is None:
            return Motif.PREMIERE_DECISION
        if p.evenements:
            return Motif.PERTURBATION
        if p.flacon_vide:  # besoin concret : pas de délai de réflexion
            return Motif.FLACON_VIDE
        if d is not None and p.jour - self._jour_decision < self._delai:
            # Mode autonome (décidé le 7 déc.) : un proche qui lui écrit ou un propos entendu sur
            # place appelle une réponse sans attendre des jours ; une publication, non.
            if self.autonome is not None and any(
                m.payload.canal is not Canal.RESEAUX for m in p.messages
            ):
                return Motif.MESSAGE
            return None  # délai de réflexion : les messages attendent la prochaine décision
        if p.messages:
            return Motif.MESSAGE
        if d is None:
            return None
        if meteo_nouvelle:
            return Motif.METEO
        part = p.part_porteurs_zone
        if part is not None and abs(part - self._part_vue) >= d.exposition_ecart:
            return Motif.EXPOSITION
        if p.jour - self._jour_decision >= d.relance_jours:
            return Motif.RELANCE
        return None

    def noter_decision(self, decision: Decision, perception: Perception) -> None:
        """Appelé par l'orchestrateur quand la décision est publiée : point de départ des
        déclencheurs d'exposition et de relance."""
        self.derniere_decision = decision
        self._part_vue = perception.part_porteurs_zone or 0.0
        self._jour_decision = perception.jour
        if self.declencheurs:  # tiré avec le générateur de l'agent : reproductible, désynchronisé
            d = self.declencheurs
            ecart = d.delai_reflexion_ecart
            self._delai = d.delai_reflexion_jours + self.rng.randint(-ecart, ecart)

    @abstractmethod
    async def decider(self, perception: Perception) -> Decision: ...


class WorldActor(ABC):
    """Acteur à règles qui produit des événements du monde en début de journée (météo...)."""

    actor_id: str

    @abstractmethod
    def evenements_du_jour(self, jour: int, minute: int, run_id: str) -> list[Envelope]: ...
