# Figures C0, C1, C2, C3 (runs de soutenance, 60 agents, 90 jours, graine 42)

| Fichier | Contenu |
| --- | --- |
| `adoption_c0-c3.png` | porteurs jour par jour, les quatre conditions |
| `convergence-roles-llm_c0-c3.png` | convergence du sens (1 − H / log 4), rôles tenus par un LLM |
| `sens-par-role-j90_c0-c3.png` | sens au dernier jour, par rôle et par condition |
| `donnees_c0-c3.json` | données tracées, extraites de l'historique Parquet (sans LLM) |

Régénérer :

```
python -m pip install matplotlib   # dans un environnement à part : pas une dépendance du projet
PYTHONPATH=. .venv\Scripts\python docs/presentations/figures/export_c0-c3.py docs/presentations/figures/donnees_c0-c3.json
<python avec matplotlib> docs/presentations/figures/courbes_c0-c3.py docs/presentations/figures/donnees_c0-c3.json docs/presentations/figures
```
