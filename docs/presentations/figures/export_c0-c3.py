import json, sys
from replay.comparaison import courbes
from indicators.rapport import serie, sens_par_role
from indicators.calcul import SENS_PARTAGE
RUNS = {"C0": "20261217-165125-baseline-soutenance-60ag-s42", "C1": "20261217-160036-soutenance-60ag-s42",
        "C2": "20261217-225253-c2-soutenance-60ag-s42", "C3": "20261217-221827-c3-soutenance-60ag-s42"}
out = {}
cs = courbes(list(RUNS.values()))
for (k, rid), c in zip(RUNS.items(), cs):
    s = serie(rid)
    groupes = sorted({str(g) for j in s.par_jour for (n, g) in s.par_jour[j] if n == SENS_PARTAGE})
    out[k] = {"run_id": rid, "porteurs": c.porteurs, "agents": c.agents, "pic": c.pic,
              "sens_fin": c.sens_fin, "sens_fin_llm": c.sens_fin_llm, "appels": c.appels_llm,
              "duree_s": c.duree_s, "messages": c.messages,
              "par_role": sens_par_role(s, max(s.jours)),
              "convergence": [s.valeur(j, SENS_PARTAGE, None) for j in s.jours],
              "convergence_llm": [s.valeur(j, SENS_PARTAGE, "roles_llm") for j in s.jours],
              "groupes": groupes[:5]}
json.dump(out, open(sys.argv[1], "w", encoding="utf-8"), ensure_ascii=False, indent=1)
for k, v in out.items(): print(k, v["pic"], v["par_role"], v["groupes"], v["convergence_llm"][-1])
