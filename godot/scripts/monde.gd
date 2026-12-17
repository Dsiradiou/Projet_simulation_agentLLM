# Scène principale (étape 10) : la station balnéaire animée par le flux du pont.
#
# Le même code sert le direct et le rejeu : il ne fait qu'appliquer les messages reçus (D1).
# Un clic sur un habitant ouvre sa fiche (D2) ; le panneau du bas injecte une perturbation ou
# pilote le run (D3). Le décor suit le plan du run (`monde.plan`, nombre de zones de chaque type),
# et l'interface de paramétrage (« Nouvelle simulation », ouverte au démarrage si aucun run ne
# tourne) lance un run à travers le pont (étape 15 bis).
#
# Observation (1er déc., spécifications visuelles, `docs/visuel/`) : trois modes de vue (globale,
# suivi d'un agent, interactions), visite des quartiers, vue réseau ; les habitants marchent par les
# rues (`rues.gd`), leurs trajets, destinations, parcours passés, messages et regroupements sont
# dessinés sur une couche à part (`traces.gd`) ; mini-carte, légende et réglages d'affichage dans
# l'interface. Rien de tout cela ne change la simulation : la scène dessine ce qu'elle reçoit.
#
# Options (après `--`) : --pont http://127.0.0.1:8000  --rejeu <run_id>  --vitesse 2
#   --parametrage (ouvre l'interface de paramétrage dès le démarrage)  --pilotage (pilotage déplié)
#   --vue global|suivi|interactions  --plan-proche (caméra rapprochée au démarrage)
#   et, pour les vérifications automatiques : --capture fichier.png --apres 8 --inspecter <agent_id>
extends Node3D

const NOMS_METEO := {"ensoleille": "ensoleillé", "nuageux": "nuageux", "pluie": "pluie", "canicule": "canicule"}

var decor: Decor
var traces: Traces
var rues := Rues.new()
var pont: Pont
var lecteur: Lecteur
var ui: Interface
var menu: Parametrage
var habitants := {}  # agent_id -> Habitant
var _places := {}  # zone -> Array de [position, agent_id ou ""]
var _place_de := {}  # agent_id -> [zone, indice]
var _jour := 0
var _meteo := "—"
var _orage_du_jour := false  # un orage injecté aujourd'hui : la pluie du jour en vient
var _mode := "en direct"
var _messages_jour := 0
var _incidents := 0
var _mesures := {}  # dernières valeurs globales du service des indicateurs (étape 14)
var _selection: Habitant
var _fiche_serveur := {}  # dernière fiche reçue du pont pour l'agent sélectionné
var _capture := ""
var _apres := 8.0
var _inspecter := ""
var _menu_au_demarrage := true  # ouvert au premier instantané si aucun run ne tourne
var _suivi_lancement: Timer
var _etat_lancement := ""
var vue := "global"  # global, suivi, interactions (spécifications visuelles §6)
var _duree_jours := 0  # durée du run, quand le pont la donne
var _conditions := ""
var _periode := 3  # jours d'historique montrés (0 : tous les parcours gardés)
var _densite := "detaillee"
var _bulles := true
var _transmissions := true
var _quartier := -1  # quartier visité avec « Quartier suivant »
var _historique_a_refaire := false
var _carte_attente := 0.0
var _vue_demandee := ""
var _plan_proche := false

var _camera: Camera3D
const DISTANCE_MAX := 300.0  # recul de la caméra : toute une grande ville (10 nov.)
var _cible := Vector3(-2, 0, -2)
var _distance := 58.0
var _lacet := 0.12
var _tangage := -0.93
var _rotation_active := false


func _ready() -> void:
	decor = Decor.new()
	add_child(decor)
	decor.construire()
	traces = Traces.new()
	add_child(traces)
	_preparer_places()
	_camera = Camera3D.new()
	_camera.fov = 40.0
	_camera.far = 700.0  # une grande ville s'étend sur près de 300 m
	add_child(_camera)
	_placer_camera()

	ui = Interface.new()
	add_child(ui)
	ui.construire(Decor.COULEURS_SENS)
	ui.definir_zones(_zones_d_injection())
	ui.parametrage_demande.connect(_ouvrir_parametrage)
	ui.commande.connect(func(nom): pont.envoyer("/commandes", {"commande": nom}))
	ui.injection.connect(_injecter)
	ui.rejeu_demande.connect(func(run_id, vitesse):
		lecteur.regler_rejeu(vitesse)
		pont.rejouer(run_id, vitesse))
	ui.direct_demande.connect(func():
		lecteur.regler_direct()
		pont.passer_en_direct())
	ui.fiche_fermee.connect(_deselectionner)
	ui.vue_demandee.connect(definir_vue)
	ui.quartier_demande.connect(quartier_suivant)
	ui.suivi_demande.connect(func(): definir_vue("global" if vue == "suivi" else "suivi"))
	ui.reglage.connect(regler)
	ui.minicarte.decor = decor
	ui.minicarte.habitants = habitants
	ui.minicarte.aller_a.connect(func(p: Vector2):
		if vue == "suivi":
			definir_vue("global", false)
		_cible = Vector3(p.x, 0, p.y)
		_placer_camera())
	ui.minicarte.recadrer.call_deferred()

	menu = Parametrage.new()
	add_child(menu)
	menu.construire(Decor.NOMS_ZONES)
	menu.base_demandee.connect(func(base): pont.obtenir("/parametres?base=%s" % base.uri_encode()))
	menu.lancement_demande.connect(func(corps): pont.envoyer("/lancements", corps))
	_suivi_lancement = Timer.new()
	_suivi_lancement.wait_time = 2.0
	_suivi_lancement.timeout.connect(func(): pont.obtenir("/lancements"))
	add_child(_suivi_lancement)

	lecteur = Lecteur.new()  # chaque événement est montré à son heure simulée (8 déc.)
	add_child(lecteur)
	lecteur.message_pret.connect(_sur_message)
	pont = Pont.new()
	add_child(pont)
	pont.message_recu.connect(lecteur.recevoir)
	pont.etat_connexion.connect(func(ok, detail): ui.afficher_connexion(detail, ok))
	pont.reponse.connect(_sur_reponse)
	_lire_options()
	if pont.rejeu != "":
		lecteur.regler_rejeu(pont.vitesse)
	if pont.rejeu != "" or _capture != "":
		_menu_au_demarrage = false
	pont.connecter()
	pont.obtenir("/runs")
	pont.obtenir("/lancements")  # un run lancé plus tôt par le pont est suivi jusqu'au bout
	if OS.get_cmdline_user_args().has("--pilotage"):
		ui.deplier_pilotage(true)
	if OS.get_cmdline_user_args().has("--parametrage"):
		_menu_au_demarrage = false
		_ouvrir_parametrage()
	_rafraichir()
	if _vue_demandee != "":
		definir_vue.call_deferred(_vue_demandee)
	if _capture != "":
		_capturer()


func _lire_options() -> void:
	var args := OS.get_cmdline_user_args()
	for i in args.size() - 1:
		match args[i]:
			"--pont":
				pont.url_http = args[i + 1]
			"--rejeu":
				pont.rejeu = args[i + 1]
			"--vitesse":
				pont.vitesse = float(args[i + 1])
			"--capture":
				_capture = args[i + 1]
			"--apres":
				_apres = float(args[i + 1])
			"--inspecter":
				_inspecter = args[i + 1]
			"--vue":
				_vue_demandee = args[i + 1]
	_plan_proche = args.has("--plan-proche")


func _capturer() -> void:
	await get_tree().create_timer(_apres).timeout
	if _inspecter != "" and habitants.has(_inspecter):
		_selectionner(habitants[_inspecter])
		if _vue_demandee == "suivi":
			definir_vue("suivi")
		await get_tree().create_timer(1.5).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(_capture)
	get_tree().quit()


# --- flux du pont -------------------------------------------------------------------------------


func _sur_message(d: Dictionary) -> void:
	var type: String = d.get("type", "")
	var p: Dictionary = d.get("payload", {})
	var qui: String = d.get("source_agent_id", "")
	match type:
		"pont.instantane":
			_instantane(d)
		"pont.nouveau_run":
			_vider()
			_duree_jours = _entier(d.get("duree_jours"))
			_mode = "en direct"
			ui.ajouter_au_fil("[b]Nouveau run[/b] %s" % d.get("run_id", ""))
		"pont.rejeu":
			_vider()
			_reconstruire([])  # un run sans plan a les sept zones d'origine
			_duree_jours = _entier(d.get("duree_jours"))
			_mode = "rejeu de %s" % d.get("run_id", "")
			ui.mode_rejeu(true)
			ui.ajouter_au_fil("[b]Rejeu[/b] de %s (%d événements, aucun appel LLM)" % [d.get("run_id", ""), d.get("evenements", 0)])
		"pont.fin_rejeu":
			ui.ajouter_au_fil("[b]Fin du rejeu[/b]")
		"pont.erreur":
			ui.ajouter_au_fil("[color=#ff8a80]%s[/color]" % d.get("detail", ""))
		"monde.plan":
			_reconstruire(p.get("lieux", []), _geographie(p.get("ville")))
			if not decor.ville.is_empty():
				ui.ajouter_au_fil("[b]%s[/b] : %d lieux" % [decor.description_ville(), decor.lieux.size()])
			elif p.get("lieux", []).size() != Decor.LIEUX_ORIGINE.size():
				ui.ajouter_au_fil("[b]Plan du monde[/b] : %d zones" % decor.lieux.size())
		"horloge.pas":
			_jour = int(p["jour"])
			_messages_jour = 0
			_orage_du_jour = false
			ui.ajouter_au_fil("[color=#9fb3c8]— Jour %d —[/color]" % _jour)
		"horloge.fin_jour":
			decor.vider_jauges()  # les zones vides n'ont pas de nouvelle valeur
			_historique_a_refaire = true
		"indicateur.valeur":
			_indicateur(d, p)
		"monde.meteo":
			_afficher_meteo(p)
		"agent.decision":
			_decision(qui, d.get("zone"), p, _quand(d))
		"agent.deplacement":
			_installer(qui, p["vers"], false)
		"agent.notoriete":  # découverte, oubli, redécouverte (étape 16)
			var hn := _habitant(qui, d.get("zone") if d.get("zone") else "domicile")
			hn.notoriete = float(p["notoriete"])
			hn.lassitude = float(p["lassitude"])
		"agent.souvenir":  # ce que l'agent a retenu, en clair (étape 16)
			var hs := _habitant(qui, d.get("zone") if d.get("zone") else "domicile")
			hs.souvenirs.push_front({"jour": int(p["jour"]), "nature": p["nature"], "texte": p["texte"]})
			if hs.souvenirs.size() > 5:
				hs.souvenirs.resize(5)
		"monde.stock":
			decor.afficher_stock(d.get("zone", ""), int(p["quantite"]))
		"agent.message":
			_message(qui, p, _quand(d))
		"monde.perturbation":
			if p["nature"] == "orage":  # le bulletin de pluie du jour suit la perturbation
				_orage_du_jour = true
			var zone = d.get("zone")
			for z in decor.lieux_concernes(zone if zone else ""):
				decor.signaler_zone(z, Color("ff5a3c"), 8.0)
			ui.ajouter_au_fil("%s[color=#ff9e80][b]Perturbation[/b] %s%s : %s[/color]" % [_quand(d), p["nature"], " (%s)" % decor.nom_lieu(zone) if zone else "", p["description"]])
		"controle.injection":
			ui.ajouter_au_fil("[color=#ffd180]Injection demandée : %s[/color]" % p["description"])
		"controle.commande":
			ui.ajouter_au_fil("[color=#ffd180]Commande : %s[/color]" % p["commande"])
		"incident":
			_incidents += 1
			var agent = p.get("agent_id")
			if agent and habitants.has(agent):
				habitants[agent].parler("⚠ %s" % p["nature"], Color("ff8a80"), 3.0)
			ui.ajouter_au_fil("%s[color=#ff8a80]Incident %s %s[/color]" % [_quand(d), p["nature"], agent if agent else ""])
	_rafraichir()


func _quand(d: Dictionary) -> String:
	## Heure simulée de l'événement (J3 08:30), en tête des lignes du journal (C3 : c'est le temps
	## simulé qui est montré, jamais l'heure réelle de réception).
	if not d.has("sim_time_occurred"):
		return ""
	var m := int(d["sim_time_occurred"])
	return "[color=#8fa6c4]J%d %02d:%02d[/color]  " % [m / 1440 + 1, (m % 1440) / 60, m % 60]


func _entier(v) -> int:
	## Le pont envoie null quand il ne connaît pas la valeur (aucun run en cours, manifeste absent).
	return 0 if v == null else int(v)


func _instantane(d: Dictionary) -> void:
	_vider()
	_reconstruire(d.get("lieux", []), _geographie(d.get("ville")))
	_mode = "en direct"
	ui.mode_rejeu(false)
	var run = d.get("run")
	_duree_jours = _entier(d.get("duree_jours"))
	if _menu_au_demarrage:
		_menu_au_demarrage = false
		if run == null or not str(run.get("statut", "")) in ["en_cours", "pause"]:
			_ouvrir_parametrage()
	if run:
		_jour = int(run.get("jour", 0))
		_mode = "en direct · %s (%s)" % [run.get("run_id", ""), run.get("statut", "")]
	_orage_du_jour = d.get("perturbations", []).any(func(x): return x.get("nature") == "orage" and int(x.get("jour", -1)) == _jour)
	var meteo = d.get("meteo")
	if meteo:
		_afficher_meteo(meteo)
	for fiche in d.get("agents", []):
		var h := _habitant(fiche["agent_id"], fiche.get("zone", "domicile"))
		h.role = fiche.get("role", "")
		h.palier = fiche.get("palier", "")
		if fiche.get("sens", "") != "":
			h.definir_sens(fiche["sens"], Decor.COULEURS_SENS[fiche["sens"]], decor.materiau)
		h.definir_porteur(str(fiche.get("porteur", "0")) == "1")


func _afficher_meteo(m: Dictionary) -> void:
	decor.appliquer_meteo(m["conditions"], _orage_du_jour)
	_conditions = "orage" if decor.effets.etat == "orage" else str(m["conditions"])
	var nom: String = "orage" if decor.effets.etat == "orage" else NOMS_METEO.get(m["conditions"], m["conditions"])
	_meteo = "%d °C · %s · UV %d" % [round(m["temperature_c"]), nom, m["indice_uv"]]


func _decision(agent_id: String, zone, p: Dictionary, quand := "") -> void:
	var h := _habitant(agent_id, zone if zone else "domicile")
	if p.get("palier"):
		h.palier = p["palier"]
	h.decisions.push_front({"jour": _jour, "sens": p["sens"], "action": p["action"], "porteur": p["porteur"], "moteur": p["moteur"], "justification": p["justification"], "appel": p.get("appel_llm"), "motif": p.get("motif"), "sources": p.get("sources", [])})
	if h.decisions.size() > 10:
		h.decisions.resize(10)
	if p.get("notoriete") != null:
		h.notoriete = float(p["notoriete"])
		h.lassitude = float(p["lassitude"])
	var avant := h.sens
	h.definir_sens(p["sens"], Decor.COULEURS_SENS[p["sens"]], decor.materiau)
	h.definir_porteur(p["porteur"])
	h.reagir(p["action"])
	if avant != "" and avant != p["sens"]:
		ui.ajouter_au_fil("%s%s : %s → [color=#%s]%s[/color]" % [quand, agent_id, avant, Decor.COULEURS_SENS[p["sens"]].to_html(false), p["sens"]])
	if p["moteur"] == "repli":
		h.parler("(repli sur règle)", Color("ffcc80"), 3.0)
	if h == _selection:
		_afficher_fiche()


func _indicateur(d: Dictionary, p: Dictionary) -> void:
	## Valeurs du service des indicateurs (B2) : globales dans le panneau et la courbe, par zone
	## dans les jauges du décor. Elles arrivent avec le jour qu'elles décrivent, en direct comme
	## en rejeu.
	var nom: String = p.get("nom", "")
	var groupe = p.get("groupe")
	var jour := int(d.get("sim_time_occurred", 0)) / 1440 + 1
	if groupe == null:
		_mesures[nom] = float(p["valeur"])
		if nom == "sens_partage" and p.get("repartition") != null:
			_mesures["repartition"] = p["repartition"]
		ui.courbe.ajouter(nom, jour, float(p["valeur"]))
	elif nom == "sens_partage" and str(groupe).begins_with("zone:"):
		decor.afficher_jauge(str(groupe).trim_prefix("zone:"), p.get("repartition", {}), float(p["valeur"]))


func _message(agent_id: String, p: Dictionary, quand := "") -> void:
	_messages_jour += 1
	if not habitants.has(agent_id):
		return
	var h: Habitant = habitants[agent_id]
	h.messages.push_front({"jour": _jour, "canal": p["canal"], "contenu": p["contenu"], "destinataires": p.get("destinataires", [])})
	if h.messages.size() > 10:
		h.messages.resize(10)
	var couleurs := {"zone": Color("ffffff"), "direct": Color("b3e5fc"), "reseaux": Color("c5cae9")}
	if _bulles:
		h.parler(p["contenu"], couleurs.get(p["canal"], Color.WHITE))
	if p["canal"] == "reseaux":
		decor.afficher_publication(agent_id, p["contenu"])
	_transmettre(h, p)
	var vers := " → %s" % ", ".join(p.get("destinataires", [])) if p["canal"] == "direct" else ""
	ui.ajouter_au_fil("%s[i]%s[/i] [%s%s] « %s »" % [quand, agent_id, p["canal"], vers, p["contenu"].left(90)])


func _transmettre(h: Habitant, p: Dictionary) -> void:
	## Transmission d'information (§7), seulement pour un message réellement émis : arc vers chaque
	## destinataire d'un message direct, vers l'écran des réseaux pour une publication, onde au sol
	## pour une parole dite dans un lieu. En suivi, seulement celles de l'agent suivi.
	var destinataires: Array = p.get("destinataires", [])
	var entendus: Array = destinataires.map(func(a): return str(a))
	if p["canal"] == "zone":  # une parole dans un lieu est remise à ceux qui y sont
		entendus = habitants.keys().filter(func(a): return a != h.agent_id and habitants[a].zone == h.zone)
	for autre in entendus:
		traces.lien(h.agent_id, autre)
	if traces.afficher_reseau and entendus.size() > 0:
		traces.reseau(_position_de)
	if not _transmissions or (vue == "suivi" and _selection and _selection != h and not destinataires.has(_selection.agent_id)):
		return
	match p["canal"]:
		"direct":
			for autre in destinataires:
				if habitants.has(autre):
					traces.transmission(h.position, habitants[autre].position)
		"reseaux":
			var ecran = decor.position_ecran()
			if ecran != null:
				traces.transmission(h.position, ecran)
		_:
			traces.onde(h.position)


func _position_de(agent_id: String):
	return habitants[agent_id].position if habitants.has(agent_id) else null


# --- habitants et emplacements ------------------------------------------------------------------


func _habitant(agent_id: String, zone: String) -> Habitant:
	if habitants.has(agent_id):
		return habitants[agent_id]
	var h := Habitant.new()
	add_child(h)
	h.configurer(agent_id, decor.materiau)
	h.clique.connect(_selectionner)
	h.arrive.connect(_arrivee)
	habitants[agent_id] = h
	_installer(agent_id, zone, true)
	h.regler_vue(_distance, _echelle_marqueur())
	return h


func _arrivee(h: Habitant) -> void:
	traces.arrivee(h.agent_id)
	if h == _selection:
		_historique_a_refaire = true
		_afficher_fiche()


func _installer(agent_id: String, zone: String, instantane: bool) -> void:
	if not _places.has(zone) or not habitants.has(agent_id):
		return
	if _place_de.has(agent_id):
		var ancienne: Array = _place_de[agent_id]
		_places[ancienne[0]][ancienne[1]][1] = ""
	var places: Array = _places[zone]
	var cible := decor.centre_zone(zone)
	var indice := -1
	for i in places.size():
		if places[i][1] == "":
			indice = i
			break
	if indice >= 0:
		places[indice][1] = agent_id
		cible = places[indice][0]
		_place_de[agent_id] = [zone, indice]
	else:  # zone pleine : autour du centre
		_place_de.erase(agent_id)
		cible += Vector3(randf_range(-2, 2), 0, randf_range(-2, 2))
	var h: Habitant = habitants[agent_id]
	var avant := h.zone
	h.zone = zone
	if zone.begins_with("domicile") and h.quartier == "":
		h.quartier = zone  # le premier quartier où on le voit : chez lui
	if instantane or avant == "":
		h.suivre_chemin(PackedVector3Array([cible]), true)
		h.destination = zone
		return
	var chemin := _chemin(h.position, cible)
	h.noter_parcours(_jour, avant, zone, chemin)
	h.suivre_chemin(chemin, false, _duree_marche())
	traces.trajet(agent_id, chemin)
	if h == _selection:
		_afficher_fiche()


func _chemin(depart: Vector3, arrivee: Vector3) -> PackedVector3Array:
	## Trajet par les rues dans une ville (calculé par la scène, `rues.gd`), en ligne droite sinon.
	var points := rues.chemin(Vector2(depart.x, depart.z), Vector2(arrivee.x, arrivee.z))
	var chemin := PackedVector3Array()
	for k in points.size():
		chemin.append(Vector3(points[k].x, 0.0, points[k].y))
	chemin[0] = depart
	chemin[chemin.size() - 1] = arrivee
	return chemin


func _duree_marche() -> float:
	## Durée maximale d'une marche : le matin d'une journée affichée (le lecteur), jamais au-delà.
	if lecteur.immediat:
		return 0.4
	return clampf(0.3 * lecteur.duree_jour, 0.4, 8.0)


func _preparer_places() -> void:
	_places.clear()
	_place_de.clear()
	for zone in decor.lieux:
		_places[zone] = decor.emplacements(zone).map(func(p): return [p, ""])


func _geographie(ville) -> Dictionary:
	## Géographie de la ville d'un plan ou d'un instantané (null : pas de ville).
	return ville if ville is Dictionary else {}


func _reconstruire(liste: Array, geographie: Dictionary = {}) -> void:
	## Décor du plan reçu ; sans liste, les sept zones d'origine ; avec une ville, ses positions et
	## ses routes. Les habitants déjà là sont replacés, les jauges et les zones d'injection suivent.
	var voulus: Array = liste if liste.size() > 0 else Decor.LIEUX_ORIGINE
	if voulus == decor.lieux and geographie == decor.ville:
		return
	decor.construire(voulus, geographie)
	rues.construire(decor.segments_rues())
	traces.vider()
	_preparer_places()
	for agent_id in habitants:
		_installer(agent_id, habitants[agent_id].zone, true)
	ui.definir_zones(_zones_d_injection())
	ui.minicarte.recadrer()
	_quartier = -1
	_cadrer()


func _zones_d_injection() -> Array:
	## [identifiant, nom] : chaque type ; s'il a plusieurs exemplaires, le type entier puis
	## chacun d'eux (une perturbation sur un type touche tous ses exemplaires).
	var zones: Array = []
	var vus := {}
	for lieu in decor.lieux:
		var type := Decor.type_de(lieu)
		if type == lieu:
			zones.append([lieu, decor.nom_lieu(lieu)])
			continue
		if not vus.has(type):
			vus[type] = true
			zones.append([type, "%s (tous)" % Decor.NOMS_ZONES.get(type, type)])
		zones.append([lieu, decor.nom_lieu(lieu)])
	return zones


func _cadrer() -> void:
	## Caméra sur tout le monde construit ; la vue d'origine pour les sept zones d'origine.
	if decor.est_d_origine():
		_cible = Vector3(-2, 0, -2)
		_distance = 58.0
	else:
		var b := decor.bornes()
		_cible = Vector3(b.get_center().x, 0, b.get_center().y)
		_distance = clampf(maxf(b.size.x, b.size.y * 1.6) * 0.95, 58.0, DISTANCE_MAX)
		if _plan_proche:
			_distance = minf(_distance, 110.0)
	_placer_camera()


func _vider() -> void:
	for h in habitants.values():
		h.queue_free()
	habitants.clear()
	_place_de.clear()
	for zone in _places:
		for place in _places[zone]:
			place[1] = ""
	_selection = null
	traces.vider()
	if vue == "suivi":
		definir_vue("global", false)
	_incidents = 0
	_messages_jour = 0
	_mesures = {}
	ui.courbe.vider()
	decor.vider_jauges()
	ui.cacher_fiche()


func _rafraichir() -> void:
	var comptes := {}
	var porteurs := 0
	for h in habitants.values():
		if h.sens != "":
			comptes[h.sens] = comptes.get(h.sens, 0) + 1
		porteurs += int(h.porteur)
	ui.afficher_indicateurs(comptes, porteurs, habitants.size(), _messages_jour, _incidents, _mesures)
	ui.afficher_etat(_jour, _meteo, _mode, _duree_jours, _conditions)
	if traces.afficher_regroupements:
		traces.regroupements(presents(), decor.aires, decor.nom_lieu)


func presents() -> Dictionary:
	## Lieu -> [nombre d'habitants présents, {sens: nombre}] (regroupements, §5 et §6).
	var r := {}
	for h in habitants.values():
		if not r.has(h.zone):
			r[h.zone] = [0, {}]
		r[h.zone][0] += 1
		if h.sens != "":
			r[h.zone][1][h.sens] = int(r[h.zone][1].get(h.sens, 0)) + 1
	return r


# --- inspection (D2) ----------------------------------------------------------------------------


func _selectionner(h: Habitant) -> void:
	if _selection:
		_selection.selectionner(false)
	_selection = h
	_fiche_serveur = {}
	h.selectionner(true)
	if vue == "suivi":  # suivi demandé avant le choix de l'agent, ou changement d'agent suivi
		definir_vue.call_deferred("suivi")
	_historique_a_refaire = true
	_afficher_fiche()
	if pont.rejeu == "":
		pont.obtenir("/agents/%s" % h.agent_id)


func _deselectionner() -> void:
	if _selection:
		_selection.selectionner(false)
	_selection = null
	_historique_a_refaire = true
	if vue == "suivi":
		definir_vue("global", false)


func _afficher_fiche() -> void:
	var h := _selection
	var etat: Dictionary = _fiche_serveur.get("etat", {}) if _fiche_serveur.get("etat") else {}
	var lignes: Array[String] = []
	var palier := h.palier if h.palier != "" else str(etat.get("palier", ""))
	lignes.append("[b]%s[/b]   %s · palier %s" % [h.agent_id, etat.get("role", h.role), palier])
	var couleur := (Decor.COULEURS_SENS[h.sens] as Color).to_html(false) if h.sens != "" else "ffffff"
	lignes.append("Zone : %s · Sens : [color=#%s]%s[/color] · %s" % [decor.nom_lieu(h.zone), couleur, h.sens if h.sens != "" else "—", "porteur" if h.porteur else "non porteur"])
	var etats := {"immobile": "immobile", "en_marche": "[color=#3fe0ff]en marche[/color]", "arrive": "arrivé"}
	var vers := ""
	if h.etat == "en_marche" and h.destination != "":
		vers = " vers %s (depuis %s)" % [decor.nom_lieu(h.destination), decor.nom_lieu(h.depuis)]
	elif h.depuis != "":
		vers = " · venu de %s" % decor.nom_lieu(h.depuis)
	lignes.append("Quartier : %s · %s%s" % [decor.nom_lieu(h.quartier) if h.quartier != "" else "pas encore vu chez lui", etats.get(h.etat, h.etat), vers])
	if h.parcours.size() > 0:
		lignes.append("[i]%d trajet%s gardé%s pour l'historique[/i]" % [h.parcours.size(), "s" if h.parcours.size() > 1 else "", "s" if h.parcours.size() > 1 else ""])
	if etat.get("seuil", "") != "":
		lignes.append("Seuil d'adoption : %d %%" % round(float(etat["seuil"]) * 100))
	if etat.has("regle"):
		lignes.append("[i]Règle : %s[/i]" % etat["regle"])
	if h.notoriete >= 0.0:
		lignes.append("Notoriété du produit : %d %% · Lassitude : %d %%" % [round(h.notoriete * 100), round(h.lassitude * 100)])
	if h.decisions.size() > 0:
		var d: Dictionary = h.decisions[0]
		var cout := ""
		if d["appel"]:
			cout = " · %s, %.1f s, %d tokens" % [d["appel"]["modele"], d["appel"]["duree_s"], d["appel"]["tokens_sortie"]]
			if int(d["appel"]["tentatives"]) > 1:
				cout += ", %d essais" % d["appel"]["tentatives"]
		lignes.append("\n[b]Dernière décision[/b] (jour %d, %s%s)" % [d["jour"], d["moteur"], cout])
		lignes.append("%s — « %s »" % [d["action"], d["justification"]])
		if d.get("motif"):
			lignes.append("[i]Pourquoi aujourd'hui : %s[/i]" % d["motif"])
		var lus: Array = []
		var souvenirs: Array = []
		var en_ville: Array = []
		for s in d.get("sources", []):
			var parties: PackedStringArray = str(s).split(":")
			match parties[0]:
				"corpus":
					lus.append(str(s).trim_prefix("corpus:"))
				"collectif":  # collectif:j<jour>:… (mémoire collective, étape 16)
					en_ville.append("J" + parties[1].trim_prefix("j"))
				"bilan":  # bilan:<agent>:j<dernier jour de la semaine> (étape 16)
					souvenirs.append("semaine %d" % (int(parties[2].trim_prefix("j")) / 7))
				_:
					souvenirs.append("J" + parties[parties.size() - 1].trim_prefix("j"))
		if lus.size() > 0:
			lignes.append("Avait lu : %s" % ", ".join(lus))
		if souvenirs.size() > 0:
			lignes.append("Se souvenait de : %s" % ", ".join(souvenirs))
		if en_ville.size() > 0:
			lignes.append("Avait entendu en ville : %s" % ", ".join(en_ville))
	elif etat.get("justification", "") != "":
		lignes.append("\n[b]Dernière décision[/b] : %s — « %s »" % [etat.get("action", ""), etat["justification"]])
	var recus: Array = etat.get("messages_recus", [])
	if recus.size() > 0:
		lignes.append("\n[b]Messages reçus[/b]")
		for m in recus:
			lignes.append("· %s [%s] : %s" % [m.get("de", ""), m.get("canal", ""), str(m.get("contenu", "")).left(100)])
	if h.messages.size() > 0:
		lignes.append("\n[b]Messages envoyés[/b]")
		for m in h.messages.slice(0, 4):
			lignes.append("· J%d [%s] %s" % [m["jour"], m["canal"], m["contenu"].left(100)])
	if h.souvenirs.size() > 0:
		lignes.append("\n[b]Ce qu'il a retenu[/b]")
		for s in h.souvenirs.slice(0, 3):
			var quand := "semaine %d" % (int(s["jour"]) / 7) if s["nature"] == "bilan" else "J%d" % s["jour"]
			lignes.append("· %s : %s" % [quand, str(s["texte"]).left(160)])
	if h.decisions.size() > 1:
		lignes.append("\n[b]Décisions précédentes[/b]")
		for d in h.decisions.slice(1, 6):
			lignes.append("· J%d %s · %s" % [d["jour"], d["sens"], d["action"]])
	ui.afficher_fiche("\n".join(lignes), vue == "suivi")


# --- requêtes et réponses du pont ---------------------------------------------------------------


func _injecter(nature: String, zone: String, description: String) -> void:
	var corps := {"nature": nature, "description": description}
	if zone != "":
		corps["zone"] = zone
	pont.envoyer("/injections", corps)


func _sur_reponse(chemin: String, code: int, donnees) -> void:
	if chemin == "/runs" and code == 200:
		ui.definir_runs(donnees)
	elif chemin.begins_with("/agents/") and code == 200 and _selection and donnees.get("agent_id") == _selection.agent_id:
		_fiche_serveur = donnees
		_afficher_fiche()
	elif chemin == "/injections":
		ui.afficher_retour("Injection envoyée : effet au début du jour %d." % (_jour + 1) if code == 202 else "Injection refusée (%d) : %s" % [code, _detail(donnees)])
	elif chemin == "/commandes":
		ui.afficher_retour("Commande envoyée, appliquée entre deux jours." if code == 202 else "Commande refusée (%d) : %s" % [code, _detail(donnees)])
	elif chemin.begins_with("/parametres"):
		if code == 200:
			menu.remplir(donnees)
		else:
			menu.afficher_retour("Paramètres indisponibles (%d) : %s" % [code, _detail(donnees)], true)
	elif chemin == "/lancements":
		match code:
			202:  # demande acceptée : configuration écrite, processus du run démarré
				menu.fermer()
				if pont.rejeu != "":  # le nouveau run se suit en direct, pas dans un rejeu
					pont.passer_en_direct()
				_etat_lancement = ""
				ui.ajouter_au_fil("[b]Lancement[/b] : run en préparation (modèles, corpus)…")
				_suivre_lancement(donnees)
			200:
				_suivre_lancement(donnees)
			_:
				menu.lancement_refuse("Lancement refusé (%d) : %s" % [code, _detail(donnees)])


# --- interface de paramétrage (étape 15 bis) ----------------------------------------------------


func _ouvrir_parametrage() -> void:
	menu.ouvrir()
	pont.obtenir("/parametres?base=%s" % menu.base_choisie().uri_encode())


func _suivre_lancement(etat) -> void:
	## État du run lancé par le pont : relevé toutes les deux secondes tant qu'il tourne ; un
	## échec rouvre le paramétrage avec la fin de sa sortie.
	if not etat is Dictionary:
		return
	var statut: String = etat.get("statut", "aucun")
	if statut == "en_cours":
		if _suivi_lancement.is_stopped():
			_suivi_lancement.start()
	else:
		_suivi_lancement.stop()
	if statut == _etat_lancement:
		return
	var premier := _etat_lancement == ""
	_etat_lancement = statut
	var lignes: Array = etat.get("dernieres_lignes", [])
	match statut:
		"termine":
			if not premier:
				ui.ajouter_au_fil("[b]Run terminé[/b] %s" % str(etat.get("run_id", "")))
		"echec":
			if premier:
				return
			for ligne in lignes.slice(-4):
				ui.ajouter_au_fil("[color=#ff8a80]%s[/color]" % str(ligne).left(160))
			menu.ouvrir()
			menu.lancement_refuse("Le run s'est arrêté (code %s) : %s" % [str(etat.get("code")), str(lignes[-1]) if lignes.size() > 0 else "voir %s" % etat.get("journal", "")])


func _detail(donnees) -> String:
	if donnees is Dictionary and donnees.has("detail"):
		var detail = donnees["detail"]
		if detail is Array:  # erreurs de validation : champ et message
			return "; ".join(detail.map(func(e): return "%s : %s" % [".".join(e.get("loc", []).slice(1).map(func(x): return str(x))), e.get("msg", "")]))
		return str(detail)
	return "pont injoignable"


# --- caméra -------------------------------------------------------------------------------------


func _placer_camera() -> void:
	var direction := Vector3(sin(_lacet) * cos(_tangage), -sin(_tangage), cos(_lacet) * cos(_tangage))
	_camera.position = _cible + direction * _distance
	_camera.look_at(_cible)
	decor.suivre(_cible)
	var echelle := _echelle_marqueur()
	for h in habitants.values():
		h.regler_vue(_distance, echelle)
	_carte_attente = 0.0


func _echelle_marqueur() -> float:
	## Taille du marqueur de loin : il grossit avec le recul, pour rester visible en vue globale.
	return clampf(_distance / 90.0, 0.8, 3.2)


func champ_au_sol() -> PackedVector2Array:
	## Coins du sol vu par la caméra (x, z), pour la mini-carte.
	var r := PackedVector2Array()
	var taille := get_viewport().get_visible_rect().size
	for coin in [Vector2(0, 0), Vector2(taille.x, 0), Vector2(taille.x, taille.y), Vector2(0, taille.y)]:
		var o := _camera.project_ray_origin(coin)
		var n := _camera.project_ray_normal(coin)
		var t := -o.y / n.y if n.y < -0.01 else 900.0
		t = minf(t, 900.0)
		var p := o + n * t
		r.append(Vector2(p.x, p.z))
	return r


# --- modes d'observation (spécifications visuelles §6) ------------------------------------------


func definir_vue(nouvelle: String, recadrer := true) -> void:
	## Vue globale (toute la ville), suivi d'un agent (la caméra le suit, son historique est
	## montré), interactions (regroupements et messages). Changer de vue n'interrompt pas le run.
	if nouvelle == "suivi" and _selection == null:
		vue = "suivi"
		ui.afficher_mode("suivi", "Cliquez sur un agent : la caméra le suivra.")
		return
	vue = nouvelle
	traces.vue = vue
	traces.focus = _selection.agent_id if _selection and vue == "suivi" else ""
	ui.afficher_mode(vue)
	match vue:
		"global":
			traces.afficher_regroupements = ui.case("regroupements")
			if recadrer:
				_cadrer()
		"suivi":
			traces.afficher_regroupements = ui.case("regroupements")
			_distance = 34.0
			_tangage = -0.85
			_cible = _selection.position
			_placer_camera()
		"interactions":
			traces.afficher_regroupements = true
			ui.cocher("regroupements", true)
			if recadrer and _distance > 150.0:
				_distance = 150.0
				_placer_camera()
	traces.rafraichir_visibilite()
	_historique_a_refaire = true
	if _selection:
		_afficher_fiche()
	_rafraichir()


func quartier_suivant() -> void:
	## Vue quartier : la caméra passe d'un quartier au suivant, et les lieux que fréquentent ses
	## habitants s'allument un instant (d'après `ville.quartiers` du plan).
	var quartiers: Array = decor.lieux.filter(func(l): return Decor.type_de(l) == "domicile")
	if quartiers.is_empty():
		return
	_quartier = (_quartier + 1) % quartiers.size()
	var q: String = quartiers[_quartier]
	if vue == "suivi":
		definir_vue("global", false)
	_cible = decor.centre_zone(q)
	_distance = 75.0
	_placer_camera()
	var frequentes: Dictionary = decor.ville.get("quartiers", {}).get(q, {})
	decor.signaler_zone(q, Color("3fa9f5"), 5.0)
	for l in frequentes.values():
		decor.signaler_zone(str(l), Color("3fa9f5"), 5.0)
	var noms: Array = frequentes.values().map(func(l): return decor.nom_lieu(str(l)))
	ui.afficher_mode(vue, "%s : ses habitants fréquentent %s." % [decor.nom_lieu(q), ", ".join(noms)] if noms.size() > 0 else decor.nom_lieu(q))


func regler(nom: String, valeur) -> void:
	## Réglages d'affichage (§12) ; aucun ne touche à la simulation.
	match nom:
		"trajets":
			traces.afficher_trajets = valeur
		"destinations":
			traces.afficher_destinations = valeur
		"historique":
			traces.afficher_historique = valeur
			_historique_a_refaire = true
		"periode":
			_periode = int(valeur)
			_historique_a_refaire = true
		"regroupements":
			traces.afficher_regroupements = valeur
			_rafraichir()
		"transmissions":
			_transmissions = valeur
		"bulles":
			_bulles = valeur
		"reseau":
			traces.afficher_reseau = valeur
			traces.reseau(_position_de)
		"densite":
			_densite = str(valeur)
			var detaillee := _densite == "detaillee"
			_bulles = detaillee and ui.case("bulles")
			ui.cocher("bulles", _bulles)
			for j in decor._jauges.values():
				j[0].visible = detaillee
				j[2].visible = detaillee
			for l in decor._stocks.values():
				l.visible = detaillee
	traces.rafraichir_visibilite()


func _refaire_historique() -> void:
	## Parcours passés : ceux de l'agent sélectionné (toujours en suivi), ou de tous les agents
	## quand l'historique est coché, sur la période choisie (au plus 3 jours pour tous : lisible).
	_historique_a_refaire = false
	var lignes: Array = []
	var montrer_tous := traces.afficher_historique and _selection == null
	var depuis_jour := _jour - (_periode if _periode > 0 else 100000) + 1
	if montrer_tous:
		depuis_jour = maxi(depuis_jour, _jour - 2)
		for h in habitants.values():
			for c in h.parcours:
				if int(c["jour"]) >= depuis_jour:
					lignes.append(c["points"])
	elif _selection and (traces.afficher_historique or vue == "suivi"):
		for c in _selection.parcours:
			if int(c["jour"]) >= depuis_jour:
				lignes.append(c["points"])
	var avant := traces.afficher_historique
	traces.afficher_historique = true
	traces.historique(lignes)
	traces.afficher_historique = avant


func _unhandled_input(evenement: InputEvent) -> void:
	if evenement is InputEventMouseButton:
		match evenement.button_index:
			MOUSE_BUTTON_WHEEL_UP:
				_distance = max(12.0, _distance * 0.9)
			MOUSE_BUTTON_WHEEL_DOWN:
				_distance = min(DISTANCE_MAX, _distance * 1.1)
			MOUSE_BUTTON_RIGHT:
				_rotation_active = evenement.pressed
		_placer_camera()
	elif evenement is InputEventMouseMotion and _rotation_active:
		_lacet -= evenement.relative.x * 0.005
		_tangage = clamp(_tangage - evenement.relative.y * 0.005, -1.45, -0.25)
		_placer_camera()


func _process(delta: float) -> void:
	if vue == "suivi" and _selection and is_instance_valid(_selection):
		var vers := _selection.position
		if _cible.distance_to(vers) > 0.05:
			_cible = _cible.lerp(vers, clampf(delta * 4.0, 0.0, 1.0))
			_placer_camera()
	if _historique_a_refaire:
		_refaire_historique()
	_carte_attente -= delta
	if _carte_attente <= 0.0:
		_carte_attente = 0.2
		ui.afficher_heure(lecteur.heure() + (" »" if lecteur.accelere else ""))  # » : heures sans événement accélérées
		ui.minicarte.champ = champ_au_sol()
		ui.minicarte.queue_redraw()
	var dir := Vector3.ZERO
	if Input.is_key_pressed(KEY_LEFT) or Input.is_key_pressed(KEY_Q):
		dir.x -= 1
	if Input.is_key_pressed(KEY_RIGHT) or Input.is_key_pressed(KEY_D):
		dir.x += 1
	if Input.is_key_pressed(KEY_UP) or Input.is_key_pressed(KEY_Z):
		dir.z -= 1
	if Input.is_key_pressed(KEY_DOWN) or Input.is_key_pressed(KEY_S):
		dir.z += 1
	if dir != Vector3.ZERO:
		if vue == "suivi":
			definir_vue("global", false)
		_cible += dir.rotated(Vector3.UP, _lacet).normalized() * delta * maxf(25.0, _distance * 0.6)
		_placer_camera()
