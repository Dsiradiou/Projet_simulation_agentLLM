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
# s'il prend plus d'une journée de retard. Rien de la simulation ne change : seul le moment où un
# événement est montré.
#
# Affichage adaptatif (17 déc.) : chaque événement visible (décision, déplacement, message,
# perturbation…) ouvre une fenêtre jouée à vitesse normale, de FENETRE_AVANT minutes avant lui à
# FENETRE_APRES après ; les heures hors de toute fenêtre défilent ACCELERATION fois plus vite, la
# nuit comme le jour. Avec des réveils choisis de 00:00 à 23:59, un événement nocturne se voit, et
# une matinée vide ne se regarde plus. Une journée garde sa durée totale (`duree_jour`) : la vitesse
# normale est calculée jour par jour d'après le temps que couvrent ses fenêtres.
class_name Lecteur
extends Node

signal message_pret(donnees: Dictionary)

const FENETRE_AVANT := 15.0  # minutes simulées montrées à vitesse normale avant un événement
const FENETRE_APRES := 30.0  # et après lui
const ACCELERATION := 40.0  # heures sans événement
# Plancher : une fenêtre ne défile jamais à moins de 3 h par journée affichée (un jour presque vide
# finit alors avant `duree_jour`). Un jour synchrone (déplacements à 08:00, décisions à 10:00) est
# couvert à 12 % et remplit encore toute sa durée.
const VITESSE_MIN := 180.0
const DUREE_JOUR_MIN := 4.0  # secondes réelles pour une journée affichée
const DUREE_JOUR_MAX := 60.0
const DUREE_JOUR_DEFAUT := 20.0
const REMISE_A_ZERO := ["pont.instantane", "pont.nouveau_run", "pont.rejeu"]
# Ce qui se voit dans la scène ; horloge, indicateurs, souvenirs et contrôle n'ouvrent pas de fenêtre.
const ACTIVITES := [
	"agent.decision", "agent.deplacement", "agent.message", "agent.notoriete",
	"monde.meteo", "monde.perturbation", "monde.stock",
]

var duree_jour := DUREE_JOUR_DEFAUT
var adaptatif := true  # en direct : la durée d'une journée suit le rythme du run
var immediat := false  # rejeu sans vitesse : tout est rendu sans attendre
var accelere := false  # l'horloge traverse des heures sans événement
var horloge := -1.0  # minute simulée affichée (-1 : rien reçu encore)
var limite := -1.0  # jusqu'où le flux reçu est complet
var _file: Array = []  # [minute, données], triée par minute, stable
var _activites: Array = []  # minutes des événements visibles, triées, gardées après leur rendu
var _derniere_completion := -1.0  # heure réelle (s) de la dernière fin de jour reçue
var _jour_calcule := -1  # jour dont la part couverte par les fenêtres est en cache
var _couvert := 0.0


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
	if type in ACTIVITES:
		_activites.insert(_activites.bsearch(minute, false), minute)
		_jour_calcule = -1
	var i := _file.size()
	while i > 0 and _file[i - 1][0] > minute:
		i -= 1
	_file.insert(i, [minute, d])
	if immediat:
		horloge = maxf(horloge, minute)
	_rendre()


func reinitialiser() -> void:
	_file.clear()
	_activites.clear()
	horloge = -1.0
	limite = -1.0
	accelere = false
	_derniere_completion = -1.0
	_jour_calcule = -1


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
	var reste := delta
	while reste > 0.0 and horloge < cible:  # par tronçons : fenêtre d'activité, heures vides, jour
		var fin_du_jour := horloge - fmod(horloge, 1440.0) + 1440.0
		var fin_troncon := _fin_du_troncon(horloge)  # règle aussi `accelere`
		var vitesse := _vitesse_normale(horloge) * (ACCELERATION if accelere else 1.0)
		var borne := minf(minf(fin_troncon, fin_du_jour), cible)
		var duree := (borne - horloge) / vitesse
		if duree >= reste:
			horloge += reste * vitesse
			reste = 0.0
		else:
			horloge = borne
			reste -= duree
	_oublier_le_passe()
	_rendre()


func _process(delta: float) -> void:
	avancer(delta)


func _rendre() -> void:
	while not _file.is_empty() and _file[0][0] <= horloge:
		message_pret.emit(_file.pop_front()[1])


func _fin_du_troncon(m: float) -> float:
	## Dans la fenêtre d'un événement (`accelere` faux) : sa fin ; sinon le début de la suivante.
	## Les fenêtres ont toutes la même largeur : la première dont la fin atteint `m` décide.
	var i := _activites.bsearch(m - FENETRE_APRES)
	if i >= _activites.size():
		accelere = true
		return INF
	var t: float = _activites[i]
	accelere = t - FENETRE_AVANT > m
	if accelere:
		return t - FENETRE_AVANT
	return maxf(t + FENETRE_APRES, m + 0.01)  # toujours en avant de `m` (minutes en float 64 bits)


func _vitesse_normale(m: float) -> float:
	## Minutes simulées par seconde dans une fenêtre, pour que la journée de `m` dure `duree_jour`.
	var jour := int(m / 1440.0)
	if jour != _jour_calcule:
		_couvert = _minutes_couvertes(jour * 1440.0)
		_jour_calcule = jour
	var ponderees := _couvert + (1440.0 - _couvert) / ACCELERATION
	return maxf(ponderees, VITESSE_MIN) / _duree_effective()


func _minutes_couvertes(debut: float) -> float:
	## Temps de la journée [debut, debut + 1440) couvert par au moins une fenêtre d'événement.
	var fin := debut + 1440.0
	var couvert := 0.0
	var ouverte := debut  # fenêtre fusionnée en cours : [ouverte, fermee], vide au départ
	var fermee := debut
	for i in range(_activites.bsearch(debut - FENETRE_APRES), _activites.size()):
		var t: float = _activites[i]
		if t - FENETRE_AVANT >= fin:
			break
		var a := maxf(t - FENETRE_AVANT, debut)
		var b := minf(t + FENETRE_APRES, fin)
		if a > fermee:
			couvert += fermee - ouverte
			ouverte = a
		fermee = maxf(fermee, b)
	return couvert + fermee - ouverte


func _oublier_le_passe() -> void:
	## Les fenêtres de plus d'un jour avant l'horloge ne servent plus.
	var n := _activites.bsearch(horloge - 1440.0 - FENETRE_APRES)
	if n > 256:
		_activites = _activites.slice(n)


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
