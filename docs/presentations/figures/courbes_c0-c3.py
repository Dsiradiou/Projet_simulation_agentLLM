import json, sys
import matplotlib; matplotlib.use("Agg")
import matplotlib.pyplot as plt, matplotlib.ticker
D = json.load(open(sys.argv[1], encoding="utf-8")); OUT = sys.argv[2]
INK, MUTED, GRID = "#1f2328", "#6b7280", "#e5e7eb"
COUL = {"C0": "#9aa0a6", "C1": "#e8762c", "C2": "#2a5bd7", "C3": "#0f9d8a"}
NOM = {"C0": "C0 règles", "C1": "C1 mixte (1.7b/4b/8b)", "C2": "C2 tout 8b", "C3": "C3 tout 1.7b"}
SENS = {"efficace": "#2e9e5b", "tendance": "#e8558e", "banal": "#f39c34", "depasse": "#7c5cc4"}
plt.rcParams.update({"font.family": "Segoe UI", "font.size": 13, "text.color": INK, "axes.labelcolor": MUTED,
                     "xtick.color": MUTED, "ytick.color": MUTED, "axes.edgecolor": GRID})
def base(ax):
    for s in ("top", "right", "left"): ax.spines[s].set_visible(False)
    ax.grid(axis="y", color=GRID, lw=1); ax.set_axisbelow(True); ax.tick_params(length=0)
def titre(fig, t, st):
    fig.text(0.045, 0.94, t, fontsize=20, weight="semibold", color=INK)
    fig.text(0.045, 0.895, st, fontsize=13, color=MUTED)
def source(fig, t): fig.text(0.045, 0.03, t, fontsize=10, color=MUTED)
SRC = "Runs de soutenance, 60 agents, 90 jours, graine 42, même monde (E1) · replay.comparaison et indicators.rapport · une graine par condition"

def courbes(cle, fichier, t, st, ylabel, ylim, fmt, ann_pic, note=None):
    fig, ax = plt.subplots(figsize=(12, 6.75), dpi=160); fig.subplots_adjust(left=0.07, right=0.78, top=0.84, bottom=0.12)
    base(ax)
    for j, lab in ((21, "J21 promo concurrente"), (45, "J45 article concurrent")):
        ax.axvline(j, color=MUTED, lw=1, ls=(0, (3, 3))); ax.text(j + 0.6, ylim[1] * 0.98, lab, fontsize=10, color=MUTED, va="top")
    fins = []
    for k in ("C0", "C1", "C2", "C3"):
        y = D[k][cle]; x = list(range(1, len(y) + 1)); xs = [a for a, b in zip(x, y) if b is not None]; ys = [b for b in y if b is not None]
        ax.plot(xs, ys, color=COUL[k], lw=2.4 if k != "C0" else 2, zorder=3)
        fins.append([ys[-1], k])
        if ann_pic:
            i = ys.index(max(ys)); ax.plot(xs[i], ys[i], "o", ms=8, color=COUL[k], mec="white", mew=2, zorder=4)
            ax.annotate(f"pic {ys[i]} (J{xs[i]})", (xs[i], ys[i]), xytext=(0, -24 if k == "C1" else 10), textcoords="offset points", ha="center", fontsize=11, color=INK)
    fins.sort(); ecart = (ylim[1] - ylim[0]) * 0.055
    for i in range(1, len(fins)):
        if fins[i][0] - fins[i - 1][0] < ecart: fins[i][0] = fins[i - 1][0] + ecart
    for (yv, k) in fins:
        ax.text(len(D[k][cle]) + 1.5, yv, f"{NOM[k]} : {fmt(D[k][cle][-1])}", color=INK, fontsize=12, va="center")
        ax.plot([len(D[k][cle]) + 0.3, len(D[k][cle]) + 1.2], [yv, yv], color=COUL[k], lw=3, clip_on=False)
    ax.set_xlim(1, 90); ax.set_ylim(*ylim); ax.set_xticks([1, 15, 30, 45, 60, 75, 90]); ax.set_xticklabels([f"J{d}" for d in (1, 15, 30, 45, 60, 75, 90)])
    ax.yaxis.set_major_formatter(matplotlib.ticker.FuncFormatter(lambda v, _: fmt(v) if isinstance(v, float) and cle != "porteurs" else f"{v:.0f}"))
    if note: ax.annotate(note[2], (note[0], note[1]), xytext=(14, -38), textcoords="offset points", fontsize=10.5, color=INK, va="top", bbox=dict(fc="white", ec="none", pad=2))
    ax.set_ylabel(ylabel); titre(fig, t, st); source(fig, SRC); fig.savefig(f"{OUT}/{fichier}"); plt.close(fig)

courbes("porteurs", "adoption_c0-c3.png",
        "Avec le seul 8b (C2), la mode ne décolle pas ; avec le seul 1.7b (C3), elle monte le plus haut",
        "Porteurs du produit chaque jour, sur 60 agents ; seul le modèle change entre C1, C2 et C3", "porteurs", (0, 60), str, True)
courbes("convergence_llm", "convergence-roles-llm_c0-c3.png",
        "C2 converge vers « tendance » et « banal » ; C1 et C3 restent partagés",
        "Convergence du sens, rôles tenus par un LLM : 1 = un seul sens, 0 = les quatre sens à parts égales", "convergence 1 − H / log 4", (0, 1), lambda v: f"{v:.2f}".replace(".", ","), False,
        note=(11, 1.0, "J11 : seuls quelques agents\nont déjà un avis"))

# Sens par rôle au dernier jour
ROLES = [("baigneur_occasionnel", "baigneur occasionnel"), ("sceptique", "sceptique"), ("habitue_soin", "habitué du soin"),
         ("createur_contenu", "créateur de contenu"), ("journaliste", "journaliste"), ("pharmacien", "pharmacien"),
         ("fidele_autre_marque", "fidèle autre marque*"), ("vendeur", "vendeur*")]
RUNS = ("C0", "C1", "C2", "C3")
fig, ax = plt.subplots(figsize=(12, 6.75), dpi=160); fig.subplots_adjust(left=0.2, right=0.97, top=0.80, bottom=0.1)
for s in ("top", "right", "left", "bottom"): ax.spines[s].set_visible(False)
ax.tick_params(length=0); ax.set_xticks([])
y, ticks, labels, h = 0, [], [], 0.8
for r, nom in ROLES:
    for k in RUNS:
        rep = D[k]["par_role"].get(r, {}); x = 0
        for s, c in SENS.items():
            n = rep.get(s, 0)
            if n:
                ax.barh(y, n, left=x, height=0.88, color=c, edgecolor="white", linewidth=2)
                if n >= 1: ax.text(x + n / 2, y, str(n), ha="center", va="center", fontsize=9, color="white" if s in ("depasse", "efficace") else INK)
                x += n
        ax.text(-0.3, y, k, ha="right", va="center", fontsize=9.5, color=MUTED)
        y -= 1
    ticks.append(y + 2.5); labels.append(nom); y -= 0.8
ax.set_yticks(ticks); ax.set_yticklabels(labels, fontsize=12, color=INK); ax.tick_params(axis="y", pad=28)
ax.set_xlim(-1.6, 17.5); ax.set_ylim(y + 0.4, 0.7)
for i, (s, c) in enumerate(SENS.items()):
    fig.patches.append(matplotlib.patches.FancyBboxPatch((0.2 + i * 0.13, 0.835), 0.014, 0.024, boxstyle="round,pad=0,rounding_size=0.003", transform=fig.transFigure, color=c))
    fig.text(0.2 + i * 0.13 + 0.02, 0.847, "dépassé" if s == "depasse" else s, va="center", fontsize=12)
titre(fig, "À J90, C3 juge le produit « efficace » ; C2 ne dit que « tendance » ou « banal »",
      "Sens donné au produit à J90, en nombre d'agents, par rôle ; barres C0, C1, C2, C3 · * rôles à règles dans tous les runs")

source(fig, SRC + " · responsable de marque (1 agent) non affiché")
fig.savefig(f"{OUT}/sens-par-role-j90_c0-c3.png"); plt.close(fig)
print("ok")
