# Calibrage des poids de la mémoire sélective

Généré le 2026-12-02 14:46 par `python -m rag.calibrage`.

Runs : `20261202-135431-dev-calibrage-s42`. 672 décisions LLM, 1962 lots (une source d'une décision), 17566 candidats ; 403 lots contiennent des doublons.

**Validation** : avec les poids du run, le reclassement retrouve le choix journalisé dans 100.0% des lots.

Poids dans l'ordre α (pertinence) / β (rétention) / γ (importance) / δ (nouveauté) / ε (proximité) / λ (redondance) ; α reste à 1. Calcul contrefactuel à un pas : l'historique de ce qui a été montré est celui du run (voir la docstring du module).

## Poids du run

| Jeu | Poids | Pertinence | Déjà vus | Redondance (agents las) | Âge des souvenirs (j) | Importance des souvenirs | Bilans parmi les souvenirs | Proximité des faits publics | Accord avec le run |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| run | 1 / 1 / 1 / 1 / 0.5 / 1 | 0.649 | 8% | 0.787 | 9.9 | 0.80 | 19% | 0.67 | 1.00 |

## Sensibilité (un poids à la fois)

| Jeu | Poids | Pertinence | Déjà vus | Redondance (agents las) | Âge des souvenirs (j) | Importance des souvenirs | Bilans parmi les souvenirs | Proximité des faits publics | Accord avec le run |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| retention = 0 | 1 / 0 / 1 / 1 / 0.5 / 1 | 0.652 | 4% | 0.776 | 11.8 | 0.76 | 19% | 0.72 | 0.74 |
| retention = 0.5 | 1 / 0.5 / 1 / 1 / 0.5 / 1 | 0.651 | 6% | 0.782 | 10.6 | 0.78 | 19% | 0.70 | 0.90 |
| retention = 2 | 1 / 2 / 1 / 1 / 0.5 / 1 | 0.647 | 11% | 0.796 | 9.3 | 0.83 | 19% | 0.64 | 0.90 |
| importance = 0 | 1 / 1 / 0 / 1 / 0.5 / 1 | 0.650 | 4% | 0.779 | 9.8 | 0.71 | 17% | 0.68 | 0.92 |
| importance = 0.5 | 1 / 1 / 0.5 / 1 / 0.5 / 1 | 0.649 | 5% | 0.782 | 9.9 | 0.75 | 18% | 0.67 | 0.95 |
| importance = 2 | 1 / 1 / 2 / 1 / 0.5 / 1 | 0.649 | 13% | 0.798 | 10.4 | 0.86 | 21% | 0.67 | 0.93 |
| nouveaute = 0 | 1 / 1 / 1 / 0 / 0.5 / 1 | 0.663 | 33% | 0.835 | 10.3 | 0.89 | 18% | 0.70 | 0.69 |
| nouveaute = 0.5 | 1 / 1 / 1 / 0.5 / 0.5 / 1 | 0.651 | 14% | 0.800 | 9.9 | 0.86 | 19% | 0.67 | 0.93 |
| nouveaute = 2 | 1 / 1 / 1 / 2 / 0.5 / 1 | 0.647 | 4% | 0.779 | 10.4 | 0.74 | 19% | 0.67 | 0.95 |
| proximite = 0 | 1 / 1 / 1 / 1 / 0 / 1 | 0.647 | 8% | 0.786 | 9.9 | 0.80 | 19% | 0.62 | 0.94 |
| proximite = 2 | 1 / 1 / 1 / 1 / 2 / 1 | 0.650 | 8% | 0.790 | 9.9 | 0.80 | 19% | 0.74 | 0.92 |
| redondance = 0 | 1 / 1 / 1 / 1 / 0.5 / 0 | 0.652 | 9% | 0.803 | 9.8 | 0.82 | 19% | 0.68 | 0.89 |
| redondance = 0.5 | 1 / 1 / 1 / 1 / 0.5 / 0.5 | 0.651 | 8% | 0.794 | 9.8 | 0.81 | 19% | 0.68 | 0.94 |
| redondance = 2 | 1 / 1 / 1 / 1 / 0.5 / 2 | 0.644 | 7% | 0.776 | 10.1 | 0.79 | 19% | 0.67 | 0.90 |

## Jeux au moins aussi bons que le run sur la rotation et la lassitude

Front de Pareto (pertinence ↑, déjà vus ↓, redondance des agents las ↓), restreint aux jeux qui ne font pas pire que les poids du run sur les deux dernières mesures. Les 15 plus pertinents :

| Jeu | Poids | Pertinence | Déjà vus | Redondance (agents las) | Âge des souvenirs (j) | Importance des souvenirs | Bilans parmi les souvenirs | Proximité des faits publics | Accord avec le run |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| #18 | 1 / 0 / 0 / 0.5 / 0 / 0.5 | 0.664 | 4% | 0.778 | 12.1 | 0.64 | 11% | 0.64 | 0.62 |
| #34 | 1 / 0 / 0 / 1 / 0 / 0.5 | 0.664 | 4% | 0.778 | 12.1 | 0.64 | 11% | 0.64 | 0.62 |
| #50 | 1 / 0 / 0 / 2 / 0 / 0.5 | 0.664 | 4% | 0.778 | 12.1 | 0.64 | 11% | 0.64 | 0.62 |
| #19 | 1 / 0 / 0 / 0.5 / 0 / 1 | 0.660 | 4% | 0.768 | 12.5 | 0.63 | 12% | 0.63 | 0.64 |
| #35 | 1 / 0 / 0 / 1 / 0 / 1 | 0.660 | 4% | 0.768 | 12.5 | 0.63 | 12% | 0.63 | 0.64 |
| #51 | 1 / 0 / 0 / 2 / 0 / 1 | 0.660 | 4% | 0.768 | 12.5 | 0.63 | 12% | 0.63 | 0.64 |
| #32 | 1 / 0 / 0 / 0.5 / 2 / 2 | 0.650 | 6% | 0.763 | 13.2 | 0.63 | 13% | 0.76 | 0.59 |
| #28 | 1 / 0 / 0 / 0.5 / 1 / 2 | 0.649 | 4% | 0.760 | 13.2 | 0.63 | 13% | 0.74 | 0.59 |
| #24 | 1 / 0 / 0 / 0.5 / 0.5 / 2 | 0.649 | 4% | 0.757 | 13.2 | 0.63 | 13% | 0.72 | 0.59 |
| #20 | 1 / 0 / 0 / 0.5 / 0 / 2 | 0.649 | 4% | 0.752 | 13.2 | 0.63 | 13% | 0.62 | 0.57 |
| #36 | 1 / 0 / 0 / 1 / 0 / 2 | 0.649 | 4% | 0.752 | 13.2 | 0.63 | 13% | 0.62 | 0.57 |
| #52 | 1 / 0 / 0 / 2 / 0 / 2 | 0.649 | 4% | 0.752 | 13.2 | 0.63 | 13% | 0.62 | 0.57 |
