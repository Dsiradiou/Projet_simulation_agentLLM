"""Orchestrateur (C4) : fait avancer le temps jour par jour et déclenche les agents, en mode
synchrone ou asynchrone (`simulation.mode`).

Avant chaque jour, l'orchestrateur relève les commandes et injections de l'interface (D3) :
pause et reprise, arrêt propre, perturbations à appliquer ce jour-là.

Au début du run, `monde.plan` annonce les zones du monde (leur nombre par type est un paramètre,
`zones`) : la scène et le rejeu en tirent leur décor.

Déroulé d'un jour d :
1. début du jour (00:00) : `horloge.pas`, les événements des acteurs du monde (météo...), puis
   les perturbations injectées depuis la veille, éventuellement limitées à une zone ; à 08:00,
   les déplacements de routine (règles, selon le rôle et le temps) ;
2. les décisions, selon le mode (ci-dessous) ;
3. stocks du soir, faits publics du jour consignés dans la mémoire collective (étape 16, sauf
   dans le run témoin), écriture de l'état courant dans Redis, puis `horloge.fin_jour`.

Notoriété et lassitude (étape 16) : au passage de chaque agent, avant de savoir s'il décide, sa
notoriété A et sa lassitude L sont mises à jour avec ce qu'il perçoit (`agents.notoriete`) ; un
passage du seuil de A est publié (`agent.notoriete`). Qui a oublié le produit n'est pas déclenché.

Mode synchrone :
- perception de chaque agent à 10:00, construite sur l'état de la veille : c'est la barrière
  synchrone, aucun agent ne voit ce que les autres décident le jour même ;
- décision des seuls agents déclenchés (règle 10), les agents à règles d'abord, puis les
  agents LLM regroupés par palier dans l'ordre de `ordre_paliers` ; le modèle d'un palier est
  chargé avant son groupe (`preparer`), pour mesurer la bascule à part ;
- publication, dans l'ordre des identifiants d'agents pour un run reproductible : décisions,
  incidents de la décision (relance, repli), déplacements, messages (datés de leur livraison).

Mode asynchrone (étape 15) : pas de barrière, chacun décide à son rythme.
- Le 8b ne tient pas en VRAM avec les deux autres : la journée garde deux phases, 1.7b et 4b
  ensemble puis 8b (ordre alterné chaque jour). L'heure de chaque phase part de 08:30 et suit
  le temps réel de calcul, hors chargement de modèle (`HorlogePhase`).
- Dans une phase, chaque agent LLM passe quand une place se libère pour son modèle, dans un
  ordre tiré avec la graine. Sa perception est prise à cet instant (`sim_time_occurred`) ; sa
  décision est datée de la fin de son appel (`sim_time_processed`) et s'applique aussitôt :
  achat, messages livrés le jour même si leur délai le permet.
- Les agents à règles passent à une heure tirée dans la matinée, pendant la première phase.
- Un agent ne voit que ce qui est daté avant son passage, quelle que soit la phase qui l'a
  calculé (C6). Un message calculé dans une phase suivante mais livré avant son passage est une
  « information manquée » : il la lira à sa prochaine décision. Ces cas sont comptés et cités
  par `horloge.fin_jour`.
- Une seule décision par agent et par jour, comme en synchrone : seul le modèle de temps change.
- Les événements de la journée sont publiés à sa fin, dans l'ordre de leur heure simulée.
"""

import asyncio
import dataclasses
import heapq
import itertools
import math
import random
import time
from collections import Counter
from collections.abc import Awaitable, Callable
from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Protocol
from uuid import UUID

from pydantic import ValidationError

from agents.base import Agent, Decision, Perception, WorldActor
from agents.notoriete import niveau_de_lassitude, vivre_jour
from agents.roles import Palier
from bus.events import (
    AgentDecision,
    AgentDecisionPayload,
    AgentMessage,
    AgentMessagePayload,
    AgentMove,
    AgentMovePayload,
    AgentNotoriete,
    AgentNotorietePayload,
    AgentSouvenir,
    AgentSouvenirPayload,
    ClockEnd,
    ClockEndPayload,
    ClockStep,
    ClockStepPayload,
    Disturbance,
    DisturbancePayload,
    Envelope,
    Incident,
    IncidentPayload,
    Injection,
    LlmCall,
    Moteur,
    NatureIncident,
    NatureSouvenir,
    Notoriete,
    Retraits,
    VillePayload,
    Weather,
    WeatherPayload,
    WorldPlan,
    WorldPlanPayload,
)
from sim.commerce import Commerce
from sim.config import Config, Mode
from sim.controle import SourceControle
from sim.domaine import MINUTES_PAR_JOUR, Canal, Zone, concerne, debut_du_jour, type_de_lieu
from sim.etat import EtatMonde
from sim.horloge import HorlogePhase, SimClock, ordre_paliers
from sim.livraison import Boite
from sim.routines import HEURE_DEPLACEMENT, Routines
from sim.run import RunInfo
from sim.rythmes import Rythmes, variation_d_interet
from sim.ville import PlanVille

if TYPE_CHECKING:  # chargé seulement avec le RAG (ChromaDB)
    from rag.collectif import MemoireCollective

HEURE_DU_SOIR = 18 * 60  # stocks et ruptures du jour, publiés après les décisions


class Publisher(Protocol):
    async def publish(self, event: Envelope) -> None: ...


@dataclass
class Bilan:
    """Compteurs d'un run, tenus pendant l'exécution (E4)."""

    jours: int = 0
    decisions: int = 0
    appels_llm: int = 0
    decisions_conservees: int = 0
    messages: int = 0
    deplacements: int = 0
    incidents: int = 0
    violations_temporelles: int = 0
    informations_manquees: int = 0  # mode asynchrone : calculées trop tard pour leur lecteur
    reveils: int = 0  # mode autonome : passages des agents, avec ou sans décision
    incidents_par_nature: dict[str, int] = field(default_factory=dict)
    injections: int = 0  # perturbations appliquées à la demande de l'interface (D3)
    relances: int = 0  # tentatives au-delà de la première
    replis: int = 0  # décisions d'agents LLM prises par la règle de repli
    declenchements: dict[str, int] = field(default_factory=dict)  # décisions par motif
    # Notoriété (étape 16) : passages du seuil, publiés en agent.notoriete.
    decouvertes: int = 0
    oublis: int = 0
    redecouvertes: int = 0
    # Mémoire des agents LLM (étape 16) : publiée en agent.souvenir.
    souvenirs: int = 0  # épisodes, un par décision LLM réussie
    bilans_semaine: int = 0  # consolidation hebdomadaire par règle
    # Réduction du prompt (agent.decision 1.5) : décisions LLM dont le prompt a été réduit, et ce
    # qui a été retiré, par nature (message, collectif, souvenir, passage).
    prompts_reduits: int = 0
    retraits_prompt: dict[str, int] = field(default_factory=dict)
    # Commerce (étape 13) : état du monde, pas recalculé par le rejeu (voir replay.bilan).
    achats: int = 0
    achats_manques: int = 0
    ruptures: int = 0
    reassorts: int = 0
    bascules_palier: int = 0
    tokens_entree: int = 0
    tokens_sortie: int = 0
    duree_llm_s: float = 0.0  # somme des durées d'appel (en parallèle, dépasse le temps réel)
    duree_chargement_s: float = 0.0  # chargements de modèles avant les groupes de palier
    cout_par_modele: dict[str, dict[str, float]] = field(default_factory=dict)
    duree_reelle_s: float = 0.0
    sequence_paliers: list[str] = field(default_factory=list)

    def compter_notoriete(self, nature: Notoriete) -> None:
        if nature is Notoriete.DECOUVERTE:
            self.decouvertes += 1
        elif nature is Notoriete.OUBLI:
            self.oublis += 1
        else:
            self.redecouvertes += 1

    def compter_retraits(self, retraits: Retraits | None) -> None:
        if retraits is None or not retraits.total:
            return
        self.prompts_reduits += 1
        for nature, n in retraits.model_dump().items():
            if n:
                self.retraits_prompt[nature] = self.retraits_prompt.get(nature, 0) + n

    def compter_souvenir(self, nature: NatureSouvenir) -> None:
        if nature is NatureSouvenir.BILAN:
            self.bilans_semaine += 1
        else:
            self.souvenirs += 1

    def compter_appel(self, appel: LlmCall) -> None:
        self.appels_llm += appel.tentatives
        self.relances += appel.tentatives - 1
        self.tokens_entree += appel.tokens_entree
        self.tokens_sortie += appel.tokens_sortie
        self.duree_llm_s += appel.duree_s
        cout = self.cout_par_modele.setdefault(
            appel.modele, {"appels": 0, "tokens_entree": 0, "tokens_sortie": 0, "duree_s": 0.0}
        )
        cout["appels"] += appel.tentatives
        cout["tokens_entree"] += appel.tokens_entree
        cout["tokens_sortie"] += appel.tokens_sortie
        cout["duree_s"] = round(cout["duree_s"] + appel.duree_s, 3)


@dataclass
class Journee:
    """Ce que la phase de décision d'un jour laisse au reste du jour."""

    fin: int  # heure simulée de la dernière décision
    decisions: int  # agents déclenchés
    perceptions: dict[str, Perception]
    manquees: list[UUID] = field(default_factory=list)  # modes asynchrone et autonome
    reveils: int = 0  # mode autonome : passages, avec ou sans décision


@dataclass
class _JourneeAsync:
    """État d'une journée asynchrone : ce que chacun était au début des décisions, et ce qui a
    changé depuis, daté. La perception à l'heure s ne retient que les changements datés de s
    ou avant, même si une phase de modèles les a calculés plus tard (C6)."""

    matin: dict[str, tuple[str, bool]]  # lieu et porteur de chacun au début des décisions
    regles: list[tuple[int, str]]  # agents à règles pas encore passés : (heure, identifiant)
    changements: dict[str, tuple[int, str, bool]] = field(default_factory=dict)
    passages: dict[str, int] = field(default_factory=dict)  # heure de passage de chacun
    perceptions: dict[str, Perception] = field(default_factory=dict)
    manquees: list[UUID] = field(default_factory=list)
    declenches: int = 0
    fin: int = 0

    def etat_a(self, agent_id: str, minute: int) -> tuple[str, bool]:
        change = self.changements.get(agent_id)
        if change is not None and change[0] <= minute:
            return change[1], change[2]
        return self.matin[agent_id]


@dataclass
class _JourneeAuto:
    """État d'une journée autonome (étape 16 ter). Chaque changement d'un agent (lieu, porteur)
    est daté de la fin de sa réflexion ; un agent réveillé à w voit l'état des autres à
    w − délai minimum, comme leurs messages (décision D du 7 déc.)."""

    matin: dict[str, tuple[str, bool]]
    changements: dict[str, list[tuple[int, str, bool]]] = field(default_factory=dict)
    # Agenda des lieux (8 déc.) : déplacements tirés au début du jour, connus de toutes les phases.
    lieux: dict[str, list[tuple[int, str]]] = field(default_factory=dict)
    passages: dict[str, list[int]] = field(default_factory=dict)  # réveils traités, par agent
    prevus: dict[str, tuple[int, ...]] = field(default_factory=dict)  # réveils choisis du jour
    perceptions: dict[str, Perception] = field(default_factory=dict)
    manquees: list[UUID] = field(default_factory=list)
    vecu: set[str] = field(default_factory=set)  # notoriété déjà mise à jour aujourd'hui
    declenches: int = 0
    reveils: int = 0
    fin: int = 0

    def etat_a(self, agent_id: str, minute: int) -> tuple[str, bool]:
        """Lieu et porteur d'un agent à `minute` : le dernier changement venu d'une décision, ou
        un déplacement plus récent de son agenda."""
        zone, porteur = self.matin[agent_id]
        depuis = -1
        for t, z, p in self.changements.get(agent_id, ()):  # dans l'ordre des heures
            if t > minute:
                break
            zone, porteur, depuis = z, p, t
        for t, z in self.lieux.get(agent_id, ()):
            if t > minute:
                break
            if t > depuis:
                zone = z
        return zone, porteur


@dataclass
class _Reflexion:
    """Réflexion d'un agent LLM en cours (mode autonome). Sa fin simulée vaut au moins `borne()` :
    le réveil plus le temps de calcul déjà écoulé depuis qu'il a sa place sur le GPU."""

    agent: Agent
    perception: Perception
    s: int  # heure du réveil
    debut_reel: float | None = None  # obtention de sa place sur le GPU (perf_counter)
    exclu0: float = 0.0  # chargements de modèles déjà comptés à ce moment
    borne_max: int = 0  # plus grande borne annoncée : la fin ne sera jamais avant


@dataclass(frozen=True)
class ResumeJour:
    jour: int
    decisions: int
    conservees: int
    porteurs: int
    population: int
    sens: dict[str, int]


def _agent_de(event: Envelope) -> str:
    """Agent concerné par un événement : son émetteur, ou l'agent d'un incident."""
    if isinstance(event, Incident) and event.payload.agent_id is not None:
        return event.payload.agent_id
    return event.source_agent_id


def ville_publiee(plan: PlanVille | None) -> VillePayload | None:
    """Géographie de la ville telle que publiée dans `monde.plan` (et écrite dans Redis)."""
    if plan is None:
        return None
    return VillePayload(
        taille=plan.taille.value,
        plan=plan.plan.value,
        positions=dict(plan.positions),
        routes=plan.routes,
        quartiers={q: dict(f) for q, f in plan.frequentes.items()},
    )


class Orchestrateur:
    def __init__(
        self,
        config: Config,
        run: RunInfo,
        agents: list[Agent],
        acteurs_monde: list[WorldActor],
        publisher: Publisher,
        etat: EtatMonde | None = None,
        on_jour: Callable[[ResumeJour], None] | None = None,
        preparer: Callable[[Palier], Awaitable[float]] | None = None,
        controle: SourceControle | None = None,
        routines: Routines | None = None,
        commerce: Commerce | None = None,
        collectif: "MemoireCollective | None" = None,
    ) -> None:
        self.config = config
        self.run = run
        self.agents = sorted(agents, key=lambda a: a.agent_id)
        self._par_id = {a.agent_id: a for a in self.agents}
        if len(self._par_id) != len(agents):
            raise ValueError("deux agents portent le même identifiant")
        self.acteurs_monde = acteurs_monde
        self.publisher = publisher
        self.etat = etat
        self.on_jour = on_jour
        self.preparer = preparer
        self.controle = controle
        self.routines = routines
        self.commerce = commerce
        self.collectif = collectif  # mémoire collective (étape 16) ; None : sans
        self._publics_du_jour: list[Envelope] = []  # matière de la mémoire collective
        # Ce qui réagit mécaniquement aux perturbations : météo, commerce (étape 13).
        self._reactifs = [a for a in acteurs_monde if hasattr(a, "reagir")]
        if commerce is not None:
            self._reactifs.append(commerce)
        # Abonnés de chaque compte : destinataires de ses publications « réseaux ».
        self._abonnes = {
            emetteur: [
                a.agent_id
                for a in self.agents
                if a.abonnements is None or emetteur in a.abonnements
            ]
            for emetteur in self._par_id
        }
        self._injections: list[Injection] = []  # reçues, appliquées au début du jour suivant
        self._en_pause = False
        self._arret = False
        self.horloge = SimClock(config.simulation.duree_jours)
        self.boite = Boite()
        self.bilan = Bilan()
        self.meteo: WeatherPayload | None = None
        self._perturbations: list[Envelope] = []  # survenues depuis la dernière perception
        self._perturbations_vues: set[UUID] = set()
        self._meteo_event: Weather | None = None
        self._non_lus: dict[str, tuple[AgentMessage, ...]] = {}  # reçus, pas encore lus
        self._phase: str | None = None  # "A" (petit + moyen) ou "B" (grand) : modèles chargés
        # Mode asynchrone : événements de la journée, publiés à sa fin dans l'ordre de leur heure.
        self._tampon: list[Envelope] | None = None
        # Mode autonome (étape 16 ter) : réveils de chaque agent, délai et plafond de réflexion.
        self.rythmes: Rythmes | None = None
        if config.simulation.mode is Mode.AUTONOME:
            assert config.rythmes is not None  # exigé par la validation de la configuration
            self.rythmes = Rythmes(config.rythmes, run.seed)
            for agent in self.agents:
                agent.autonome = config.simulation.autonome
                if config.rythmes.choix_agent:
                    agent.reveils_max = config.rythmes.reveils_max
        # Réveils choisis (11 déc.) : programme du lendemain de chaque agent, en minutes du jour,
        # gardé jusqu'à sa réflexion suivante.
        self._programmes: dict[str, tuple[int, ...]] = {}
        self._evenements_vus: dict[str, set[UUID]] = {}  # perturbations du jour déjà perçues
        self._lus_depuis: dict[str, list[Perception]] = {}  # lus après le premier réveil
        self._lieu_principal: dict[str, str] = {}  # agenda : lieu de la veille, pour le flacon

    # --- boucle principale ------------------------------------------------------------------

    async def executer(self, jours: int | None = None) -> Bilan:
        debut = time.perf_counter()
        await self._statut("en_cours")
        lieux = self.config.lieux
        ville = ville_publiee(self.config.plan_ville)
        if self.etat:
            await self.etat.ecrire_plan(lieux, ville)
        await self._publier(
            WorldPlan(
                **self._dates(0),
                source_agent_id="orchestrateur",
                payload=WorldPlanPayload(lieux=lieux, ville=ville),
            )
        )
        for jour in range(1, (jours or self.config.simulation.duree_jours) + 1):
            if not await self._relever_controle():
                break
            await self.jour(jour)
        await self._statut("arrete" if self._arret else "termine")
        if self.commerce is not None:
            c = self.commerce
            self.bilan.achats, self.bilan.achats_manques = c.achats, c.achats_manques
            self.bilan.ruptures, self.bilan.reassorts = c.ruptures, c.reassorts
        self.bilan.duree_reelle_s = time.perf_counter() - debut
        self.bilan.duree_llm_s = round(self.bilan.duree_llm_s, 3)
        self.bilan.duree_chargement_s = round(self.bilan.duree_chargement_s, 3)
        return self.bilan

    async def jour(self, jour: int) -> None:
        minute0 = self.horloge.commencer_jour(jour)
        await self._publier(
            ClockStep(
                **self._dates(minute0),
                source_agent_id="horloge",
                payload=ClockStepPayload(jour=jour),
            )
        )
        # Les perturbations injectées agissent d'abord : une vague de chaleur fait la météo du jour.
        await self._appliquer_injections(minute0, jour)
        for acteur in self.acteurs_monde:
            for event in acteur.evenements_du_jour(jour, minute0, self.run.run_id):
                await self._publier(event)
                if isinstance(event, Weather):
                    self.meteo = event.payload
                    self._meteo_event = event
                elif isinstance(event, Disturbance):
                    self._perturbations.append(event)
                    self._perturbations_vues.add(event.event_id)
                    self._reagir(event, jour)
        if self.commerce is not None:  # réassort du vendredi, puis un jour d'usage des flacons
            for event in self.commerce.debut_du_jour(jour, minute0, self.run.run_id):
                await self._publier(event)
            for agent in self.agents:  # usage de la veille, selon le lieu où il l'a passée (X4)
                if agent.flacon:
                    lieu = self._lieu_principal.get(agent.agent_id, agent.zone)  # agenda : rentré
                    usage = self.commerce.config.usage_par_zone.get(type_de_lieu(lieu), 1.0)
                    agent.flacon = max(0.0, agent.flacon - usage)
        await self._deplacements_du_matin(minute0)
        await self._statut("en_cours")  # heure simulée courante, lue par le pont (C3)

        if self.config.simulation.mode is Mode.ASYNCHRONE:
            journee = await self._decisions_asynchrones(jour, minute0)
        elif self.config.simulation.mode is Mode.AUTONOME:
            journee = await self._decisions_autonomes(jour, minute0)
        else:
            journee = await self._decisions_synchrones(jour, minute0)

        if self.commerce is not None:  # stocks du soir, ruptures perçues le lendemain
            soir = max(minute0 + HEURE_DU_SOIR, journee.fin + 1)
            for event in self.commerce.fin_du_jour(soir, self.run.run_id):
                await self._publier(event)
                if isinstance(event, Disturbance):
                    self._perturbations.append(event)
                    self._perturbations_vues.add(event.event_id)

        await self._consigner(jour)
        self.bilan.jours = jour
        self.bilan.informations_manquees += len(journee.manquees)
        self.bilan.reveils += journee.reveils
        if self.etat:
            await self.etat.ecrire_jour(
                jour, journee.fin, self.agents, self.meteo, journee.perceptions
            )
        # Tous les faits du jour sont publiés : les indicateurs du jour peuvent être calculés.
        await self._publier(
            ClockEnd(
                **self._dates(minute0 + MINUTES_PAR_JOUR - 1),
                source_agent_id="horloge",
                caused_by=tuple(dict.fromkeys(journee.manquees)),
                payload=ClockEndPayload(
                    jour=jour,
                    informations_manquees=len(journee.manquees),
                    reveils=journee.reveils,
                ),
            )
        )
        if self.on_jour:
            self.on_jour(self._resume(jour, journee.decisions, journee.reveils))

    async def _decisions_synchrones(self, jour: int, minute0: int) -> Journee:
        t = self.horloge.heure_decision()
        perceptions = self._percevoir(jour, t, barriere=minute0)
        self._perturbations.clear()
        for agent in self.agents:  # notoriété et lassitude du jour, avant les déclencheurs
            perceptions[agent.agent_id] = await self._vivre(agent, perceptions[agent.agent_id])
        declenches = [a for a in self.agents if a.doit_decider(perceptions[a.agent_id])]
        for agent in self.agents:  # sans décision aujourd'hui, ses messages attendent la suivante
            if agent not in declenches and perceptions[agent.agent_id].messages:
                self._non_lus[agent.agent_id] = perceptions[agent.agent_id].messages
        self.bilan.decisions_conservees += len(self.agents) - len(declenches)

        resultats: dict[str, Decision | None] = {}
        groupes: list[tuple[Palier | None, list[Agent]]] = [
            (None, [a for a in declenches if a.palier is None])
        ]
        groupes += [(p, [a for a in declenches if a.palier is p]) for p in ordre_paliers(jour)]
        for palier, groupe in groupes:
            if groupe:
                self._noter_palier(palier)
                if palier is not None and self.preparer:
                    self.bilan.duree_chargement_s += await self.preparer(palier)
                resultats |= await self._decider_groupe(groupe, palier, perceptions)

        achetes = self._acheter(resultats, jour) if self.commerce is not None else set()
        messages: list[AgentMessage] = []
        for agent_id in sorted(resultats):
            agent, decision = self._par_id[agent_id], resultats[agent_id]
            messages += await self._appliquer(agent, decision, t, perceptions[agent_id])
            self._regler_flacon(agent, decision, agent_id in achetes)
        if self.config.simulation.diffusion:  # run témoin (B3) : personne ne les reçoit
            for message in messages:  # zones résolues après les déplacements du jour
                self.boite.deposer(message, self._destinataires(message))
        return Journee(fin=t, decisions=len(resultats), perceptions=perceptions)

    # --- mode asynchrone (étape 15) -----------------------------------------------------------

    async def _decisions_asynchrones(self, jour: int, minute0: int) -> Journee:
        reglages = self.config.simulation.asynchrone
        debut = minute0 + reglages.debut_min
        limite = minute0 + MINUTES_PAR_JOUR - 2  # avant les stocks du soir et la fin du jour
        regles = []
        for agent in self.agents:
            if agent.palier is None:
                tirage = random.Random(f"{self.run.seed}:reveil:{jour}:{agent.agent_id}")
                heure = debut + tirage.randint(0, reglages.fenetre_regles_min)
                regles.append((heure, agent.agent_id))
        journee = _JourneeAsync(
            matin={a.agent_id: (a.zone, a.porteur) for a in self.agents},
            regles=sorted(regles),
            fin=debut,
        )
        self._tampon = []

        ordre = ordre_paliers(jour)
        phases = [[p for p in ordre if p is not Palier.GRAND], [Palier.GRAND]]
        if ordre[0] is Palier.GRAND:
            phases.reverse()
        verrou = asyncio.Lock()  # perceptions et applications : jamais au milieu d'une autre
        for numero, paliers in enumerate(phases):
            horloge = HorlogePhase(debut, reglages.minutes_par_seconde, limite)
            await self._phase_de_modeles(
                jour, paliers, horloge, journee, verrou, premiere=numero == 0
            )
            if numero == 0:  # agents à règles dont l'heure n'a pas été atteinte pendant la phase
                await self._regles_jusqu_a(limite, jour, journee)

        self._perturbations.clear()
        tampon, self._tampon = self._tampon, None
        tampon.sort(key=lambda e: e.sim_time_processed)  # tri stable : une décision et ses suites
        for event in tampon:
            await self._publier(event)
        self.horloge.minute = journee.fin
        return Journee(
            fin=journee.fin,
            decisions=journee.declenches,
            perceptions=journee.perceptions,
            manquees=journee.manquees,
        )

    async def _phase_de_modeles(
        self,
        jour: int,
        paliers: list[Palier],
        horloge: HorlogePhase,
        journee: _JourneeAsync,
        verrou: asyncio.Lock,
        premiere: bool,
    ) -> None:
        """Une phase de modèles : pour chaque palier, autant d'ouvriers que de requêtes
        simultanées permises ; chaque ouvrier fait passer les agents de sa file un par un."""
        prets: set[Palier] = set()
        chargement = asyncio.Lock()

        async def preparer(palier: Palier) -> None:
            async with chargement:
                if palier in prets:
                    return
                prets.add(palier)
                self._noter_palier(palier)
                if self.preparer:
                    duree = await self.preparer(palier)
                    self.bilan.duree_chargement_s += duree
                    horloge.decaler(duree)  # le chargement ne compte pas dans l'heure

        async def ouvrier(file: list[Agent]) -> None:
            while file:
                agent = file.pop(0)
                async with verrou:
                    s = horloge.maintenant()
                    if premiere:
                        await self._regles_jusqu_a(s, jour, journee)
                    perception = await self._passer(agent, jour, s, journee)
                if perception is None:
                    continue
                assert agent.palier is not None
                await preparer(agent.palier)
                decision = await self._decider_un(agent, perception, s)
                async with verrou:
                    t = max(s, horloge.maintenant())
                    await self._appliquer_async(agent, decision, s, t, perception, journee)

        ouvriers = []
        for palier in paliers:
            file = [a for a in self.agents if a.palier is palier]
            random.Random(f"{self.run.seed}:file:{jour}:{palier.value}").shuffle(file)
            nombre = min(self.config.llm.parallelisme[palier], len(file))
            ouvriers += [ouvrier(file) for _ in range(nombre)]
        await asyncio.gather(*ouvriers)

    async def _regles_jusqu_a(self, minute: int, jour: int, journee: _JourneeAsync) -> None:
        """Fait passer, dans l'ordre de leur heure, les agents à règles dont l'heure est atteinte.
        Ils ne coûtent aucun temps de calcul : leur décision est datée de leur heure."""
        while journee.regles and journee.regles[0][0] <= minute:
            heure, agent_id = journee.regles.pop(0)
            agent = self._par_id[agent_id]
            perception = await self._passer(agent, jour, heure, journee)
            if perception is not None:
                decision = await self._decider_un(agent, perception, heure)
                await self._appliquer_async(agent, decision, heure, heure, perception, journee)

    async def _passer(
        self, agent: Agent, jour: int, minute: int, journee: _JourneeAsync
    ) -> Perception | None:
        """Passage d'un agent à `minute` : sa perception, et s'il doit décider (règle 10)."""
        presents, porteurs = Counter(), Counter()
        for autre in self.agents:
            zone, porteur = journee.etat_a(autre.agent_id, minute)
            presents[zone] += 1
            porteurs[zone] += int(porteur)
        perception = self._perception(agent, jour, minute, minute + 1, presents, porteurs)
        perception = await self._vivre(agent, perception)
        journee.perceptions[agent.agent_id] = perception
        journee.passages[agent.agent_id] = minute
        if not agent.doit_decider(perception):
            if perception.messages:  # ils attendent sa prochaine décision
                self._non_lus[agent.agent_id] = perception.messages
            self.bilan.decisions_conservees += 1
            return None
        journee.declenches += 1
        return perception

    async def _appliquer_async(
        self,
        agent: Agent,
        decision: Decision | None,
        debut: int,
        t: int,
        perception: Perception,
        journee: _JourneeAsync,
    ) -> None:
        """Applique une décision dès qu'elle est prise : achat, état daté, messages déposés
        (lisibles le jour même si leur délai de livraison le permet)."""
        journee.fin = max(journee.fin, t)
        if decision is None:
            return
        achete = False
        if self.commerce is not None:
            resultats: dict[str, Decision | None] = {agent.agent_id: decision}
            achete = bool(self._acheter(resultats, perception.jour))
            decision = resultats[agent.agent_id]
        self.horloge.minute = t  # incidents de la décision datés avec elle
        messages = await self._appliquer(agent, decision, t, perception, debut=debut)
        self._regler_flacon(agent, decision, achete)
        journee.changements[agent.agent_id] = (t, agent.zone, agent.porteur)
        if not self.config.simulation.diffusion:
            return
        for message in messages:
            destinataires = self._destinataires(message)
            self.boite.deposer(message, destinataires)
            for lecteur in destinataires:
                passage = journee.passages.get(lecteur)
                if (
                    lecteur != message.source_agent_id
                    and passage is not None
                    and message.payload.livraison < passage  # simultanés : pas un retard
                ):
                    journee.manquees.append(message.event_id)

    # --- mode autonome (étape 16 ter) ---------------------------------------------------------

    async def _decisions_autonomes(self, jour: int, minute0: int) -> Journee:
        """Journée autonome : chacun se réveille à ses heures, relève sa boîte, réfléchit s'il a
        un motif et agit dès qu'il a fini. Comme en asynchrone, le 8b garde sa phase (ordre
        alterné) ; les agents à règles passent dans la première. Les événements de la journée
        sont publiés à sa fin, dans l'ordre de leur heure."""
        journee = _JourneeAuto(matin={a.agent_id: (a.zone, a.porteur) for a in self.agents})
        self._evenements_vus = {a.agent_id: set() for a in self.agents}
        reveils = regle = self._reveils_du_jour(jour, minute0)
        if self._choix:  # les déplacements gardent les heures du rythme du rôle (E1)
            reveils = self._reveils_choisis(jour, minute0)
            journee.prevus = dict(reveils)
        if self._agenda_actif:
            journee.lieux = self._agenda_du_jour(jour, minute0, regle)
        self._tampon = []

        regles = [a for a in self.agents if a.palier is None]
        grands = [a for a in self.agents if a.palier is Palier.GRAND]
        autres = [a for a in self.agents if a.palier not in (None, Palier.GRAND)]
        phases = [regles + autres, grands]
        if ordre_paliers(jour)[0] is Palier.GRAND:
            phases = [regles + grands, autres]
        for agents in phases:
            if agents:
                await self._phase_autonome(jour, minute0, agents, reveils, journee)

        self._perturbations.clear()
        tampon, self._tampon = self._tampon, None
        if self._agenda_actif:  # avant les décisions de la même minute : il arrive, puis décide
            tampon = self._fin_d_agenda(minute0, journee) + tampon
        # Tri stable par heure, puis par agent : deux agents à la même minute ne s'entremêlent pas,
        # et l'ordre ne dépend pas de celui où le GPU a rendu leurs réponses.
        tampon.sort(key=lambda e: (e.sim_time_processed, _agent_de(e)))
        for event in tampon:
            await self._publier(event)
        self.horloge.minute = max(journee.fin, minute0)
        return Journee(
            fin=journee.fin,
            decisions=journee.declenches,
            perceptions=journee.perceptions,
            manquees=journee.manquees,
            reveils=journee.reveils,
        )

    def _reveils_du_jour(self, jour: int, minute0: int) -> dict[str, tuple[int, ...]]:
        """Réveils de chacun. Un flacon vide ou une perturbation dans son lieu le réveillent au
        début de sa plage d'activité, au lieu de son premier réveil tiré."""
        assert self.rythmes is not None
        reveils = {}
        for agent in self.agents:
            if not self.rythmes.a_un_rythme(agent.role):
                continue
            heures = self.rythmes.reveils(agent.agent_id, agent.role, jour)
            urgent = (
                agent.flacon == 0
                and bool(agent.derniere_decision and agent.derniere_decision.porteur)
            ) or any(concerne(e.zone, agent.zone) for e in self._perturbations)
            debut = minute0 + self.rythmes.config.roles[agent.role].debut
            if urgent and heures[0] > debut:
                heures = (debut, *heures[1:])
            reveils[agent.agent_id] = heures
        return reveils

    @property
    def _choix(self) -> bool:
        """Réveils choisis par l'agent (mode autonome, 11 déc.)."""
        return self.rythmes is not None and self.rythmes.config.choix_agent

    def _reveils_choisis(self, jour: int, minute0: int) -> dict[str, tuple[int, ...]]:
        """Réveils choisis : le programme que chacun a fixé à sa dernière réflexion, ou un réveil
        tiré dans la plage de son rôle s'il n'en a pas encore. Seule une perturbation dans son
        lieu le réveille plus tôt, au début de sa plage ; un flacon vide attend son réveil."""
        assert self.rythmes is not None
        dernier = minute0 + MINUTES_PAR_JOUR - 2  # avant les stocks du soir et la fin du jour
        reveils = {}
        for agent in self.agents:
            if not self.rythmes.a_un_rythme(agent.role):
                continue
            programme = self._programmes.get(agent.agent_id)
            if programme:
                heures = tuple(sorted({min(dernier, minute0 + h) for h in programme}))
            else:
                heures = (self.rythmes.reveil_libre(agent.agent_id, agent.role, jour),)
            debut = minute0 + self.rythmes.config.roles[agent.role].debut
            if heures[0] > debut and any(concerne(e.zone, agent.zone) for e in self._perturbations):
                heures = (debut, *heures)
            reveils[agent.agent_id] = heures
        return reveils

    def _fixer_reveils(
        self,
        agent: Agent,
        decision: Decision,
        perception: Perception,
        t: int,
        journee: _JourneeAuto,
    ) -> tuple[Decision, tuple[int, ...]]:
        """Réveils choisis : ceux du reste du jour (au moins D minutes après la fin de la
        réflexion : aucun réveil déjà traité ne vient après) et le programme du lendemain. Un
        agent LLM les donne dans sa réponse ; sinon (règles, C0, repli), la règle du rôle les
        fixe."""
        assert self.rythmes is not None
        d = self.config.simulation.autonome.delai_min_message_min
        minute0 = debut_du_jour(perception.jour)
        dernier = minute0 + MINUTES_PAR_JOUR - 2
        if decision.reveils_demain is None:
            variation = variation_d_interet(
                decision.action, decision.porteur, perception.niveau_lassitude
            )
            demain = self.rythmes.programme_par_regle(agent.agent_id, agent.role, t, variation)
            du_jour = demain
        else:
            demain, du_jour = decision.reveils_demain, decision.reveils_aujourdhui or ()
        aujourdhui = tuple(
            sorted({minute0 + h for h in du_jour if t + d <= minute0 + h <= dernier})
        )
        self._programmes[agent.agent_id] = demain
        journee.prevus[agent.agent_id] = aujourdhui
        decision = dataclasses.replace(
            decision,
            reveils_aujourdhui=tuple(m - minute0 for m in aujourdhui),
            reveils_demain=demain,
        )
        return decision, aujourdhui

    @property
    def _agenda_actif(self) -> bool:
        """Agenda des lieux (mode autonome, 8 déc.) : il remplace le déplacement de 08:00."""
        return self.rythmes is not None and self.rythmes.config.agenda and self.routines is not None

    def _agenda_du_jour(
        self, jour: int, minute0: int, reveils: dict[str, tuple[int, ...]]
    ) -> dict[str, list[tuple[int, str]]]:
        """Déplacements de chacun dans la journée, tirés avant toute décision : les agents de
        toutes les phases savent qui est où à chaque heure."""
        assert self.rythmes is not None and self.routines is not None
        config = self.rythmes.config
        lieux = {}
        for agent in self.agents:
            heures = reveils.get(agent.agent_id)
            if not heures:
                continue
            rythme = config.roles[agent.role]
            lieux[agent.agent_id] = self.routines.agenda(
                agent, jour, heures, minute0 + rythme.fin, self.meteo,
                poste=rythme.poste, retour_max=config.retour_max_min,
            )  # fmt: skip
        return lieux

    def _fin_d_agenda(self, minute0: int, journee: _JourneeAuto) -> list[Envelope]:
        """Déplacements de l'agenda, publiés avec la journée (ils citent la météo, F6) ; chacun
        finit la journée où son agenda le laisse, et le lieu où il l'a surtout passée règle
        l'usage de son flacon le lendemain (X4)."""
        cause = (self._meteo_event.event_id,) if self._meteo_event else ()
        mouvements: list[Envelope] = []
        soir = minute0 + MINUTES_PAR_JOUR - 1
        for agent in self.agents:
            agenda = journee.lieux.get(agent.agent_id, [])
            for t, vers in agenda:
                depuis = journee.etat_a(agent.agent_id, t - 1)[0]
                if depuis == vers:  # une décision l'y a déjà conduit
                    continue
                mouvements.append(
                    AgentMove(
                        **self._dates(t),
                        source_agent_id=agent.agent_id,
                        zone=vers,
                        caused_by=cause,
                        payload=AgentMovePayload(depuis=depuis, vers=vers),
                    )
                )
                self.bilan.deplacements += 1
                journee.fin = max(journee.fin, t)  # les stocks du soir viennent après le retour
            if agenda:
                self._lieu_principal[agent.agent_id] = self._lieu_principal_du_jour(
                    agent, minute0, journee
                )
            agent.zone = journee.etat_a(agent.agent_id, soir)[0]
        return mouvements

    def _lieu_principal_du_jour(self, agent: Agent, minute0: int, journee: _JourneeAuto) -> str:
        """Lieu, hors domicile, où l'agent a passé le plus de temps ce jour (domicile sinon)."""
        bornes = sorted(
            {minute0, minute0 + MINUTES_PAR_JOUR}
            | {t for t, _ in journee.lieux.get(agent.agent_id, ())}
            | {t for t, _, _ in journee.changements.get(agent.agent_id, ())}
        )
        durees: Counter = Counter()
        for a, b in itertools.pairwise(bornes):
            durees[journee.etat_a(agent.agent_id, a)[0]] += b - a
        domicile = agent.lieu_de(Zone.DOMICILE)
        dehors = [(d, lieu) for lieu, d in durees.items() if lieu != domicile]
        return max(dehors)[1] if dehors else domicile

    async def _phase_autonome(
        self,
        jour: int,
        minute0: int,
        agents: list[Agent],
        reveils: dict[str, tuple[int, ...]],
        journee: _JourneeAuto,
    ) -> None:
        """Avance conservatrice sur l'agenda d'une phase de modèles.

        Un agent réveillé à w commence quand toute réflexion en cours a déjà dépassé w − D (D :
        délai minimum d'un message) : aucune ne peut plus rien lui faire lire ni voir avant w.
        Les décisions finies sont appliquées dans l'ordre de leur heure (achats, messages), quand
        plus aucune réflexion en cours ni aucun réveil à venir ne peut finir avant elles. La
        durée d'une réflexion est celle du calcul de l'agent, à `minutes_par_seconde` ; l'attente
        d'une place sur le GPU et le chargement des modèles n'y comptent pas."""
        reglages = self.config.simulation.autonome
        d, mps = reglages.delai_min_message_min, reglages.minutes_par_seconde
        limite = minute0 + MINUTES_PAR_JOUR - 2  # avant les stocks du soir et la fin du jour
        # File des réveils : (heure, agent, rang, génération). Réveils choisis : une décision
        # remplace les réveils restants de l'agent (génération suivante, les anciens sont sautés).
        agenda = [
            (m, a.agent_id, rang, 0)
            for a in agents
            for rang, m in enumerate(reveils.get(a.agent_id, ()))
        ]
        heapq.heapify(agenda)
        generation: dict[str, int] = {}
        rangs = {a.agent_id: len(reveils.get(a.agent_id, ())) for a in agents}

        def prochain() -> tuple[int, str, int, int] | None:
            while agenda and agenda[0][3] != generation.get(agenda[0][1], 0):
                heapq.heappop(agenda)
            return agenda[0] if agenda else None

        places = {p: asyncio.Semaphore(self.config.llm.parallelisme[p]) for p in Palier}
        charges: set[Palier] = set()
        chargement = asyncio.Lock()
        exclu = [0.0]  # secondes de chargement de modèles pendant la phase
        en_cours: dict[asyncio.Task, _Reflexion] = {}
        occupe: dict[str, _Reflexion] = {}
        finies: list = []  # tas : (t, agent_id, n°, réflexion, décision)
        numero = itertools.count()

        def borne(r: _Reflexion) -> int:
            if r.debut_reel is not None:
                ecoule = time.perf_counter() - r.debut_reel - (exclu[0] - r.exclu0)
                r.borne_max = max(r.borne_max, min(limite, r.s + int(ecoule * mps)))
            return max(r.borne_max, r.s)

        async def reflechir(r: _Reflexion) -> tuple[Decision | None, int]:
            palier = r.agent.palier
            assert palier is not None
            async with places[palier]:
                async with chargement:
                    if palier not in charges:
                        charges.add(palier)
                        self._noter_palier(palier)
                        if self.preparer:
                            duree = await self.preparer(palier)
                            self.bilan.duree_chargement_s += duree
                            exclu[0] += duree
                r.debut_reel, r.exclu0 = time.perf_counter(), exclu[0]
                decision = await self._decider_un(r.agent, r.perception, r.s)
                ecoule = time.perf_counter() - r.debut_reel - (exclu[0] - r.exclu0)
            return decision, min(limite, r.s + max(1, math.ceil(ecoule * mps)))

        while prochain() is not None or en_cours or finies:
            bornes = [borne(r) for r in en_cours.values()]
            plus_tot = min(bornes) if bornes else None
            tete = prochain()
            # 1. Décisions finies qu'aucune autre ne peut plus précéder : appliquées dans l'ordre.
            while finies:
                t, agent_id = finies[0][0], finies[0][1]
                if plus_tot is not None and t >= plus_tot:
                    break
                if tete is not None and (t, agent_id) >= tete[:2]:
                    break
                _, _, _, r, decision = heapq.heappop(finies)
                del occupe[agent_id]
                nouveaux = await self._appliquer_auto(
                    r.agent, decision, r.s, t, r.perception, journee
                )
                if nouveaux is not None:  # réveils choisis : ils remplacent ceux qui restaient
                    generation[agent_id] = generation.get(agent_id, 0) + 1
                    for m in nouveaux:
                        heapq.heappush(agenda, (m, agent_id, rangs[agent_id], generation[agent_id]))
                        rangs[agent_id] += 1
                tete = prochain()
            # 2. Le réveil suivant, s'il ne peut plus rien manquer.
            if tete is not None and (plus_tot is None or plus_tot > tete[0] - d):
                w, agent_id, rang, _ = tete
                encore = occupe.get(agent_id)
                if encore is not None:  # sa réflexion précédente n'est pas appliquée
                    fin = next((f[0] for f in finies if f[1] == agent_id), None)
                    if fin is None and borne(encore) < w or fin is not None and fin < w:
                        pass  # elle finira avant ce réveil : on attend de l'appliquer
                    else:
                        heapq.heappop(agenda)  # il réfléchit encore à cette heure : pas de réveil
                        continue
                else:
                    heapq.heappop(agenda)
                    agent = self._par_id[agent_id]
                    perception = await self._passer_auto(agent, jour, w, rang, journee)
                    if perception is None:
                        continue
                    r = _Reflexion(agent, perception, w)
                    occupe[agent_id] = r
                    if agent.palier is None:  # règles : décision immédiate, datée du réveil
                        decision = await self._decider_un(agent, perception, w)
                        heapq.heappush(finies, (w, agent_id, next(numero), r, decision))
                    else:
                        en_cours[asyncio.create_task(reflechir(r))] = r
                    continue
            if not en_cours:  # rien ne calcule : l'étape 1 ou 2 avance au tour suivant
                continue
            # 3. Attendre une réponse, ou que les réflexions en cours dépassent l'heure utile.
            cible = None
            if tete is not None:
                cible = tete[0] - d + 1
            if finies:
                cible = finies[0][0] + 1 if cible is None else min(cible, finies[0][0] + 1)
            attente = None
            if cible is not None and plus_tot is not None:
                attente = max(0.005, (cible - plus_tot) / mps)
            faites, _ = await asyncio.wait(
                en_cours, timeout=attente, return_when=asyncio.FIRST_COMPLETED
            )
            for tache in faites:
                r = en_cours.pop(tache)
                decision, t = tache.result()
                t = max(t, r.borne_max)
                heapq.heappush(finies, (t, r.agent.agent_id, next(numero), r, decision))

    async def _passer_auto(
        self, agent: Agent, jour: int, w: int, rang: int, journee: _JourneeAuto
    ) -> Perception | None:
        """Réveil d'un agent à `w` : sa perception, et s'il doit décider (règle 10). Il voit l'état
        des autres à w − D. Sa notoriété est mise à jour une fois par jour, à son premier réveil,
        avec tout ce qu'il a lu depuis le précédent (décision C du 7 déc.)."""
        d = self.config.simulation.autonome.delai_min_message_min
        if journee.lieux:  # agenda : là où il est à son réveil
            agent.zone = journee.etat_a(agent.agent_id, w)[0]
        presents, porteurs = Counter(), Counter()
        for autre in self.agents:
            zone, porteur = (
                (autre.zone, autre.porteur)
                if autre is agent
                else journee.etat_a(autre.agent_id, w - d)
            )
            presents[zone] += 1
            porteurs[zone] += int(porteur)
        perception = self._perception(agent, jour, w, w + 1, presents, porteurs)
        vus = self._evenements_vus.setdefault(agent.agent_id, set())
        nouveaux = tuple(e for e in perception.evenements if e.event_id not in vus)
        vus.update(e.event_id for e in nouveaux)
        perception = dataclasses.replace(perception, evenements=nouveaux, reveil=rang)

        if agent.agent_id not in journee.vecu:
            journee.vecu.add(agent.agent_id)
            lus = self._lus_depuis.pop(agent.agent_id, [])
            vecue = dataclasses.replace(
                perception,
                messages=tuple(m for p in lus for m in p.messages) + perception.messages,
                evenements=tuple(e for p in lus for e in p.evenements) + perception.evenements,
            )
            vecue = await self._vivre(agent, vecue)
            perception = dataclasses.replace(
                perception,
                notoriete=vecue.notoriete,
                lassitude=vecue.lassitude,
                niveau_lassitude=vecue.niveau_lassitude,
            )
        else:
            if perception.messages or perception.evenements:
                self._lus_depuis.setdefault(agent.agent_id, []).append(perception)
            perception = self._avec_etat_produit(agent, perception)

        if self._choix:
            minute0 = debut_du_jour(jour)
            perception = dataclasses.replace(
                perception,
                reveils_prevus=tuple(
                    m - minute0 for m in journee.prevus.get(agent.agent_id, ()) if m > w
                ),
                programme=self._programmes.get(agent.agent_id),
            )
        journee.reveils += 1
        journee.passages.setdefault(agent.agent_id, []).append(w)
        journee.perceptions[agent.agent_id] = perception
        if not agent.doit_decider(perception):
            if perception.messages:  # ils attendent sa prochaine réflexion
                self._non_lus[agent.agent_id] = perception.messages
            self.bilan.decisions_conservees += 1
            return None
        journee.declenches += 1
        return perception

    async def _appliquer_auto(
        self,
        agent: Agent,
        decision: Decision | None,
        debut: int,
        t: int,
        perception: Perception,
        journee: _JourneeAuto,
    ) -> tuple[int, ...] | None:
        """Applique une décision à l'heure où la réflexion se termine : achat, état daté, messages
        déposés (lisibles au plus tôt D minutes plus tard). Un message livré avant un réveil déjà
        passé de son lecteur (calculé dans une phase suivante) est une information manquée. Rend
        les réveils choisis pour le reste du jour (None : les réveils ne changent pas)."""
        journee.fin = max(journee.fin, t)
        if decision is None:
            return None
        if journee.lieux:  # agenda : il agit là où il est quand sa réflexion se termine
            agent.zone = journee.etat_a(agent.agent_id, t)[0]
        achete = False
        if self.commerce is not None:
            resultats: dict[str, Decision | None] = {agent.agent_id: decision}
            achete = bool(self._acheter(resultats, perception.jour))
            decision = resultats[agent.agent_id]
            assert decision is not None
        nouveaux = None
        if self._choix:
            decision, nouveaux = self._fixer_reveils(agent, decision, perception, t, journee)
        self.horloge.minute = t  # incidents de la décision datés avec elle
        messages = await self._appliquer(agent, decision, t, perception, debut=debut)
        self._regler_flacon(agent, decision, achete)
        journee.changements.setdefault(agent.agent_id, []).append((t, agent.zone, agent.porteur))
        if not self.config.simulation.diffusion:
            return nouveaux
        for message in messages:
            destinataires = self._destinataires(message)
            if journee.lieux and message.payload.canal is Canal.ZONE:  # présents à cette heure
                destinataires = [
                    a.agent_id
                    for a in self.agents
                    if journee.etat_a(a.agent_id, t)[0] == message.zone
                ]
            self.boite.deposer(message, destinataires)
            for lecteur in destinataires:
                if lecteur != message.source_agent_id and any(
                    p >= message.payload.livraison for p in journee.passages.get(lecteur, ())
                ):
                    journee.manquees.append(message.event_id)
        return nouveaux

    def _avec_etat_produit(self, agent: Agent, perception: Perception) -> Perception:
        """Notoriété et lassitude courantes de l'agent, sans mise à jour."""
        etat = agent.produit
        if etat is None:
            return perception
        return dataclasses.replace(
            perception,
            notoriete=etat.notoriete,
            lassitude=etat.lassitude,
            niveau_lassitude=niveau_de_lassitude(etat.lassitude, self.config.lassitude.niveaux)
            if self.config.lassitude.actif
            else 0,
        )

    # --- contrôle depuis l'interface (D3) ------------------------------------------------------

    async def _relever_controle(self) -> bool:
        """Traite les commandes et garde les injections pour le jour qui commence. En pause,
        attend une reprise ou un arrêt. Renvoie False si le run doit s'arrêter."""
        if self.controle is None:
            return True
        while True:
            for message in await self.controle.relever():
                if isinstance(message, Injection):
                    self._injections.append(message)
                elif message.payload.commande == "pause":
                    self._en_pause = True
                elif message.payload.commande == "reprise":
                    self._en_pause = False
                else:
                    self._arret = True
            if self._arret:
                return False
            if not self._en_pause:
                await self._statut("en_cours")
                return True
            await self._statut("pause")
            await asyncio.sleep(0.2)

    async def _appliquer_injections(self, minute0: int, jour: int) -> None:
        """Chaque injection devient une perturbation au début du jour : elle a été demandée la
        veille (`sim_time_occurred` de l'injection) et prend effet maintenant (C3, C6)."""
        for injection in self._injections:
            event = Disturbance(
                **self._dates(minute0),
                source_agent_id="orchestrateur",
                zone=injection.zone,
                caused_by=(injection.event_id,),
                payload=DisturbancePayload(
                    nature=injection.payload.nature, description=injection.payload.description
                ),
            )
            await self._publier(event)
            self._perturbations.append(event)
            self._perturbations_vues.add(event.event_id)
            self._reagir(event, jour)
            self.bilan.injections += 1
        self._injections.clear()

    async def _statut(self, statut: str) -> None:
        if self.etat:
            await self.etat.ecrire_statut(statut, self.horloge.jour, self.horloge.maintenant())

    # --- étapes du jour ---------------------------------------------------------------------

    def _percevoir(self, jour: int, t: int, barriere: int) -> dict[str, Perception]:
        presents, porteurs = Counter(), Counter()
        for agent in self.agents:  # état de la veille : aucune décision du jour n'est appliquée
            presents[agent.zone] += 1
            porteurs[agent.zone] += int(agent.porteur)
        return {
            agent.agent_id: self._perception(agent, jour, t, barriere, presents, porteurs)
            for agent in self.agents
        }

    def _perception(
        self,
        agent: Agent,
        jour: int,
        t: int,
        barriere: int,
        presents: Counter,
        porteurs: Counter,
    ) -> Perception:
        """Ce que l'agent sait à `t` : messages livrés et émis avant `barriere`, perturbations du
        jour dans sa zone, météo, part de porteurs autour de lui (`presents`, `porteurs`)."""
        return Perception(
            jour=jour,
            minute=t,
            zone=agent.zone,
            messages=self._non_lus.pop(agent.agent_id, ())
            + self.boite.relever(agent.agent_id, t, barriere),
            evenements=tuple(e for e in self._perturbations if concerne(e.zone, agent.zone)),
            meteo=self.meteo,
            # Run témoin (B3) : l'agent ne voit pas qui utilise le produit autour de lui.
            part_porteurs_zone=porteurs[agent.zone] / presents[agent.zone]
            if self.config.simulation.diffusion
            else None,
            porteurs_vus=porteurs[agent.zone] - int(agent.porteur)
            if self.config.simulation.diffusion
            else 0,
            rayon=bool(self.commerce and self.commerce.en_rayon(agent.zone)),
            flacon_vide=agent.flacon == 0
            and bool(agent.derniere_decision and agent.derniere_decision.porteur),
            achat_rate=bool(self.commerce and agent.agent_id in self.commerce.rates_veille),
            promotion_concurrente=bool(self.commerce and self.commerce.promotion_concurrente(jour)),
        )

    async def _vivre(self, agent: Agent, perception: Perception) -> Perception:
        """Notoriété A et lassitude L du jour (étape 16), mises à jour au passage de l'agent avec
        ce qu'il perçoit, avant de savoir s'il décide. Un passage du seuil est publié (F6)."""
        etat = agent.produit
        if etat is None:
            return perception
        vivre_jour(
            etat, perception, porteur=agent.porteur, contacts=agent.contacts,
            oubli=self.config.oubli, lassitude=self.config.lassitude,
        )  # fmt: skip
        if etat.transition is not None:
            await self._publier(
                AgentNotoriete(
                    **self._dates(perception.minute),
                    source_agent_id=agent.agent_id,
                    zone=agent.zone,
                    caused_by=etat.causes,
                    payload=AgentNotorietePayload(
                        nature=etat.transition, notoriete=etat.notoriete, lassitude=etat.lassitude
                    ),
                )
            )
            self.bilan.compter_notoriete(etat.transition)
        return dataclasses.replace(
            perception,
            notoriete=etat.notoriete,
            lassitude=etat.lassitude,
            niveau_lassitude=niveau_de_lassitude(etat.lassitude, self.config.lassitude.niveaux)
            if self.config.lassitude.actif
            else 0,
        )

    async def _consigner(self, jour: int) -> None:
        """Faits publics du jour vers la mémoire collective, lisibles à partir du lendemain. Rien
        dans le run témoin. Un échec (embedding) est un incident, pas une panne (A4)."""
        faits, self._publics_du_jour = self._publics_du_jour, []
        if self.collectif is None or not self.config.simulation.diffusion:
            return
        from rag.collectif import faits_du_jour

        try:
            await self.collectif.consigner(faits_du_jour(jour, faits))
        except Exception as exc:
            await self._incident(
                NatureIncident.SANS_REPONSE,
                None,
                f"mémoire collective : {type(exc).__name__}: {exc}",
            )

    def _regler_flacon(self, agent: Agent, decision: Decision | None, achete: bool) -> None:
        """Un achat remplit le flacon ; une décision qui n'utilise plus le produit le retire."""
        if self.commerce and decision is not None and agent.derniere_decision is decision:
            if achete:
                agent.flacon = float(self.commerce.config.duree_flacon_jours)
            elif not decision.porteur:
                agent.flacon = None

    def _acheter(self, resultats: dict[str, Decision | None], jour: int) -> set[str]:
        """Achats du jour, dans un ordre tiré avec la graine (l'ordre alphabétique servirait
        toujours les mêmes) : un nouveau porteur, ou un porteur dont le flacon est fini, doit
        trouver un flacon en rayon. En rupture, sa décision est gardée mais il ne devient pas
        porteur. Renvoie les agents qui ont acheté."""
        assert self.commerce is not None
        acheteurs = sorted(
            agent_id
            for agent_id, d in resultats.items()
            if d is not None and d.porteur and not self._par_id[agent_id].porteur
        )
        random.Random(f"{self.run.seed}:achats:{jour}").shuffle(acheteurs)
        achetes = set()
        for agent_id in acheteurs:
            if self.commerce.acheter(agent_id, self._par_id[agent_id].zone) is None:
                resultats[agent_id] = dataclasses.replace(resultats[agent_id], porteur=False)
            else:
                achetes.add(agent_id)
        return achetes

    def _reagir(self, perturbation: Disturbance, jour: int) -> None:
        for reactif in self._reactifs:
            reactif.reagir(perturbation, jour)

    def _noter_palier(self, palier: Palier | None) -> None:
        if palier is None:
            return
        self.bilan.sequence_paliers.append(palier.value)
        phase = "B" if palier is Palier.GRAND else "A"
        if self._phase is not None and phase != self._phase:
            self.bilan.bascules_palier += 1
        self._phase = phase

    async def _decider_groupe(
        self, groupe: list[Agent], palier: Palier | None, perceptions: dict[str, Perception]
    ) -> dict[str, Decision | None]:
        limite = self.config.llm.parallelisme[palier] if palier else len(groupe)
        semaphore = asyncio.Semaphore(limite)

        async def decider(agent: Agent) -> Decision | None:
            async with semaphore:
                return await self._decider_un(agent, perceptions[agent.agent_id])

        decisions = await asyncio.gather(*(decider(agent) for agent in groupe))
        return {agent.agent_id: d for agent, d in zip(groupe, decisions, strict=True)}

    async def _decider_un(
        self, agent: Agent, perception: Perception, minute: int | None = None
    ) -> Decision | None:
        try:
            return await agent.decider(perception)
        except Exception as exc:  # un agent en panne ne doit pas arrêter le monde (A4)
            await self._incident(
                NatureIncident.SANS_REPONSE,
                agent.agent_id,
                f"{type(exc).__name__}: {exc}",
                minute=minute,
            )
            return None

    async def _deplacements_du_matin(self, minute0: int) -> None:
        """Routines (règles) : chacun gagne la zone du jour avant de décider. La décision du
        déplacement dépend du temps qu'il fait : il cite la météo du jour (F6). En mode autonome,
        l'agenda des lieux les remplace (`_agenda_du_jour`)."""
        if self.routines is None or self._agenda_actif:
            return
        cause = (self._meteo_event.event_id,) if self._meteo_event else ()
        heure = minute0 + HEURE_DEPLACEMENT
        for agent_id, zone in self.routines.deplacements(self.agents, self.meteo).items():
            agent = self._par_id[agent_id]
            await self._publier(
                AgentMove(
                    run_id=self.run.run_id,
                    sim_time_occurred=heure,
                    sim_time_processed=heure,
                    source_agent_id=agent_id,
                    zone=zone,
                    caused_by=cause,
                    payload=AgentMovePayload(depuis=agent.zone, vers=zone),
                )
            )
            agent.zone = zone
            self.bilan.deplacements += 1

    async def _appliquer(
        self,
        agent: Agent,
        decision: Decision | None,
        t: int,
        perception: Perception,
        debut: int | None = None,
    ) -> list[AgentMessage]:
        """Publie une décision prise à `t` et ce qui en découle. `debut` : moment de la perception,
        quand l'agent a commencé à réfléchir (mode asynchrone) ; sinon `t`."""
        if decision is None:  # l'agent garde sa décision précédente
            return []
        debut = t if debut is None else debut
        try:
            event = AgentDecision(
                **self._dates(t, debut),
                source_agent_id=agent.agent_id,
                zone=agent.zone,
                caused_by=decision.caused_by,
                payload=AgentDecisionPayload(
                    action=decision.action,
                    sens=decision.sens,
                    justification=decision.justification,
                    porteur=decision.porteur,
                    moteur=decision.moteur,
                    palier=decision.palier,
                    appel_llm=decision.appel_llm,
                    motif=agent.motif,
                    sources=decision.sources,
                    notoriete=agent.produit.notoriete if agent.produit else None,
                    lassitude=agent.produit.lassitude if agent.produit else None,
                    retraits=decision.retraits,
                    reveils_aujourdhui=decision.reveils_aujourdhui,
                    reveils_demain=decision.reveils_demain,
                ),
            )
            suites = self._suites(agent, decision, event.event_id, t)
            souvenirs = [
                AgentSouvenir(
                    **self._dates(t),
                    source_agent_id=agent.agent_id,
                    zone=agent.zone,
                    caused_by=(event.event_id,),
                    payload=AgentSouvenirPayload(
                        source=s.source,
                        nature=s.nature,
                        jour=s.jour,
                        texte=s.texte,
                        importance=s.importance,
                    ),
                )
                for s in decision.souvenirs
            ]
        except ValidationError as exc:
            await self._incidents_agent(agent, decision)
            await self._incident(NatureIncident.SORTIE_INVALIDE, agent.agent_id, str(exc))
            return []

        await self._controler_c6(agent, event, debut)
        await self._publier(event)
        await self._incidents_agent(agent, decision, caused_by=(event.event_id,))
        for souvenir in souvenirs:
            await self._publier(souvenir)
            self.bilan.compter_souvenir(souvenir.payload.nature)
        agent.noter_decision(decision, perception)
        self.bilan.decisions += 1
        self.bilan.compter_retraits(decision.retraits)
        if agent.motif is not None:
            par_motif = self.bilan.declenchements
            par_motif[agent.motif.value] = par_motif.get(agent.motif.value, 0) + 1
        if decision.appel_llm:  # y compris un repli : ses tentatives échouées ont coûté
            self.bilan.compter_appel(decision.appel_llm)
        if decision.moteur is Moteur.REPLI:
            self.bilan.replis += 1

        messages = []
        for suite in suites:
            await self._publier(suite)
            if isinstance(suite, AgentMove):
                agent.zone = suite.payload.vers
                self.bilan.deplacements += 1
            else:
                messages.append(suite)
                self.bilan.messages += 1
        return messages

    def _suites(
        self, agent: Agent, decision: Decision, decision_id: UUID, t: int
    ) -> list[AgentMove | AgentMessage]:
        """Déplacement et messages qui découlent d'une décision (construits avant publication,
        pour qu'une décision mal formée n'en publie qu'une partie)."""
        suites: list[AgentMove | AgentMessage] = []
        zone = agent.zone
        vers = agent.lieu_de(decision.deplacement) if decision.deplacement else None
        if vers is not None and vers != zone:
            suites.append(
                AgentMove(
                    **self._dates(t),
                    source_agent_id=agent.agent_id,
                    zone=vers,
                    caused_by=(decision_id,),
                    payload=AgentMovePayload(depuis=zone, vers=vers),
                )
            )
            zone = vers
        delais = self.config.simulation.delais_livraison_min
        minimum = (
            self.config.simulation.autonome.delai_min_message_min
            if self.config.simulation.mode is Mode.AUTONOME
            else 0
        )
        for intent in decision.messages:
            suites.append(
                AgentMessage(
                    **self._dates(t),
                    source_agent_id=agent.agent_id,
                    zone=zone,
                    caused_by=(decision_id,),
                    payload=AgentMessagePayload(
                        canal=intent.canal,
                        destinataires=intent.destinataires,
                        contenu=intent.contenu,
                        livraison=t + max(delais[intent.canal], minimum),
                    ),
                )
            )
        return suites

    async def _controler_c6(self, agent: Agent, event: AgentDecision, t: int) -> None:
        """Une décision ne peut citer que ce que l'agent avait reçu à ce moment (C6) : un message
        qui lui a été remis (aujourd'hui ou un jour précédent) ou une perturbation déjà survenue."""
        for cause in event.caused_by:
            recu = self.boite.remis_avant(agent.agent_id, cause, t)
            if not recu and cause not in self._perturbations_vues:
                self.bilan.violations_temporelles += 1
                await self._incident(
                    NatureIncident.VIOLATION_TEMPORELLE,
                    agent.agent_id,
                    f"la décision cite {cause}, que l'agent n'avait pas reçu à t={t}",
                    caused_by=(event.event_id,),
                )

    def _destinataires(self, message: AgentMessage) -> list[str]:
        canal = message.payload.canal
        if canal is Canal.DIRECT:
            return [a for a in message.payload.destinataires if a in self._par_id]
        if canal is Canal.ZONE:
            return [a.agent_id for a in self.agents if a.zone == message.zone]
        return self._abonnes.get(message.source_agent_id, [])  # réseaux : ses abonnés

    # --- utilitaires ------------------------------------------------------------------------

    def _dates(self, minute: int, debut: int | None = None) -> dict:
        # En mode synchrone, le temps est figé pendant le pas : traité au moment où il se produit.
        # En mode asynchrone, une décision commence à la perception (`debut`) et se termine à la
        # fin de l'appel au modèle (C3).
        return {
            "run_id": self.run.run_id,
            "sim_time_occurred": minute if debut is None else debut,
            "sim_time_processed": minute,
        }

    async def _publier(self, event: Envelope) -> None:
        if self._tampon is not None:  # journée asynchrone : publiée à sa fin, dans l'ordre
            self._tampon.append(event)
            return
        # Retenu au moment où il est vraiment publié : un événement mis en tampon repasse ici à
        # la fin de la journée asynchrone, et ne doit compter qu'une fois.
        if self.collectif is not None and isinstance(
            event, AgentMessage | AgentDecision | Disturbance
        ):
            self._publics_du_jour.append(event)
        await self.publisher.publish(event)

    async def _incidents_agent(
        self, agent: Agent, decision: Decision, caused_by: tuple[UUID, ...] = ()
    ) -> None:
        for incident in decision.incidents:
            await self._incident(
                incident.nature, agent.agent_id, incident.detail, caused_by, incident.tentative
            )

    async def _incident(
        self,
        nature: NatureIncident,
        agent_id: str | None,
        detail: str,
        caused_by: tuple[UUID, ...] = (),
        tentative: int = 0,
        minute: int | None = None,
    ) -> None:
        self.bilan.incidents += 1
        par_nature = self.bilan.incidents_par_nature
        par_nature[nature.value] = par_nature.get(nature.value, 0) + 1
        await self._publier(
            Incident(
                **self._dates(self.horloge.maintenant() if minute is None else minute),
                source_agent_id="orchestrateur",
                caused_by=caused_by,
                payload=IncidentPayload(
                    nature=nature, agent_id=agent_id, detail=detail[:2000], tentative=tentative
                ),
            )
        )

    def _resume(self, jour: int, decisions: int, reveils: int = 0) -> ResumeJour:
        return ResumeJour(
            jour=jour,
            decisions=decisions,
            conservees=(reveils or len(self.agents)) - decisions,
            porteurs=sum(a.porteur for a in self.agents),
            population=len(self.agents),
            sens=dict(Counter(a.sens.value for a in self.agents if a.sens)),
        )
