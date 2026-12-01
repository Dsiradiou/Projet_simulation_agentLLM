# Rejoue dans la scène un run exporté en JSON lignes (un événement par ligne, tel que le pont les
# envoie), sans pont ni Kafka, puis enregistre une capture (1er déc.) : sert aux captures de
# contrôle et de documentation quand le pont ne tourne pas. Un jour par `--pas` secondes.
# Export, une ligne par événement : python -c "from replay.rejeu import charger; from bus import
#   events as ev; print(chr(10).join(ev.encode(e).decode() for e in charger('<run_id>')))" > run.jsonl
# Usage : godot --path godot --script res://outils/rejouer_fichier.gd -- <run.jsonl> <capture.png>
#   [--jusqu_au 20] [--pas 0.6] [--vue global|suivi|interactions] [--agent <agent_id>]
#   [--reseau] [--historique] [--quartier] [--distance 80] [--duree 30]
extends SceneTree


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var options := {"--jusqu_au": "999", "--pas": "0.6", "--vue": "global", "--agent": "", "--distance": "", "--duree": "0"}
	for i in args.size() - 1:
		if options.has(args[i]):
			options[args[i]] = args[i + 1]
	var lignes := FileAccess.get_file_as_string(args[0]).split("\n", false)
	var monde: Node3D = load("res://scenes/monde.tscn").instantiate()
	root.add_child(monde)
	await process_frame
	monde.pont.set_process(false)
	monde.menu.fermer()
	monde.ui.afficher_connexion("rejeu d'un fichier", true)
	var fin := int(options["--jusqu_au"])
	var pas := float(options["--pas"])
	monde._mode = "rejeu (fichier)"
	for ligne in lignes:
		var d: Dictionary = JSON.parse_string(ligne)
		if d.get("type") == "horloge.pas":
			if int(d["payload"]["jour"]) > fin:
				break
			await create_timer(pas).timeout
		monde._sur_message(d)
		if d.get("type") == "monde.plan":
			monde._duree_jours = int(options["--duree"])
	if args.has("--reseau"):
		monde.ui.cocher("reseau", true)
		monde.regler("reseau", true)
	if args.has("--historique"):
		monde.ui.cocher("historique", true)
		monde.regler("historique", true)
	if options["--agent"] != "" and monde.habitants.has(options["--agent"]):
		monde._selectionner(monde.habitants[options["--agent"]])
	monde.definir_vue(options["--vue"])
	if args.has("--quartier"):
		monde.quartier_suivant()
	if options["--distance"] != "":
		monde._distance = float(options["--distance"])
		monde._placer_camera()
	await create_timer(pas * 0.8).timeout
	await RenderingServer.frame_post_draw
	_enregistrer(root.get_texture().get_image(), args[1])
	quit()


func _enregistrer(image: Image, chemin: String) -> void:
	## PNG, ou JPEG (plus léger, pour la documentation) si le chemin finit par .jpg.
	if chemin.ends_with(".jpg"):
		image.save_jpg(chemin, 0.88)
	else:
		image.save_png(chemin)
