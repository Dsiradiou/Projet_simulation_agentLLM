# Décor de la station balnéaire (maquette A, choisie par le binôme le 18 octobre).
#
# Construit le terrain, les bâtiments de chaque zone et l'environnement, et fournit pour chaque
# zone une liste d'emplacements où les habitants se tiennent. `monde.gd` y place les habitants et
# l'anime à partir du flux du pont.
#
# Décor procédural (étape 15 bis) : il est construit à partir des lieux du run (`monde.plan`),
# un ou plusieurs exemplaires de chaque type de zone. Le premier exemplaire garde la place de la
# maquette ; les plages suivantes se suivent le long de la côte, les autres zones s'alignent en
# rangées vers l'intérieur des terres. Sans plan (runs plus anciens), les sept zones d'origine.
#
# Ville (10 nov.) : quand le plan porte une ville (taille, plan urbain), chaque lieu est construit à
# la position calculée par la simulation (`sim/ville.py`), et les routes du plan sont tracées. Le
# terrain, la mer et la lisière d'arbres s'étendent à la ville. Aucune logique ici : la scène dessine
# ce qu'elle reçoit.
#
# Remplissage (19 nov.) : les vides entre les lieux se couvrent d'immeubles (centre), de maisons
# (périphérie), de squares, de parkings, de lampadaires et de voitures, et une promenade longe le
# front de mer. Décor seul, tiré avec un générateur fixe pour un même plan : la simulation n'en sait
# rien (seules comptent les positions des lieux), et le rejeu redessine la même ville.
#
# Direction artistique (1er déc., `docs/visuel/`) : palette d'été (herbe vive, sable clair, mer
# turquoise, routes gris bleuté avec trottoirs et marquage), lumière chaude et douce, enseigne de
# couleur par type de lieu lisible de loin, littoral (palmiers, phare, ponton, voiliers). Toujours du
# décor : rien de tout cela n'entre dans la simulation.
class_name Decor
extends Node3D

const COULEURS_SENS := {
	"efficace": Color("2e9e5b"),
	"tendance": Color("e8558e"),
	"banal": Color("f39c34"),  # orange (1er déc., légende des spécifications visuelles)
	"depasse": Color("7c5cc4"),
}
# Couleur d'accent de chaque type de lieu : enseignes, mini-carte, légende (1er déc.).
const COULEURS_TYPE := {
	"pharmacie": Color("19c46b"),
	"plage": Color("f7c948"),
	"piscine": Color("39b8e6"),
	"reseaux_sociaux": Color("e35dd0"),
	"centre_commercial": Color("ff8c42"),
	"terrain_sport": Color("6fcf3f"),
	"domicile": Color("e8e2d0"),
}
const NOMS_ZONES := {
	"pharmacie": "Pharmacie",
	"plage": "Plage",
	"piscine": "Piscine",
	"reseaux_sociaux": "Réseaux sociaux",
	"centre_commercial": "Centre commercial",
	"terrain_sport": "Terrain de sport",
	"domicile": "Domicile",
}
# Aire où se tiennent les habitants dans le premier exemplaire d'un type : centre, taille (x, z).
const AIRES_TYPE := {
	"plage": [Vector3(-3, 0.0, 11.2), Vector2(40, 4.5)],
	"domicile": [Vector3(-24, 0.0, -6.8), Vector2(12, 4.5)],
	"centre_commercial": [Vector3(16, 0.0, -7.2), Vector2(16, 4.5)],
	"pharmacie": [Vector3(-2, 0.0, -7.6), Vector2(8, 4.0)],
	"reseaux_sociaux": [Vector3(-11, 0.3, -2.0), Vector2(6.5, 4.5)],
	"piscine": [Vector3(14, 0.25, 0.8), Vector2(9.5, 6.0)],
	"terrain_sport": [Vector3(-27, 0.06, 1.0), Vector2(12, 7.0)],
}
const ESPACEMENT := 1.35
const LIEUX_ORIGINE := ["pharmacie", "plage", "piscine", "reseaux_sociaux", "centre_commercial", "terrain_sport", "domicile"]
const DECALAGES_PLAGE := [0.0, 44.0, -44.0, 88.0]  # exemplaires successifs, le long de la côte
const ECART_RANGEE := 28.0  # entre deux exemplaires d'une autre zone, vers l'intérieur des terres
const NOMS_PLANS := {
	"radioconcentrique": "radioconcentrique",
	"hippodamien": "hippodamien (damier)",
	"etoile": "en étoile",
	"lineaire": "linéaire",
}
const COULEUR_ROUTE := Color("5d6a7c")  # gris bleuté (spécifications visuelles §3)
const COULEUR_TROTTOIR := Color("d6dce4")
const LARGEUR_ROUTE := 3.2
# Remplissage de la ville (19 nov.) : emprise réservée à chaque type de lieu autour du centre de
# son aire (bâtiments, aire des habitants, jauge, étiquette), en x puis en z : [min, max].
const EMPRISES_TYPE := {
	"domicile": [Vector2(-9, 9), Vector2(-13, 5)],
	"centre_commercial": [Vector2(-12, 14), Vector2(-11, 5)],
	"pharmacie": [Vector2(-6, 6), Vector2(-8, 5)],
	"reseaux_sociaux": [Vector2(-6, 6), Vector2(-6, 5)],
	"piscine": [Vector2(-7, 7), Vector2(-5, 6)],
	"terrain_sport": [Vector2(-8, 8), Vector2(-5.5, 6)],
}
const Z_PROMENADE := -1.5  # promenade du front de mer, entre la ville et la plage
const PAS_PARCELLE := 8.0  # une parcelle par case : un bâtiment, un square ou un parking
const MAISONS := ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j", "k", "l", "m", "n", "o", "p", "q", "r", "s", "t", "u"]
const IMMEUBLES := ["a", "b", "c", "d", "f", "g", "h", "i", "j", "k", "l", "m"]
const VOITURES := ["car_sedan", "car_hatchback", "car_stationwagon", "car_taxi"]

var lieux: Array = []  # lieux du décor, dans l'ordre du plan
var ville := {}  # géographie de la ville du plan (taille, plan, positions, routes) ; vide sinon
var _decalages := {}  # lieu -> décalage depuis la place de la maquette
var aires := {}  # lieu -> [centre, taille] de l'aire où se tiennent les habitants
var effets: EffetsMeteo  # nuages, pluie, orage, chaleur
var _conditions := "ensoleille"
var _orage := false
var _cible := Vector3(-2, 0, -2)
var _materiaux := {}
var _soleil: DirectionalLight3D
var _ciel: ProceduralSkyMaterial
var _ecran: Label3D  # écran du premier exemplaire des réseaux sociaux
var _ecrans: Array[Label3D] = []
var _halos := {}  # lieu -> anneau de mise en évidence (perturbation)
var _stocks := {}  # point de vente -> étiquette du stock de la marque (étape 13)
var _jauges := {}  # lieu -> [racine, {sens: segment}, étiquette, largeur] (étape 14)
var occupes: Array = []  # remplissage de la ville : [position (x, z), rayon, nature] de chaque élément
var _rues: Array = []  # routes du plan et promenade du front de mer : [début, fin, piétonne]


func construire(liste: Array = [], geographie: Dictionary = {}) -> void:
	## (Re)construit tout le décor pour ces lieux ; sans liste, les sept zones d'origine. Avec une
	## géographie de ville, chaque lieu à sa position et les routes du plan.
	for enfant in get_children():
		remove_child(enfant)
		enfant.queue_free()
	for d in [aires, _halos, _stocks, _jauges, _decalages]:
		d.clear()
	_ecrans.clear()
	_ecran = null
	occupes.clear()
	_rues.clear()
	lieux = []
	var positions: Dictionary = geographie.get("positions", {}) if liste.size() > 0 else {}
	ville = geographie if positions.size() > 0 else {}
	for lieu in (liste if liste.size() > 0 else LIEUX_ORIGINE):
		if AIRES_TYPE.has(type_de(lieu)) and numero(lieu) <= DECALAGES_PLAGE.size():
			lieux.append(str(lieu))
			var aire: Array = AIRES_TYPE[type_de(lieu)]
			if positions.has(lieu):
				var p: Array = positions[lieu]
				_decalages[lieu] = Vector3(float(p[0]) - aire[0].x, 0, float(p[1]) - aire[0].z)
			else:
				_decalages[lieu] = decalage(lieu)
			aires[lieu] = [aire[0] + _decalages[lieu], aire[1]]
	_environnement()
	_terrain_et_mer()
	_routes()
	if not ville.is_empty():
		_promenade()
	for lieu in lieux:
		var o: Vector3 = _decalages[lieu]
		match type_de(lieu):
			"plage":
				_plage(lieu, o)
			"domicile":
				_domicile(lieu, o)
			"centre_commercial":
				_commerces(lieu, o)
			"pharmacie":
				_pharmacie(lieu, o)
			"reseaux_sociaux":
				_reseaux(lieu, o)
			"piscine":
				_piscine(lieu, Vector3(14, 0, 1) + o)
			"terrain_sport":
				_terrain(lieu, Vector3(-27, 0, 1) + o)
	if not ville.is_empty():
		_remplir()
		_littoral()
	_arbres()
	for lieu in lieux:
		_halos[lieu] = _halo(lieu)
		_jauge(lieu)


func est_d_origine() -> bool:
	return lieux == LIEUX_ORIGINE and ville.is_empty()


func description_ville() -> String:
	## « Ville moyenne, plan en étoile » ; vide sans ville.
	if ville.is_empty():
		return ""
	var plan: String = ville.get("plan", "")
	return "Ville %s, plan %s" % [ville.get("taille", ""), NOMS_PLANS.get(plan, plan)]


# --- lieux --------------------------------------------------------------------------------------


static func type_de(lieu: String) -> String:
	## « plage_2 » -> « plage » ; un nom de type est son propre type.
	var i := lieu.rfind("_")
	if i > 0 and lieu.substr(i + 1).is_valid_int():
		return lieu.left(i)
	return lieu


static func numero(lieu: String) -> int:
	return int(lieu.substr(lieu.rfind("_") + 1)) if type_de(lieu) != lieu else 1


static func decalage(lieu: String) -> Vector3:
	var k := numero(lieu) - 1
	if type_de(lieu) == "plage":
		return Vector3(DECALAGES_PLAGE[k], 0, 0)
	return Vector3(0, 0, -ECART_RANGEE * k)


func nom_lieu(lieu: String) -> String:
	## « Plage 2 » ; un nom de type (perturbation sur tous ses exemplaires) reste « Plage ».
	var nom: String = NOMS_ZONES.get(type_de(lieu), lieu)
	return nom if type_de(lieu) == lieu else "%s %d" % [nom, numero(lieu)]


func lieux_concernes(cible: String) -> Array:
	## Lieux touchés par un fait daté dans `cible` : tous sans cible, tous les exemplaires d'un
	## type pour un nom de type, sinon le lieu lui-même (même règle que `sim.domaine.concerne`).
	if cible == "":
		return lieux.duplicate()
	if aires.has(cible):
		return [cible]
	return lieux.filter(func(l): return type_de(l) == cible)


# --- emplacements -------------------------------------------------------------------------------


func emplacements(zone: String) -> Array[Vector3]:
	## Points où se tenir dans une zone, en grille, du centre vers les bords.
	var aire: Array = aires[zone]
	var centre: Vector3 = aire[0]
	var taille: Vector2 = aire[1]
	var points: Array[Vector3] = []
	var nx := int(taille.x / ESPACEMENT)
	var nz := int(taille.y / ESPACEMENT)
	for i in nx:
		for j in nz:
			var x := -taille.x / 2.0 + ESPACEMENT * (i + 0.5)
			var z := -taille.y / 2.0 + ESPACEMENT * (j + 0.5)
			points.append(centre + Vector3(x, 0, z))
	points.sort_custom(func(a, b): return a.distance_to(centre) < b.distance_to(centre))
	return points


func centre_zone(zone: String) -> Vector3:
	return aires[zone][0]


func bornes() -> Rect2:
	## Emprise au sol des aires (x, z), pour cadrer la caméra sur le monde construit.
	var r := Rect2()
	for i in lieux.size():
		var aire: Array = aires[lieux[i]]
		var c: Vector3 = aire[0]
		var t: Vector2 = aire[1]
		var a := Rect2(c.x - t.x / 2.0, c.z - t.y / 2.0, t.x, t.y)
		r = a if i == 0 else r.merge(a)
	return r


# --- effets pilotés par la simulation -----------------------------------------------------------


func appliquer_meteo(conditions: String, orage := false) -> void:
	## Temps du jour, avec ses effets (`meteo.gd`) ; gardé si le décor est reconstruit.
	_conditions = conditions
	_orage = orage
	effets.appliquer(conditions, orage)


func suivre(cible: Vector3) -> void:
	## Point que regarde la caméra : la pluie et la chaleur tombent autour de lui.
	_cible = cible
	effets.centrer(cible)


func afficher_publication(auteur: String, texte: String) -> void:
	## Affiche la dernière publication des réseaux sociaux sur l'écran de chaque place.
	for ecran in _ecrans:
		ecran.text = "%s
« %s »" % [auteur, texte.left(140)]


func position_ecran():
	## Écran de la première place des réseaux sociaux (arrivée des publications) ; null sans elle.
	for lieu in lieux:
		if type_de(lieu) == "reseaux_sociaux":
			return Vector3(-11, 4.8, -5.8) + _decalages[lieu]
	return null


func afficher_stock(zone: String, quantite: int) -> void:
	## Stock de flacons en rayon au point de vente ; rouge en rupture.
	if not _stocks.has(zone):
		return
	var l: Label3D = _stocks[zone]
	l.text = "En rayon : %d flacon%s" % [quantite, "s" if quantite > 1 else ""] if quantite > 0 else "Rupture de stock"
	l.modulate = Color("ffffff") if quantite > 0 else Color("ff8a80")


func afficher_jauge(zone: String, repartition: Dictionary, convergence: float) -> void:
	## Jauge posée au sol devant la zone : la part de chaque sens parmi les présents, et la
	## convergence de la zone, calculées par le service des indicateurs (étape 14).
	if not _jauges.has(zone):
		return
	var j: Array = _jauges[zone]
	var segments: Dictionary = j[1]
	var largeur: float = j[3]
	var total := 0
	for s in repartition:
		total += int(repartition[s])
	var x := -largeur / 2.0
	for s in COULEURS_SENS:
		var segment: MeshInstance3D = segments[s]
		var part := float(repartition.get(s, 0)) / maxi(total, 1)
		segment.visible = part > 0.0
		if segment.visible:
			var w := largeur * part
			(segment.mesh as BoxMesh).size = Vector3(w, 0.14, 0.5)
			segment.position = Vector3(x + w / 2.0, 0.1, 0)
			x += w
	(j[2] as Label3D).text = "%d · C %.2f" % [total, convergence] if total > 0 else ""


func vider_jauges() -> void:
	for zone in _jauges:
		afficher_jauge(zone, {}, 0.0)


func jauge(zone: String) -> Array:
	return _jauges.get(zone, [])


func signaler_zone(zone: String, couleur: Color, duree := 6.0) -> void:
	if not _halos.has(zone):
		return
	var halo: MeshInstance3D = _halos[zone]
	halo.material_override = materiau(Color(couleur, 0.45), 1.5)
	halo.visible = true
	var t := create_tween()
	t.tween_interval(duree)
	t.tween_callback(func(): if is_instance_valid(halo): halo.visible = false)  # décor reconstruit entre-temps


# --- briques ------------------------------------------------------------------------------------


func materiau(couleur: Color, emission := 0.0) -> StandardMaterial3D:
	var cle := "%s-%s" % [couleur.to_html(), emission]
	if not _materiaux.has(cle):
		var m := StandardMaterial3D.new()
		m.albedo_color = couleur
		m.roughness = 0.85
		if emission > 0.0:
			m.emission_enabled = true
			m.emission = Color(couleur, 1.0)
			m.emission_energy_multiplier = emission
		if couleur.a < 1.0:
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_materiaux[cle] = m
	return _materiaux[cle]


func boite(taille: Vector3, pos: Vector3, couleur: Color, emission := 0.0, parent: Node = self) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = taille
	mi.mesh = mesh
	mi.material_override = materiau(couleur, emission)
	mi.position = pos + Vector3(0, taille.y / 2.0, 0)
	parent.add_child(mi)
	return mi


func cylindre(rayon: float, hauteur: float, pos: Vector3, couleur: Color, cotes := 48) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = rayon
	mesh.bottom_radius = rayon
	mesh.height = hauteur
	mesh.radial_segments = cotes
	mi.mesh = mesh
	mi.material_override = materiau(couleur)
	mi.position = pos + Vector3(0, hauteur / 2.0, 0)
	add_child(mi)
	return mi


func modele(chemin: String, pos: Vector3, rot_deg := 0.0, echelle := 1.0) -> Node3D:
	var n: Node3D = load(chemin).instantiate()
	n.position = pos
	n.rotation_degrees.y = rot_deg
	n.scale = Vector3.ONE * echelle
	add_child(n)
	return n


func etiquette(texte: String, pos: Vector3, taille := 96) -> Label3D:
	var l := Label3D.new()
	l.text = texte
	l.font_size = taille
	l.outline_size = 24
	l.outline_modulate = Color(0.1, 0.12, 0.2)
	l.pixel_size = 0.01
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.position = pos
	add_child(l)
	return l


func _enseigne(lieu: String, pos: Vector3) -> void:
	## Nom du lieu à la couleur de son type, de taille constante à l'écran (lisible en vue
	## globale), et une balise de la même couleur plantée sous lui.
	var l := etiquette(nom_lieu(lieu), pos + Vector3(0, 1.5, 0), 34)
	l.fixed_size = true
	l.pixel_size = 0.00045
	l.outline_size = 12
	var couleur: Color = COULEURS_TYPE.get(type_de(lieu), Color.WHITE)
	l.modulate = couleur.lightened(0.55)
	l.outline_modulate = couleur.darkened(0.65)
	var pied := MeshInstance3D.new()
	var tige := CylinderMesh.new()
	tige.top_radius = 0.08
	tige.bottom_radius = 0.08
	tige.height = pos.y
	pied.mesh = tige
	pied.material_override = materiau(Color("39404d"))
	pied.position = Vector3(pos.x, pos.y / 2.0, pos.z)
	add_child(pied)
	var tete := MeshInstance3D.new()
	var boule := SphereMesh.new()
	boule.radius = 0.55
	boule.height = 1.1
	tete.mesh = boule
	tete.material_override = materiau(couleur, 0.9)
	tete.position = pos + Vector3(0, 0.3, 0)
	add_child(tete)
	var bague := MeshInstance3D.new()
	var tore := TorusMesh.new()
	tore.inner_radius = 0.55
	tore.outer_radius = 0.7
	bague.mesh = tore
	bague.material_override = materiau(Color("f4f6f8"))
	bague.position = tete.position
	add_child(bague)


func _jauge(zone: String) -> void:
	var aire: Array = aires[zone]
	var centre: Vector3 = aire[0]
	var taille: Vector2 = aire[1]
	var racine := Node3D.new()
	racine.position = centre + Vector3(0, 0.05, taille.y / 2.0 + 0.9)
	add_child(racine)
	var largeur := minf(taille.x * 0.8, 10.0)
	boite(Vector3(largeur + 0.2, 0.06, 0.7), Vector3.ZERO, Color(0.1, 0.12, 0.2), 0.0, racine)
	var segments := {}
	for s in COULEURS_SENS:
		var segment := boite(Vector3(0.01, 0.14, 0.5), Vector3.ZERO, COULEURS_SENS[s], 0.4, racine)
		segment.mesh = segment.mesh.duplicate()
		segment.visible = false
		segments[s] = segment
	var l := etiquette("", racine.position + Vector3(largeur / 2.0 + 1.6, 0.5, 0), 44)
	_jauges[zone] = [racine, segments, l, largeur]


func _halo(zone: String) -> MeshInstance3D:
	var aire: Array = aires[zone]
	var taille: Vector2 = aire[1]
	var mi := boite(Vector3(taille.x + 1.5, 0.05, taille.y + 1.5), aire[0] + Vector3(0, 0.02, 0), Color(1, 0.3, 0.2, 0.4), 1.0)
	mi.visible = false
	return mi


# --- décor ---------------------------------------------------------------------------------------


func _environnement() -> void:
	var env := Environment.new()
	var ciel := Sky.new()
	_ciel = ProceduralSkyMaterial.new()
	_ciel.sky_top_color = Color("3d8fe0")
	_ciel.sky_horizon_color = Color("c9e8f7")
	_ciel.ground_horizon_color = Color("c9e8f7")
	ciel.sky_material = _ciel
	env.background_mode = Environment.BG_SKY
	env.sky = ciel
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.8
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_white = 1.2
	# Été lumineux : couleurs un peu plus vives et contrastées (spécifications visuelles §3).
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.18
	env.adjustment_contrast = 1.06
	var monde := WorldEnvironment.new()
	monde.environment = env
	add_child(monde)
	_soleil = DirectionalLight3D.new()
	_soleil.rotation_degrees = Vector3(-52, -38, 0)
	_soleil.light_color = Color("fff0d8")  # soleil d'été, chaud
	_soleil.shadow_enabled = true
	_soleil.shadow_blur = 1.5  # ombres douces
	_soleil.directional_shadow_max_distance = 220.0
	add_child(_soleil)
	effets = EffetsMeteo.new()
	add_child(effets)
	effets.configurer(env, _soleil, _ciel, bornes())
	effets.appliquer(_conditions, _orage, true)
	effets.centrer(_cible)


func _profondeur() -> int:
	## Rangées d'exemplaires derrière la première, vers l'intérieur des terres.
	var k := 0
	for lieu in lieux:
		if type_de(lieu) != "plage":
			k = maxi(k, numero(lieu) - 1)
	return k


func _emprise() -> Rect2:
	## Étendue du terrain (x, z) : celle de la maquette, ou la ville avec une marge.
	if ville.is_empty():
		var fond := minf(-110.0, -34.0 - ECART_RANGEE * _profondeur())
		return Rect2(-120, fond, 240, 7.0 - fond)
	var b := bornes()  # large marge : vue de loin, la campagne continue au-delà de la ville
	var gauche := minf(-120.0, b.position.x - 260.0)
	var droite := maxf(120.0, b.end.x + 260.0)
	var fond := minf(-110.0, b.position.y - 320.0)
	return Rect2(gauche, fond, droite - gauche, 7.0 - fond)


func _terrain_et_mer() -> void:
	var e := _emprise()
	var cx := e.get_center().x
	boite(Vector3(e.size.x, 0.1, e.size.y), Vector3(cx, -0.1, e.get_center().y), Color("86cf62"))
	boite(Vector3(e.size.x, 0.08, 9), Vector3(cx, -0.06, 11), Color("f6e2b0"))
	boite(Vector3(e.size.x, 0.05, 120), Vector3(cx, -0.07, 75.5), Color("1f9ed6"))  # le large
	boite(Vector3(e.size.x, 0.05, 14), Vector3(cx, -0.065, 22.5), Color("2cc3d6"))  # lagon
	boite(Vector3(e.size.x, 0.05, 4), Vector3(cx, -0.06, 17.2), Color("5fdbe0"))  # hauts-fonds
	boite(Vector3(e.size.x, 0.04, 1.2), Vector3(cx, -0.04, 15.6), Color("e9fbff"), 0.4)  # écume


func _routes() -> void:
	## Routes du plan de la ville : trottoirs clairs, chaussée gris bleuté et marquage blanc en
	## tirets (un seul maillage pour tous les tirets, léger à afficher).
	var tirets := SurfaceTool.new()
	tirets.begin(Mesh.PRIMITIVE_TRIANGLES)
	var n := 0
	for r in ville.get("routes", []):
		var a := Vector3(float(r[0]), 0.0, float(r[1]))
		var b := Vector3(float(r[2]), 0.0, float(r[3]))
		var longueur := a.distance_to(b)
		if longueur < 0.01:
			continue
		var milieu := (a + b) / 2.0 + Vector3(0, -0.012, 0)
		var trottoir := boite(Vector3(LARGEUR_ROUTE + 1.4, 0.03, longueur + LARGEUR_ROUTE * 0.5 + 1.4), milieu, COULEUR_TROTTOIR)
		trottoir.rotation.y = atan2(b.x - a.x, b.z - a.z)
		var route := boite(Vector3(LARGEUR_ROUTE, 0.03, longueur + LARGEUR_ROUTE * 0.5), milieu + Vector3(0, 0.007, 0), COULEUR_ROUTE)
		route.rotation.y = trottoir.rotation.y
		var u := (b - a) / longueur
		var cote := Vector3(-u.z, 0, u.x) * 0.08
		var t := 2.5
		while t + 1.6 < longueur - 2.5:
			var p := a + u * t + Vector3(0, 0.035, 0)
			var q := a + u * (t + 1.6) + Vector3(0, 0.035, 0)
			for i in [0, 1, 2, 0, 2, 3]:
				tirets.set_normal(Vector3.UP)
				tirets.add_vertex([p + cote, p - cote, q - cote, q + cote][i])
			n += 1
			t += 4.0
	if n > 0:
		var mi := MeshInstance3D.new()
		mi.mesh = tirets.commit()
		mi.material_override = materiau(Color("f4f6f8"))
		add_child(mi)


func segments_rues() -> Array:
	## Rues où l'on marche : routes du plan et promenade du front de mer ([début, fin, piétonne]).
	return _rues


func _plage(lieu: String, o: Vector3) -> void:
	var p := "res://assets/kenney_plage/"
	var hasard := RandomNumberGenerator.new()
	hasard.seed = 7
	for x in [-26, -15, -4, 9, 21, 30]:
		modele(p + "palm-detailed-bend.glb", Vector3(x, 0, 8.0) + o, hasard.randf_range(0, 360), 0.8)
	modele(p + "boat-row-large.glb", Vector3(-10, -0.1, 19) + o, 30)
	modele(p + "boat-row-small.glb", Vector3(14, -0.1, 21) + o, -20)
	modele(p + "structure-platform-dock.glb", Vector3(24, 0, 16) + o)
	for x in [-20, -12, 2, 16]:
		modele("res://assets/kenney_ville_commerces/detail-parasol-b.glb", Vector3(x, 0, 13.6) + o, 0, 3.5)
	_enseigne(lieu, Vector3(-3, 4, 12) + o)


func _domicile(lieu: String, o: Vector3) -> void:
	var m := "res://assets/kenney_ville_maisons/"
	var types := ["a", "c", "e", "g", "k", "m"]
	for i in types.size():
		var pos := Vector3(-30 + (i % 3) * 5.5, 0, -17 + int(i / 3) * 6) + o
		modele(m + "building-type-%s.glb" % types[i], pos, 180, 3.0)
		modele(m + "tree-large.glb", pos + Vector3(2.6, 0, 1.5), 0, 3.0)
	_enseigne(lieu, Vector3(-25, 6, -10) + o)


func _commerces(lieu: String, o: Vector3) -> void:
	var c := "res://assets/kenney_ville_commerces/"
	modele(c + "building-n.glb", Vector3(14, 0, -14) + o, 180, 3.0)
	modele(c + "building-j.glb", Vector3(21.5, 0, -13) + o, 180, 3.0)
	modele(c + "building-skyscraper-b.glb", Vector3(27, 0, -15) + o, 180, 2.5)
	modele(c + "building-k.glb", Vector3(7, 0, -13) + o, 180, 3.0)
	_enseigne(lieu, Vector3(16, 9.5, -12) + o)
	_stocks[lieu] = etiquette("", Vector3(16, 8.4, -12) + o, 64)


func _pharmacie(lieu: String, o: Vector3) -> void:
	modele("res://assets/kenney_ville_commerces/building-e.glb", Vector3(-2, 0, -13) + o, 180, 3.0)
	var pivot := Node3D.new()
	pivot.position = Vector3(-2, 3.6, -11.4) + o
	add_child(pivot)
	boite(Vector3(0.49, 1.54, 0.12), Vector3(0, -0.77, 0), Color("19c46b"), 2.0, pivot)
	boite(Vector3(1.54, 0.49, 0.12), Vector3(0, -0.245, 0), Color("19c46b"), 2.0, pivot)
	_enseigne(lieu, Vector3(-2, 6.5, -11) + o)
	_stocks[lieu] = etiquette("", Vector3(-2, 5.4, -11) + o, 64)


func _reseaux(lieu: String, o: Vector3) -> void:
	cylindre(4.4, 0.3, Vector3(-11, 0, -2.6) + o, Color("e4e7ee"))
	var pivot := Node3D.new()
	pivot.position = Vector3(-11, 0.3, -5.8) + o
	add_child(pivot)
	boite(Vector3(0.25, 3.0, 0.25), Vector3(-2.9, 0, 0), Color("39404d"), 0.0, pivot)
	boite(Vector3(0.25, 3.0, 0.25), Vector3(2.9, 0, 0), Color("39404d"), 0.0, pivot)
	boite(Vector3(6.8, 3.6, 0.3), Vector3(0, 2.5, 0), Color("1f2430"), 0.0, pivot)
	boite(Vector3(6.4, 3.2, 0.05), Vector3(0, 2.7, 0.17), Color("2e4bd8"), 1.2, pivot)
	var ecran := Label3D.new()
	ecran.text = "Les publications des réseaux sociaux apparaissent ici."
	ecran.font_size = 40
	ecran.pixel_size = 0.01
	ecran.width = 600
	ecran.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ecran.modulate = Color.WHITE
	ecran.outline_size = 0
	ecran.position = Vector3(0, 4.3, 0.22)
	pivot.add_child(ecran)
	_ecrans.append(ecran)
	_ecran = _ecrans[0]
	_enseigne(lieu, Vector3(-11, 7.8, -5.8) + o)


func _piscine(lieu: String, centre: Vector3) -> void:
	boite(Vector3(11, 0.25, 8), centre, Color("eeeae2"))
	boite(Vector3(8, 0.04, 5), centre + Vector3(0, 0.25, 0), Color("39b8e6"), 0.25)
	for i in 3:
		boite(Vector3(1.0, 0.25, 2.0), centre + Vector3(-3 + i * 3, 0.25, 3.3), Color("f4a259"))
	_enseigne(lieu, centre + Vector3(0, 3.8, 0))


func _terrain(lieu: String, centre: Vector3) -> void:
	boite(Vector3(14, 0.06, 8.5), centre, Color("3f9b4a"))
	var blanc := Color("f5f5f0")
	boite(Vector3(13, 0.02, 0.12), centre + Vector3(0, 0.06, 3.9), blanc)
	boite(Vector3(13, 0.02, 0.12), centre + Vector3(0, 0.06, -3.9), blanc)
	boite(Vector3(0.12, 0.02, 7.8), centre + Vector3(0, 0.06, 0), blanc)
	for s in [-1, 1]:
		boite(Vector3(0.12, 0.02, 7.8), centre + Vector3(6.5 * s, 0.06, 0), blanc)
		boite(Vector3(0.1, 1.4, 0.1), centre + Vector3(6.5 * s, 0, 1.4), blanc)
		boite(Vector3(0.1, 1.4, 0.1), centre + Vector3(6.5 * s, 0, -1.4), blanc)
		boite(Vector3(0.1, 0.1, 2.9), centre + Vector3(6.5 * s, 1.35, 0), blanc)
	_enseigne(lieu, centre + Vector3(0, 3.8, 0))


# --- remplissage de la ville (19 nov.) ----------------------------------------------------------


func _remplir() -> void:
	## Les espaces entre les lieux se remplissent comme une ville : immeubles au centre, maisons
	## vers la périphérie, tournés vers la rue la plus proche, quelques squares et parkings, puis
	## lampadaires et voitures garées le long des routes. Décor seul : la simulation n'en sait rien
	## (les distances qui comptent sont celles des lieux). Tirage fixe pour un même plan : le direct
	## et le rejeu montrent la même ville.
	var hasard := RandomNumberGenerator.new()
	hasard.seed = hash("%s:%s" % [ville.get("taille", ""), ville.get("plan", "")])
	var centre := _centre_ville()
	var rayon := 0.0
	for lieu in lieux:
		if type_de(lieu) != "plage":
			var c: Vector3 = aires[lieu][0]
			rayon = maxf(rayon, centre.distance_to(Vector2(c.x, c.z)))
	rayon += 14.0
	var b := bornes()
	var x := b.position.x - 30.0
	while x <= b.end.x + 30.0:
		var z := -4.0 - PAS_PARCELLE / 2.0
		while z >= b.position.y - 40.0:
			var p := Vector2(x + hasard.randf_range(-1, 1), z + hasard.randf_range(-1, 1))
			_parcelle(p, centre, rayon, hasard)
			z -= PAS_PARCELLE
		x += PAS_PARCELLE
	_bords_de_rue(hasard)


func _promenade() -> void:
	## Promenade piétonne du front de mer, devant toute la ville : les maisons du bord de mer s'y
	## alignent. Décor seul, comme le remplissage.
	var littoral := false  # une avenue longe déjà la côte (plan linéaire à une rangée)
	for r in ville.get("routes", []):
		_rues.append([Vector2(float(r[0]), float(r[1])), Vector2(float(r[2]), float(r[3])), false])
		littoral = littoral or (absf(float(r[1]) - float(r[3])) < 0.1 and float(r[1]) > -6.0)
	if littoral:
		return
	var b := bornes()
	var a := Vector2(b.position.x - 30.0, Z_PROMENADE)
	var c := Vector2(b.end.x + 30.0, Z_PROMENADE)
	boite(Vector3(c.x - a.x, 0.03, LARGEUR_ROUTE), Vector3((a.x + c.x) / 2.0, -0.005, Z_PROMENADE), Color("d8c7a1"))
	_rues.append([a, c, true])


func _littoral() -> void:
	## Front de mer de la ville (décor seul) : palmiers le long du sable, un phare à l'est, un
	## ponton à l'ouest, des voiliers et des barques au large. Tirage fixe : même côte en rejeu.
	var hasard := RandomNumberGenerator.new()
	hasard.seed = 1789
	var b := bornes()
	var gauche := b.position.x - 24.0
	var droite := b.end.x + 24.0
	var p := "res://assets/kenney_plage/"
	var n := "res://assets/kenney_nature/"
	var palmiers := ["tree_palmTall.glb", "tree_palmBend.glb", "tree_palmDetailedTall.glb", "tree_palmShort.glb"]
	var x := gauche
	while x < droite:
		var pos := Vector3(x + hasard.randf_range(-2, 2), 0, 7.4 + hasard.randf_range(-0.6, 0.9))
		if not _sur_une_plage(pos.x, 2.0):
			modele(n + palmiers[hasard.randi() % palmiers.size()], pos, hasard.randf_range(0, 360), 3.2)
		x += hasard.randf_range(9.0, 14.0)
	_phare(Vector3(droite - 4.0, 0, 12.0))
	modele(p + "structure-platform-dock.glb", Vector3(gauche + 8.0, 0, 16.5), 0, 1.6)
	modele(p + "structure-platform-dock.glb", Vector3(gauche + 8.0, 0, 21.5), 0, 1.6)
	for i in 4:
		var bx := lerpf(gauche + 20.0, droite - 20.0, (i + 0.5) / 4.0) + hasard.randf_range(-10, 10)
		modele(p + "ship-small.glb", Vector3(bx, -0.3, 34.0 + hasard.randf_range(0, 16)), hasard.randf_range(60, 120), 1.3)
	for i in 3:
		modele(p + "boat-row-small.glb", Vector3(lerpf(gauche, droite, hasard.randf()), -0.1, 20.0 + hasard.randf_range(0, 6)), hasard.randf_range(0, 360))


func _sur_une_plage(x: float, marge: float) -> bool:
	for lieu in lieux:
		if type_de(lieu) == "plage":
			var c: Vector3 = aires[lieu][0]
			if absf(x - c.x) < 22.0 + marge:
				return true
	return false


func _phare(pos: Vector3) -> void:
	## Phare rayé rouge et blanc sur un socle de rochers, lanterne allumée.
	modele("res://assets/kenney_nature/rock_largeA.glb", pos + Vector3(-1.5, 0, 1.0), 20, 2.5)
	modele("res://assets/kenney_nature/rock_largeC.glb", pos + Vector3(1.8, 0, 0.5), 140, 2.5)
	cylindre(2.2, 0.8, pos, Color("e8e4da"), 16)
	for i in 6:
		cylindre(1.5 - i * 0.12, 1.6, pos + Vector3(0, 0.8 + i * 1.6, 0), Color("e2463c") if i % 2 == 0 else Color("f7f7f2"), 16)
	cylindre(1.15, 0.3, pos + Vector3(0, 10.4, 0), Color("39404d"), 16)
	var lanterne := cylindre(0.75, 1.3, pos + Vector3(0, 10.7, 0), Color("ffe08a"), 16)
	lanterne.material_override = materiau(Color("ffe08a"), 3.0)
	cylindre(1.0, 0.5, pos + Vector3(0, 12.0, 0), Color("e2463c"), 16)


func _centre_ville() -> Vector2:
	## Le cœur de la ville : la place des réseaux sociaux, toujours au centre (`sim/ville.py`).
	for lieu in lieux:
		if type_de(lieu) == "reseaux_sociaux":
			var c: Vector3 = aires[lieu][0]
			return Vector2(c.x, c.z)
	var r := bornes()
	return Vector2(r.get_center().x, r.get_center().y)


func _parcelle(p: Vector2, centre: Vector2, rayon: float, hasard: RandomNumberGenerator) -> void:
	## Une case du quadrillage : rien sur un lieu ni sur une rue ; la ville se clairsème au-delà
	## de son rayon et loin des rues.
	if _dans_un_lieu(p, 2.5):
		return
	var q := _route_proche(p)
	var dr := p.distance_to(q)
	if dr < LARGEUR_ROUTE / 2.0 + 3.6:
		return
	var d := p.distance_to(centre)
	var densite := 1.0 if d < rayon else clampf(1.0 - (d - rayon) / 30.0, 0.0, 1.0)
	densite *= clampf(1.3 - dr / 60.0, 0.45, 1.0)
	if hasard.randf() >= densite:
		return
	var vers := (q - p).normalized() if dr > 0.01 else Vector2(0, 1)
	var rot := rad_to_deg(atan2(-vers.x, -vers.y))  # façade vers la rue (180° : vers la mer)
	var pos := Vector3(p.x, 0, p.y)
	var tirage := hasard.randf()
	var choix := hasard.randi()
	if tirage < 0.08:
		_square(pos, hasard)
	elif tirage < 0.14 and dr < 14.0:
		_parking(pos, rot, hasard)
	elif d < rayon * 0.2 and tirage < 0.45:
		modele("res://assets/kenney_ville_commerces/building-skyscraper-%s.glb" % "abcde"[choix % 5], pos, rot, 2.5)
		occupes.append([p, 3.5, "tour"])
	elif d < rayon * 0.42:
		modele("res://assets/kenney_ville_commerces/building-%s.glb" % IMMEUBLES[choix % IMMEUBLES.size()], pos, rot, 3.0)
		occupes.append([p, 3.5, "immeuble"])
	else:
		modele("res://assets/kenney_ville_maisons/building-type-%s.glb" % MAISONS[choix % MAISONS.size()], pos, rot, 3.0)
		occupes.append([p, 3.0, "maison"])
		if hasard.randf() < 0.55:  # un arbre au jardin, à côté de la maison
			var cote := Vector2(-vers.y, vers.x) * (3.3 if hasard.randf() < 0.5 else -3.3) - vers * 1.2
			modele("res://assets/kenney_ville_maisons/tree-large.glb", pos + Vector3(cote.x, 0, cote.y), hasard.randf_range(0, 360), 3.0)


func _square(pos: Vector3, hasard: RandomNumberGenerator) -> void:
	var n := "res://assets/kenney_nature/"
	boite(Vector3(7, 0.04, 7), pos, Color("7cb85c"))
	modele(n + "tree_oak.glb", pos, hasard.randf_range(0, 360), 3.0)
	var plantes := ["plant_bushLarge.glb", "flower_redA.glb", "plant_bush.glb", "flower_yellowA.glb"]
	for i in plantes.size():
		var a := TAU * i / plantes.size() + hasard.randf_range(-0.4, 0.4)
		modele(n + plantes[i], pos + Vector3(cos(a), 0, sin(a)) * 2.6, hasard.randf_range(0, 360), 3.0)
	modele("res://assets/kaykit_ville/bench.gltf", pos + Vector3(0, 0, 3.0), 0, 4.0)
	occupes.append([Vector2(pos.x, pos.z), 3.5, "square"])


func _parking(pos: Vector3, rot: float, hasard: RandomNumberGenerator) -> void:
	var dalle := boite(Vector3(7.5, 0.03, 6.0), pos, Color("8a9099"))
	dalle.rotation_degrees.y = rot
	var base := Basis(Vector3.UP, deg_to_rad(rot))
	for i in 3:
		if hasard.randf() < 0.75:
			var voiture: String = VOITURES[hasard.randi() % VOITURES.size()]
			modele("res://assets/kaykit_ville/%s.gltf" % voiture, pos + base * Vector3(-2.4 + 2.4 * i, 0.3, 0), rot, 4.0)
	occupes.append([Vector2(pos.x, pos.z), 3.5, "parking"])


func _bords_de_rue(hasard: RandomNumberGenerator) -> void:
	## Le long de chaque route : un lampadaire tous les 15 m, d'un côté puis de l'autre, et des
	## voitures garées (pas sur la promenade) ; jamais sur un lieu ni sur une autre rue (carrefours).
	var cote := 1.0
	for i in _rues.size():
		var r: Array = _rues[i]
		var a: Vector2 = r[0]
		var b: Vector2 = r[1]
		var longueur := a.distance_to(b)
		if longueur < 0.01:
			continue
		var u := (b - a) / longueur
		var normale := Vector2(-u.y, u.x)
		var t := 4.0
		while t < longueur - 2.0:
			cote = -cote
			var bord := a + u * t + normale * cote * (LARGEUR_ROUTE / 2.0 + 0.5)
			if bord.y < 2.0 and not _dans_un_lieu(bord, 1.0) and bord.distance_to(_route_proche(bord)) > LARGEUR_ROUTE / 2.0 + 0.3:
				var vers := -normale * cote  # le bras du lampadaire au-dessus de la chaussée
				modele("res://assets/kaykit_ville/streetlight.gltf", Vector3(bord.x, 0, bord.y), rad_to_deg(atan2(vers.y, -vers.x)), 4.0)
				occupes.append([bord, 0.6, "lampadaire"])
			# Garée au bord de la chaussée, loin des carrefours (des autres rues).
			var place := a + u * (t + 7.0) + normale * cote * (LARGEUR_ROUTE / 2.0 - 0.75)
			if not r[2] and hasard.randf() < 0.22 and t + 7.0 < longueur - 3.0 and place.y < 0.0 and not _dans_un_lieu(place, 1.0) and _loin_des_autres_rues(place, i, LARGEUR_ROUTE / 2.0 + 2.5):
				var voiture: String = VOITURES[hasard.randi() % VOITURES.size()]
				modele("res://assets/kaykit_ville/%s.gltf" % voiture, Vector3(place.x, 0.3, place.y), rad_to_deg(atan2(u.x, u.y)), 4.0)
				occupes.append([place, 2.0, "voiture"])
			t += 15.0


func _dans_un_lieu(p: Vector2, marge: float) -> bool:
	## Sur l'emprise d'un lieu des terres (bâtiments, aire des habitants, jauge, étiquette).
	for lieu in lieux:
		var t := type_de(lieu)
		if not EMPRISES_TYPE.has(t):
			continue
		var c: Vector3 = aires[lieu][0]
		var e: Array = EMPRISES_TYPE[t]
		if p.x > c.x + e[0].x - marge and p.x < c.x + e[0].y + marge and p.y > c.z + e[1].x - marge and p.y < c.z + e[1].y + marge:
			return true
	return false


func _route_proche(p: Vector2) -> Vector2:
	## Point le plus proche sur les rues (routes du plan et promenade) ; très loin sans rue.
	var meilleur := p + Vector2(0, 1000)
	for r in _rues:
		var q := Geometry2D.get_closest_point_to_segment(p, r[0], r[1])
		if p.distance_to(q) < p.distance_to(meilleur):
			meilleur = q
	return meilleur


func _loin_des_autres_rues(p: Vector2, sauf: int, distance: float) -> bool:
	for j in _rues.size():
		if j != sauf and p.distance_to(Geometry2D.get_closest_point_to_segment(p, _rues[j][0], _rues[j][1])) < distance:
			return false
	return true


func _libre(p: Vector2, marge: float) -> bool:
	## Aucun élément du remplissage à moins de son rayon plus `marge`.
	for o in occupes:
		if p.distance_to(o[0]) < float(o[1]) + marge:
			return false
	return true


func _arbres() -> void:
	## Lisière d'arbres derrière la dernière rangée de zones ; dans une ville, des arbres dans les
	## vides que le remplissage a laissés et autour de la ville, jamais sur un lieu ni sur une rue.
	var hasard := RandomNumberGenerator.new()
	hasard.seed = 42
	var nature := "res://assets/kenney_nature/"
	var modeles := ["tree_default.glb", "tree_oak.glb", "tree_detailed.glb"]
	if not ville.is_empty():
		var b := bornes()
		var n := 0
		var essais := 0
		while n < 90 and essais < 2000:
			essais += 1
			var pos := Vector3(hasard.randf_range(b.position.x - 40, b.end.x + 40), 0, hasard.randf_range(b.position.y - 40, -18))
			if _loin_des_lieux(pos, 16.0) and _libre(Vector2(pos.x, pos.z), 2.0):
				modele(nature + modeles[n % 3], pos, hasard.randf_range(0, 360), 3.0)
				n += 1
		return
	var recul := ECART_RANGEE * _profondeur()
	for i in 26:
		var pos := Vector3(hasard.randf_range(-38, 36), 0, hasard.randf_range(-30, -21) - recul)
		modele(nature + modeles[i % 3], pos, hasard.randf_range(0, 360), 3.0)


func _loin_des_lieux(pos: Vector3, marge: float) -> bool:
	## Loin de tous les lieux des terres, et des routes : on ne plante pas d'arbre sur une rue.
	for lieu in lieux:
		if type_de(lieu) == "plage":
			continue
		var c: Vector3 = aires[lieu][0]
		if Vector2(pos.x, pos.z).distance_to(Vector2(c.x, c.z)) < marge:
			return false
	for r in ville.get("routes", []):
		var a := Vector2(float(r[0]), float(r[1]))
		var b := Vector2(float(r[2]), float(r[3]))
		var p := Vector2(pos.x, pos.z)
		if p.distance_to(Geometry2D.get_closest_point_to_segment(p, a, b)) < 4.0:
			return false
	return true
