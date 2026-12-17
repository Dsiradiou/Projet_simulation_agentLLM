# Test de la scène sans écran ni pont : on lui donne des messages du pont et on vérifie son état.
# Usage : godot --headless --path godot --script res://tests/test_monde.gd  (code de sortie 1 si échec)
extends SceneTree

var _echecs := 0


func verifier(condition: bool, message: String) -> void:
	if not condition:
		_echecs += 1
		printerr("ÉCHEC : ", message)


func _initialize() -> void:
	var monde: Node3D = load("res://scenes/monde.tscn").instantiate()
	root.add_child(monde)
	await process_frame
	var agents := [
		{"agent_id": "pharmacien_01", "role": "pharmacien", "palier": "grand", "zone": "pharmacie", "sens": "efficace", "porteur": "1"},
		{"agent_id": "sceptique_01", "role": "sceptique", "palier": "petit", "zone": "plage", "sens": "", "porteur": "0"},
	]
	# Sans run en cours, le pont envoie duree_jours: null (1er déc. : int(null) arrêtait l'instantané
	# avant l'ouverture du menu et l'application de la météo).
	monde._menu_au_demarrage = false  # pas de menu (il interrogerait le pont)
	monde._sur_message({"type": "pont.instantane", "run": null, "duree_jours": null, "meteo": {"conditions": "nuageux", "temperature_c": 22.0, "indice_uv": 4}, "agents": [], "zones": {}, "perturbations": []})
	verifier(monde._duree_jours == 0 and monde._meteo.begins_with("22 °C"), "un instantané sans durée va jusqu'au bout")
	monde._sur_message({"type": "pont.nouveau_run", "run_id": "r0", "duree_jours": null})
	verifier(monde._mode == "en direct", "un nouveau run sans durée est pris en compte")
	monde._sur_message({"type": "pont.instantane", "run": {"run_id": "r", "statut": "en_cours", "jour": 3}, "meteo": {"conditions": "canicule", "temperature_c": 35.0, "indice_uv": 10}, "agents": agents, "zones": {}, "perturbations": []})
	verifier(monde.habitants.size() == 2, "deux habitants après l'instantané")
	var ph = monde.habitants["pharmacien_01"]
	verifier(ph.zone == "pharmacie" and ph.porteur and ph.sens == "efficace", "fiche du pharmacien appliquée")
	verifier(ph._flacon.visible, "le flacon signale un porteur")

	var decision := {"type": "agent.decision", "source_agent_id": "sceptique_01", "zone": "plage", "payload": {"sens": "tendance", "action": "acheter", "porteur": true, "moteur": "llm", "palier": "petit", "justification": "Tout le monde en a.", "motif": "message", "sources": ["corpus:fiche-produit", "memoire:sceptique_01:j2"], "appel_llm": {"modele": "qwen3:1.7b", "duree_s": 0.8, "tokens_sortie": 90, "tentatives": 1}}}
	monde._sur_message(decision)
	var sc = monde.habitants["sceptique_01"]
	verifier(sc.sens == "tendance" and sc.porteur, "une décision change le sens et le porteur")
	verifier(sc.decisions.size() == 1 and sc.decisions[0]["justification"] == "Tout le monde en a.", "la décision est gardée pour l'inspection")

	monde._sur_message({"type": "agent.decision", "source_agent_id": "vendeur_03", "zone": "centre_commercial", "payload": {"sens": "banal", "action": "ignorer", "porteur": false, "moteur": "regle", "palier": null, "justification": "Règle de seuil.", "appel_llm": null}})
	verifier(monde.habitants.has("vendeur_03"), "un agent inconnu apparaît à sa première décision")
	verifier(monde.habitants["vendeur_03"].zone == "centre_commercial", "dans la zone de l'événement")

	monde._sur_message({"type": "agent.deplacement", "source_agent_id": "sceptique_01", "payload": {"depuis": "plage", "vers": "piscine"}})
	verifier(sc.zone == "piscine", "un déplacement change de zone")
	verifier(monde._place_de["sceptique_01"][0] == "piscine", "et réserve une place dans la nouvelle zone")

	monde._sur_message({"type": "agent.message", "source_agent_id": "sceptique_01", "payload": {"canal": "reseaux", "contenu": "Elle tient à la baignade.", "destinataires": []}})
	verifier(sc._bulle.visible and sc._bulle.text.begins_with("Elle tient"), "la bulle montre le message")
	verifier(monde.decor._ecran.text.contains("Elle tient"), "l'écran des réseaux affiche la publication")

	monde._sur_message({"type": "horloge.pas", "payload": {"jour": 4}})
	monde._sur_message({"type": "monde.perturbation", "zone": "plage", "payload": {"nature": "polemique", "description": "Une vidéo virale."}})
	verifier(monde.decor._halos["plage"].visible, "la zone perturbée est signalée")
	verifier(monde._jour == 4, "le jour avance avec l'horloge")

	monde._sur_message({"type": "agent.notoriete", "source_agent_id": "sceptique_01", "zone": "piscine", "payload": {"nature": "redecouverte", "notoriete": 0.45, "lassitude": 0.3}})
	monde._sur_message({"type": "agent.souvenir", "source_agent_id": "sceptique_01", "zone": "piscine", "payload": {"source": "bilan:sceptique_01:j14", "nature": "bilan", "jour": 14, "texte": "Semaine 2 : j'ai acheté.", "importance": 3}})
	verifier(sc.notoriete == 0.45 and sc.lassitude == 0.3, "la notoriété et la lassitude sont gardées")
	verifier(sc.souvenirs.size() == 1 and sc.souvenirs[0]["nature"] == "bilan", "le souvenir est gardé pour l'inspection")

	monde._selectionner(sc)
	var fiche: String = monde.ui._fiche_texte.text
	verifier(fiche.contains("sceptique_01") and fiche.contains("Tout le monde en a."), "la fiche montre la justification")
	verifier(fiche.contains("qwen3:1.7b"), "la fiche montre le modèle et le coût")
	verifier(fiche.contains("fiche-produit") and fiche.contains("J2"), "la fiche montre ce que l'agent avait lu et ses souvenirs")
	verifier(fiche.contains("Notoriété du produit : 45 %") and fiche.contains("Lassitude : 30 %"), "la fiche montre A et L")
	verifier(fiche.contains("semaine 2 : Semaine 2 : j'ai acheté."), "la fiche montre ce que l'agent a retenu")

	monde._sur_message({"type": "monde.stock", "zone": "pharmacie", "payload": {"produit": "marque", "quantite": 0}})
	verifier(monde.decor._stocks["pharmacie"].text == "Rupture de stock", "une rupture s'affiche au-dessus de la pharmacie")
	monde._sur_message({"type": "monde.stock", "zone": "pharmacie", "payload": {"produit": "marque", "quantite": 7}})
	verifier(monde.decor._stocks["pharmacie"].text.contains("7 flacons"), "le réassort s'affiche")

	# Étape 14 : indicateurs du service (B2), dans le panneau, la courbe et les jauges des zones.
	verifier(monde.ui._mesures.text.contains("non reçus"), "sans indicateurs, le panneau le dit")
	monde._sur_message({"type": "indicateur.valeur", "sim_time_occurred": 1439, "payload": {"nom": "sens_partage", "valeur": 0.42, "groupe": null, "repartition": {"efficace": 3, "banal": 1}}})
	monde._sur_message({"type": "indicateur.valeur", "sim_time_occurred": 2879, "payload": {"nom": "sens_partage", "valeur": 0.61, "groupe": null, "repartition": {"efficace": 3, "banal": 1}}})
	monde._sur_message({"type": "indicateur.valeur", "sim_time_occurred": 2879, "payload": {"nom": "information_mutuelle", "valeur": 0.3, "groupe": null}})
	monde._sur_message({"type": "indicateur.valeur", "sim_time_occurred": 2879, "payload": {"nom": "derives", "valeur": 0.05, "groupe": null}})
	verifier(monde.ui._mesures.text.contains("0.61") and monde.ui._mesures.text.contains("5 %"), "le panneau montre les valeurs du service")
	verifier(monde.ui._barres["efficace"][1].text.contains("75 %"), "la répartition vient du service")
	verifier(monde.ui.courbe.points("sens_partage") == 2, "la courbe garde une valeur par jour")
	monde._sur_message({"type": "indicateur.valeur", "zone": "plage", "sim_time_occurred": 2879, "payload": {"nom": "sens_partage", "valeur": 1.0, "groupe": "zone:plage", "repartition": {"tendance": 2}}})
	var jauge: Array = monde.decor.jauge("plage")
	verifier(jauge[1]["tendance"].visible and not jauge[1]["efficace"].visible, "la jauge de la plage montre ses sens")
	verifier((jauge[2] as Label3D).text.contains("C 1.00"), "et la convergence de la zone")
	monde._sur_message({"type": "horloge.fin_jour", "payload": {"jour": 2}})
	verifier(not jauge[1]["tendance"].visible, "une fin de jour remet les jauges à zéro")

	monde._sur_message({"type": "pont.nouveau_run", "run_id": "r2"})
	verifier(monde.habitants.is_empty(), "un nouveau run repart d'un monde vide")
	verifier(monde.ui.courbe.points("sens_partage") == 0, "et une courbe vide")

	# Étape 15 bis : effets visuels de la météo.
	var effets: EffetsMeteo = monde.decor.effets
	var bulletin := func(conditions: String) -> Dictionary:
		return {"type": "monde.meteo", "payload": {"conditions": conditions, "temperature_c": 24.0, "indice_uv": 5}}
	monde._sur_message(bulletin.call("pluie"))
	verifier(effets.etat == "pluie" and effets._pluie.emitting and not effets._chaleur.emitting, "la pluie tombe")
	verifier(effets.nuages_visibles() == 18, "le ciel se couvre")
	monde._sur_message({"type": "horloge.pas", "payload": {"jour": 5}})
	monde._sur_message({"type": "monde.perturbation", "payload": {"nature": "orage", "description": "Un orage éclate."}})
	monde._sur_message(bulletin.call("pluie"))
	verifier(effets.etat == "orage" and effets._orage and monde._meteo.contains("orage") and monde._conditions == "orage", "un orage injecté se voit, avec ses éclairs")
	var eclair: Node3D = effets._eclair()
	verifier(eclair.get_child_count() == 6, "un éclair descend en zigzag")
	monde._sur_message({"type": "horloge.pas", "payload": {"jour": 6}})
	monde._sur_message(bulletin.call("pluie"))
	verifier(effets.etat == "pluie", "le lendemain, une pluie ordinaire")
	monde._sur_message(bulletin.call("canicule"))
	verifier(effets.etat == "canicule" and effets._chaleur.emitting and not effets._pluie.emitting and effets.nuages_visibles() == 0, "la canicule fait onduler l'air, sans nuage")
	monde._sur_message(bulletin.call("ensoleille"))
	verifier(not effets._pluie.emitting and not effets._chaleur.emitting and effets.nuages_visibles() == 5, "beau temps : quelques nuages")
	monde._sur_message(bulletin.call("canicule"))

	# Étape 15 bis : décor construit d'après le plan du run, plusieurs zones d'un même type.
	verifier(monde.decor.est_d_origine(), "sans plan, les sept zones d'origine")
	var plan := ["pharmacie_1", "pharmacie_2", "plage_1", "plage_2", "plage_3", "piscine", "reseaux_sociaux", "centre_commercial", "terrain_sport", "domicile_1", "domicile_2"]
	monde._sur_message({"type": "monde.plan", "payload": {"lieux": plan}})
	var decor: Decor = monde.decor
	verifier(decor.lieux == plan and monde._places.has("plage_3"), "le plan construit une zone par lieu")
	verifier(decor.effets.etat == "canicule" and decor.effets._chaleur.emitting, "le décor reconstruit garde la météo du jour")
	verifier(decor.centre_zone("plage_2").x > decor.centre_zone("plage_1").x and decor.centre_zone("plage_2").z == decor.centre_zone("plage_1").z, "les plages se suivent le long de la côte")
	verifier(decor.centre_zone("domicile_2").z < decor.centre_zone("domicile_1").z, "les autres zones s'alignent vers l'intérieur")
	verifier(decor.nom_lieu("plage_2") == "Plage 2" and decor.nom_lieu("plage") == "Plage", "noms des exemplaires")
	verifier(decor._stocks.has("pharmacie_2") and decor._ecrans.size() == 1, "un stock par pharmacie, un écran par place des réseaux")
	monde._sur_message({"type": "agent.decision", "source_agent_id": "baigneur_occasionnel_01", "zone": "plage_2", "payload": {"sens": "banal", "action": "ignorer", "porteur": false, "moteur": "regle", "palier": null, "justification": "Règle.", "appel_llm": null}})
	var b = monde.habitants["baigneur_occasionnel_01"]
	verifier(b.zone == "plage_2" and monde._place_de["baigneur_occasionnel_01"][0] == "plage_2", "un habitant se place dans son exemplaire")
	monde._sur_message({"type": "agent.deplacement", "source_agent_id": "baigneur_occasionnel_01", "payload": {"depuis": "plage_2", "vers": "plage_3"}})
	verifier(b.zone == "plage_3", "et passe d'une plage à l'autre")
	monde._sur_message({"type": "monde.perturbation", "zone": "plage", "payload": {"nature": "polemique", "description": "Sur toutes les plages."}})
	verifier(decor._halos["plage_1"].visible and decor._halos["plage_3"].visible and not decor._halos["piscine"].visible, "une perturbation sur un type touche tous ses exemplaires")
	monde._sur_message({"type": "monde.perturbation", "zone": "pharmacie_2", "payload": {"nature": "rupture_stock", "description": "Rayon vide."}})
	verifier(decor._halos["pharmacie_2"].visible and not decor._halos["pharmacie_1"].visible, "sur un exemplaire, lui seul")
	monde._sur_message({"type": "monde.stock", "zone": "pharmacie_2", "payload": {"produit": "marque", "quantite": 0}})
	verifier(decor._stocks["pharmacie_2"].text == "Rupture de stock" and decor._stocks["pharmacie_1"].text == "", "le stock s'affiche sur son exemplaire")
	var proposees: Array = monde.ui.zones_proposees()
	verifier(proposees.count("plage") == 1 and proposees.has("plage_2") and proposees.has("piscine"), "l'injection propose un type entier ou un exemplaire")
	monde._sur_message({"type": "indicateur.valeur", "zone": "plage_2", "sim_time_occurred": 2879, "payload": {"nom": "sens_partage", "valeur": 1.0, "groupe": "zone:plage_2", "repartition": {"banal": 1}}})
	verifier(decor.jauge("plage_2")[1]["banal"].visible, "chaque exemplaire a sa jauge")
	monde._sur_message({"type": "pont.rejeu", "run_id": "ancien", "evenements": 3})
	verifier(decor.est_d_origine() and monde._places.has("plage"), "un rejeu sans plan retrouve les zones d'origine")

	# 10 nov. : ville à taille et plan choisis ; positions et routes viennent de la simulation
	# (petite ville linéaire, telle que la calcule sim/ville.py).
	var ville := {
		"taille": "petite", "plan": "lineaire",
		"positions": {"pharmacie": [72.0, -16.0], "plage": [0.0, 11.2], "piscine": [-36.0, -16.0], "reseaux_sociaux": [36.0, -16.0], "centre_commercial": [0.0, -16.0], "terrain_sport": [-72.0, -16.0], "domicile_1": [108.0, -16.0], "domicile_2": [-108.0, -16.0]},
		"routes": [[-126.0, -2.0, 126.0, -2.0]],
		"quartiers": {},
	}
	var lieux_ville := ["pharmacie", "plage", "piscine", "reseaux_sociaux", "centre_commercial", "terrain_sport", "domicile_1", "domicile_2"]
	monde._sur_message({"type": "monde.plan", "payload": {"lieux": lieux_ville, "ville": ville}})
	verifier(decor.lieux == lieux_ville and not decor.est_d_origine(), "la ville construit ses lieux")
	verifier(decor.centre_zone("domicile_1").is_equal_approx(Vector3(108.0, 0.0, -16.0)) and decor.centre_zone("terrain_sport").x == -72.0, "chaque lieu à la position calculée par la simulation")
	verifier(is_equal_approx(decor.centre_zone("plage").z, 11.2), "la plage reste sur la côte")
	verifier(decor.description_ville() == "Ville petite, plan linéaire", "le plan de la ville est nommé")
	verifier(decor.bornes().size.x > 200.0, "le cadre de la caméra couvre toute la ville")
	verifier(monde.ui._fil.text.contains("Ville petite, plan linéaire"), "le fil annonce la ville")
	monde._sur_message({"type": "agent.decision", "source_agent_id": "baigneur_occasionnel_01", "zone": "plage", "payload": {"sens": "banal", "action": "ignorer", "porteur": false, "moteur": "regle", "palier": null, "justification": "Règle.", "appel_llm": null}})
	monde._sur_message({"type": "agent.deplacement", "source_agent_id": "baigneur_occasionnel_01", "payload": {"depuis": "plage", "vers": "domicile_2"}})
	var habitant: Habitant = monde.habitants.get("baigneur_occasionnel_01")
	verifier(habitant != null, "l'habitant apparaît dans la ville")
	if habitant == null:
		quit(1)
		return
	verifier(habitant.zone == "domicile_2" and monde._place_de["baigneur_occasionnel_01"][0] == "domicile_2", "un habitant rentre dans son quartier")
	# 1er déc. : observation (spécifications visuelles). Le déplacement suit les rues, laisse un
	# trajet et un repère de destination, et entre dans l'historique de l'habitant.
	verifier(not monde.rues.est_vide(), "le graphe des rues est tiré du plan et de la promenade")
	verifier(habitant.etat == "en_marche" and habitant.destination == "domicile_2" and habitant.depuis == "plage", "l'habitant marche vers sa destination")
	verifier(habitant.parcours.size() == 1 and monde.traces.trajets_en_cours() == 1, "le trajet est dessiné et gardé pour l'historique")
	var trajet: PackedVector3Array = habitant.parcours[0]["points"]
	verifier(trajet.size() >= 4 and Array(trajet).slice(1, -1).all(func(p): return absf(p.z + 2.0) < 0.6 or absf(p.z - Decor.Z_PROMENADE) < 0.6), "il passe par les rues, pas à travers les pâtés de maisons")
	habitant._arriver()
	verifier(habitant.etat == "arrive" and monde.traces.trajets_en_cours() == 0, "arrivé, son trajet s'efface")
	var grille := Rues.new()
	grille.construire([[Vector2(-50, -30), Vector2(50, -30)], [Vector2(0, 0), Vector2(0, -60)], [Vector2(-50, -2), Vector2(-50, -30)]])
	var detour := grille.chemin(Vector2(-55, -5), Vector2(4, -55))
	verifier(grille.aretes().size() == 5, "les croisements coupent les rues en tronçons")
	verifier(detour.has(Vector2(-50, -30)) and detour.has(Vector2(0, -30)), "le chemin passe par les carrefours")
	verifier(monde._quand({"sim_time_occurred": 1440 + 510}).contains("J2 08:30"), "le journal donne l'heure simulée")
	# Transmissions : seulement pour un message émis ; liens de la vue réseau.
	for i in 3:
		monde._sur_message({"type": "agent.decision", "source_agent_id": "sceptique_0%d" % (i + 2), "zone": "pharmacie", "payload": {"sens": "tendance", "action": "ignorer", "porteur": false, "moteur": "regle", "palier": null, "justification": "Règle.", "appel_llm": null}})
	var avant: int = monde.traces.transmissions
	monde._sur_message({"type": "agent.message", "source_agent_id": "sceptique_02", "sim_time_occurred": 2000, "payload": {"canal": "direct", "contenu": "Tu l'as essayée ?", "destinataires": ["sceptique_03"]}})
	verifier(monde.traces.transmissions == avant + 1 and monde.traces.liens.get("sceptique_02|sceptique_03") == 1, "un message direct trace un arc et un lien")
	monde._sur_message({"type": "agent.message", "source_agent_id": "sceptique_04", "payload": {"canal": "zone", "contenu": "Elle sent bon.", "destinataires": []}})
	verifier(monde.traces.transmissions == avant + 2, "une parole dans un lieu fait une onde")
	verifier(monde.traces.liens.get("sceptique_03|sceptique_04") == 1 and monde.traces.liens.get("sceptique_02|sceptique_04") == 1, "et relie l'orateur à ceux qui sont dans le lieu")
	monde.regler("reseau", true)
	verifier(monde.traces.reseau_visible(), "la vue réseau montre les liens échangés")
	monde.regler("reseau", false)
	verifier(not monde.traces.reseau_visible(), "et se masque")
	# Modes d'observation.
	monde.definir_vue("interactions")
	verifier(monde.vue == "interactions" and monde.traces.nombre_regroupements() == 1, "les interactions montrent le regroupement de la pharmacie")
	verifier(monde.presents()["pharmacie"][0] == 3 and monde.presents()["pharmacie"][1]["tendance"] == 3, "avec ses présents et leurs sens")
	monde._selectionner(monde.habitants["sceptique_02"])
	monde.definir_vue("suivi")
	verifier(monde.vue == "suivi" and monde._distance < 40.0 and monde.ui._suivre.text == "Vue globale", "le suivi rapproche la caméra de l'agent sélectionné")
	monde._sur_message({"type": "agent.deplacement", "source_agent_id": "sceptique_02", "payload": {"depuis": "pharmacie", "vers": "plage"}})
	monde._sur_message({"type": "agent.deplacement", "source_agent_id": "sceptique_03", "payload": {"depuis": "pharmacie", "vers": "plage"}})
	verifier(monde.traces.trajet_visible("sceptique_02") and not monde.traces.trajet_visible("sceptique_03"), "en suivi, seul le trajet de l'agent suivi est montré")
	verifier(monde.ui._fiche_texte.text.contains("Quartier"), "la fiche dit son quartier et son état de déplacement")
	monde.definir_vue("global")
	verifier(monde.vue == "global" and monde._distance > 58.0, "retour à la vue globale")
	verifier(monde.traces.trajet_visible("sceptique_03"), "en vue globale, tous les trajets")
	monde.definir_vue("interactions")
	verifier(not monde.traces.trajet_visible("sceptique_02"), "en interactions, aucun : place aux échanges")
	monde.definir_vue("global")
	monde.quartier_suivant()
	verifier(monde._cible.is_equal_approx(decor.centre_zone("domicile_1")), "la visite des quartiers commence par le premier")
	monde.regler("densite", "minimale")
	verifier(not monde._bulles and not decor._jauges["pharmacie"][0].visible, "la densité minimale masque bulles et jauges")
	monde.regler("densite", "detaillee")
	monde.regler("bulles", true)
	monde._deselectionner()
	verifier(monde.ui.minicarte._cadre.encloses(Rect2(-108, -16, 216, 1)), "la mini-carte couvre toute la ville")
	monde._instantane({"lieux": lieux_ville, "ville": ville, "agents": [], "perturbations": []})
	verifier(decor.ville.get("plan") == "lineaire", "l'instantané du pont garde la ville")
	# 19 nov. : remplissage de la ville (décor seul) : des bâtiments entre les lieux, jamais sur un
	# lieu ni sur une rue, et la même ville à chaque construction (le rejeu montre la même scène).
	var remplis: Array = decor.occupes.duplicate(true)
	var batiments := remplis.filter(func(o): return o[2] in ["maison", "immeuble", "tour"])
	verifier(batiments.size() > 20, "la ville se remplit de bâtiments entre ses lieux")
	verifier(remplis.all(func(o): return not decor._dans_un_lieu(o[0], 0.0)), "rien n'est construit sur un lieu")
	verifier(batiments.all(func(o): return o[0].distance_to(decor._route_proche(o[0])) > Decor.LARGEUR_ROUTE / 2.0 + 3.0), "ni sur une rue")
	verifier(remplis.any(func(o): return o[2] == "lampadaire"), "des lampadaires bordent les rues")
	decor.construire(lieux_ville, ville)
	verifier(decor.occupes == remplis, "le même plan donne toujours la même ville")
	monde._sur_message({"type": "pont.rejeu", "run_id": "ancien", "evenements": 3})
	verifier(decor.est_d_origine(), "un rejeu sans plan revient à la maquette")
	verifier(decor.occupes.is_empty(), "la maquette d'origine n'est pas remplie")

	# Étape 15 bis : interface de paramétrage, construite d'après la description du pont.
	var menu: Parametrage = monde.menu
	var parametres := {
		"base": "default.yaml", "bases": ["default.yaml", "dev.yaml"],
		"roles": [
			{"role": "pharmacien", "palier": "grand", "modele": "qwen3:8b", "nombre": 6, "max": 60},
			{"role": "baigneur_occasionnel", "palier": "petit", "modele": "qwen3:1.7b", "nombre": 36, "max": 60},
			{"role": "vendeur", "palier": "regles", "modele": null, "nombre": 6, "max": 60},
			{"role": "meteo", "palier": "regles", "modele": null, "nombre": 1, "max": 1},
		],
		"zones": [{"zone": "plage", "nombre": 1, "max": 4}, {"zone": "pharmacie", "nombre": 1, "max": 4}],
		"ville": {
			"taille": "auto", "plan": "hasard",
			"tailles": [
				{"taille": "petite", "lieux": 8, "minimum": 12, "conseille": 50, "auto_jusqu_a": 40},
				{"taille": "moyenne", "lieux": 12, "minimum": 30, "conseille": 110, "auto_jusqu_a": 90},
				{"taille": "grande", "lieux": 18, "minimum": 60, "conseille": 400, "auto_jusqu_a": null},
			],
			"plans": ["radioconcentrique", "hippodamien", "etoile", "lineaire"],
		},
		"modes": ["synchrone", "asynchrone"], "mode": "synchrone",
		"moteurs": ["llm", "regles"], "moteur": "llm",
		"duree_jours": 90, "duree_max": 120, "graine": 42,
	}
	menu.ouvrir()
	menu.remplir(parametres)
	verifier(menu.total() == 49 and menu._roles.size() == 4 and menu._plan.item_count == 5, "le formulaire suit la description du pont")
	verifier(menu.taille_de_ville()["taille"] == "moyenne" and menu._resume.text.contains("ville moyenne (12 lieux)"), "auto : 48 habitants, ville moyenne")
	verifier(menu._resume.text.contains("6 en qwen3:8b") and menu._resume.text.contains("7 à règles"), "le résumé compte les agents par modèle")
	menu.repartir(25)
	verifier(menu.total() == 25 and int(menu._roles["meteo"].value) == 1, "le total se répartit au prorata, la météo reste seule")
	verifier(int(menu._roles["baigneur_occasionnel"].value) > int(menu._roles["pharmacien"].value), "en gardant les proportions de la base")
	verifier(menu.taille_de_ville()["taille"] == "petite", "25 agents : petite ville")
	menu.repartir(4)  # 3 à répartir : 0,375 / 2,25 / 0,375 (un rôle tombait à zéro avant le 2 déc.)
	verifier(menu.total() == 4 and ["pharmacien", "baigneur_occasionnel", "vendeur"].all(func(r): return int(menu._roles[r].value) == 1), "chaque rôle de la base garde au moins un agent")
	menu.repartir(25)
	menu._taille.select(3)  # grande (auto, petite, moyenne, grande)
	menu._actualiser()  # select() n'émet pas item_selected
	verifier(menu._ville_info.text.contains("Trop peu d'agents"), "trop peu d'agents pour une grande ville : averti")
	menu._taille.select(1)  # petite
	menu._plan.select(2)  # hippodamien
	menu._actualiser()
	menu._mode.select(1)
	var corps := menu.demande()
	verifier(corps["nom"] == "", "sans nom : le pont le tire des réglages")
	menu._nom.text = "  canicule-test "
	corps = menu.demande()
	verifier(corps["nom"] == "canicule-test", "le nom saisi part avec la demande")
	verifier(corps["ville"] == {"taille": "petite", "plan": "hippodamien"} and not corps.has("zones"), "la demande porte la ville choisie")
	verifier(corps["mode"] == "asynchrone" and corps["population"]["meteo"] == 1 and corps["graine"] == 42, "la demande de lancement rassemble les réglages")
	monde._sur_reponse("/lancements", 422, {"detail": "une ville grande demande au moins 60 agents"})
	verifier(menu.est_ouvert() and menu._retour.text.contains("au moins 60 agents"), "un refus du pont s'affiche dans le menu")
	monde._sur_reponse("/lancements", 202, {"statut": "en_cours", "run_id": null, "dernieres_lignes": []})
	verifier(not menu.est_ouvert() and not monde._suivi_lancement.is_stopped(), "un lancement accepté ferme le menu et suit le run")
	monde._sur_reponse("/lancements", 200, {"statut": "echec", "code": 1, "dernieres_lignes": ["Erreur : modèles absents : qwen3:8b"]})
	verifier(menu.est_ouvert() and menu._retour.text.contains("modèles absents") and monde._suivi_lancement.is_stopped(), "un run en échec rouvre le menu avec sa sortie")

	# 17 déc. : le pilotage déplié reste posé sur le bas de la fenêtre (il en sortait par le bas).
	var controle: Control = monde.ui._controle
	var bas := controle.get_viewport_rect().size.y
	var replie := controle.get_global_rect()
	monde.ui.deplier_pilotage(true)
	await process_frame
	await process_frame
	var deplie := controle.get_global_rect()
	verifier(deplie.end.y <= bas and is_equal_approx(deplie.end.y, replie.end.y) and deplie.size.y > replie.size.y + 100, "le pilotage déplié grandit vers le haut, dans la fenêtre (%s → %s)" % [replie, deplie])
	monde.ui.deplier_pilotage(false)
	await process_frame
	await process_frame
	verifier(is_equal_approx(controle.get_global_rect().size.y, replie.size.y) and is_equal_approx(controle.get_global_rect().end.y, replie.end.y), "replié, il reprend sa place")

	_tester_lecteur()

	print("test_monde : %s" % ("OK" if _echecs == 0 else "%d échec(s)" % _echecs))
	quit(1 if _echecs > 0 else 0)

func _tester_lecteur() -> void:
	## 8 déc. : chaque événement est rendu à son heure simulée, jamais au-delà de ce qui est complet.
	var lec := Lecteur.new()
	var rendus: Array = []
	lec.message_pret.connect(func(d): rendus.append("%s@%s" % [d["type"], d.get("sim_time_occurred", "-")]))
	lec.regler_rejeu(1.0)  # 0,9 s pour les heures de jour d'une journée
	lec.recevoir({"type": "pont.rejeu", "run_id": "r"})
	lec.recevoir({"type": "horloge.pas", "sim_time_occurred": 0, "payload": {"jour": 1}})
	lec.recevoir({"type": "agent.deplacement", "sim_time_occurred": 480, "payload": {}})
	lec.recevoir({"type": "agent.decision", "sim_time_occurred": 900, "payload": {}})
	lec.recevoir({"type": "agent.message", "sim_time_occurred": 600, "payload": {}})
	verifier(rendus == ["pont.rejeu@-", "horloge.pas@0"], "le début du flux est montré tout de suite")
	lec.avancer(5.0)
	verifier(rendus.size() == 2, "rien n'est montré tant que la journée n'est pas complète")
	lec.recevoir({"type": "horloge.fin_jour", "sim_time_occurred": 1439, "payload": {}})
	# 17 déc. : fenêtres de 07:45 à 08:30, 09:45 à 10:30, 14:45 à 15:30 ; peu couvert, donc vitesse
	# normale au plancher (180 min pour 0,9 s, 200 min/s), 40 fois plus vite hors des fenêtres.
	lec.avancer(0.05)
	verifier(rendus.size() == 2 and lec.accelere and lec.heure() == "06:40", "les heures sans événement passent vite (%s)" % lec.heure())
	lec.avancer(0.025)  # 07:45 atteint en 0,008125 s, puis 0,016875 s à vitesse normale
	verifier(rendus.size() == 2 and not lec.accelere and lec.heure() == "07:48", "à l'approche d'un événement, vitesse normale (%s)" % lec.heure())
	lec.avancer(0.07)
	verifier(rendus.size() == 3 and rendus[2] == "agent.deplacement@480", "le déplacement de 08:00 est montré à son heure")
	lec.avancer(10.0)
	verifier(rendus.slice(3) == ["agent.message@600", "agent.decision@900", "horloge.fin_jour@1439"], "dans l'ordre des heures, sans dépasser la fin du jour : %s" % [rendus])
	lec.recevoir({"type": "indicateur.valeur", "sim_time_occurred": 1439, "payload": {}})
	verifier(rendus[-1] == "indicateur.valeur@1439", "ce qui arrive après son heure est montré aussitôt")

	rendus.clear()
	lec.regler_direct()
	lec.recevoir({"type": "pont.nouveau_run", "run_id": "r2"})
	verifier(lec.en_attente() == 0 and lec.horloge < 0.0, "un nouveau run repart de zéro")
	lec.recevoir({"type": "horloge.pas", "sim_time_occurred": 0, "payload": {"jour": 1}})
	for jour in 3:  # trois journées complètes d'un coup : le lecteur rattrape
		var m0 := jour * 1440
		lec.recevoir({"type": "agent.decision", "sim_time_occurred": m0 + 600, "payload": {}})
		lec.recevoir({"type": "horloge.fin_jour", "sim_time_occurred": m0 + 1439, "payload": {}})
	lec.avancer(lec.duree_jour * 1.2)
	verifier(rendus.size() >= 4, "plus d'une journée de retard : les jours défilent plus vite")

	rendus.clear()
	lec.regler_rejeu(0.0)
	lec.recevoir({"type": "pont.rejeu", "run_id": "r3"})
	lec.recevoir({"type": "agent.decision", "sim_time_occurred": 600, "payload": {}})
	lec.recevoir({"type": "agent.decision", "sim_time_occurred": 2000, "payload": {}})
	verifier(rendus.size() == 3, "rejeu sans vitesse : tout est montré sans attendre")

	rendus.clear()  # 17 déc. : un réveil choisi en pleine nuit n'est pas sauté
	lec.regler_rejeu(1.0)
	lec.recevoir({"type": "pont.rejeu", "run_id": "r4"})
	lec.recevoir({"type": "horloge.pas", "sim_time_occurred": 0, "payload": {"jour": 1}})
	lec.recevoir({"type": "agent.decision", "sim_time_occurred": 135, "payload": {}})
	lec.recevoir({"type": "indicateur.valeur", "sim_time_occurred": 600, "payload": {}})
	lec.recevoir({"type": "horloge.fin_jour", "sim_time_occurred": 1439, "payload": {}})
	lec.avancer(0.02)  # 02:00 atteint en 0,015 s, puis une minute à vitesse normale
	verifier(rendus.size() == 2 and not lec.accelere and lec.heure() == "02:01", "un événement de nuit est montré à vitesse normale (%s)" % lec.heure())
	lec.avancer(0.08)
	verifier(rendus.size() == 3 and rendus[2] == "agent.decision@135", "la décision de 02:15 est montrée à son heure")
	lec.avancer(0.25)  # fin de la fenêtre à 02:45, puis l'indicateur de 10:00 passe sans ralentir
	verifier(lec.accelere and rendus.size() == 4, "un indicateur n'ouvre pas de fenêtre : la matinée reste accélérée (%s)" % lec.heure())

	rendus.clear()  # une journée pleine d'événements garde sa durée (0,9 s ici)
	lec.recevoir({"type": "pont.rejeu", "run_id": "r5"})
	lec.recevoir({"type": "horloge.pas", "sim_time_occurred": 0, "payload": {"jour": 1}})
	for k in 48:
		lec.recevoir({"type": "agent.decision", "sim_time_occurred": k * 30, "payload": {}})
	lec.recevoir({"type": "horloge.fin_jour", "sim_time_occurred": 1439, "payload": {}})
	lec.avancer(0.85)
	verifier(lec.horloge < 1439.0 and not lec.accelere, "journée couverte : vitesse normale tout le jour (%s)" % lec.heure())
	lec.avancer(0.1)
	verifier(lec.horloge == 1439.0 and lec.en_attente() == 0, "et la journée dure toujours duree_jour")
	lec.free()
