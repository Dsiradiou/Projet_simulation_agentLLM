"""Corpus et RAG (étape 12) : corpus fictif, filtres de date et de rôle, mémoire des agents (A1),
traçabilité des sources (F2, F6), évaluation. Sans Ollama grâce à un embedding par sacs de mots."""

import asyncio
import math
import random
import re
import uuid
import zlib
from pathlib import Path

import pytest

from agents.agent_llm import AgentLLM
from agents.base import Decision, Perception
from agents.roles import Role
from bus import events as ev
from llm.routeur import Routeur
from rag.base import BaseCorpus, Memoires, client_memoire_vive
from rag.corpus import TYPES, lire_corpus
from rag.evaluation import DecisionLue, charger_reference, controler, evaluer
from rag.recuperation import Recuperateur
from sim.config import load_config
from sim.domaine import Action, Canal, Sens, Zone, debut_du_jour
from tests.test_llm import ClientScripte, _json

DEFAULT = Path(__file__).parent.parent / "configs" / "default.yaml"
CONFIG = load_config(DEFAULT)
MONDE = CONFIG.monde


class EmbeddeurMots:
    """Embedding de test : sac de mots haché sur 512 dimensions, normalisé. Déterministe."""

    modele = "test-mots"

    def __init__(self) -> None:
        self.appels = 0

    def _vecteur(self, texte: str) -> list[float]:
        v = [0.0] * 512
        for mot in re.findall(r"[a-zà-ÿ0-9]{3,}", texte.lower()):
            v[zlib.crc32(mot.encode()) % 512] += 1.0
        norme = math.sqrt(sum(x * x for x in v)) or 1.0
        return [x / norme for x in v]

    async def questions(self, textes: list[str]) -> list[list[float]]:
        self.appels += 1
        return [self._vecteur(t) for t in textes]

    async def documents(self, textes: list[str]) -> list[list[float]]:
        self.appels += 1
        return [self._vecteur(t) for t in textes]


def _embeddeur() -> EmbeddeurMots:
    """ChromaDB partage sa base en mémoire dans tout le processus : un nom de modèle unique
    donne à chaque test ses propres collections."""
    embeddeur = EmbeddeurMots()
    embeddeur.modele = f"test-mots-{uuid.uuid4().hex[:8]}"
    return embeddeur


def _base() -> BaseCorpus:
    base = BaseCorpus(client_memoire_vive(), _embeddeur())
    asyncio.run(base.indexer(lire_corpus(MONDE)))
    return base


def _recuperateur(run_id: str = "test") -> Recuperateur:
    base = _base()
    memoires = Memoires(client_memoire_vive(), base.embeddeur, f"{run_id}-{uuid.uuid4().hex[:8]}")
    return Recuperateur(base, memoires, CONFIG.rag, MONDE)


# --- corpus ----------------------------------------------------------------------------------


def test_corpus_is_fictional_and_uses_the_configured_names() -> None:
    documents = lire_corpus(MONDE)
    assert len(documents) >= 30
    textes = " ".join(d.passage() + d.auteur for d in documents)
    assert "Vaelys" in textes and "nacrelle" in textes and "Zelvane" in textes
    assert "{" not in textes  # tous les gabarits sont remplacés
    for interdit in ("cancer", "maladie", "dermatolog", "soigne", "guérit", "médical"):
        assert interdit not in textes.lower()  # aucune allégation de santé (CLAUDE.md)
    assert {d.type for d in documents} <= set(TYPES)
    assert any(d.visibilite is Role.VENDEUR for d in documents)  # notes réservées à un rôle


def test_reference_set_points_to_existing_documents() -> None:
    ids = {d.id for d in lire_corpus(MONDE)}
    reference = charger_reference(MONDE)
    assert len(reference) >= 30
    for q in reference:
        assert set(q.attendus) <= ids and set(q.interdits) <= ids


# --- filtres et index --------------------------------------------------------------------------


def _ids(passages) -> set[str]:
    return {p.source.removeprefix("corpus:") for p in passages}


def test_retrieval_never_returns_future_documents() -> None:
    base = _base()
    question = "flacon familial de 200 ml pour toute la famille"
    assert "format-familial" not in _ids(
        asyncio.run(base.rechercher(question, 29, Role.SCEPTIQUE, 10))
    )
    assert "format-familial" in _ids(asyncio.run(base.rechercher(question, 30, Role.SCEPTIQUE, 10)))


def test_internal_notes_are_read_only_by_their_role() -> None:
    base = _base()
    question = "réassort des crèmes solaires le vendredi en rayon"
    assert "note-vendeurs" in _ids(asyncio.run(base.rechercher(question, 5, Role.VENDEUR, 6)))
    for role in (Role.BAIGNEUR_OCCASIONNEL, Role.PHARMACIEN, Role.RESPONSABLE_MARQUE):
        assert "note-vendeurs" not in _ids(asyncio.run(base.rechercher(question, 5, role, 37)))


def test_index_is_reused_until_the_corpus_changes() -> None:
    client = client_memoire_vive()
    documents = lire_corpus(MONDE)
    base = BaseCorpus(client, _embeddeur())
    assert asyncio.run(base.indexer(documents)) is True
    assert asyncio.run(BaseCorpus(client, base.embeddeur).indexer(documents)) is False
    autre_monde = MONDE.model_copy(update={"brand_name": "Kelvora"})
    assert asyncio.run(BaseCorpus(client, base.embeddeur).indexer(lire_corpus(autre_monde)))


def test_reference_evaluation_reports_no_filter_violation() -> None:
    resultat = asyncio.run(evaluer(_base(), charger_reference(MONDE)))
    assert resultat.violations == 0
    assert 0 < resultat.reussite <= 1


# --- mémoire et récupération -----------------------------------------------------------------


def _perception(jour: int, messages=(), zone=Zone.PLAGE) -> Perception:
    return Perception(jour, debut_du_jour(jour) + 600, zone, messages=messages)


def _message(de: str, contenu: str, jour: int) -> ev.AgentMessage:
    t = debut_du_jour(jour) + 600
    return ev.AgentMessage(
        run_id="test", sim_time_occurred=t, sim_time_processed=t, source_agent_id=de,
        payload=ev.AgentMessagePayload(canal=Canal.DIRECT, destinataires=("sceptique_01",),
                                       contenu=contenu, livraison=t),
    )  # fmt: skip


def test_memories_are_private_and_only_from_past_days() -> None:
    rec = _recuperateur()
    asyncio.run(rec.memoires.ajouter("sceptique_01", 3, "Jour 3 : on m'a parlé de la nacrelle.", 2))
    asyncio.run(rec.memoires.ajouter("sceptique_02", 3, "Jour 3 : souvenir d'un autre agent.", 2))
    (vecteur,) = asyncio.run(rec.corpus.embeddeur.questions(["nacrelle"]))
    assert rec.memoires.rechercher_vecteur(vecteur, "sceptique_01", 3) == []  # pas le jour même
    souvenirs = rec.memoires.rechercher_vecteur(vecteur, "sceptique_01", 4)
    assert [s.source for s in souvenirs] == ["memoire:sceptique_01:j3"]


def test_retrieval_prefers_documents_not_yet_read() -> None:
    """Un document montré au modèle compte comme déjà vu pendant `nouveaute_jours` (étape 16)."""
    rec = _recuperateur()
    premiers = asyncio.run(rec.contexte("sceptique_01", Role.SCEPTIQUE, _perception(5)))
    vue = Decision(Action.IGNORER, Sens.BANAL, "Rien.", False, ev.Moteur.LLM,
                   sources=premiers.sources)  # fmt: skip
    asyncio.run(rec.retenir("sceptique_01", _perception(5), vue))
    seconds = asyncio.run(rec.contexte("sceptique_01", Role.SCEPTIQUE, _perception(9)))
    assert len(premiers.passages) == len(seconds.passages) == CONFIG.rag.passages
    deja_vus = set(premiers.sources) & set(seconds.sources)
    assert len(deja_vus) <= 1


def test_agent_remembers_an_exchange_several_days_later() -> None:
    """A1 : un message reçu le jour 3 revient dans le prompt du jour 9, sans nouveau message."""
    rec = _recuperateur()
    client = ClientScripte(_json(sens="banal", action="ignorer"), _json(sens="demode"))
    agent = AgentLLM("sceptique_01", Role.SCEPTIQUE, Zone.PLAGE, random.Random(0),
                     Routeur(client, CONFIG.llm), MONDE, 42, [], 0.3, recuperateur=rec)  # fmt: skip
    message = _message(
        "pharmacien_02", "Attention, la crème Vaelys colle au sable en plein midi.", 3
    )
    agent.motif = ev.Motif.MESSAGE
    premiere = asyncio.run(agent.decider(_perception(3, (message,))))
    agent.noter_decision(premiere, _perception(3))
    agent.motif = ev.Motif.RELANCE
    seconde = asyncio.run(agent.decider(_perception(9)))
    prompt_jour_9 = client.appels[1]["prompt"]
    assert "Ce dont tu te souviens" in prompt_jour_9
    assert "colle au sable" in prompt_jour_9 and "pharmacien_02" in prompt_jour_9
    assert "memoire:sceptique_01:j3" in seconde.sources  # traçable (F2, F6)
    assert seconde.sens is Sens.DEPASSE  # « demode » côté modèle, catégorie interne inchangée
    assert "te semblait « banal »" in prompt_jour_9
    assert all(s.startswith("corpus:") for s in premiere.sources)  # le jour 3, aucun souvenir


def test_agent_still_decides_when_retrieval_fails() -> None:
    class EnPanne:
        async def consolider(self, *args):
            raise ConnectionError("Ollama injoignable")

        async def contexte(self, *args):
            raise ConnectionError("Ollama injoignable")

        async def retenir(self, *args):
            raise ConnectionError("Ollama injoignable")

    agent = AgentLLM("sceptique_01", Role.SCEPTIQUE, Zone.PLAGE, random.Random(0),
                     Routeur(ClientScripte(_json()), CONFIG.llm), MONDE, 42, [], 0.3,
                     recuperateur=EnPanne())  # fmt: skip
    decision = asyncio.run(agent.decider(_perception(2)))
    assert decision.moteur is ev.Moteur.LLM and decision.sources == ()
    natures = [i.detail.split(" :")[0] for i in decision.incidents]
    assert natures == ["consolidation", "récupération", "mémoire"] and decision.souvenirs == ()


# --- contrôle d'un run -------------------------------------------------------------------------


def test_run_check_detects_future_and_foreign_sources() -> None:
    sources = ("corpus:format-familial", "corpus:note-vendeurs", "memoire:vendeur_01:j4")
    bonnes = [DecisionLue("e1", "vendeur_01", 31, "message", "x", sources)]
    assert controler(bonnes, MONDE) == {"futur": 0, "hors_role": 0, "souvenir_invalide": 0,
                                        "sources": 3}  # fmt: skip
    mauvaises = [DecisionLue("e2", "sceptique_01", 10, None, "x",
                             ("corpus:format-familial", "corpus:note-vendeurs",
                              "memoire:sceptique_01:j10", "memoire:sceptique_02:j3"))]  # fmt: skip
    ecarts = controler(mauvaises, MONDE)
    assert (ecarts["futur"], ecarts["hors_role"], ecarts["souvenir_invalide"]) == (1, 1, 2)
    collectif = ("collectif:j9:resume:plage", "collectif:j10:4f2c", "collectif:j11:resume:plage")
    publics = controler([DecisionLue("e3", "sceptique_01", 10, None, "x", collectif)], MONDE)
    assert publics["futur"] == 2  # étape 16 : un fait public du jour même ou d'après (C6)


@pytest.mark.ollama
def test_reference_set_with_the_chosen_embedding_model() -> None:
    import httpx

    from rag.embeddings import EmbeddeurOllama
    from sim.settings import load_settings

    host = load_settings().ollama_host
    try:
        noms = {m["name"] for m in httpx.get(f"{host}/api/tags", timeout=3).json()["models"]}
    except httpx.HTTPError:
        pytest.skip("Ollama injoignable")
    modele = CONFIG.rag.modele_embeddings
    if modele not in noms and f"{modele}:latest" not in noms:
        pytest.skip(f"{modele} absent : ollama pull {modele}")

    async def scenario():  # une seule boucle : le client HTTP d'Ollama y est attaché
        base = BaseCorpus(client_memoire_vive(), EmbeddeurOllama(host, modele))
        await base.indexer(lire_corpus(MONDE))
        return await evaluer(base, charger_reference(MONDE))

    resultat = asyncio.run(scenario())
    assert resultat.violations == 0
    assert resultat.reussite >= 0.95


def test_prompt_stays_within_the_context_budget() -> None:
    """Beaucoup de messages longs : le prompt est ramené sous le budget, et les sources publiées
    ne citent que ce que le modèle a réellement vu."""
    rec = _recuperateur()
    for jour in (1, 2, 3):
        texte = f"Jour {jour} : " + "discussion animée sur la texture et le prix de Vaelys. " * 6
        asyncio.run(rec.memoires.ajouter("sceptique_01", jour, texte, 3))
    client = ClientScripte(_json())
    agent = AgentLLM("sceptique_01", Role.SCEPTIQUE, Zone.PLAGE, random.Random(0),
                     Routeur(client, CONFIG.llm), MONDE, 42, [], 0.3, recuperateur=rec)  # fmt: skip
    longs = tuple(
        _message(
            f"habitue_soin_{i:02d}", "Vaelys ? " + "C'est fluide, un peu cher, ça brille. " * 7, 5
        )
        for i in range(10)
    )
    agent.motif = ev.Motif.MESSAGE
    decision = asyncio.run(agent.decider(_perception(5, longs)))
    prompt = client.appels[0]["prompt"]
    assert len(prompt) <= agent.budget_caracteres()
    assert decision.retraits is not None and decision.retraits.total > 0  # publié (1.5)
    vus = [s for s in decision.sources if s.startswith("memoire:")]
    assert all(f"Jour {s[-1]} :" in prompt for s in vus)  # source citée = texte présent


def test_reduction_keeps_two_memories_and_one_passage_before_cutting_messages() -> None:
    """Étape 15 ter : quand le prompt déborde, les messages au-delà de 5 partent d'abord, puis
    le 3e souvenir (deux gardés), puis les passages (un seul gardé) ; la mémoire (A1) n'est plus
    la première sacrifiée, le corpus (F1) garde au moins un passage."""
    rec = _recuperateur()
    sujets = {1: "texture grasse au soleil", 2: "prix trop élevé en pharmacie", 3: "odeur florale"}
    for jour, sujet in sujets.items():  # des souvenirs distincts : pas des doublons (étape 16)
        texte = f"Jour {jour} : Vaelys à la plage, on parle de {sujet}. " * 2
        asyncio.run(rec.memoires.ajouter("sceptique_01", jour, texte, 3))
    client = ClientScripte(_json())
    agent = AgentLLM("sceptique_01", Role.SCEPTIQUE, Zone.PLAGE, random.Random(0),
                     Routeur(client, CONFIG.llm), MONDE, 42, [], 0.3, recuperateur=rec)  # fmt: skip
    longs = tuple(
        _message(f"habitue_soin_{i:02d}", "Vaelys ? " + "Fluide, un peu cher, ça brille. " * 13, 5)
        for i in range(8)
    )
    agent.motif = ev.Motif.MESSAGE
    decision = asyncio.run(agent.decider(_perception(5, longs)))
    assert len(client.appels[0]["prompt"]) <= agent.budget_caracteres()
    retraits = decision.retraits
    assert retraits.message >= 3 and retraits.souvenir == 1 and retraits.passage >= 1
    souvenirs = [s for s in decision.sources if s.startswith("memoire:")]
    passages = [s for s in decision.sources if s.startswith("corpus:")]
    assert len(souvenirs) == 2  # le 3e souvenir est parti avant tout passage
    assert len(passages) == CONFIG.rag.passages - retraits.passage >= 1


def test_memories_are_compact_and_keep_who_said_what() -> None:
    from rag.recuperation import souvenir

    recus = tuple(
        _message(f"pharmacien_0{i}", "La crème Vaelys colle au sable. " * 6, 3) for i in (1, 2, 3)
    )
    decision = Decision(Action.CRITIQUER, Sens.BANAL, "Trop collante. " * 20, False, ev.Moteur.LLM)
    texte, importance = souvenir(_perception(3, recus), decision, MONDE)
    assert len(texte) <= 400 and "…" in texte
    assert "pharmacien_02 « La crème Vaelys colle au sable" in texte
    assert "pharmacien_01" not in texte  # les deux derniers messages seulement
    assert texte.startswith("Jour 3, plage.") and importance == 4


def test_embedding_is_retried_once_after_a_server_crash() -> None:
    from ollama import ResponseError

    from rag.embeddings import EmbeddeurOllama

    class ClientInstable:
        def __init__(self) -> None:
            self.appels = 0

        async def embed(self, model, input, keep_alive):
            self.appels += 1
            if self.appels == 1:
                raise ResponseError("llama-server process has terminated", 500)

            class Reponse:
                embeddings = [[0.1, 0.2] for _ in input]

            return Reponse()

    embeddeur = EmbeddeurOllama("http://localhost:11434", "bge-m3")
    embeddeur._client = ClientInstable()
    assert asyncio.run(embeddeur.questions(["Vaelys"])) == [[0.1, 0.2]]
    assert (embeddeur.appels, embeddeur.relances) == (1, 1)


def test_analysis_counts_memories_shown_against_memories_available() -> None:
    """Étape 15 ter : la part de souvenirs montrés se lit dans les seules sources publiées."""
    from rag.analyse import mesurer

    def decision_llm(jour: int, sources: tuple[str, ...]) -> ev.AgentDecision:
        t = debut_du_jour(jour) + 600
        return ev.AgentDecision(
            run_id="r", sim_time_occurred=t, sim_time_processed=t, source_agent_id="sceptique_01",
            payload=ev.AgentDecisionPayload(
                action="ignorer", sens="banal", justification="Test.", porteur=False,
                moteur="llm", palier="petit", sources=sources,
                appel_llm=ev.LlmCall(modele="m", tokens_entree=1, tokens_sortie=1, duree_s=0),
            ),
        )  # fmt: skip

    corpus = tuple(f"corpus:doc-{i}" for i in range(4))
    events = [
        decision_llm(1, corpus),  # aucun souvenir disponible
        decision_llm(2, corpus + ("memoire:sceptique_01:j1",)),  # 1 sur 1
        decision_llm(3, corpus[:1]),  # 0 sur 2 : privée de toute mémoire, 3 passages retirés
    ]
    vue = mesurer("r", events, passages=4, souvenirs=3)
    assert (vue.decisions, vue.souvenirs_disponibles, vue.souvenirs_montres) == (3, 3, 1)
    assert (vue.sans_un_souvenir, vue.sans_aucun_souvenir, vue.passage_retire) == (1, 1, 1)
    assert vue.par_tranche[0]["decisions"] == 3
    assert vue.ages_souvenirs == [1]  # souvenir du jour 1, montré le jour 2


def test_analysis_reads_prompt_reductions_public_facts_and_weekly_bilans() -> None:
    """agent.decision 1.5 : la part des prompts réduits se lit décision par décision ; faits
    publics et bilans de semaine sont comptés (avant, `rag.analyse` les ignorait)."""
    from rag.analyse import mesurer, rapport

    def decision_llm(jour: int, sources: tuple[str, ...], retraits) -> ev.AgentDecision:
        t = debut_du_jour(jour) + 600
        return ev.AgentDecision(
            run_id="r", sim_time_occurred=t, sim_time_processed=t, source_agent_id="sceptique_01",
            payload=ev.AgentDecisionPayload(
                action="ignorer", sens="banal", justification="Test.", porteur=False,
                moteur="llm", palier="grand", sources=sources, retraits=retraits,
                appel_llm=ev.LlmCall(modele="m", tokens_entree=1, tokens_sortie=1, duree_s=0),
            ),
        )  # fmt: skip

    events = [
        decision_llm(1, ("corpus:a", "corpus:b"), ev.Retraits()),
        decision_llm(8, ("corpus:a", "bilan:sceptique_01:j7", "collectif:j7:x"),
                     ev.Retraits(collectif=1, passage=1)),
        decision_llm(9, ("corpus:a", "collectif:j8:y"), ev.Retraits(collectif=1)),
    ]  # fmt: skip
    vue = mesurer("r", events, passages=2, souvenirs=3)
    assert (vue.avec_retraits, vue.reduits) == (3, 2)
    assert vue.retraits == {"collectif": 2, "passage": 1, "message": 0, "souvenir": 0}
    assert vue.reduits_par_nature["collectif"] == 2
    assert (vue.bilans_montres, vue.collectif_montres, vue.souvenirs_montres) == (1, 2, 1)
    assert vue.par_palier["grand"]["reduit"] == 2
    texte = rapport([vue], "test")
    assert "| collectif | 2 | 67 % |" in texte and "| `r` | 3 |" in texte


def test_candidate_journal_records_every_scored_candidate_and_what_the_prompt_kept() -> None:
    """Journal des candidats (calibrage des poids) : chaque candidat noté avec ses termes ; le
    score se recalcule depuis les termes, le choix respecte le quota, et `montre` dit ce que la
    réduction du prompt a gardé. Sans `memoire.journal`, rien n'est écrit."""
    from rag.selection import Termes

    TERMES = ("pertinence", "retention", "importance", "nouveaute", "proximite", "redondance")

    for actif in (False, True):
        rag = CONFIG.rag.model_copy(
            update={"memoire": CONFIG.rag.memoire.model_copy(update={"journal": actif})}
        )
        base = _base()
        memoires = Memoires(client_memoire_vive(), base.embeddeur, f"j-{uuid.uuid4().hex[:8]}")
        rec = Recuperateur(base, memoires, rag, MONDE)
        sujets = {1: "texture grasse au soleil", 2: "prix trop élevé", 3: "odeur florale"}
        for jour, sujet in sujets.items():  # distincts : pas des doublons
            texte = f"Jour {jour} : Vaelys à la plage, on parle de {sujet}. " * 2
            asyncio.run(memoires.ajouter("sceptique_01", jour, texte, jour))
        agent = AgentLLM("sceptique_01", Role.SCEPTIQUE, Zone.PLAGE, random.Random(0),
                         Routeur(ClientScripte(_json()), CONFIG.llm), MONDE, 42, [], 0.3,
                         recuperateur=rec)  # fmt: skip
        agent.motif = ev.Motif.MESSAGE
        message = _message("pharmacien_01", "Vaelys protège bien à la plage ?", 4)
        decision = asyncio.run(agent.decider(_perception(4, (message,))))
        lignes = rec.journal()
        if not actif:
            assert lignes == []
            continue
        pools = {ligne["pool"] for ligne in lignes}
        assert pools == {"passages", "souvenirs"}  # pas de mémoire collective ici
        for pool, quota in (("passages", rag.passages), ("souvenirs", rag.souvenirs)):
            du_pool = [ligne for ligne in lignes if ligne["pool"] == pool]
            assert [ligne["rang"] for ligne in du_pool] == list(range(1, len(du_pool) + 1))
            assert sum(ligne["choisi"] for ligne in du_pool) == min(quota, len(du_pool))
        for ligne in lignes:
            termes = Termes(*(ligne[k] for k in TERMES))
            score = termes.score(rag.memoire.poids, ligne["lassitude"], ligne["acces"])
            assert abs(score - ligne["score"]) < 1e-6
            assert ligne["montre"] is (ligne["element"] in decision.sources)
            assert not ligne["montre"] or ligne["choisi"]  # on ne montre que ce qui est choisi


def test_offline_calibration_finds_the_logged_choice_and_obeys_new_weights() -> None:
    """`rag.calibrage` : avec les poids du run, le reclassement hors ligne retrouve exactement
    le choix journalisé ; avec d'autres poids, il suit la même règle (quota, doublons)."""
    import numpy as np

    from rag.calibrage import mesures, ranger, selection, vecteur

    def ligne(element, choisi, pertinence, nouveaute=1.0, doublons=()):
        return {
            "jour": 5, "agent_id": "a", "pool": "passages", "quota": 2, "element": element,
            "element_jour": 1, "pertinence": pertinence, "retention": 1.0, "importance": 0.0,
            "nouveaute": nouveaute, "proximite": 0.0, "redondance": 0.0, "lassitude": 0.0,
            "choisi": choisi, "doublons": list(doublons),
        }  # fmt: skip

    # Poids du run : b (2,8) puis a (2,2), doublon de b donc sauté, puis c (2,2).
    lignes = [
        ligne("corpus:a", False, 0.9, nouveaute=0.3, doublons=("corpus:b",)),
        ligne("corpus:b", True, 0.8, doublons=("corpus:a",)),
        ligne("corpus:c", True, 0.2),
        ligne("corpus:d", False, 0.1),
    ]
    lots = ranger(lignes)
    depart = vecteur(CONFIG.rag.memoire.poids)
    sans_nouveaute = depart.copy()
    sans_nouveaute[3] = 0.0  # δ = 0 : a passe devant, et b devient son doublon
    choix = selection(lots, np.vstack([depart, sans_nouveaute]))
    assert (choix[0] == lots.choisi).all()  # le choix journalisé est retrouvé
    elements = sorted(x["element"] for x in lignes)
    assert [e for e, c in zip(elements, choix[1, 0], strict=True) if c] == ["corpus:a", "corpus:c"]
    m = mesures(lots, choix, choix[0])
    assert m["deja_vus"].tolist() == [0.0, 0.5] and m["accord"].tolist() == [1.0, 1 / 3]
