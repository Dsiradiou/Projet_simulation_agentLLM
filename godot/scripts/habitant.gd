# Un habitant de la station : la représentation d'un agent de la simulation.
#
# - la pastille sous ses pieds donne le sens qu'il attribue au produit (couleurs de Decor) ;
# - un petit flacon flotte au-dessus de sa tête s'il utilise le produit (porteur) ;
# - une bulle montre ses messages ; un geste « oui » ou « non » accompagne ses décisions ;
# - il marche jusqu'à sa nouvelle zone quand il se déplace, par les rues dans une ville (le trajet
#   est calculé par la scène, `rues.gd`) ; il garde l'historique de ses parcours ;
# - vu de loin, un marqueur à la couleur de son sens flotte au-dessus de lui (cerclé d'or s'il est
#   porteur), pour que 120 agents restent lisibles en vue globale (1er déc.) ;
# - un clic le sélectionne pour l'inspection (signal `clique`).
class_name Habitant
extends Node3D

signal clique(habitant: Habitant)
signal arrive(habitant: Habitant)

const MODELES := [
	"female-a", "male-a", "female-b", "male-b", "female-c", "male-c",
	"female-d", "male-d", "female-e", "male-e", "female-f", "male-f",
]
const VITESSE := 4.0
const SENS_INCONNU := Color("ffffff")
const PARCOURS_MAX := 30  # parcours gardés pour l'historique (un par déplacement)
const DISTANCE_MARQUEUR := 70.0  # au-delà, le marqueur de loin s'affiche

var agent_id := ""
var role := ""
var palier := ""
var zone := ""
var sens := ""
var porteur := false
var decisions: Array[Dictionary] = []  # dernières décisions reçues (inspection, y compris en rejeu)
var messages: Array[Dictionary] = []  # derniers messages envoyés
var notoriete := -1.0  # notoriété A et lassitude L (étape 16) ; -1 : pas suivies dans ce run
var lassitude := -1.0
var souvenirs: Array[Dictionary] = []  # derniers souvenirs retenus (agent.souvenir, étape 16)
var etat := "immobile"  # immobile, en_marche, arrive (arrivé depuis moins de quelques secondes)
var depuis := ""  # lieu quitté par le dernier déplacement
var destination := ""  # lieu visé par le déplacement en cours ou le dernier
var quartier := ""  # premier quartier (domicile_k) où on l'a vu : là où il habite
var parcours: Array[Dictionary] = []  # {jour, depuis, vers, points} du plus récent au plus ancien
var trajet := PackedVector3Array()  # trajet en cours

var _modele: Node3D
var _lecteur: AnimationPlayer
var _pastille: MeshInstance3D
var _flacon: Node3D
var _bulle: Label3D
var _selection: MeshInstance3D
var _deplacement: Tween
var _bulle_tween: Tween
var _marqueur: MeshInstance3D
var _anneau_porteur: MeshInstance3D
var _materiau_de: Callable
var _pulsation: Tween
var _forme: CollisionShape3D  # zone cliquable : grandit avec le marqueur, vue de loin


func configurer(id: String, materiau_de: Callable) -> void:
	agent_id = id
	name = id
	var nom: String = MODELES[abs(hash(id)) % MODELES.size()]
	_modele = load("res://assets/kenney_personnages/character-%s.glb" % nom).instantiate()
	_modele.scale = Vector3.ONE * 2.0
	add_child(_modele)
	_lecteur = _modele.find_child("AnimationPlayer", true, false)
	for anim in ["idle", "walk", "sit", "emote-yes", "emote-no"]:
		if _lecteur and _lecteur.has_animation(anim):
			_lecteur.get_animation(anim).loop_mode = Animation.LOOP_LINEAR if anim in ["idle", "walk", "sit"] else Animation.LOOP_NONE
	_jouer("idle")

	_materiau_de = materiau_de
	_pastille = _disque(0.6, 0.04, materiau_de.call(SENS_INCONNU, 0.4))
	_marqueur = MeshInstance3D.new()
	var boule := SphereMesh.new()
	boule.radius = 0.5
	boule.height = 1.0
	boule.radial_segments = 12
	boule.rings = 6
	_marqueur.mesh = boule
	_marqueur.position.y = 3.2
	_marqueur.material_override = materiau_de.call(SENS_INCONNU, 1.2)
	_marqueur.visible = false
	add_child(_marqueur)
	_anneau_porteur = MeshInstance3D.new()
	var tore := TorusMesh.new()
	tore.inner_radius = 0.55
	tore.outer_radius = 0.78
	tore.rings = 12
	tore.ring_segments = 6
	_anneau_porteur.mesh = tore
	_anneau_porteur.rotation_degrees.x = 90
	_anneau_porteur.material_override = materiau_de.call(Color("ffc83d"), 2.0)
	_anneau_porteur.visible = false
	_marqueur.add_child(_anneau_porteur)
	_selection = _disque(1.05, 0.02, materiau_de.call(Color("3fe0ff", 0.85), 2.2))  # halo de sélection
	_selection.visible = false

	_flacon = Node3D.new()
	_flacon.position.y = 2.35
	add_child(_flacon)
	var corps := MeshInstance3D.new()
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.12
	capsule.height = 0.42
	corps.mesh = capsule
	corps.material_override = materiau_de.call(Color("ffb627"), 0.8)
	_flacon.add_child(corps)
	var bouchon := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.07
	cyl.bottom_radius = 0.07
	cyl.height = 0.12
	bouchon.mesh = cyl
	bouchon.position.y = 0.26
	bouchon.material_override = materiau_de.call(Color("2f86c6"), 0.4)
	_flacon.add_child(bouchon)
	_flacon.visible = false

	_bulle = Label3D.new()
	_bulle.position.y = 3.0
	_bulle.font_size = 64
	_bulle.outline_size = 22
	_bulle.pixel_size = 0.01
	_bulle.width = 700
	_bulle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_bulle.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_bulle.no_depth_test = true
	_bulle.modulate = Color("ffffff")
	_bulle.outline_modulate = Color("1d2333")
	_bulle.visible = false
	add_child(_bulle)

	# Zone cliquable pour l'inspection (D2).
	var aire := Area3D.new()
	aire.input_ray_pickable = true
	var forme := CollisionShape3D.new()
	var cap := CapsuleShape3D.new()
	cap.radius = 0.55
	cap.height = 2.0
	forme.shape = cap
	forme.position.y = 1.0
	_forme = forme
	aire.add_child(forme)
	aire.input_event.connect(_sur_entree)
	add_child(aire)


func _process(delta: float) -> void:
	if _flacon.visible:
		_flacon.rotate_y(delta * 1.8)


# --- mises à jour venues du flux ----------------------------------------------------------------


func definir_sens(nouveau: String, couleur: Color, materiau_de: Callable) -> void:
	sens = nouveau
	_pastille.material_override = materiau_de.call(couleur, 0.6)
	_marqueur.material_override = materiau_de.call(couleur, 1.2)


func definir_porteur(valeur: bool) -> void:
	porteur = valeur
	_flacon.visible = valeur
	_anneau_porteur.visible = valeur


func regler_vue(distance: float, echelle: float) -> void:
	## Vu de loin : marqueur au-dessus de la tête, grossi avec le recul de la caméra.
	_marqueur.visible = distance > DISTANCE_MARQUEUR
	var cap := _forme.shape as CapsuleShape3D
	if _marqueur.visible:
		_marqueur.scale = Vector3.ONE * echelle
		_marqueur.position.y = 2.2 + echelle * 0.6
		_anneau_porteur.rotation_degrees.x = 90
		cap.radius = 0.55 * echelle  # on clique sur le marqueur comme sur le personnage
		cap.height = maxf(2.0 * cap.radius, _marqueur.position.y + echelle * 0.6)
	else:
		cap.radius = 0.55
		cap.height = 2.0
	_forme.position.y = cap.height / 2.0


func marqueur_visible() -> bool:
	return _marqueur.visible


func reagir(action: String) -> void:
	## Geste qui accompagne une décision : adopter, rejeter, ou rien de visible.
	if action in ["acheter", "appliquer", "recommander"]:
		_geste("emote-yes")
	elif action in ["abandonner", "critiquer"]:
		_geste("emote-no")


func parler(texte: String, couleur := Color.WHITE, duree := 5.0) -> void:
	_bulle.text = texte.left(90)
	_bulle.modulate = couleur
	_bulle.visible = true
	if _bulle_tween:
		_bulle_tween.kill()
	_bulle_tween = create_tween()
	_bulle_tween.tween_interval(duree)
	_bulle_tween.tween_callback(func(): _bulle.visible = false)


func aller_vers(cible: Vector3, instantane := false) -> void:
	suivre_chemin(PackedVector3Array([position, cible]), instantane)


func suivre_chemin(points: PackedVector3Array, instantane := false, duree_max := 0.0) -> void:
	## Marche le long des points (le premier est sa position) ; `duree_max` borne la durée de la
	## marche (0 : à pas normal), pour qu'un trajet finisse avant le jour suivant d'un rejeu.
	if _deplacement:
		_deplacement.kill()
	if instantane or points.size() < 2:
		position = points[points.size() - 1] if points.size() > 0 else position
		trajet = PackedVector3Array()
		etat = "immobile"
		return
	var longueur := 0.0
	for k in range(1, points.size()):
		longueur += points[k - 1].distance_to(points[k])
	if longueur < 0.05:
		return
	trajet = points
	etat = "en_marche"
	_jouer("walk")
	var duree := longueur / VITESSE
	if duree_max > 0.0:
		duree = minf(duree, duree_max)
	_deplacement = create_tween()
	_deplacement.tween_method(_avancer.bind(points, longueur), 0.0, 1.0, duree)
	_deplacement.tween_callback(_arriver)


func noter_parcours(jour: int, de: String, vers: String, points: PackedVector3Array) -> void:
	depuis = de
	destination = vers
	if points.size() >= 2:
		parcours.push_front({"jour": jour, "depuis": de, "vers": vers, "points": points})
		if parcours.size() > PARCOURS_MAX:
			parcours.resize(PARCOURS_MAX)


func _avancer(x: float, points: PackedVector3Array, longueur: float) -> void:
	var reste := x * longueur
	for k in range(1, points.size()):
		var l := points[k - 1].distance_to(points[k])
		if reste <= l or k == points.size() - 1:
			var p := points[k - 1].lerp(points[k], clampf(reste / maxf(l, 0.001), 0.0, 1.0))
			var cap := Vector3(points[k].x, position.y, points[k].z)
			position = p
			if p.distance_to(cap) > 0.05:
				look_at(cap, Vector3.UP, true)
			return
		reste -= l


func _arriver() -> void:
	_jouer("idle")
	trajet = PackedVector3Array()
	etat = "arrive"
	arrive.emit(self)
	var t := create_tween()
	t.tween_interval(4.0)
	t.tween_callback(func(): if etat == "arrive": etat = "immobile")


func selectionner(oui: bool) -> void:
	## Halo cyan qui pulse sous l'agent sélectionné (spécifications visuelles §5).
	_selection.visible = oui
	if _pulsation:
		_pulsation.kill()
		_pulsation = null
	_selection.scale = Vector3.ONE
	if oui:
		_pulsation = create_tween().set_loops()
		_pulsation.tween_property(_selection, "scale", Vector3(1.35, 1, 1.35), 0.6).set_trans(Tween.TRANS_SINE)
		_pulsation.tween_property(_selection, "scale", Vector3.ONE, 0.6).set_trans(Tween.TRANS_SINE)


# --- interne ------------------------------------------------------------------------------------


func _disque(rayon: float, hauteur: float, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = rayon
	mesh.bottom_radius = rayon
	mesh.height = hauteur
	mi.mesh = mesh
	mi.material_override = mat
	mi.position.y = 0.03
	add_child(mi)
	return mi


func _jouer(anim: String) -> void:
	if _lecteur and _lecteur.has_animation(anim):
		_lecteur.play(anim)


func _geste(anim: String) -> void:
	if _deplacement and _deplacement.is_running():
		return  # ne pas interrompre une marche
	_jouer(anim)
	if _lecteur and _lecteur.has_animation(anim):
		var t := create_tween()
		t.tween_interval(_lecteur.get_animation(anim).length)
		t.tween_callback(func(): _jouer("idle"))


func _sur_entree(_camera: Node, evenement: InputEvent, _pos: Vector3, _normale: Vector3, _forme: int) -> void:
	if evenement is InputEventMouseButton and evenement.pressed and evenement.button_index == MOUSE_BUTTON_LEFT:
		clique.emit(self)
