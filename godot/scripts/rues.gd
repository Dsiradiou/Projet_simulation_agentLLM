# Graphe des rues de la ville (1er déc., spécifications visuelles §5) : les habitants qui changent
# de lieu marchent par les rues au lieu de traverser les pâtés de maisons en ligne droite.
#
# Le graphe est tiré des routes publiées dans `monde.plan` (et de la promenade du front de mer que
# trace le décor) : chaque croisement devient un nœud, chaque tronçon entre deux nœuds une arête.
# Un trajet part du point de rue le plus proche du départ, suit le plus court chemin (A*) et quitte
# la rue au point le plus proche de l'arrivée.
#
# Visualisation seule : la simulation ne connaît qu'un lieu par jour (`agent.deplacement`), pas de
# chemin. Le trajet dessiné est calculé ici, et la légende le dit (« trajet calculé par la scène »).
class_name Rues
extends RefCounted

const TOLERANCE := 0.6  # deux extrémités plus proches que ceci sont le même carrefour

var _astar := AStar2D.new()
var _aretes: Array = []  # [id_a, id_b] de chaque tronçon
var _prochain := 0


func construire(segments: Array) -> void:
	## `segments` : [début (Vector2), fin (Vector2), ...] ; seuls les deux premiers comptent.
	_astar.clear()
	_aretes.clear()
	_prochain = 0
	var coupes: Array = []  # par segment : abscisses (0..1) des points de coupe
	for s in segments:
		coupes.append([0.0, 1.0])
	for i in segments.size():
		var a: Vector2 = segments[i][0]
		var b: Vector2 = segments[i][1]
		for j in range(i + 1, segments.size()):
			var c: Vector2 = segments[j][0]
			var d: Vector2 = segments[j][1]
			var x = Geometry2D.segment_intersects_segment(a, b, c, d)
			if x != null:
				coupes[i].append(_abscisse(a, b, x))
				coupes[j].append(_abscisse(c, d, x))
				continue
			# Carrefour en T : l'extrémité d'une rue s'arrête au bord de l'autre (arrondis à 0,1 m).
			for paire in [[c, i, a, b], [d, i, a, b], [a, j, c, d], [b, j, c, d]]:
				var p: Vector2 = paire[0]
				var q := Geometry2D.get_closest_point_to_segment(p, paire[2], paire[3])
				if p.distance_to(q) < TOLERANCE * 2.0:
					coupes[paire[1]].append(_abscisse(paire[2], paire[3], q))
	for i in segments.size():
		var a: Vector2 = segments[i][0]
		var b: Vector2 = segments[i][1]
		var ts: Array = coupes[i]
		ts.sort()
		var precedent := -1
		for t in ts:
			var id := _noeud(a.lerp(b, t))
			if precedent >= 0 and precedent != id:
				_astar.connect_points(precedent, id)
				_aretes.append([precedent, id])
			precedent = id


func est_vide() -> bool:
	return _aretes.is_empty()


func aretes() -> Array:
	## Tronçons du graphe, en paires de points (tests, mini-carte).
	return _aretes.map(func(e): return [_astar.get_point_position(e[0]), _astar.get_point_position(e[1])])


func chemin(depart: Vector2, arrivee: Vector2) -> PackedVector2Array:
	## Points du trajet, départ et arrivée compris ; en ligne droite s'il n'y a pas de rue.
	var trajet := PackedVector2Array([depart])
	if _aretes.is_empty():
		trajet.append(arrivee)
		return trajet
	var e1 := _arete_proche(depart)
	var e2 := _arete_proche(arrivee)
	var p1: Vector2 = e1[1]
	var p2: Vector2 = e2[1]
	trajet.append(p1)
	if e1[0] != e2[0]:
		# Deux nœuds provisoires, reliés aux bouts de leur tronçon, le temps d'une recherche.
		var n1 := _provisoire(p1, _aretes[e1[0]])
		var n2 := _provisoire(p2, _aretes[e2[0]])
		var ids := _astar.get_id_path(n1, n2)
		for k in range(1, ids.size() - 1):
			trajet.append(_astar.get_point_position(ids[k]))
		_astar.remove_point(n1)
		_astar.remove_point(n2)
	trajet.append(p2)
	trajet.append(arrivee)
	return _sans_doublons(trajet)


static func longueur(points: PackedVector2Array) -> float:
	var l := 0.0
	for k in range(1, points.size()):
		l += points[k - 1].distance_to(points[k])
	return l


# --- interne ------------------------------------------------------------------------------------


func _noeud(p: Vector2) -> int:
	var proche := _astar.get_closest_point(p) if _astar.get_point_count() > 0 else -1
	if proche >= 0 and _astar.get_point_position(proche).distance_to(p) < TOLERANCE:
		return proche
	var id := _prochain
	_prochain += 1
	_astar.add_point(id, p)
	return id


func _provisoire(p: Vector2, arete: Array) -> int:
	var id := _prochain
	_prochain += 1
	_astar.add_point(id, p)
	for bout in arete:
		_astar.connect_points(id, bout)
	return id


func _arete_proche(p: Vector2) -> Array:
	## [indice du tronçon, point le plus proche sur lui].
	var meilleur := [0, Vector2.INF]
	var d_min := INF
	for k in _aretes.size():
		var a := _astar.get_point_position(_aretes[k][0])
		var b := _astar.get_point_position(_aretes[k][1])
		var q := Geometry2D.get_closest_point_to_segment(p, a, b)
		var d := p.distance_squared_to(q)
		if d < d_min:
			d_min = d
			meilleur = [k, q]
	return meilleur


static func _abscisse(a: Vector2, b: Vector2, p: Vector2) -> float:
	var l2 := a.distance_squared_to(b)
	return 0.0 if l2 < 0.0001 else clampf((p - a).dot(b - a) / l2, 0.0, 1.0)


static func _sans_doublons(points: PackedVector2Array) -> PackedVector2Array:
	var r := PackedVector2Array()
	for p in points:
		if r.is_empty() or r[r.size() - 1].distance_to(p) > 0.05:
			r.append(p)
	return r
