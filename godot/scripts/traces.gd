# Couche des tracés (1er déc., spécifications visuelles §5, §7 et §10) : tout ce qui se dessine
# par-dessus la ville sans en faire partie, sur une couche à part qu'on affiche ou masque sans
# toucher au décor ni aux habitants.
#
# Deux familles de codes visuels, jamais mélangées (§7) :
# - le déplacement physique, posé au sol : trajet en cours (ruban cyan continu), parcours passés
#   (tirets bleus), repère de destination (anneau cyan) ;
# - la transmission d'information, en l'air : arc doré avec une impulsion qui va de l'émetteur au
#   destinataire (message direct) ou à l'écran des réseaux (publication), onde au sol pour une
#   parole dite dans un lieu. Uniquement quand un `agent.message` existe.
# S'y ajoutent les regroupements (anneau violet et compteur autour d'un lieu fréquenté) et la vue
# réseau : liens entre agents qui se sont réellement parlé depuis le début du run (message direct,
# ou parole dite dans un lieu, remise à ceux qui s'y trouvaient).
class_name Traces
extends Node3D

const COULEUR_TRAJET := Color("3fe0ff")
const COULEUR_HISTORIQUE := Color("5b8def")
const COULEUR_TRANSMISSION := Color("ffc83d")
const COULEUR_REGROUPEMENT := Color("a45bff")
const COULEUR_RESEAU := Color("ff9f43")
const HAUTEUR := 0.12  # au-dessus des routes et des places
const SEUIL_REGROUPEMENT := 3  # présents à partir desquels un lieu est un regroupement

var afficher_trajets := true
var afficher_historique := false
var afficher_destinations := true
var afficher_regroupements := false
var afficher_reseau := false
# Intensité selon le mode d'observation (§6) : en vue globale, tous les trajets, discrets ; en
# suivi, celui de l'agent suivi seulement, appuyé ; en interactions, aucun (place aux échanges).
var vue := "global"
var focus := ""  # agent suivi

var _trajets := {}  # agent_id -> [MeshInstance3D, repère de destination ou null]
var _historique: MeshInstance3D
var _reseau: MeshInstance3D
var _regroupements := {}  # lieu -> [anneau, étiquette]
var _materiaux := {}
var liens := {}  # "a|b" (ordre alphabétique) -> nombre de messages directs échangés
var transmissions := 0  # impulsions lancées depuis le début du run (tests)


func vider() -> void:
	for t in _trajets.values():
		for n in t:
			if is_instance_valid(n):
				n.queue_free()
	_trajets.clear()
	liens.clear()
	transmissions = 0
	for enfant in get_children():
		enfant.queue_free()
	_historique = null
	_reseau = null
	_regroupements.clear()


# --- déplacements -------------------------------------------------------------------------------


func trajet(agent_id: String, points: PackedVector3Array) -> void:
	## Trajet en cours d'un habitant : ruban continu et repère sur sa destination.
	effacer_trajet(agent_id)
	if points.size() < 2:
		return
	var ruban := MeshInstance3D.new()
	var appuye := vue == "suivi" and agent_id == focus
	ruban.mesh = _ruban([points], 0.6 if appuye else 0.35, false)
	ruban.material_override = _materiau(Color(COULEUR_TRAJET, 0.95 if appuye else 0.6), 1.6)
	add_child(ruban)
	var repere := _repere(points[points.size() - 1])
	_trajets[agent_id] = [ruban, repere]
	_visibilite_trajet(agent_id)


func arrivee(agent_id: String) -> void:
	## L'habitant est arrivé : le trajet s'efface en une seconde (les trajets sont temporaires).
	if not _trajets.has(agent_id):
		return
	var t: Array = _trajets[agent_id]
	_trajets.erase(agent_id)
	var fondu := create_tween()
	fondu.tween_interval(1.0)
	fondu.tween_callback(func():
		for n in t:
			if is_instance_valid(n):
				n.queue_free())


func effacer_trajet(agent_id: String) -> void:
	if _trajets.has(agent_id):
		for n in _trajets[agent_id]:
			if is_instance_valid(n):
				n.queue_free()
		_trajets.erase(agent_id)


func trajets_en_cours() -> int:
	return _trajets.size()


func historique(parcours: Array) -> void:
	## Parcours passés (tableaux de points) en tirets ; vide pour l'effacer.
	if _historique:
		_historique.queue_free()
		_historique = null
	if parcours.is_empty() or not afficher_historique:
		return
	_historique = MeshInstance3D.new()
	_historique.mesh = _ruban(parcours, 0.35, true)
	_historique.material_override = _materiau(COULEUR_HISTORIQUE, 0.8)
	add_child(_historique)


func historique_visible() -> bool:
	return _historique != null and _historique.mesh != null


func _visibilite_trajet(agent_id: String) -> void:
	var t: Array = _trajets[agent_id]
	var montre := vue == "global" or (vue == "suivi" and agent_id == focus)
	t[0].visible = afficher_trajets and montre
	t[1].visible = afficher_destinations and montre


func trajet_visible(agent_id: String) -> bool:
	return _trajets.has(agent_id) and _trajets[agent_id][0].visible


func rafraichir_visibilite() -> void:
	for agent_id in _trajets:
		_visibilite_trajet(agent_id)
	for r in _regroupements.values():
		for n in r:
			n.visible = afficher_regroupements
	if _reseau:
		_reseau.visible = afficher_reseau


# --- transmissions ------------------------------------------------------------------------------


func transmission(depuis: Vector3, vers: Vector3) -> void:
	## Arc doré de l'émetteur vers le destinataire, parcouru par une impulsion ; il s'efface seul.
	transmissions += 1
	var hauteur := clampf(depuis.distance_to(vers) * 0.25, 3.0, 25.0)
	var points := PackedVector3Array()
	for k in 25:
		var t := k / 24.0
		points.append(depuis.lerp(vers, t) + Vector3(0, 2.2 + 4.0 * hauteur * t * (1.0 - t), 0))
	var arc := MeshInstance3D.new()
	arc.mesh = _tube(points, 0.09)
	arc.material_override = _materiau(Color(COULEUR_TRANSMISSION, 0.75), 2.5)
	add_child(arc)
	var impulsion := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.45
	sphere.height = 0.9
	impulsion.mesh = sphere
	impulsion.material_override = _materiau(COULEUR_TRANSMISSION, 4.0)
	impulsion.position = points[0]
	add_child(impulsion)
	# Chaque animation appartient à son objet : la couche vidée en cours de route (nouveau run,
	# rejeu), elle s'arrête avec lui au lieu d'agir sur un objet libéré (17 déc.).
	var t := impulsion.create_tween()
	t.tween_method(func(x: float): impulsion.position = _le_long(points, x), 0.0, 1.0, 1.4)
	t.tween_callback(impulsion.queue_free)
	var fin := arc.create_tween()
	fin.tween_interval(3.0)
	fin.tween_callback(arc.queue_free)


func onde(centre: Vector3, couleur := COULEUR_TRANSMISSION) -> void:
	## Onde au sol autour d'un habitant qui parle dans un lieu (canal « zone »).
	transmissions += 1
	var anneau := MeshInstance3D.new()
	var tore := TorusMesh.new()
	tore.inner_radius = 0.9
	tore.outer_radius = 1.1
	anneau.mesh = tore
	anneau.material_override = _materiau(Color(couleur, 0.8), 2.5)
	anneau.position = centre + Vector3(0, HAUTEUR + 0.05, 0)
	anneau.scale = Vector3(1, 0.2, 1)
	add_child(anneau)
	var t := anneau.create_tween()  # s'arrête avec l'anneau si la couche est vidée
	t.tween_property(anneau, "scale", Vector3(5, 0.2, 5), 1.6)
	t.tween_callback(anneau.queue_free)


# --- regroupements et réseau --------------------------------------------------------------------


func regroupements(presents: Dictionary, aires: Dictionary, noms: Callable) -> void:
	## `presents` : lieu -> [nombre, {sens: nombre}] ; un anneau autour des lieux fréquentés.
	for lieu in _regroupements.keys():
		if not presents.has(lieu) or int(presents[lieu][0]) < SEUIL_REGROUPEMENT:
			for n in _regroupements[lieu]:
				n.queue_free()
			_regroupements.erase(lieu)
	for lieu in presents:
		var n := int(presents[lieu][0])
		if n < SEUIL_REGROUPEMENT or not aires.has(lieu):
			continue
		var aire: Array = aires[lieu]
		var rayon: float = maxf(aire[1].x, aire[1].y) * 0.62 + 1.5
		if not _regroupements.has(lieu):
			var anneau := MeshInstance3D.new()
			var tore := TorusMesh.new()
			anneau.mesh = tore
			anneau.material_override = _materiau(Color(COULEUR_REGROUPEMENT, 0.85), 2.0)
			add_child(anneau)
			var l := Label3D.new()
			l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
			l.no_depth_test = true
			l.fixed_size = true
			l.pixel_size = 0.0004
			l.font_size = 30
			l.outline_size = 10
			l.modulate = Color("e9d5ff")
			l.outline_modulate = Color("2a1145")
			add_child(l)
			_regroupements[lieu] = [anneau, l]
		var r: Array = _regroupements[lieu]
		var tore2: TorusMesh = r[0].mesh
		tore2.inner_radius = rayon - 0.25
		tore2.outer_radius = rayon + 0.25
		r[0].position = aire[0] + Vector3(0, HAUTEUR, 0)
		r[0].scale = Vector3(1.0, 0.25, clampf(aire[1].y / aire[1].x, 0.45, 1.0) if aire[1].x > aire[1].y else 1.0)
		var sens: Dictionary = presents[lieu][1]
		var detail := ", ".join(sens.keys().map(func(s): return "%d %s" % [sens[s], s]))
		r[1].text = "%s · %d présents\n%s" % [noms.call(lieu), n, detail]
		r[1].position = aire[0] + Vector3(0, 1.2, aire[1].y / 2.0 + 3.0)  # devant, sous l'enseigne
		for nd in r:
			nd.visible = afficher_regroupements


func nombre_regroupements() -> int:
	return _regroupements.size()


func lien(a: String, b: String) -> void:
	## Un message de plus entre a et b (vue réseau) : direct, ou parole entendue dans un lieu.
	var cle := "%s|%s" % ([a, b] if a < b else [b, a])
	liens[cle] = int(liens.get(cle, 0)) + 1


func reseau(position_de: Callable) -> void:
	## Liens des messages échangés : arcs orange, plus épais quand ils sont répétés.
	if _reseau:
		_reseau.queue_free()
		_reseau = null
	if not afficher_reseau or liens.is_empty():
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var vide := true
	for cle in liens:
		var ids: PackedStringArray = cle.split("|")
		var a = position_de.call(ids[0])
		var b = position_de.call(ids[1])
		if a == null or b == null:
			continue
		var points := PackedVector3Array()
		var hauteur := clampf(a.distance_to(b) * 0.2, 2.0, 20.0)
		for k in 17:
			var t := k / 16.0
			points.append(a.lerp(b, t) + Vector3(0, 1.5 + 4.0 * hauteur * t * (1.0 - t), 0))
		_tube_dans(st, points, 0.14 + 0.06 * mini(int(liens[cle]), 5))
		vide = false
	if vide:
		return
	_reseau = MeshInstance3D.new()
	_reseau.mesh = st.commit()
	_reseau.material_override = _materiau(COULEUR_RESEAU, 2.2)
	add_child(_reseau)


func reseau_visible() -> bool:
	return _reseau != null


# --- géométrie ----------------------------------------------------------------------------------


func _ruban(polylignes: Array, largeur: float, tirets: bool) -> ArrayMesh:
	## Ruban plat posé au sol le long de chaque polyligne ; en tirets de 1,6 m (pas de 2,8 m).
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for points in polylignes:
		for k in range(1, points.size()):
			var a: Vector3 = points[k - 1]
			var b: Vector3 = points[k]
			var l := a.distance_to(b)
			if l < 0.01:
				continue
			if not tirets:
				_quad(st, a, b, largeur)
				continue
			var t := 0.0
			while t < l:
				_quad(st, a.lerp(b, t / l), a.lerp(b, minf(t + 1.6, l) / l), largeur)
				t += 2.8
	return st.commit()


func _quad(st: SurfaceTool, a: Vector3, b: Vector3, largeur: float) -> void:
	var d := (b - a)
	d.y = 0
	if d.length() < 0.001:
		return
	var n := Vector3(-d.z, 0, d.x).normalized() * largeur / 2.0
	var h := Vector3(0, HAUTEUR, 0)
	var p := [a + n + h, a - n + h, b - n + h, b + n + h]
	for i in [0, 1, 2, 0, 2, 3]:
		st.set_normal(Vector3.UP)
		st.add_vertex(p[i])


func _tube(points: PackedVector3Array, rayon: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_tube_dans(st, points, rayon)
	return st.commit()


func _tube_dans(st: SurfaceTool, points: PackedVector3Array, rayon: float) -> void:
	## Tube à section carrée (deux rubans croisés) : léger, lisible sous tous les angles.
	for k in range(1, points.size()):
		var a := points[k - 1]
		var b := points[k]
		var d := (b - a).normalized()
		var cote := d.cross(Vector3.UP).normalized() * rayon
		if cote.length() < 0.001:
			cote = Vector3(rayon, 0, 0)
		var haut := cote.cross(d).normalized() * rayon
		for off in [cote, haut]:
			var p := [a + off, a - off, b - off, b + off]
			for i in [0, 1, 2, 0, 2, 3]:
				st.add_vertex(p[i])


func _le_long(points: PackedVector3Array, x: float) -> Vector3:
	var f := x * (points.size() - 1)
	var k := mini(int(f), points.size() - 2)
	return points[k].lerp(points[k + 1], f - k)


func _repere(p: Vector3) -> Node3D:
	## Anneau cyan posé sur la destination, avec un petit losange qui flotte au-dessus.
	var racine := Node3D.new()
	racine.position = p
	add_child(racine)
	var anneau := MeshInstance3D.new()
	var tore := TorusMesh.new()
	tore.inner_radius = 0.7
	tore.outer_radius = 0.95
	anneau.mesh = tore
	anneau.scale = Vector3(1, 0.3, 1)
	anneau.position.y = HAUTEUR
	anneau.material_override = _materiau(COULEUR_TRAJET, 2.0)
	racine.add_child(anneau)
	var losange := MeshInstance3D.new()
	var prisme := PrismMesh.new()
	prisme.size = Vector3(0.6, 0.7, 0.6)
	losange.mesh = prisme
	losange.rotation_degrees.x = 180
	losange.position.y = 2.6
	losange.material_override = _materiau(COULEUR_TRAJET, 2.0)
	racine.add_child(losange)
	var t := losange.create_tween().set_loops()
	t.tween_property(losange, "position:y", 3.1, 0.6).set_trans(Tween.TRANS_SINE)
	t.tween_property(losange, "position:y", 2.6, 0.6).set_trans(Tween.TRANS_SINE)
	return racine


func _materiau(couleur: Color, emission := 0.0) -> StandardMaterial3D:
	var cle := "%s-%s" % [couleur.to_html(), emission]
	if not _materiaux.has(cle):
		var m := StandardMaterial3D.new()
		m.albedo_color = couleur
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.cull_mode = BaseMaterial3D.CULL_DISABLED
		if emission > 0.0:
			m.emission_enabled = true
			m.emission = Color(couleur, 1.0)
			m.emission_energy_multiplier = emission
		if couleur.a < 1.0:
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_materiaux[cle] = m
	return _materiaux[cle]
