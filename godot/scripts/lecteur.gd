# Horloge d'affichage (8 déc.) : la scène montre chaque journée à ses heures simulées.
#
# L'orchestrateur publie une journée quand il a fini de la calculer (en modes asynchrone et
# autonome, ses décisions arrivent d'un bloc à la fin du jour), et le rejeu la livre d'un bloc.
# Appliqués dès réception, ses événements faisaient bouger tout le monde en même temps après une
# longue immobilité. Le lecteur les garde, triés par heure simulée (`sim_time_occurred`, ordre
# d'arrivée gardé à heure égale), et les rend quand son horloge atteint leur heure.
#
# L'horloge ne dépasse jamais ce qui est sûrement complet : la dernière fin de jour reçue (ou le
# début du jour suivant). En direct, la scène a donc environ une journée de retard sur le calcul ;
# la durée d'une journée affichée suit le rythme auquel le run les termine, et le lecteur rattrape
# s'il prend plus d'une journée de retard. La nuit passe vite. Rien de la simulation ne change :
# seul le moment où un événement est montré.
class_name Lecteur
extends Node

signal message_pret(donnees: Dictionary)

const DEBUT_JOURNEE := 7 * 60  # heures montrées à vitesse normale ; la nuit est accélérée
const FIN_JOURNEE := 22 * 60
const ACCELERATION_NUIT := 40.0
const DUREE_JOUR_MIN := 4.0  # secondes réelles pour les heures de jour d'une journée
const DUREE_JOUR_MAX := 60.0
const DUREE_JOUR_DEFAUT := 20.0
const REMISE_A_ZERO := ["pont.instantane", "pont.nouveau_run", "pont.rejeu"]

var duree_jour := DUREE_JOUR_DEFAUT
var adaptatif := true  # en direct : la durée d'une journée suit le rythme du run
var immediat := false  # rejeu sans vitesse : tout est rendu sans attendre
var horloge := -1.0  # minute simulée affichée (-1 : rien reçu encore)
var limite := -1.0  # jusqu'où le flux reçu est complet
var _file: Array = []  # [minute, données], triée par minute, stable
var _derniere_completion := -1.0  # heure réelle (s) de la dernière fin de jour reçue


func regler_direct() -> void:
	adaptatif = true
	immediat = false
	duree_jour = DUREE_JOUR_DEFAUT


func regler_rejeu(vitesse: float) -> void:
	## `vitesse` : jours simulés par seconde ; le pont livre une journée à ce rythme.
	adaptatif = false
	immediat = vitesse <= 0.0
	if not immediat:
		duree_jour = 0.9 / vitesse


func recevoir(d: Dictionary) -> void:
	var type: String = d.get("type", "")
	if type in REMISE_A_ZERO:
		reinitialiser()
		message_pret.emit(d)
		return
	if type == "pont.erreur":
		message_pret.emit(d)
		return
	var minute: float
	if d.has("sim_time_occurred") and d["sim_time_occurred"] != null:
		minute = float(d["sim_time_occurred"])
	else:  # sans heure : à la suite de ce qui attend
		minute = _file[-1][0] if not _file.is_empty() else maxf(horloge, 0.0)
	if type == "pont.fin_rejeu":
		limite = INF
	elif type == "horloge.fin_jour" or type == "horloge.pas":
		if type == "horloge.fin_jour" and minute > limite:
			_noter_completion()
		limite = maxf(limite, minute)
	if horloge < 0.0:  # le début du flux se montre tout de suite
		horloge = minute
		limite = maxf(limite, minute)
	var i := _file.size()
	while i > 0 and _file[i - 1][0] > minute:
		i -= 1
	_file.insert(i, [minute, d])
	if immediat:
		horloge = maxf(horloge, minute)
	_rendre()


func reinitialiser() -> void:
	_file.clear()
	horloge = -1.0
	limite = -1.0
	_derniere_completion = -1.0


func en_attente() -> int:
	return _file.size()


func heure() -> String:
	## Heure simulée affichée (« 14:20 »), vide avant le premier événement.
	if horloge < 0.0:
		return ""
	var m := int(minf(horloge, limite if limite < INF else horloge)) % 1440
	return "%02d:%02d" % [m / 60, m % 60]


func avancer(delta: float) -> void:
	## Avance l'horloge de `delta` secondes réelles, puis rend ce qui est arrivé à son heure.
	if horloge < 0.0 or (_file.is_empty() and limite == INF):
		return
	var cible := limite if limite < INF else float(_file[-1][0])
	var base := (FIN_JOURNEE - DEBUT_JOURNEE) / _duree_effective()  # minutes simulées par seconde
	var reste := delta
	while reste > 0.0 and horloge < cible:  # par tronçons : jour, nuit accélérée
		var debut_du_jour := horloge - fmod(horloge, 1440.0)
		var instant := horloge - debut_du_jour
		var vitesse := base
		var borne := debut_du_jour + FIN_JOURNEE
		if instant < DEBUT_JOURNEE:
			vitesse *= ACCELERATION_NUIT
			borne = debut_du_jour + DEBUT_JOURNEE
		elif instant >= FIN_JOURNEE:
			vitesse *= ACCELERATION_NUIT
			borne = debut_du_jour + 1440.0 + DEBUT_JOURNEE
		borne = minf(borne, cible)
		var duree := (borne - horloge) / vitesse
		if duree >= reste:
			horloge += reste * vitesse
			reste = 0.0
		else:
			horloge = borne
			reste -= duree
	_rendre()


func _process(delta: float) -> void:
	avancer(delta)


func _rendre() -> void:
	while not _file.is_empty() and _file[0][0] <= horloge:
		message_pret.emit(_file.pop_front()[1])


func _duree_effective() -> float:
	## Plus d'une journée de retard sur ce qui est reçu : on rattrape en raccourcissant les jours.
	var retard := (limite - horloge) / 1440.0 if limite < INF else 0.0
	return duree_jour / retard if retard > 1.5 else duree_jour


func _noter_completion() -> void:
	## En direct, une journée affichée dure à peu près le temps que le run met à la calculer.
	var maintenant := Time.get_ticks_msec() / 1000.0
	if adaptatif and _derniere_completion >= 0.0:
		var intervalle := (maintenant - _derniere_completion) * 0.9
		duree_jour = clampf(lerpf(duree_jour, intervalle, 0.5), DUREE_JOUR_MIN, DUREE_JOUR_MAX)
	_derniere_completion = maintenant
