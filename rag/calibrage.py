"""Calibrage des poids du score de la mémoire sélective, hors ligne (décidé le 2 déc.).

Un run lancé avec `rag.memoire.journal: true` (`configs/dev-calibrage.yaml`) écrit tous les
candidats notés de chaque décision LLM, avec les termes de leur score, dans
`runs/<run_id>/candidats.parquet`. Ce module les reclasse sous une grille de poids, **sans aucun
appel de modèle**, et mesure ce que chaque jeu de poids aurait mis dans le prompt :

- pertinence moyenne des éléments choisis (ressemblance à la situation du jour) ;
- part d'éléments déjà vus dans les 7 derniers jours (rotation : le défaut du 18 oct. était de
  montrer toujours la fiche produit) ;
- redondance des éléments montrés aux agents las (L ≥ 0,3) : ce que la lassitude doit écarter ;
- âge moyen et importance moyenne des souvenirs choisis ; part des bilans de semaine ;
- proximité moyenne des faits publics choisis ;
- accord avec le choix des poids du run (indice de Jaccard moyen par lot).

Validation : avec les poids du run, le reclassement doit retrouver le choix journalisé.

Limite, à dire avec les résultats : le calcul est contrefactuel **à un pas**. L'historique de ce
qui a été montré (nouveauté, redondance, rappel des souvenirs) est celui du run ; d'autres poids
l'auraient changé au fil des jours. Les écarts mesurés sont donc ceux du premier jour où les
poids changeraient, pas ceux d'un run entier. Le run de contrôle avec les poids retenus le dit.

Usage :
    python -m rag.calibrage <run_id> [<run_id> ...] [--grille 0 0.5 1 2]
Écrit un résumé Markdown dans docs/mesures/ et la grille complète en CSV à côté.
"""

import argparse
import csv
import itertools
import json
import sys
from dataclasses import dataclass
from datetime import datetime
from pathlib import Path

import numpy as np
import pyarrow.parquet as pq

from sim.config import Config
from sim.run import FICHIER_CANDIDATS, RUNS_DIR

OUT_DIR = Path("docs/mesures")
# Ordre des termes, et donc des poids. α (pertinence) reste à 1 : seuls les rapports entre poids
# changent l'ordre des candidats (et l'accès A multiplie tout le score, sans effet sur l'ordre).
TERMES = ("pertinence", "retention", "importance", "nouveaute", "proximite", "redondance")
GRILLE = (0.0, 0.5, 1.0, 2.0)
SEUIL_LAS = 0.3  # lassitude à partir de laquelle la redondance doit peser (premier niveau)


@dataclass
class Lots:
    """Candidats rangés par lot (une source d'une décision), complétés jusqu'à `n` places."""

    termes: np.ndarray  # [lots, n, 6] : le dernier terme vaut −L·redondance
    valide: np.ndarray  # [lots, n] : place occupée
    quota: np.ndarray  # [lots]
    choisi: np.ndarray  # [lots, n] : choix journalisé (poids du run)
    pertinence: np.ndarray  # [lots, n]
    deja_vu: np.ndarray
    redondance: np.ndarray
    las: np.ndarray  # [lots] : lassitude ≥ SEUIL_LAS
    age: np.ndarray  # [lots, n] : jours entre l'élément et la décision
    importance: np.ndarray
    proximite: np.ndarray
    bilan: np.ndarray  # [lots, n] : bilan de semaine
    pool: np.ndarray  # [lots] : 0 passages, 1 souvenirs, 2 collectif
    doublons: list[list[tuple[int, int]]]  # par lot : paires de places qui se doublent
    decisions: int
    runs: list[str]


POOLS = ("passages", "souvenirs", "collectif")


def charger(run_ids: list[str], runs_dir: Path = RUNS_DIR) -> tuple[Lots, list[Config]]:
    lignes: list[dict] = []
    configs = []
    for run_id in run_ids:
        chemin = runs_dir / run_id / FICHIER_CANDIDATS
        if not chemin.exists():
            raise FileNotFoundError(
                f"{chemin} absent : lancer le run avec rag.memoire.journal: true "
                "(configs/dev-calibrage.yaml)"
            )
        manifeste = json.loads((runs_dir / run_id / "manifest.json").read_text(encoding="utf-8"))
        configs.append(Config.model_validate(manifeste["config"]))
        lignes += [{**ligne, "run": run_id} for ligne in pq.read_table(chemin).to_pylist()]
    return ranger(lignes, run_ids), configs


def ranger(lignes: list[dict], runs: list[str] | None = None) -> Lots:
    """Range les lignes du journal par lot. Dans un lot, l'ordre de départ (jour de l'élément
    décroissant, puis source) est celui qui départage les égalités dans `selection.choisir` :
    un tri stable sur le score seul retrouve donc le même ordre."""
    par_lot: dict[tuple, list[dict]] = {}
    for ligne in lignes:
        cle = (ligne.get("run", ""), ligne["jour"], ligne["agent_id"], ligne["pool"])
        par_lot.setdefault(cle, []).append(ligne)
    cles = sorted(par_lot)
    n = max(len(v) for v in par_lot.values())
    p = len(cles)
    lots = Lots(
        termes=np.zeros((p, n, len(TERMES))),
        valide=np.zeros((p, n), bool),
        quota=np.zeros(p, int),
        choisi=np.zeros((p, n), bool),
        pertinence=np.zeros((p, n)),
        deja_vu=np.zeros((p, n), bool),
        redondance=np.zeros((p, n)),
        las=np.zeros(p, bool),
        age=np.zeros((p, n)),
        importance=np.zeros((p, n)),
        proximite=np.zeros((p, n)),
        bilan=np.zeros((p, n), bool),
        pool=np.zeros(p, int),
        doublons=[],
        decisions=len({c[:3] for c in cles}),
        runs=runs or sorted({c[0] for c in cles}),
    )
    for i, cle in enumerate(cles):
        lot = sorted(par_lot[cle], key=lambda x: (-x["element_jour"], x["element"]))
        place = {ligne["element"]: j for j, ligne in enumerate(lot)}
        lots.quota[i] = lot[0]["quota"]
        lots.pool[i] = POOLS.index(lot[0]["pool"])
        lots.las[i] = lot[0]["lassitude"] >= SEUIL_LAS
        paires = set()
        for j, ligne in enumerate(lot):
            lots.termes[i, j] = [
                ligne["pertinence"],
                ligne["retention"],
                ligne["importance"],
                ligne["nouveaute"],
                ligne["proximite"],
                -ligne["lassitude"] * ligne["redondance"],
            ]
            lots.valide[i, j] = True
            lots.choisi[i, j] = ligne["choisi"]
            lots.pertinence[i, j] = ligne["pertinence"]
            lots.deja_vu[i, j] = ligne["nouveaute"] < 1
            lots.redondance[i, j] = ligne["redondance"]
            lots.age[i, j] = ligne["jour"] - ligne["element_jour"]
            lots.importance[i, j] = ligne["importance"]
            lots.proximite[i, j] = ligne["proximite"]
            lots.bilan[i, j] = ligne["element"].startswith("bilan:")
            for autre in ligne["doublons"]:
                if autre in place:
                    paires.add(tuple(sorted((j, place[autre]))))
        lots.doublons.append(sorted(paires))
    return lots


def vecteur(poids) -> np.ndarray:
    return np.array([getattr(poids, t) for t in TERMES])


def selection(lots: Lots, poids: np.ndarray) -> np.ndarray:
    """Ce que chaque jeu de poids aurait choisi : [jeux, lots, n] booléen. Même règle que
    `selection.choisir` : les mieux notés jusqu'au quota, en sautant un candidat qui double un
    élément déjà choisi."""
    poids = np.atleast_2d(poids)
    scores = np.einsum("pnt,gt->gpn", lots.termes, poids)
    scores = np.where(lots.valide[None], scores, -np.inf)
    ordre = np.argsort(-scores, axis=2, kind="stable")
    rang = np.argsort(ordre, axis=2, kind="stable")
    choix = (rang < lots.quota[None, :, None]) & lots.valide[None]
    for i, paires in enumerate(lots.doublons):
        if not paires:
            continue
        exclus = {(a, b) for a, b in paires} | {(b, a) for a, b in paires}
        for g in range(poids.shape[0]):
            retenus: list[int] = []
            for j in ordre[g, i]:
                if len(retenus) == lots.quota[i] or not lots.valide[i, j]:
                    break
                if all((j, r) not in exclus for r in retenus):
                    retenus.append(int(j))
            choix[g, i] = False
            choix[g, i, retenus] = True
    return choix


def _moyenne(valeurs: np.ndarray, masque: np.ndarray) -> np.ndarray:
    """Moyenne de `valeurs` [lots, n] sur `masque` [jeux, lots, n], pour chaque jeu."""
    total = masque.sum(axis=(1, 2))
    somme = (masque * valeurs[None]).sum(axis=(1, 2))
    return np.divide(somme, total, out=np.full(total.shape, np.nan), where=total > 0)


def mesures(lots: Lots, choix: np.ndarray, reference: np.ndarray) -> dict[str, np.ndarray]:
    """Les mesures de chaque jeu de poids ; `reference` [lots, n] : le choix des poids du run."""
    souvenirs = (lots.pool == 1)[None, :, None]
    collectif = (lots.pool == 2)[None, :, None]
    las = lots.las[None, :, None]
    inter = (choix & reference[None]).sum(axis=2)
    union = (choix | reference[None]).sum(axis=2)
    jaccard = np.divide(inter, union, out=np.ones(inter.shape), where=union > 0)
    return {
        "pertinence": _moyenne(lots.pertinence, choix),
        "deja_vus": _moyenne(lots.deja_vu.astype(float), choix),
        "redondance_las": _moyenne(lots.redondance, choix & las),
        "age_souvenirs": _moyenne(lots.age, choix & souvenirs),
        "importance_souvenirs": _moyenne(lots.importance, choix & souvenirs),
        "bilans": _moyenne(lots.bilan.astype(float), choix & souvenirs),
        "proximite_collectif": _moyenne(lots.proximite, choix & collectif),
        "accord": jaccard.mean(axis=1),
    }


def grille(valeurs: tuple[float, ...] = GRILLE) -> np.ndarray:
    """Tous les jeux de poids, α fixé à 1 : [jeux, 6]."""
    autres = itertools.product(valeurs, repeat=len(TERMES) - 1)
    return np.array([(1.0, *a) for a in autres])


COLONNES = (
    ("pertinence", "Pertinence", "{:.3f}"),
    ("deja_vus", "Déjà vus", "{:.0%}"),
    ("redondance_las", "Redondance (agents las)", "{:.3f}"),
    ("age_souvenirs", "Âge des souvenirs (j)", "{:.1f}"),
    ("importance_souvenirs", "Importance des souvenirs", "{:.2f}"),
    ("bilans", "Bilans parmi les souvenirs", "{:.0%}"),
    ("proximite_collectif", "Proximité des faits publics", "{:.2f}"),
    ("accord", "Accord avec le run", "{:.2f}"),
)


def _ligne(nom: str, poids: np.ndarray, m: dict[str, np.ndarray], g: int) -> str:
    valeurs = []
    for cle, _, fmt in COLONNES:
        v = m[cle][g]
        valeurs.append("—" if np.isnan(v) else fmt.format(v))
    jeu = " / ".join(f"{x:g}" for x in poids[g])
    return f"| {nom} | {jeu} | " + " | ".join(valeurs) + " |"


def pareto(m: dict[str, np.ndarray], depart: int) -> list[int]:
    """Jeux qui font au moins aussi bien que les poids du run sur la rotation (déjà vus) et la
    lassitude (redondance des agents las), classés par pertinence décroissante, sans ceux qu'un
    autre jeu domine sur ces trois mesures."""
    pert, vus, red = m["pertinence"], m["deja_vus"], np.nan_to_num(m["redondance_las"])
    admis = [g for g in range(len(pert)) if vus[g] <= vus[depart] and red[g] <= red[depart]]
    front = [
        g
        for g in admis
        if not any(
            pert[h] >= pert[g]
            and vus[h] <= vus[g]
            and red[h] <= red[g]
            and (pert[h], vus[h], red[h]) != (pert[g], vus[g], red[g])
            for h in admis
        )
    ]
    return sorted(front, key=lambda g: (-pert[g], vus[g], red[g]))


def rapport(lots: Lots, depart_poids: np.ndarray, valeurs: tuple[float, ...]) -> tuple[str, list]:
    jeux = np.vstack([depart_poids, grille(valeurs)])
    choix = selection(lots, jeux)
    m = mesures(lots, choix, choix[0])
    retrouve = (choix[0] == lots.choisi).all(axis=1).mean()
    lignes = [
        "# Calibrage des poids de la mémoire sélective",
        "",
        f"Généré le {datetime.now():%Y-%m-%d %H:%M} par `python -m rag.calibrage`.",
        "",
        f"Runs : {', '.join(f'`{r}`' for r in lots.runs)}. {lots.decisions} décisions LLM, "
        f"{len(lots.quota)} lots (une source d'une décision), {int(lots.valide.sum())} candidats ; "
        f"{sum(bool(d) for d in lots.doublons)} lots contiennent des doublons.",
        "",
        f"**Validation** : avec les poids du run, le reclassement retrouve le choix journalisé "
        f"dans {retrouve:.1%} des lots.",
        "",
        "Poids dans l'ordre α (pertinence) / β (rétention) / γ (importance) / δ (nouveauté) / "
        "ε (proximité) / λ (redondance) ; α reste à 1. Calcul contrefactuel à un pas : "
        "l'historique de ce qui a été montré est celui du run (voir la docstring du module).",
        "",
    ]
    entete = "| Jeu | Poids | " + " | ".join(t for _, t, _ in COLONNES) + " |"
    separateur = "| --- | --- |" + " --- |" * len(COLONNES)
    lignes += ["## Poids du run", "", entete, separateur, _ligne("run", jeux, m, 0), ""]

    # Sensibilité : un poids à la fois, les autres à leur valeur du run.
    lignes += ["## Sensibilité (un poids à la fois)", "", entete, separateur]
    sens_jeux = []
    for t in range(1, len(TERMES)):
        for v in (0.0, 0.5, 2.0):
            w = depart_poids.copy()
            w[t] = v
            if not np.allclose(w, depart_poids):
                sens_jeux.append((f"{TERMES[t]} = {v:g}", w))
    s_choix = selection(lots, np.array([w for _, w in sens_jeux]))
    s_m = mesures(lots, s_choix, choix[0])
    s_poids = np.array([w for _, w in sens_jeux])
    lignes += [_ligne(nom, s_poids, s_m, g) for g, (nom, _) in enumerate(sens_jeux)]

    front = pareto(m, 0)
    lignes += [
        "",
        "## Jeux au moins aussi bons que le run sur la rotation et la lassitude",
        "",
        "Front de Pareto (pertinence ↑, déjà vus ↓, redondance des agents las ↓), restreint aux "
        "jeux qui ne font pas pire que les poids du run sur les deux dernières mesures. "
        "Les 15 plus pertinents :",
        "",
        entete,
        separateur,
    ]
    lignes += [_ligne(f"#{g}", jeux, m, g) for g in front[:15]]
    tableau = [
        {
            **{f"poids_{t}": jeux[g][i] for i, t in enumerate(TERMES)},
            **{cle: m[cle][g] for cle, _, _ in COLONNES},
        }
        for g in range(len(jeux))
    ]
    return "\n".join(lignes) + "\n", tableau


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("runs", nargs="+")
    parser.add_argument("--grille", nargs="+", type=float, default=list(GRILLE))
    args = parser.parse_args()
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    lots, configs = charger(args.runs)
    poids = {tuple(vecteur(c.rag.memoire.poids)) for c in configs}
    if len(poids) > 1:
        raise SystemExit("les runs n'ont pas les mêmes poids : les calibrer séparément")
    texte, tableau = rapport(lots, vecteur(configs[0].rag.memoire.poids), tuple(args.grille))
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    horodatage = f"{datetime.now():%Y-%m-%d_%H%M}"
    chemin = OUT_DIR / f"calibrage-memoire_{horodatage}.md"
    chemin.write_text(texte, encoding="utf-8")
    with (OUT_DIR / f"calibrage-memoire_{horodatage}.csv").open("w", newline="") as f:
        ecrivain = csv.DictWriter(f, fieldnames=list(tableau[0]))
        ecrivain.writeheader()
        ecrivain.writerows(tableau)
    print(texte)
    print(f"Écrit dans {chemin}")


if __name__ == "__main__":
    main()
