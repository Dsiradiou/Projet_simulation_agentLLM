"""Réponse imposée à un agent LLM (règle 5) : schéma JSON passé à Ollama et lecture validée.

Le schéma est transmis au paramètre `format` d'Ollama, qui contraint la génération : le modèle
ne peut écrire qu'un JSON de cette forme, avec des valeurs prises dans les catégories fermées.
La lecture revalide tout avec Pydantic, car la contrainte ne couvre pas tout (texte vide,
destinataire direct manquant si le schéma est modifié...).

Ordre des champs : la justification vient en premier. Ollama génère les champs dans l'ordre
du schéma ; le modèle écrit donc sa raison avant de choisir son sens et son action, au lieu de
justifier après coup un choix déjà fait.
"""

import json
import re
from collections.abc import Sequence

from pydantic import (
    BaseModel,
    ConfigDict,
    Field,
    ValidationError,
    field_validator,
    model_validator,
)

from sim.domaine import Action, Canal, Sens

# Actions qui font d'un agent un porteur : fermées au premier contact d'un non-innovateur (X2).
ADOPTION = (Action.ACHETER, Action.APPLIQUER)

# Mots proposés au modèle pour les catégories fermées du sens (B1). « depasse », sans accent, était
# lu « dépasse (mes attentes) » : 17 décisions « dépassé » sur 23 allaient avec appliquer,
# recommander ou acheter (mesure du 18 oct.). Le modèle choisit donc « demode », traduit ici vers
# la catégorie interne, inchangée dans le contrat d'événements.
SENS_POUR_LE_MODELE: dict[str, Sens] = {
    "efficace": Sens.EFFICACE,
    "tendance": Sens.TENDANCE,
    "banal": Sens.BANAL,
    "demode": Sens.DEPASSE,
}
MOT_DU_SENS = {sens: mot for mot, sens in SENS_POUR_LE_MODELE.items()}

# Garde-fous de longueur. La contrainte de longueur d'Ollama coupe le texte net, en plein mot :
# c'est le prompt qui demande des réponses courtes, ces plafonds ne servent qu'en dernier recours.
LONGUEUR_JUSTIFICATION = 300
LONGUEUR_MESSAGE = 280

# Réveils choisis par l'agent (mode autonome, décidé le 11 déc.) : des heures « HH:MM ».
MOTIF_HEURE = "^([01][0-9]|2[0-3]):[0-5][0-9]$"


class SortieInvalide(ValueError):
    """La réponse du modèle ne respecte pas le schéma imposé."""


class _Strict(BaseModel):
    model_config = ConfigDict(extra="forbid", frozen=True, str_strip_whitespace=True)


class MessageSortie(_Strict):
    canal: Canal
    contenu: str = Field(min_length=1, max_length=LONGUEUR_MESSAGE)
    destinataire: str | None = None

    @model_validator(mode="after")
    def _destinataire_si_direct(self) -> "MessageSortie":
        if (self.canal is Canal.DIRECT) != (self.destinataire is not None):
            raise ValueError("un destinataire est requis pour un message direct, et seulement là")
        return self


class SortieAgent(_Strict):
    justification: str = Field(min_length=1, max_length=LONGUEUR_JUSTIFICATION)
    sens: Sens

    @field_validator("sens", mode="before")
    @classmethod
    def _mot_du_modele(cls, valeur: object) -> object:
        if isinstance(valeur, str) and valeur not in SENS_POUR_LE_MODELE:
            raise ValueError(
                f"sens inconnu : {valeur} (attendu : {', '.join(SENS_POUR_LE_MODELE)})"
            )
        return SENS_POUR_LE_MODELE.get(valeur, valeur) if isinstance(valeur, str) else valeur

    action: Action
    message: MessageSortie | None = None
    # Mode autonome, réveils choisis (11 déc.) : le reste du jour, puis le lendemain et les jours
    # suivants tant que l'agent ne change pas d'avis. Absents ailleurs.
    reveils_aujourdhui: tuple[str, ...] | None = None
    reveils_demain: tuple[str, ...] | None = None

    @field_validator("reveils_aujourdhui", "reveils_demain")
    @classmethod
    def _heures(cls, valeur: tuple[str, ...] | None) -> tuple[str, ...] | None:
        for heure in valeur or ():
            if not re.fullmatch(MOTIF_HEURE, heure):
                raise ValueError(f"heure attendue au format HH:MM, pas « {heure} »")
        return valeur


def minute_du_jour(heure: str) -> int:
    """« 08:30 » -> 510."""
    h, m = heure.split(":")
    return int(h) * 60 + int(m)


def heure_lisible(minute: int) -> str:
    """510 -> « 08:30 » (minute du jour, ou minute depuis le jour 1 : le jour est ignoré)."""
    minute %= 24 * 60
    return f"{minute // 60:02d}:{minute % 60:02d}"


def schema_sortie(
    contacts: Sequence[str],
    message_possible: bool = True,
    adoption_possible: bool = True,
    reveils_max: int | None = None,
) -> dict:
    """Schéma JSON propre à un agent : un message direct ne peut viser qu'un de ses contacts.

    `message` vaut null (rien dit), une diffusion (zone ou réseaux) ou un message direct. Les
    deux formes de message sont distinctes pour que le destinataire soit imposé en direct. Quand
    l'agent a épuisé son budget de messages de la semaine, seul null est possible. Au premier
    contact d'un non-innovateur (X2), « acheter » et « appliquer » ne sont pas proposés. Avec
    `reveils_max` (mode autonome, réveils choisis), l'agent donne aussi ses réveils : de 0 à
    `reveils_max` heures pour le reste du jour, de 1 à `reveils_max` pour le lendemain.
    """
    actions = [a.value for a in Action if adoption_possible or a not in ADOPTION]
    diffusion = {
        "type": "object",
        "properties": {
            "canal": {"type": "string", "enum": [Canal.ZONE.value, Canal.RESEAUX.value]},
            "contenu": {"type": "string", "maxLength": LONGUEUR_MESSAGE},
        },
        "required": ["canal", "contenu"],
    }
    formes: list[dict] = [{"type": "null"}]
    if message_possible:
        formes.append(diffusion)
    if contacts and message_possible:
        formes.append(
            {
                "type": "object",
                "properties": {
                    "canal": {"type": "string", "enum": [Canal.DIRECT.value]},
                    "destinataire": {"type": "string", "enum": list(contacts)},
                    "contenu": {"type": "string", "maxLength": LONGUEUR_MESSAGE},
                },
                "required": ["canal", "destinataire", "contenu"],
            }
        )
    schema: dict = {
        "type": "object",
        "properties": {
            "justification": {"type": "string", "maxLength": LONGUEUR_JUSTIFICATION},
            "sens": {"type": "string", "enum": list(SENS_POUR_LE_MODELE)},
            "action": {"type": "string", "enum": actions},
            "message": {"anyOf": formes},
        },
        "required": ["justification", "sens", "action", "message"],
    }
    if reveils_max is not None:
        heure = {"type": "string", "pattern": MOTIF_HEURE}
        schema["properties"]["reveils_aujourdhui"] = {
            "type": "array", "items": heure, "minItems": 0, "maxItems": reveils_max,
        }  # fmt: skip
        schema["properties"]["reveils_demain"] = {
            "type": "array", "items": heure, "minItems": 1, "maxItems": reveils_max,
        }  # fmt: skip
        schema["required"] += ["reveils_aujourdhui", "reveils_demain"]
    return schema


def lire_sortie(
    texte: str,
    contacts: Sequence[str],
    message_possible: bool = True,
    adoption_possible: bool = True,
    reveils_max: int | None = None,
) -> SortieAgent:
    """Valide la réponse brute du modèle. Lève `SortieInvalide` avec la raison, réutilisée
    dans le prompt de relance et dans l'incident publié."""
    try:
        sortie = SortieAgent.model_validate(json.loads(texte))
    except json.JSONDecodeError as exc:
        raise SortieInvalide(f"JSON illisible : {exc.msg}") from exc
    except ValidationError as exc:
        erreurs = "; ".join(
            f"{'.'.join(map(str, e['loc'])) or 'réponse'} : {e['msg']}" for e in exc.errors()
        )
        raise SortieInvalide(erreurs) from exc
    if sortie.message and not message_possible:
        raise SortieInvalide("budget de messages épuisé : message doit valoir null")
    if sortie.action in ADOPTION and not adoption_possible:
        raise SortieInvalide("premier contact : ni acheter ni appliquer aujourd'hui")
    if sortie.message and sortie.message.destinataire not in (None, *contacts):
        raise SortieInvalide(f"destinataire inconnu : {sortie.message.destinataire}")
    if reveils_max is None:
        if sortie.reveils_aujourdhui is not None or sortie.reveils_demain is not None:
            raise SortieInvalide("réveils non demandés")
    else:
        if sortie.reveils_aujourdhui is None or sortie.reveils_demain is None:
            raise SortieInvalide("reveils_aujourdhui et reveils_demain sont requis")
        if not 1 <= len(sortie.reveils_demain) <= reveils_max:
            raise SortieInvalide(f"reveils_demain : de 1 à {reveils_max} heures")
        if len(sortie.reveils_aujourdhui) > reveils_max:
            raise SortieInvalide(f"reveils_aujourdhui : au plus {reveils_max} heures")
    return sortie
