"""Mode autonome, lot 1 (étape 16 ter) : configuration et réveils de chaque rôle."""

import random
from pathlib import Path

import pytest
import yaml

from agents.roles import Role
from sim.config import ConfigError, Mode, RythmeRole, Tirage, load_config
from sim.domaine import debut_du_jour
from sim.rythmes import Rythmes, facteur_de_rythme, heures_de_reveil, heures_poisson

DEFAULT = Path(__file__).parent.parent / "configs" / "default.yaml"


def _ecrire(tmp_path: Path, data: dict) -> Path:
    path = tmp_path / "config.yaml"
    path.write_text(yaml.safe_dump(data, allow_unicode=True), encoding="utf-8")
    return path


def _autonome() -> dict:
    data = yaml.safe_load(DEFAULT.read_text(encoding="utf-8"))
    data["simulation"]["mode"] = "autonome"
    return data


def test_la_reference_definit_un_rythme_pour_chaque_role_present() -> None:
    config = load_config(DEFAULT)
    assert config.rythmes is not None
    assert set(config.rythmes.roles) == set(Role) - {Role.METEO}
    pharmacien = config.rythmes.roles[Role.PHARMACIEN]
    assert (pharmacien.debut, pharmacien.fin, pharmacien.consultations) == (510, 1170, 3)
    reglages = config.simulation.autonome
    assert reglages.delai_min_message_min == 15
    assert reglages.reflexion_min_min == 180
    assert reglages.appels_max_jour == 3


def test_le_mode_autonome_se_charge(tmp_path: Path) -> None:
    config = load_config(_ecrire(tmp_path, _autonome()))
    assert config.simulation.mode is Mode.AUTONOME


def test_un_role_present_sans_rythme_bloque_le_mode_autonome(tmp_path: Path) -> None:
    data = _autonome()
    del data["rythmes"]["roles"]["vendeur"]
    with pytest.raises(ConfigError, match="rythme manquant pour vendeur"):
        load_config(_ecrire(tmp_path, data))


def test_sans_rythmes_les_autres_modes_se_chargent(tmp_path: Path) -> None:
    data = yaml.safe_load(DEFAULT.read_text(encoding="utf-8"))
    del data["rythmes"]
    assert load_config(_ecrire(tmp_path, data)).rythmes is None


@pytest.mark.parametrize(
    "rythme",
    [
        {"debut": "8h30", "fin": "19:30", "consultations": 3},
        {"debut": "19:30", "fin": "08:30", "consultations": 3},
        {"debut": "08:30", "fin": "19:30", "consultations": 0},
    ],
)
def test_rythme_invalide(tmp_path: Path, rythme: dict) -> None:
    data = _autonome()
    data["rythmes"]["roles"]["pharmacien"] = rythme
    with pytest.raises(ConfigError):
        load_config(_ecrire(tmp_path, data))


def test_la_meteo_n_a_pas_de_reveil(tmp_path: Path) -> None:
    data = _autonome()
    data["rythmes"]["roles"]["meteo"] = {"debut": "06:00", "fin": "06:00", "consultations": 1}
    with pytest.raises(ConfigError, match="météo"):
        load_config(_ecrire(tmp_path, data))


@pytest.mark.parametrize("graine", range(20))
def test_reveils_dans_la_plage_et_croissants(graine: int) -> None:
    rythme = RythmeRole(debut="08:00", fin="23:00", consultations=6)
    heures = heures_de_reveil(rythme, 30, random.Random(graine))
    assert len(heures) == 6
    assert all(480 <= h <= 1380 for h in heures)
    assert all(a < b for a, b in zip(heures, heures[1:], strict=False))


def test_plage_d_un_instant() -> None:
    rythme = RythmeRole(debut="10:00", fin="10:00", consultations=1)
    assert heures_de_reveil(rythme, 30, random.Random(0)) == (600,)


def test_reveils_reproductibles_et_propres_a_chaque_agent_et_jour() -> None:
    config = load_config(DEFAULT)
    assert config.rythmes is not None
    rythmes = Rythmes(config.rythmes, seed=42)
    a = rythmes.reveils("createur_contenu-01", Role.CREATEUR_CONTENU, 3)
    assert a == Rythmes(config.rythmes, seed=42).reveils(
        "createur_contenu-01", Role.CREATEUR_CONTENU, 3
    )
    assert all(debut_du_jour(3) <= m < debut_du_jour(4) for m in a)
    assert a != rythmes.reveils("createur_contenu-02", Role.CREATEUR_CONTENU, 3)
    assert a != rythmes.reveils("createur_contenu-01", Role.CREATEUR_CONTENU, 4)
    assert a != Rythmes(config.rythmes, seed=7).reveils(
        "createur_contenu-01", Role.CREATEUR_CONTENU, 3
    )


# --- tirage poisson (décidé le 8 déc.) ------------------------------------------------------------

RACINE = Path(__file__).parent.parent


def _poisson(dispersion: float = 0.5) -> Rythmes:
    config = load_config(DEFAULT)
    assert config.rythmes is not None
    reglage = config.rythmes.model_copy(update={"tirage": Tirage.POISSON, "dispersion": dispersion})
    return Rythmes(reglage, seed=42)


def test_le_tirage_par_defaut_reste_regulier() -> None:
    config = load_config(DEFAULT)
    assert config.rythmes is not None
    assert config.rythmes.tirage is Tirage.REGULIER


def test_les_variantes_poisson_se_chargent() -> None:
    for nom in ("dev-autonome-poisson.yaml", "baseline-dev-autonome-poisson.yaml"):
        config = load_config(RACINE / "configs" / nom)
        assert config.simulation.mode is Mode.AUTONOME
        assert config.rythmes is not None and config.rythmes.tirage is Tirage.POISSON


def test_tirage_inconnu_refuse(tmp_path: Path) -> None:
    data = _autonome()
    data["rythmes"]["tirage"] = "hasard"
    with pytest.raises(ConfigError):
        load_config(_ecrire(tmp_path, data))


@pytest.mark.parametrize("graine", range(50))
def test_poisson_dans_la_plage_croissants_et_au_moins_un(graine: int) -> None:
    rythme = RythmeRole(debut="09:00", fin="22:00", consultations=2)
    heures = heures_poisson(rythme, 0.3, random.Random(graine))
    assert len(heures) >= 1
    assert all(540 <= h <= 1320 for h in heures)
    assert all(a < b for a, b in zip(heures, heures[1:], strict=False))


def test_poisson_plage_d_un_instant() -> None:
    rythme = RythmeRole(debut="10:00", fin="10:00", consultations=1)
    assert heures_poisson(rythme, 2.0, random.Random(0)) == (600,)


def test_poisson_garde_le_nombre_moyen_de_consultations() -> None:
    rythme = RythmeRole(debut="08:00", fin="23:00", consultations=6)
    comptes = [len(heures_poisson(rythme, 1.0, random.Random(g))) for g in range(2000)]
    assert abs(sum(comptes) / len(comptes) - 6) < 0.2
    assert min(comptes) < 6 < max(comptes)  # le nombre varie d'un jour à l'autre


def test_rythme_propre_tire_une_fois_par_agent() -> None:
    assert facteur_de_rythme(42, "sceptique_01", 0.0) == 1.0
    a = facteur_de_rythme(42, "sceptique_01", 0.5)
    assert a == facteur_de_rythme(42, "sceptique_01", 0.5)
    assert a != facteur_de_rythme(42, "sceptique_02", 0.5)
    assert a != facteur_de_rythme(7, "sceptique_01", 0.5)
    facteurs = [facteur_de_rythme(42, f"agent_{i:03d}", 0.5) for i in range(2000)]
    assert abs(sum(facteurs) / len(facteurs) - 1) < 0.05  # moyenne 1 : même budget de réveils
    assert min(facteurs) < 0.5 and max(facteurs) > 2  # des discrets et des très actifs


def test_poisson_reproductible_et_variable_d_un_jour_a_l_autre() -> None:
    rythmes = _poisson()
    jours = [rythmes.reveils("createur_contenu-01", Role.CREATEUR_CONTENU, j) for j in range(1, 11)]
    assert jours[2] == _poisson().reveils("createur_contenu-01", Role.CREATEUR_CONTENU, 3)
    assert all(
        debut_du_jour(j) <= m < debut_du_jour(j + 1) for j, r in enumerate(jours, 1) for m in r
    )
    assert len({len(r) for r in jours}) > 1
    assert rythmes.facteur("createur_contenu-01") != rythmes.facteur("createur_contenu-02")


def test_le_tirage_regulier_n_a_pas_change() -> None:
    """Les runs du 7 déc. restent rejouables et comparables : mêmes réveils qu'avant le 8 déc."""
    rythme = RythmeRole(debut="08:00", fin="23:00", consultations=6)
    rng = random.Random(42)
    attendu = []
    for i in range(6):
        centre = 480 + round((i + 0.5) * 900 / 6)
        attendu.append(min(1380, max(480, centre + rng.randint(-30, 30))))
    assert heures_de_reveil(rythme, 30, random.Random(42)) == tuple(sorted(attendu))
