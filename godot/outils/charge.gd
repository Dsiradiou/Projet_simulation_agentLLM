# Mesure de fluidité de la scène (1er déc.) : une ville publiée par la simulation (`monde.plan` en
# JSON), N habitants qui changent tous de lieu chaque seconde (le pire cas d'un rejeu à 1 jour par
# seconde) et quelques messages, pendant une durée donnée. Affiche les images par seconde moyennes
# et minimales. À lancer avec une fenêtre (pas en --headless : il faut un rendu).
# Usage : godot --path godot --script res://outils/charge.gd -- <plan.json> [agents=120] [secondes=20] [capture.png]
extends SceneTree

const SENS := ["efficace", "tendance", "banal", "depasse"]


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var plan: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	var n := int(args[1]) if args.size() > 1 else 120
	var duree := float(args[2]) if args.size() > 2 else 20.0
	var capture: String = args[3] if args.size() > 3 else ""
	var monde: Node3D = load("res://scenes/monde.tscn").instantiate()
	root.add_child(monde)
	await process_frame
	monde.pont.set_process(false)
	monde.menu.fermer()
	monde._sur_message({"type": "monde.plan", "payload": plan})
	var lieux: Array = plan["lieux"]
	var hasard := RandomNumberGenerator.new()
	hasard.seed = 3
	for i in n:
		var zone: String = lieux[hasard.randi() % lieux.size()]
		monde._sur_message({"type": "agent.decision", "source_agent_id": "agent_%03d" % i, "zone": zone, "payload": {"sens": SENS[hasard.randi() % 4], "action": "ignorer", "porteur": hasard.randf() < 0.3, "moteur": "regle", "palier": null, "justification": "Charge.", "appel_llm": null}})
	var mesures: Array[float] = []
	var debut := Time.get_ticks_msec()
	var t := 0.0
	var prochain := 0.0
	var jour := 1
	while t < duree:
		await process_frame
		t = (Time.get_ticks_msec() - debut) / 1000.0
		if t >= prochain:
			prochain += 1.0
			jour += 1
			monde._sur_message({"type": "horloge.pas", "payload": {"jour": jour}})
			for i in n:
				var h = monde.habitants["agent_%03d" % i]
				var vers: String = lieux[hasard.randi() % lieux.size()]
				if vers != h.zone:
					monde._sur_message({"type": "agent.deplacement", "source_agent_id": "agent_%03d" % i, "payload": {"depuis": h.zone, "vers": vers}})
			for k in 8:
				var a := "agent_%03d" % (hasard.randi() % n)
				var b := "agent_%03d" % (hasard.randi() % n)
				monde._sur_message({"type": "agent.message", "source_agent_id": a, "payload": {"canal": "direct", "contenu": "Essai de charge.", "destinataires": [b]}})
		if t > 2.0:
			mesures.append(Engine.get_frames_per_second())
	var somme := 0.0
	for m in mesures:
		somme += m
	print("charge : %d agents, %s, %d s : %.0f ips en moyenne, %.0f au plus bas" % [n, plan["ville"]["plan"], int(duree), somme / maxi(mesures.size(), 1), mesures.min() if mesures.size() > 0 else 0.0])
	if capture != "":
		await RenderingServer.frame_post_draw
		_enregistrer(root.get_texture().get_image(), capture)
	quit()


func _enregistrer(image: Image, chemin: String) -> void:
	## PNG, ou JPEG (plus léger, pour la documentation) si le chemin finit par .jpg.
	if chemin.ends_with(".jpg"):
		image.save_jpg(chemin, 0.88)
	else:
		image.save_png(chemin)
