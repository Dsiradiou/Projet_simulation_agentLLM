# Mini-carte (1er déc., spécifications visuelles §8) : la ville vue de dessus, pour situer le
# cadrage de la caméra. Mer, rues, lieux à la couleur de leur type, habitants à la couleur de leur
# sens, et le trapèze du sol que voit la caméra. Un clic recentre la caméra (signal `aller_a`).
#
# Elle ne lit que l'état de la scène (décor, habitants, caméra) : aucune logique de simulation.
class_name MiniCarte
extends Control

signal aller_a(point: Vector2)

var decor: Decor
var habitants := {}
var champ := PackedVector2Array()  # sol vu par la caméra (x, z), quatre coins
var _cadre := Rect2(-60, -60, 120, 75)  # étendue montrée (x, z)


func _ready() -> void:
	custom_minimum_size = Vector2(250, 170)
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP


func recadrer() -> void:
	## Étendue montrée : toute la ville, avec la plage, et une petite marge.
	if decor == null or decor.lieux.is_empty():
		return
	var b := decor.bornes()
	b = b.merge(Rect2(b.position.x, 0, 1, 18)).grow(14.0)
	# Même rapport que le contrôle, pour ne pas déformer la ville.
	var rapport := custom_minimum_size.x / custom_minimum_size.y
	if b.size.x / b.size.y > rapport:
		var h := b.size.x / rapport
		b = Rect2(b.position.x, b.get_center().y - h / 2.0, b.size.x, h)
	else:
		var w := b.size.y * rapport
		b = Rect2(b.get_center().x - w / 2.0, b.position.y, w, b.size.y)
	_cadre = b
	queue_redraw()


func vers_ecran(p: Vector2) -> Vector2:
	return (p - _cadre.position) / _cadre.size * size


func vers_monde(e: Vector2) -> Vector2:
	return _cadre.position + e / size * _cadre.size


func _gui_input(evenement: InputEvent) -> void:
	if evenement is InputEventMouseButton and evenement.pressed and evenement.button_index == MOUSE_BUTTON_LEFT:
		aller_a.emit(vers_monde(evenement.position))
		accept_event()


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("86cf62"))
	var mer := vers_ecran(Vector2(0, 15.5)).y
	if mer < size.y:
		draw_rect(Rect2(0, mer, size.x, size.y - mer), Color("2cc3d6"))
	var sable := vers_ecran(Vector2(0, 6.5)).y
	if sable < mer:
		draw_rect(Rect2(0, sable, size.x, mer - sable), Color("f6e2b0"))
	if decor == null:
		return
	var echelle := size.x / _cadre.size.x
	for r in decor.segments_rues():
		draw_line(vers_ecran(r[0]), vers_ecran(r[1]), Color("d8c7a1") if r[2] else Color("5d6a7c"), maxf(1.5, Decor.LARGEUR_ROUTE * echelle))
	for lieu in decor.lieux:
		var c: Vector3 = decor.centre_zone(lieu)
		var t: Vector2 = decor.aires[lieu][1]
		var couleur: Color = Decor.COULEURS_TYPE.get(Decor.type_de(lieu), Color.WHITE)
		var centre := vers_ecran(Vector2(c.x, c.z))
		var demi := Vector2(maxf(3.0, t.x * echelle / 2.0), maxf(3.0, t.y * echelle / 2.0))
		draw_rect(Rect2(centre - demi, demi * 2.0), couleur)
		draw_rect(Rect2(centre - demi, demi * 2.0), couleur.darkened(0.5), false, 1.0)
	for h in habitants.values():
		if not is_instance_valid(h):
			continue
		var p := vers_ecran(Vector2(h.position.x, h.position.z))
		var couleur: Color = Decor.COULEURS_SENS.get(h.sens, Color.WHITE)
		draw_circle(p, 2.2, Color(0.08, 0.1, 0.16))
		draw_circle(p, 1.6, couleur)
	if champ.size() == 4:
		var coins := PackedVector2Array()
		for p in champ:
			coins.append(vers_ecran(p))
		coins.append(coins[0])
		draw_polyline(coins, Color(1, 1, 1, 0.95), 1.5)
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.08, 0.1, 0.16), false, 2.0)
