"""Réveils choisis par l'agent (mode autonome, décidé le 11 déc.) : au jour 1 un réveil tiré dans
la plage du rôle ; ensuite, à chaque réflexion, les réveils du reste du jour et ceux du lendemain,
gardés jusqu'à la réflexion suivante ; par règle pour les agents à règles et les replis."""

import dataclasses
import json

import pytest

from agents.base import Decision, Perception
from agents.roles import Role
from bus import events as ev
from llm.sortie import SortieInvalide, lire_sortie, schema_sortie
from sim.config import Config, load_config
from sim.domaine import Action, debut_du_jour, jour
from sim.rythmes import Rythmes, variation_d_interet
from tests.test_autonome import RACINE, _run_c0, config_auto, lancer
from tests.test_llm import CONTACTS, ClientScripte, _agent, _json, _perception, decider
from tests.test_orchestrateur import AgentScripte, decision

CHOIX = RACINE / "configs" / "baseline-dev-autonome-choix.yaml"


def _json_reveils(aujourdhui: list[str], demain: list[str]) -> str:
    donnees = json.loads(_json())
    return json.dumps({**donnees, "reveils_aujourdhui": aujourdhui, "reveils_demain": demain})


def config_choix(**plages: tuple[str, str, int]) -> Config:
    cfg = config_auto(**plages)
    assert cfg.rythmes is not None
    return cfg.model_copy(update={"rythmes": cfg.rythmes.model_copy(update={"choix_agent": True})})


# --- schéma de sortie et agent LLM --------------------------------------------------------------


def test_le_schema_demande_les_reveils_seulement_quand_l_agent_les_choisit() -> None:
    assert "reveils_demain" not in schema_sortie(CONTACTS)["properties"]
    schema = schema_sortie(CONTACTS, reveils_max=4)
    props = schema["properties"]
    assert schema["required"][-2:] == ["reveils_aujourdhui", "reveils_demain"]
    assert (props["reveils_aujourdhui"]["minItems"], props["reveils_aujourdhui"]["maxItems"]) == (
        0,
        4,
    )
    assert (props["reveils_demain"]["minItems"], props["reveils_demain"]["maxItems"]) == (1, 4)
    assert props["reveils_demain"]["items"]["pattern"]


@pytest.mark.parametrize(
    ("aujourdhui", "demain"),
    [
        ([], []),  # au moins un réveil le lendemain
        (["25:00"], ["09:00"]),
        ([], ["9:00"]),
        ([], ["08:00", "09:00", "10:00", "11:00", "12:00"]),  # plus que reveils_max
    ],
)
def test_des_reveils_invalides_sont_refuses(aujourdhui: list[str], demain: list[str]) -> None:
    with pytest.raises(SortieInvalide):
        lire_sortie(_json_reveils(aujourdhui, demain), CONTACTS, reveils_max=4)


def test_les_reveils_sont_requis_quand_demandes_et_refuses_sinon() -> None:
    with pytest.raises(SortieInvalide):
        lire_sortie(_json(), CONTACTS, reveils_max=4)
    with pytest.raises(SortieInvalide):
        lire_sortie(_json_reveils([], ["09:00"]), CONTACTS)
    sortie = lire_sortie(_json_reveils(["18:30"], ["09:00", "21:15"]), CONTACTS, reveils_max=4)
    assert sortie.reveils_demain == ("09:00", "21:15")


def test_l_agent_llm_choisit_ses_reveils() -> None:
    client = ClientScripte(_json_reveils(["18:30", "16:00"], ["21:15", "09:00", "09:00"]))
    agent = _agent(client)
    agent.reveils_max = 4
    perception = dataclasses.replace(
        _perception(),
        minute=debut_du_jour(3) + 14 * 60 + 20,
        reveils_prevus=(17 * 60,),
        programme=(10 * 60,),
    )
    d = decider(agent, perception)
    assert d.reveils_aujourdhui == (16 * 60, 18 * 60 + 30)  # triés, en minutes du jour
    assert d.reveils_demain == (9 * 60, 21 * 60 + 15)  # sans doublon
    appel = client.appels[0]
    assert "Il est 14:20." in appel["prompt"]
    assert "17:00" in appel["prompt"] and "10:00" in appel["prompt"]
    assert "reveils_demain" in appel["prompt"]
    assert "reveils_demain" in appel["schema"]["properties"]


def test_sans_choix_le_prompt_et_le_schema_ne_changent_pas() -> None:
    client = ClientScripte(_json())
    d = decider(_agent(client))
    assert d.reveils_aujourdhui is None and d.reveils_demain is None
    assert "Il est" not in client.appels[0]["prompt"]
    assert "reveils_demain" not in client.appels[0]["schema"]["properties"]


# --- règle (agents à règles, baseline C0, replis) -----------------------------------------------


def test_variation_d_interet() -> None:
    assert variation_d_interet(Action.ACHETER, porteur=False, niveau_lassitude=0) == 1
    assert variation_d_interet(Action.EN_PARLER, porteur=False, niveau_lassitude=0) == 1
    assert variation_d_interet(Action.IGNORER, porteur=False, niveau_lassitude=0) == -1
    assert variation_d_interet(Action.CRITIQUER, porteur=False, niveau_lassitude=2) == -1
    assert variation_d_interet(Action.CRITIQUER, porteur=False, niveau_lassitude=1) == 0
    assert variation_d_interet(Action.IGNORER, porteur=True, niveau_lassitude=0) == 0


def test_programme_par_regle() -> None:
    cfg = load_config(CHOIX)
    assert cfg.rythmes is not None and cfg.rythmes.choix_agent
    rythmes = Rythmes(cfg.rythmes, 42)
    sceptique = cfg.rythmes.roles[Role.SCEPTIQUE]
    assert sceptique.consultations == 2
    for variation, n in ((-1, 1), (0, 2), (1, 3), (-5, 1)):
        programme = rythmes.programme_par_regle("sceptique_01", Role.SCEPTIQUE, 900, variation)
        assert len(programme) == n
        assert all(sceptique.debut <= h <= sceptique.fin for h in programme)
        assert programme == rythmes.programme_par_regle(
            "sceptique_01", Role.SCEPTIQUE, 900, variation
        )
    createur = rythmes.programme_par_regle("createur_contenu_01", Role.CREATEUR_CONTENU, 900, 1)
    assert len(createur) == cfg.rythmes.reveils_max  # 6 + 1, plafonné


def test_le_reveil_libre_est_tire_dans_la_plage() -> None:
    cfg = load_config(CHOIX)
    assert cfg.rythmes is not None
    rythmes = Rythmes(cfg.rythmes, 42)
    plage = cfg.rythmes.roles[Role.BAIGNEUR_OCCASIONNEL]
    heures = set()
    for j in range(1, 6):
        m = rythmes.reveil_libre("baigneur_occasionnel_01", Role.BAIGNEUR_OCCASIONNEL, j)
        assert plage.debut <= m - debut_du_jour(j) <= plage.fin
        assert m == rythmes.reveil_libre("baigneur_occasionnel_01", Role.BAIGNEUR_OCCASIONNEL, j)
        heures.add(m - debut_du_jour(j))
    assert len(heures) > 1


# --- orchestration ------------------------------------------------------------------------------


def _programme(aujourdhui: tuple[int, ...], demain: tuple[int, ...]):
    def script(agent: AgentScripte, perception: Perception) -> Decision:
        jour1 = perception.jour == 1
        return dataclasses.replace(
            decision(agent),
            reveils_aujourdhui=aujourdhui if jour1 else (),
            reveils_demain=demain,
        )

    return script


def test_la_decision_remplace_les_reveils_du_jour_et_fixe_ceux_du_lendemain() -> None:
    """Jour 1 : un seul réveil (plage d'un instant, 10:00). L'agent choisit 10:10 (trop tôt : moins
    de 15 min après sa décision) et 12:00 pour la suite du jour, 07:00 et 22:00 pour le lendemain.
    Jour 2 : à 07:00, il ne garde rien pour le reste du jour : 22:00 n'a pas lieu."""
    cfg = config_choix(sceptique=("10:00", "10:00", 1))
    agent = AgentScripte(
        "sceptique_01", Role.SCEPTIQUE, _programme((610, 720), (420, 1320)), toujours=True
    )
    orch, rec = lancer([agent], cfg, jours=3)
    vus = [(p.jour, p.minute - debut_du_jour(p.jour)) for p in agent.perceptions]
    assert vus == [(1, 600), (1, 720), (2, 420), (3, 420)]
    assert [p.reveils_prevus for p in agent.perceptions[:2]] == [(), ()]
    assert agent.perceptions[2].programme == (420, 1320)
    decisions = rec.of(ev.AgentDecision)
    assert all(e.schema_version == "1.6" for e in decisions)
    assert [e.payload.reveils_aujourdhui for e in decisions[:2]] == [(720,), ()]
    assert all(e.payload.reveils_demain == (420, 1320) for e in decisions)
    assert orch.bilan.violations_temporelles == 0


def test_sans_reflexion_l_agent_garde_son_dernier_programme() -> None:
    """Il décide une fois au jour 1 (première décision), puis n'a plus de motif : il se réveille
    chaque jour aux heures qu'il a fixées, sans appel."""
    cfg = config_choix(sceptique=("10:00", "10:00", 1))
    agent = AgentScripte("sceptique_01", Role.SCEPTIQUE, _programme((), (480, 840, 1200)))
    orch, rec = lancer([agent], cfg, jours=3)
    assert len(rec.of(ev.AgentDecision)) == 1
    assert orch.bilan.reveils == 1 + 3 + 3


def test_la_baseline_suit_les_reveils_choisis_par_regle() -> None:
    """Chaque décision a lieu à un réveil permis : celui du jour 1, ceux que l'agent a gardés pour
    le reste du jour, ou son programme (début de plage en cas de perturbation)."""
    orch, rec = _run_c0(42, jours=30, base=CHOIX)
    cfg = load_config(CHOIX)
    assert cfg.rythmes is not None
    d = cfg.simulation.autonome.delai_min_message_min
    rythmes = orch.rythmes  # graine de RUN
    assert rythmes is not None
    roles = {a.agent_id: a.role for a in orch.agents}
    programme: dict[str, tuple[int, ...]] = {}
    du_jour: dict[str, tuple[int, set[int]]] = {}
    decisions = rec.of(ev.AgentDecision)
    assert len(decisions) > 50
    for e in decisions:
        p, a = e.payload, e.source_agent_id
        j = jour(e.sim_time_occurred)
        m0 = debut_du_jour(j)
        if a in du_jour and du_jour[a][0] == j:
            permis = du_jour[a][1]
        elif a in programme:
            permis = set(programme[a]) | {cfg.rythmes.roles[roles[a]].debut}
        else:
            permis = {rythmes.reveil_libre(a, roles[a], j) - m0}
        assert e.sim_time_occurred - m0 in permis, (a, j)
        assert p.reveils_demain and 1 <= len(p.reveils_demain) <= cfg.rythmes.reveils_max
        assert p.reveils_aujourdhui is not None
        assert all(m0 + h >= e.sim_time_processed + d for h in p.reveils_aujourdhui)
        programme[a], du_jour[a] = p.reveils_demain, (j, set(p.reveils_aujourdhui))
    assert orch.bilan.violations_temporelles == 0


def test_les_deplacements_ne_dependent_pas_des_reveils_choisis() -> None:
    """E1 : l'agenda des lieux garde les heures du rythme du rôle ; au jour 1, avant toute
    décision qui change l'état d'un agent, les déplacements sont les mêmes."""
    _, sans = _run_c0(42, jours=1)
    _, avec = _run_c0(42, jours=1, base=CHOIX)

    def trajets(rec) -> list:
        return [
            (m.source_agent_id, m.sim_time_processed, m.payload.vers)
            for m in rec.of(ev.AgentMove)
            if not m.caused_by or rec.of(ev.Weather)[0].event_id in m.caused_by
        ]

    assert trajets(sans) == trajets(avec)
