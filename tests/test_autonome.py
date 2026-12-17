"""Mode autonome (étape 16 ter, décidé le 7 déc.) : agenda de réveils, avance conservatrice,
délai minimum d'un message, plafonds de réflexion, rejeu."""

import asyncio
import dataclasses
from collections import defaultdict
from pathlib import Path

import pytest

from agents.base import Decision, MessageIntent, Motif, Perception
from agents.notoriete import EtatProduit
from agents.population import construire_commerce, construire_population
from agents.roles import Role
from bus import events as ev
from llm.routeur import graine_appel
from replay.bilan import bilan_depuis
from sim.config import Config, load_config
from sim.domaine import Canal, Sens, Zone, jour
from sim.orchestrateur import Orchestrateur
from sim.routines import Routines
from tests.test_orchestrateur import RUN, AgentScripte, Recorder, config, decision, simple

RACINE = Path(__file__).parent.parent
BASELINE = RACINE / "configs" / "baseline-dev-autonome.yaml"
POISSON = RACINE / "configs" / "baseline-dev-autonome-poisson.yaml"  # tirage du 8 déc.
CHOIX = RACINE / "configs" / "baseline-dev-autonome-choix.yaml"  # réveils choisis, 11 déc.


def config_auto(minutes_par_seconde: float = 0.001, **plages: tuple[str, str, int]) -> Config:
    """Mode autonome, sans décalage aléatoire ; `plages` remplace le rythme de quelques rôles."""
    roles = config().model_dump(mode="json")["rythmes"]["roles"]
    for role, (debut, fin, n) in plages.items():
        roles[role] = {"debut": debut, "fin": fin, "consultations": n}
    return config(
        simulation={"mode": "autonome", "autonome": {"minutes_par_seconde": minutes_par_seconde}},
        rythmes={"ecart_min": 0, "roles": roles},
    )


def lancer(agents: list, cfg: Config, jours: int = 1) -> tuple[Orchestrateur, Recorder]:
    recorder = Recorder()
    orch = Orchestrateur(cfg, RUN, agents, [], recorder)
    asyncio.run(orch.executer(jours=jours))
    return orch, recorder


def parle(canal: Canal = Canal.ZONE, destinataires: tuple[str, ...] = ()):
    def script(agent: AgentScripte, perception: Perception) -> Decision:
        return decision(
            agent, messages=(MessageIntent(canal, "Vous l'avez essayée ?", destinataires),)
        )

    return script


# --- conversations dans la journée --------------------------------------------------------------


def test_un_propos_est_lu_et_repondu_le_jour_meme() -> None:
    """Le créateur parle à 09:00 ; le sceptique, réveillé à 11:00 et 13:00 (milieux de deux
    parts égales de sa plage) au même lieu, l'entend à 11:00 et y répond aussitôt, le même jour."""
    cfg = config_auto(createur_contenu=("09:00", "09:00", 1), sceptique=("10:00", "14:00", 2))
    emetteur = AgentScripte("createur_contenu_01", Role.CREATEUR_CONTENU, parle())
    lecteur = AgentScripte("sceptique_01", Role.SCEPTIQUE, simple)
    orch, rec = lancer([emetteur, lecteur], cfg)
    message = rec.of(ev.AgentMessage)[0]
    assert message.payload.livraison - message.sim_time_processed == 15  # délai minimum
    assert [p.minute for p in lecteur.perceptions] == [11 * 60]  # première décision + message
    assert len(lecteur.perceptions[0].messages) == 1
    assert orch.bilan.reveils == 3 and orch.bilan.violations_temporelles == 0


def test_un_message_n_est_jamais_lu_avant_le_delai_minimum() -> None:
    cfg = config_auto(createur_contenu=("09:00", "09:00", 1), sceptique=("09:10", "09:20", 2))
    emetteur = AgentScripte("createur_contenu_01", Role.CREATEUR_CONTENU, parle())
    lecteur = AgentScripte("sceptique_01", Role.SCEPTIQUE, simple, toujours=True)
    lancer([emetteur, lecteur], cfg)
    # Réveils à 09:12 et 09:18 : le propos de 09:01 n'est livré qu'à 09:16.
    assert [len(p.messages) for p in lecteur.perceptions] == [0, 1]


def test_une_reflexion_longue_retarde_ce_qu_elle_produit() -> None:
    """0,3 s de calcul à 600 min/s : le créateur ne parle que vers 12:00. Le sceptique réveillé à
    10:00 ne lit rien, et attend que la réflexion en cours dépasse son heure (C6)."""
    cfg = config_auto(600, createur_contenu=("09:00", "09:00", 1), sceptique=("10:00", "10:00", 1))
    emetteur = AgentScripte("createur_contenu_01", Role.CREATEUR_CONTENU, parle(), latence_s=0.3)
    lecteur = AgentScripte("sceptique_01", Role.SCEPTIQUE, simple, toujours=True)
    orch, rec = lancer([emetteur, lecteur], cfg)
    decision_c = next(d for d in rec.of(ev.AgentDecision) if d.source_agent_id == emetteur.agent_id)
    assert decision_c.sim_time_occurred == 9 * 60 and decision_c.sim_time_processed >= 9 * 60 + 150
    assert lecteur.perceptions[0].messages == ()
    assert orch.bilan.informations_manquees == 0 and orch.bilan.violations_temporelles == 0
    temps = [e.sim_time_processed for e in rec.events]
    assert temps == sorted(temps)


def test_l_etat_des_autres_se_voit_avec_le_delai_minimum() -> None:
    """L'habitué devient porteur à 09:01 ; le sceptique au même lieu (réveils à 09:12 et 09:18) ne
    le voit qu'à partir de 09:16 (décision D du 7 déc.)."""
    cfg = config_auto(habitue_soin=("09:00", "09:00", 1), sceptique=("09:10", "09:20", 2))

    def porteur(agent: AgentScripte, perception: Perception) -> Decision:
        return dataclasses.replace(decision(agent, sens=Sens.EFFICACE), porteur=True)

    adopte = AgentScripte("habitue_soin_01", Role.HABITUE_SOIN, porteur)
    lecteur = AgentScripte("sceptique_01", Role.SCEPTIQUE, simple, toujours=True)
    lancer([adopte, lecteur], cfg)
    assert [p.part_porteurs_zone for p in lecteur.perceptions] == [0.0, 0.5]


def test_un_message_du_8b_calcule_apres_est_une_information_manquee() -> None:
    """Jour 1 : phase des petits modèles d'abord, 8b ensuite. Le pharmacien parle à 09:00, le
    sceptique s'est réveillé à 11:00 dans la phase précédente : le message est manqué, compté, et
    lu à son réveil suivant (le lendemain)."""
    cfg = config_auto(pharmacien=("09:00", "09:00", 1), sceptique=("11:00", "11:00", 1))
    emetteur = AgentScripte("pharmacien_01", Role.PHARMACIEN, parle())
    lecteur = AgentScripte("sceptique_01", Role.SCEPTIQUE, simple, toujours=True)
    orch, rec = lancer([emetteur, lecteur], cfg, jours=2)
    assert orch.bilan.informations_manquees == 1
    assert [len(p.messages) for p in lecteur.perceptions] == [0, 1]
    assert rec.of(ev.ClockEnd)[0].caused_by == (rec.of(ev.AgentMessage)[0].event_id,)


# --- plafonds de réflexion ----------------------------------------------------------------------


def test_delai_de_trois_heures_et_plafond_de_trois_reflexions_par_jour() -> None:
    """Le créateur, réveillé six fois et sollicité à chaque réveil, ne réfléchit qu'avec 3 h
    d'écart et au plus trois fois dans la journée."""
    cfg = config_auto(createur_contenu=("08:00", "23:00", 6), journaliste=("08:00", "23:00", 4))
    bavard = AgentScripte(
        "journaliste_01", Role.JOURNALISTE, parle(Canal.DIRECT, ("createur_contenu_01",))
    )
    cible = AgentScripte("createur_contenu_01", Role.CREATEUR_CONTENU, simple)
    bavard.toujours = True
    lancer([bavard, cible], cfg, jours=2)
    par_jour = defaultdict(list)
    for p in cible.perceptions:
        par_jour[p.jour].append(p.minute)
    for minutes in par_jour.values():
        assert len(minutes) <= 3
        assert all(b - a >= 180 for a, b in zip(minutes, minutes[1:], strict=False))
    assert len(cible.perceptions) >= 4  # il répond bien plusieurs fois par jour


def test_une_publication_ne_contourne_pas_le_delai_en_jours() -> None:
    """Avec les déclencheurs de la configuration, une publication « réseaux » attend la fin du
    délai de réflexion ; un message direct appelle une réponse dès le réveil (décision B). Le
    journaliste écrit à 09:31 et 12:31 ; le créateur décide une première fois à 11:45, puis se
    réveille à 19:15."""
    for canal, attendu in ((Canal.RESEAUX, 1), (Canal.DIRECT, 2)):
        cfg = config_auto(journaliste=("08:00", "14:00", 2), createur_contenu=("08:00", "23:00", 2))
        source = AgentScripte(
            "journaliste_01", Role.JOURNALISTE, parle(canal, ("createur_contenu_01",)),
            toujours=True,
        )  # fmt: skip
        cible = AgentScripte("createur_contenu_01", Role.CREATEUR_CONTENU, simple)
        cible.declencheurs = cfg.declencheurs
        lancer([source, cible], cfg)
        assert len(cible.perceptions) == attendu, canal


def test_une_decouverte_n_appelle_qu_une_reflexion() -> None:
    """La notoriété n'est mise à jour qu'au premier réveil du jour. L'agent qui découvre le produit
    décide une première fois ; ses réveils suivants du même jour ne relisent pas cette découverte
    comme une redécouverte (constaté au lot 5 : 69 décisions de trop sur 70 en C0)."""
    cfg = config_auto()
    agent = AgentScripte("sceptique_01", Role.SCEPTIQUE, simple)
    agent.autonome = cfg.simulation.autonome
    agent.produit = EtatProduit(0.5, connu=True, deja_connu=True, demi_vie=10)
    agent.produit.transition = ev.Notoriete.DECOUVERTE
    matin = Perception(jour=3, minute=3 * 1440 + 9 * 60, zone="plage")
    assert agent.doit_decider(matin) and agent.motif is Motif.PREMIERE_DECISION
    agent.noter_decision(decision(agent), matin)
    soir = dataclasses.replace(matin, minute=matin.minute + 8 * 60)
    assert not agent.doit_decider(soir)


def test_graine_d_appel_inchangee_au_premier_reveil() -> None:
    assert graine_appel(42, "a", 3, 1) == graine_appel(42, "a", 3, 1, reveil=0)
    assert graine_appel(42, "a", 3, 1) != graine_appel(42, "a", 3, 1, reveil=2)


def test_un_souvenir_du_matin_sert_le_soir_et_jamais_avant() -> None:
    """Mémoire à la minute (lot 3) : l'épisode de 09:00 se retrouve à 15:00 le même jour, pas à
    08:00 ; deux épisodes d'un même jour gardent chacun leur identifiant."""
    from rag.base import Memoires, client_memoire_vive
    from sim.config import MemoireConfig
    from sim.domaine import debut_du_jour
    from tests.test_rag import _embeddeur

    memoires = Memoires(client_memoire_vive(), _embeddeur(), "minute")
    matin = debut_du_jour(3) + 9 * 60
    a = asyncio.run(memoires.ajouter("sceptique_01", 3, "Vaelys colle au sable.", 1, minute=matin))
    b = asyncio.run(
        memoires.ajouter("sceptique_01", 3, "Vaelys sent bon.", 1, minute=matin + 360, reveil=2)
    )
    assert (a, b) == ("memoire:sceptique_01:j3", "memoire:sceptique_01:j3:r2")
    (vecteur,) = asyncio.run(memoires.embeddeur.questions(["Vaelys sable"]))
    reglage = MemoireConfig()
    lus = memoires.candidats(vecteur, "sceptique_01", 3, reglage, minute=matin + 6 * 60)
    assert [c.passage.source for c in lus] == [a]  # celui de 15:00 n'est pas encore là
    assert memoires.candidats(vecteur, "sceptique_01", 3, reglage, minute=matin - 60) == []
    assert memoires.candidats(vecteur, "sceptique_01", 3, reglage) == []  # au jour : jours passés


# --- baseline C0 : reproductible, fidèle au rejeu -----------------------------------------------


def _run_c0(seed: int, jours: int = 6, base: Path = BASELINE) -> tuple[Orchestrateur, Recorder]:
    cfg = load_config(base)
    cfg = cfg.model_copy(update={"run": cfg.run.model_copy(update={"seed": seed})})
    agents, acteurs = construire_population(cfg, routeur=None)
    recorder = Recorder()
    orch = Orchestrateur(
        cfg, RUN, agents, acteurs, recorder, routines=Routines.du_monde(cfg),
        commerce=construire_commerce(cfg, agents),
    )  # fmt: skip
    asyncio.run(orch.executer(jours=jours))
    return orch, recorder


def _empreinte_c0(seed: int, base: Path = BASELINE) -> str:
    import hashlib

    _, rec = _run_c0(seed, base=base)
    trace = [
        (e.type, e.source_agent_id, e.sim_time_occurred, e.sim_time_processed, e.zone,
         e.payload.model_dump_json(exclude={"destinataires"}))
        for e in rec.events
    ]  # fmt: skip
    return hashlib.sha256(repr(trace).encode()).hexdigest()


@pytest.mark.parametrize("base", [BASELINE, POISSON, CHOIX], ids=["regulier", "poisson", "choix"])
def test_baseline_autonome_respecte_les_regles_du_mode(base: Path) -> None:
    orch, rec = _run_c0(42, base=base)
    bilan = orch.bilan
    reglages = load_config(base).simulation.autonome
    assert bilan.decisions > 0 and bilan.reveils > bilan.decisions
    assert bilan.violations_temporelles == 0 and bilan.informations_manquees == 0
    for m in rec.of(ev.AgentMessage):
        assert m.payload.livraison - m.sim_time_processed >= reglages.delai_min_message_min
    par_agent_jour = defaultdict(list)
    for d in rec.of(ev.AgentDecision):
        par_agent_jour[(d.source_agent_id, jour(d.sim_time_occurred))].append(d.sim_time_occurred)
    assert max(len(v) for v in par_agent_jour.values()) <= reglages.appels_max_jour
    for heures in par_agent_jour.values():
        assert all(
            b - a >= reglages.reflexion_min_min for a, b in zip(heures, heures[1:], strict=False)
        )
    temps = [e.sim_time_processed for e in rec.events]
    assert temps == sorted(temps)
    recalcule = bilan_depuis(rec.events, population=len(orch.agents))
    for cle, valeur in recalcule.items():
        assert valeur == getattr(bilan, cle), cle


def test_l_analyse_des_horloges_compte_les_reveils() -> None:
    from replay.horloges import mesurer, rapport

    orch, rec = _run_c0(42)
    h = mesurer("c0-auto", rec.events)
    assert h.reveils == orch.bilan.reveils
    assert sum(h.par_agent_jour.values()) == orch.bilan.decisions
    assert "Mode autonome" in rapport([h], "test")


@pytest.mark.parametrize("base", [BASELINE, POISSON, CHOIX], ids=["regulier", "poisson", "choix"])
def test_baseline_autonome_identique_dans_deux_processus(base: Path) -> None:
    import os
    import subprocess
    import sys

    script = (
        "from pathlib import Path; from tests.test_autonome import _empreinte_c0; "
        f"print(_empreinte_c0(42, Path(r'{base}')))"
    )
    empreintes = {
        subprocess.run(
            [sys.executable, "-c", script], capture_output=True, text=True, check=True,
            env={**os.environ, "PYTHONHASHSEED": graine}, cwd=RACINE,
        ).stdout.strip()
        for graine in ("1", "2")
    }  # fmt: skip
    assert len(empreintes) == 1 and "" not in empreintes
    assert _empreinte_c0(7, base) not in empreintes


# --- agenda des lieux (8 déc.) ------------------------------------------------------------------


def test_l_agenda_part_du_domicile_au_premier_reveil_et_y_revient() -> None:
    cfg = load_config(BASELINE)
    agents, _ = construire_population(cfg, routeur=None)
    routines = Routines.du_monde(cfg)
    baigneur = next(a for a in agents if a.role is Role.BAIGNEUR_OCCASIONNEL)
    pharmacien = next(a for a in agents if a.role is Role.PHARMACIEN)
    reveils = (600, 720, 840, 960)
    for agent in (baigneur, pharmacien):
        agent.zone = agent.lieu_de(Zone.DOMICILE)
        agenda = routines.agenda(agent, 3, reveils, 21 * 60, None, poste=False, retour_max=60)
        assert agenda == routines.agenda(agent, 3, reveils, 21 * 60, None, retour_max=60)
        if agenda:
            assert agenda[0][0] == reveils[0]  # il ne part qu'à son premier réveil
            assert agenda[-1][1] == agent.lieu_de(Zone.DOMICILE)  # et rentre le soir
            assert 20 * 60 < agenda[-1][0] <= 21 * 60
            assert [t for t, _ in agenda] == sorted(t for t, _ in agenda)
    poste = routines.agenda(pharmacien, 3, reveils, 21 * 60, None, poste=True)
    assert len(poste) <= 2  # au poste jusqu'au retour


def test_baseline_autonome_suit_l_agenda_des_lieux() -> None:
    """Déplacements à toute heure, cohérents d'un événement à l'autre ; chacun agit là où il
    est ; tout le monde rentre chez soi le soir."""
    orch, rec = _run_c0(42)
    moves = rec.of(ev.AgentMove)
    assert len({(m.sim_time_processed % 1440) // 60 for m in moves}) >= 10
    position: dict[str, str | None] = {a.agent_id: None for a in orch.agents}
    for e in rec.events:
        if isinstance(e, ev.AgentMove):
            assert position[e.source_agent_id] in (None, e.payload.depuis)
            position[e.source_agent_id] = e.payload.vers
        elif isinstance(e, ev.AgentDecision) and position.get(e.source_agent_id) is not None:
            assert e.zone == position[e.source_agent_id]
    assert orch.rythmes is not None and orch.routines is not None
    for agent in orch.agents:
        if orch.rythmes.a_un_rythme(agent.role) and agent.role in orch.routines.config.roles:
            assert agent.zone == agent.lieu_de(Zone.DOMICILE)


def test_sans_agenda_un_seul_deplacement_a_8_heures() -> None:
    cfg = load_config(BASELINE)
    assert cfg.rythmes is not None
    cfg = cfg.model_copy(update={"rythmes": cfg.rythmes.model_copy(update={"agenda": False})})
    agents, acteurs = construire_population(cfg, routeur=None)
    recorder = Recorder()
    orch = Orchestrateur(
        cfg, RUN, agents, acteurs, recorder, routines=Routines.du_monde(cfg),
        commerce=construire_commerce(cfg, agents),
    )  # fmt: skip
    asyncio.run(orch.executer(jours=2))
    decisions = {d.event_id for d in recorder.of(ev.AgentDecision)}
    routine = [m for m in recorder.of(ev.AgentMove) if not set(m.caused_by) & decisions]
    assert routine and {m.sim_time_processed % 1440 for m in routine} == {8 * 60}
