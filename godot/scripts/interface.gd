# Interface 2D au-dessus de la scène : état du run, indicateurs, fil des événements, fiche d'un
# agent (D2), injection d'une perturbation et commandes (D3), choix entre direct et rejeu, accès
# à l'interface de paramétrage (`parametrage.gd`, étape 15 bis).
# Depuis l'étape 14, le panneau des indicateurs affiche les valeurs calculées par le service des
# indicateurs (B2) et leur courbe jour par jour ; sans elles (runs plus anciens), il compte les
# sens des habitants visibles.
#
# Observation (1er déc., spécifications visuelles §6, §8, §9 et §12) : bandeau « Jour n / durée »
# avec la météo, panneau des vues (vue globale, suivi d'un agent, interactions ; quartiers, réseau)
# et des réglages d'affichage (trajets, destinations, historique et sa période, regroupements,
# transmissions, densité), légende des couleurs et des tracés, mini-carte. La touche H masque
# l'interface ; 1, 2 et 3 changent de vue.
#
# Elle ne parle pas au pont elle-même : elle émet des signaux, que `monde.gd` traduit en requêtes
# ou en réglages de la scène.
class_name Interface
extends CanvasLayer

signal commande(nom: String)
signal injection(nature: String, zone: String, description: String)
signal rejeu_demande(run_id: String, vitesse: float)
signal direct_demande
signal fiche_fermee
signal parametrage_demande
signal vue_demandee(mode: String)
signal quartier_demande
signal suivi_demande
signal reglage(nom: String, valeur: Variant)

const NATURES := {
	"polemique": "Polémique",
	"publication_virale": "Publication virale",
	"article_presse": "Article de presse",
	"promotion_concurrente": "Promotion concurrente",
	"rupture_stock": "Rupture de stock",
	"vague_chaleur": "Vague de chaleur",
	"orage": "Orage",
}
const FIL_MAX := 9
const MODES := [["global", "1  Vue globale"], ["suivi", "2  Suivi d'un agent"], ["interactions", "3  Interactions"]]
const PERIODES := [[1, "1 jour"], [3, "3 jours"], [7, "7 jours"], [0, "tout (30 trajets)"]]
const ICONES_METEO := {"ensoleille": "☀", "nuageux": "☁", "pluie": "☂", "canicule": "☀", "orage": "⚡"}
const FOND := Color(0.07, 0.11, 0.2, 0.86)
const ACCENT := Color("3fa9f5")

var _titre: Label
var _jour: Label
var _heure: Label
var _meteo: Label
var _mode: Label
var _connexion: Label
var _ips: Label
var _ips_attente := 0.0
var _barres := {}
var _resume: Label
var _mesures: Label
var courbe: Courbe
var _fil: RichTextLabel
var _lignes_fil: Array[String] = []
var _fiche: PanelContainer
var _fiche_texte: RichTextLabel
var _suivre: Button
var _nature: OptionButton
var _zone: OptionButton
var _description: LineEdit
var _retour: Label
var _runs: OptionButton
var _vitesse: SpinBox
var _boutons_direct: Array[Button] = []
var _boutons_mode := {}
var _cases := {}
var _periode: OptionButton
var _densite: OptionButton
var _aide_vue: Label
var _pilotage: VBoxContainer
var _plier: Button
var _controle: PanelContainer
var minicarte: MiniCarte
var _panneaux: Array[Control] = []
var _gauche: VBoxContainer
var _legende: PanelContainer


func construire(couleurs_sens: Dictionary) -> void:
	_barre_haute()
	_indicateurs(couleurs_sens)
	_panneau_vues()
	_panneau_legende(couleurs_sens)
	_panneau_fil()
	_panneau_fiche()
	_panneau_controle()
	_panneau_minicarte()
	afficher_mode("global")


func _process(delta: float) -> void:
	_ips_attente -= delta
	if _ips_attente <= 0.0:
		_ips_attente = 1.0
		_ips.text = "%d ips  " % Engine.get_frames_per_second()


func _unhandled_key_input(evenement: InputEvent) -> void:
	if not (evenement is InputEventKey and evenement.pressed and not evenement.echo):
		return
	if get_viewport().gui_get_focus_owner() is LineEdit:
		return
	match evenement.keycode:
		KEY_H:
			basculer_interface()
		KEY_1, KEY_KP_1:
			vue_demandee.emit("global")
		KEY_2, KEY_KP_2:
			vue_demandee.emit("suivi")
		KEY_3, KEY_KP_3:
			vue_demandee.emit("interactions")
		KEY_ESCAPE:
			vue_demandee.emit("global")
		_:
			return
	get_viewport().set_input_as_handled()


# --- mises à jour -------------------------------------------------------------------------------


func afficher_etat(jour: int, meteo: String, mode: String, duree := 0, conditions := "") -> void:
	## Bandeau : jour simulé (sur la durée du run si on la connaît), météo du jour, mode.
	_jour.text = "Jour %d / %d" % [jour, duree] if duree > 0 else "Jour %d" % jour
	_meteo.text = "%s  %s" % [ICONES_METEO.get(conditions, "·"), meteo] if meteo != "—" else "météo —"
	_mode.text = mode
	_titre.text = ""


func afficher_heure(texte: String) -> void:
	_heure.text = texte


func afficher_connexion(texte: String, ok: bool) -> void:
	_connexion.text = "  ● %s  " % texte
	_connexion.modulate = Color("7ee08a") if ok else Color("ff8a80")


func afficher_indicateurs(comptes: Dictionary, porteurs: int, total: int, messages_jour: int, incidents: int, mesures := {}) -> void:
	## `mesures` : dernières valeurs globales du service (sens_partage, information_mutuelle...).
	## Si elles existent, la répartition et l'adoption affichées sont les siennes.
	if mesures.has("repartition"):
		comptes = mesures["repartition"]
	var exprimes := 0
	for s in comptes:
		exprimes += int(comptes[s])
	for s in _barres:
		var part: float = float(comptes.get(s, 0)) / maxi(exprimes, 1)
		_barres[s][0].custom_minimum_size.x = 4 + 170 * part
		_barres[s][1].text = " %s  %d %%" % [s, round(part * 100)]
	var adoption: float = 100.0 * porteurs / maxi(total, 1)
	if mesures.has("adoption"):
		adoption = 100.0 * float(mesures["adoption"])
	_resume.text = " Porteurs %d / %d (%d %%)\n Messages du jour %d   ·   Incidents %d" % [porteurs, total, round(adoption), messages_jour, incidents]
	if mesures.has("sens_partage"):
		var p_valeur := float(mesures.get("information_mutuelle_p", 1.0))
		_mesures.text = " Convergence %.2f   ·   Écart entre rôles %.2f%s\n Dérives des agents LLM %s" % [
			float(mesures["sens_partage"]),
			float(mesures.get("information_mutuelle", 0.0)),
			" (p %.3f)" % p_valeur if mesures.has("information_mutuelle_p") else "",
			"%d %%" % round(100.0 * float(mesures["derives"])) if mesures.has("derives") else "—",
		]
	else:
		_mesures.text = " (indicateurs du service non reçus)"


func ajouter_au_fil(texte: String) -> void:
	_lignes_fil.push_front(texte)
	if _lignes_fil.size() > FIL_MAX:
		_lignes_fil.resize(FIL_MAX)
	_fil.text = "\n".join(_lignes_fil)


func afficher_fiche(texte_bbcode: String, suivi := false) -> void:
	_fiche_texte.text = texte_bbcode
	_fiche.visible = true
	_suivre.text = "Vue globale" if suivi else "Suivre"


func cacher_fiche() -> void:
	_fiche.visible = false


func afficher_retour(texte: String) -> void:
	_retour.text = texte


func definir_runs(runs: Array) -> void:
	_runs.clear()
	for r in runs:
		_runs.add_item("%s (%d évts)" % [r["run_id"], int(r["evenements"])])
		_runs.set_item_metadata(_runs.item_count - 1, r["run_id"])


func definir_zones(zones: Array) -> void:
	## Zones proposées pour une injection : [identifiant, nom] ; un type présent plusieurs fois
	## est proposé en entier (tous ses exemplaires) puis exemplaire par exemplaire.
	_zone.clear()
	_zone.add_item("Toutes les zones")
	_zone.set_item_metadata(0, "")
	for z in zones:
		_zone.add_item(z[1])
		_zone.set_item_metadata(_zone.item_count - 1, z[0])


func zones_proposees() -> Array:
	var ids: Array = []
	for i in _zone.item_count:
		ids.append(_zone.get_item_metadata(i))
	return ids


func mode_rejeu(actif: bool) -> void:
	for b in _boutons_direct:
		b.disabled = actif
	_description.editable = not actif


func afficher_mode(mode: String, aide := "") -> void:
	## Vue active (bouton enfoncé) et une ligne d'aide sous les boutons.
	for m in _boutons_mode:
		_boutons_mode[m].set_pressed_no_signal(m == mode)
	if aide == "":
		aide = {
			"global": "Toute la ville. Cliquez sur un agent pour sa fiche.",
			"suivi": "Cliquez sur un agent : la caméra le suit.",
			"interactions": "Lieux où se regroupent les agents, messages échangés.",
		}.get(mode, "")
	_aide_vue.text = aide


func cocher(nom: String, valeur: bool) -> void:
	if _cases.has(nom):
		_cases[nom].set_pressed_no_signal(valeur)


func case(nom: String) -> bool:
	return _cases.has(nom) and _cases[nom].button_pressed


func basculer_interface() -> void:
	var visible_avant := _panneaux[0].visible
	for p in _panneaux:
		p.visible = not visible_avant
	if visible_avant:
		_fiche.visible = false


# --- construction -------------------------------------------------------------------------------


func _panneau(position: Vector2, taille := Vector2.ZERO, coin := Control.PRESET_TOP_LEFT) -> PanelContainer:
	## Panneau sombre aux coins arrondis, ancré à un coin de la fenêtre (la mise en page suit la
	## taille de la fenêtre). `position` : décalage depuis ce coin, vers l'intérieur.
	var p := PanelContainer.new()
	if taille != Vector2.ZERO:
		p.custom_minimum_size = taille
	var style := StyleBoxFlat.new()
	style.bg_color = FOND
	style.set_corner_radius_all(10)
	style.set_content_margin_all(10)
	style.border_color = Color(0.35, 0.55, 0.85, 0.35)
	style.set_border_width_all(1)
	p.add_theme_stylebox_override("panel", style)
	add_child(p)
	p.set_anchors_preset(coin)
	match coin:
		Control.PRESET_TOP_RIGHT:
			p.grow_horizontal = Control.GROW_DIRECTION_BEGIN
			p.offset_right = -position.x
			p.offset_left = -position.x - taille.x
			p.offset_top = position.y
		Control.PRESET_BOTTOM_RIGHT:
			p.grow_horizontal = Control.GROW_DIRECTION_BEGIN
			p.grow_vertical = Control.GROW_DIRECTION_BEGIN
			p.offset_right = -position.x
			p.offset_left = -position.x - taille.x
			p.offset_bottom = -position.y
			p.offset_top = -position.y - taille.y
		Control.PRESET_BOTTOM_LEFT:
			p.grow_vertical = Control.GROW_DIRECTION_BEGIN
			p.offset_left = position.x
			p.offset_bottom = -position.y
			p.offset_top = -position.y - taille.y
		_:
			p.position = position
	_panneaux.append(p)
	return p


func _label(texte: String, taille := 16) -> Label:
	var l := Label.new()
	l.text = texte
	l.add_theme_font_size_override("font_size", taille)
	return l


func _titre_panneau(texte: String) -> Label:
	var l := _label(texte, 17)
	l.add_theme_color_override("font_color", Color("ffffff"))
	return l


func _bouton(texte: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = texte
	b.pressed.connect(action)
	return b


func _barre_haute() -> void:
	var p := _panneau(Vector2(16, 14))
	var ligne := HBoxContainer.new()
	ligne.add_theme_constant_override("separation", 10)
	p.add_child(ligne)
	_jour = _label("Jour —", 22)
	ligne.add_child(_jour)
	_heure = _label("", 18)  # heure simulée affichée (lecteur), 8 déc.
	_heure.tooltip_text = "Heure simulée montrée : chaque journée est rejouée à ses heures"
	_heure.mouse_filter = Control.MOUSE_FILTER_PASS
	ligne.add_child(_heure)
	ligne.add_child(VSeparator.new())
	_meteo = _label("météo —", 18)
	ligne.add_child(_meteo)
	ligne.add_child(VSeparator.new())
	_mode = _label("En attente du pont…", 13)
	_mode.modulate = Color(1, 1, 1, 0.8)
	_mode.custom_minimum_size.x = 190
	_mode.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_mode.clip_text = true
	ligne.add_child(_mode)
	_titre = _label("", 15)  # gardé pour compatibilité (anciens tests) ; vide
	ligne.add_child(_titre)
	var parametres := _bouton("⚙ Paramètres", func(): parametrage_demande.emit())
	parametres.tooltip_text = "Nouvelle simulation : agents, taille et plan de la ville"
	ligne.add_child(parametres)
	for spec in [["❚❚", "pause", "Pause (entre deux jours)"], ["▶", "reprise", "Reprise"], ["■", "arret", "Arrêt du run"]]:
		var nom: String = spec[1]
		var b := _bouton(spec[0], func(): commande.emit(nom))
		b.tooltip_text = spec[2]
		b.custom_minimum_size.x = 34
		ligne.add_child(b)
		_boutons_direct.append(b)
	_connexion = _label("  ● connexion…  ", 13)
	_connexion.custom_minimum_size.x = 120
	_connexion.clip_text = true
	ligne.add_child(_connexion)
	_ips = _label("", 12)
	ligne.add_child(_ips)


func _indicateurs(couleurs: Dictionary) -> void:
	var p := _panneau(Vector2(16, 14), Vector2(294, 0), Control.PRESET_TOP_RIGHT)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	p.add_child(col)
	col.add_child(_titre_panneau("Sens partagé"))
	for s in couleurs:
		var ligne := HBoxContainer.new()
		col.add_child(ligne)
		var barre := ColorRect.new()
		barre.color = couleurs[s]
		barre.custom_minimum_size = Vector2(4, 15)
		ligne.add_child(barre)
		var l := _label(" %s" % s, 14)
		ligne.add_child(l)
		_barres[s] = [barre, l]
	_resume = _label("", 13)
	col.add_child(_resume)
	_mesures = _label("", 13)
	col.add_child(_mesures)
	courbe = Courbe.new()
	courbe.custom_minimum_size = Vector2(274, 52)
	courbe.definir("sens_partage", Color("ffd166"))
	courbe.definir("information_mutuelle", Color("7fd1ff"))
	col.add_child(courbe)
	var legende := _label(" convergence (jaune) · écart entre rôles (bleu)", 11)
	legende.modulate = Color(1, 1, 1, 0.7)
	col.add_child(legende)


func _colonne_gauche() -> VBoxContainer:
	## Vues et légende empilées à gauche, sans se chevaucher quelle que soit leur hauteur.
	if _gauche == null:
		_gauche = VBoxContainer.new()
		_gauche.position = Vector2(16, 84)
		_gauche.add_theme_constant_override("separation", 10)
		add_child(_gauche)
		_panneaux.append(_gauche)
	return _gauche


func _panneau_vues() -> void:
	var p := _panneau(Vector2.ZERO, Vector2(262, 0))
	_panneaux.erase(p)
	remove_child(p)
	_colonne_gauche().add_child(p)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 4)
	p.add_child(col)
	col.add_child(_titre_panneau("Modes d'observation"))
	var groupe := ButtonGroup.new()
	for spec in MODES:
		var mode: String = spec[0]
		var b := _bouton(spec[1], func(): vue_demandee.emit(mode))
		b.toggle_mode = true
		b.button_group = groupe
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		col.add_child(b)
		_boutons_mode[mode] = b
	_aide_vue = _label("", 12)
	_aide_vue.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_aide_vue.custom_minimum_size.x = 240
	_aide_vue.modulate = Color(1, 1, 1, 0.75)
	col.add_child(_aide_vue)
	var autres := HBoxContainer.new()
	col.add_child(autres)
	autres.add_child(_bouton("Quartier suivant ▸", func(): quartier_demande.emit()))
	var reseau := CheckButton.new()
	reseau.text = "Réseau"
	reseau.toggled.connect(func(v): reglage.emit("reseau", v))
	autres.add_child(reseau)
	_cases["reseau"] = reseau
	col.add_child(HSeparator.new())
	col.add_child(_label("Afficher", 14))
	var grille := GridContainer.new()
	grille.columns = 2
	col.add_child(grille)
	for spec in [["trajets", "Trajets", true], ["destinations", "Destinations", true], ["historique", "Historique", false], ["regroupements", "Regroupements", false], ["transmissions", "Messages", true], ["bulles", "Bulles", true]]:
		var nom: String = spec[0]
		var c := CheckBox.new()
		c.text = spec[1]
		c.button_pressed = spec[2]
		c.add_theme_font_size_override("font_size", 13)
		c.toggled.connect(func(v): reglage.emit(nom, v))
		grille.add_child(c)
		_cases[nom] = c
	var ligne := HBoxContainer.new()
	col.add_child(ligne)
	ligne.add_child(_label("Historique :", 13))
	_periode = OptionButton.new()
	for spec in PERIODES:
		_periode.add_item(spec[1])
		_periode.set_item_metadata(_periode.item_count - 1, spec[0])
	_periode.select(1)
	_periode.item_selected.connect(func(i): reglage.emit("periode", _periode.get_item_metadata(i)))
	ligne.add_child(_periode)
	var ligne2 := HBoxContainer.new()
	col.add_child(ligne2)
	ligne2.add_child(_label("Densité :", 13))
	_densite = OptionButton.new()
	_densite.add_item("détaillée")
	_densite.add_item("minimale")
	_densite.item_selected.connect(func(i): reglage.emit("densite", "minimale" if i == 1 else "detaillee"))
	ligne2.add_child(_densite)


func periode() -> int:
	return int(_periode.get_item_metadata(_periode.selected))


func _panneau_legende(couleurs: Dictionary) -> void:
	var p := _panneau(Vector2.ZERO, Vector2(262, 0))
	_panneaux.erase(p)
	remove_child(p)
	_colonne_gauche().add_child(p)
	_legende = p
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 2)
	p.add_child(col)
	col.add_child(_titre_panneau("Légende"))
	for s in couleurs:
		col.add_child(_entree(Picto.new("disque", couleurs[s]), "Agent (%s)" % s))
	col.add_child(_entree(Picto.new("porteur", Color("ffc83d")), "Porteur du produit (cerclé d'or)"))
	col.add_child(_entree(Picto.new("ligne", Traces.COULEUR_TRAJET), "Trajet en cours (calculé)"))
	col.add_child(_entree(Picto.new("tirets", Traces.COULEUR_HISTORIQUE), "Parcours passés"))
	col.add_child(_entree(Picto.new("anneau", Traces.COULEUR_TRAJET), "Destination"))
	col.add_child(_entree(Picto.new("arc", Traces.COULEUR_TRANSMISSION), "Message transmis"))
	col.add_child(_entree(Picto.new("anneau", Traces.COULEUR_REGROUPEMENT), "Regroupement (3 et plus)"))
	col.add_child(_entree(Picto.new("arc", Traces.COULEUR_RESEAU), "Lien (se sont parlé)"))
	var note := _label("Les trajets suivent les rues : la simulation\nne donne que le lieu de chaque jour. Journées\nmontrées à leurs heures (direct : 1 jour de retard) ;\nheure suivie de » : moments sans événement accélérés.", 11)
	note.modulate = Color(1, 1, 1, 0.65)
	col.add_child(note)


func _entree(picto: Control, texte: String) -> HBoxContainer:
	var ligne := HBoxContainer.new()
	ligne.add_theme_constant_override("separation", 8)
	ligne.add_child(picto)
	ligne.add_child(_label(texte, 13))
	return ligne


func _panneau_fil() -> void:
	var p := _panneau(Vector2(16, 16), Vector2(400, 236), Control.PRESET_BOTTOM_RIGHT)
	var col := VBoxContainer.new()
	p.add_child(col)
	col.add_child(_titre_panneau("Journal (heure simulée)"))
	_fil = RichTextLabel.new()
	_fil.bbcode_enabled = true
	_fil.fit_content = false
	_fil.custom_minimum_size = Vector2(380, 196)
	_fil.add_theme_font_size_override("normal_font_size", 12)
	_fil.add_theme_font_size_override("italics_font_size", 12)
	col.add_child(_fil)


func _panneau_fiche() -> void:
	_fiche = _panneau(Vector2(16, 330), Vector2(404, 300), Control.PRESET_TOP_RIGHT)
	var col := VBoxContainer.new()
	_fiche.add_child(col)
	var tete := HBoxContainer.new()
	col.add_child(tete)
	var titre := _titre_panneau("Agent sélectionné")
	titre.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tete.add_child(titre)
	_suivre = _bouton("Suivre", func(): suivi_demande.emit())
	tete.add_child(_suivre)
	tete.add_child(_bouton("✕", func(): cacher_fiche(); fiche_fermee.emit()))
	_fiche_texte = RichTextLabel.new()
	_fiche_texte.bbcode_enabled = true
	_fiche_texte.custom_minimum_size = Vector2(384, 250)
	_fiche_texte.add_theme_font_size_override("normal_font_size", 13)
	_fiche_texte.add_theme_font_size_override("bold_font_size", 13)
	col.add_child(_fiche_texte)
	_fiche.visible = false
	_panneaux.erase(_fiche)  # la fiche s'ouvre à la sélection, pas avec l'interface


func _panneau_controle() -> void:
	var p := _panneau(Vector2(16, 16), Vector2(540, 0), Control.PRESET_BOTTOM_LEFT)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	p.add_child(col)
	var tete := HBoxContainer.new()
	col.add_child(tete)
	var titre := _titre_panneau("Pilotage : perturbation, rejeu")
	titre.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tete.add_child(titre)
	_pilotage = VBoxContainer.new()
	_pilotage.add_theme_constant_override("separation", 6)
	col.add_child(_pilotage)
	_plier = _bouton("▸", func(): deplier_pilotage(not _pilotage.visible))
	_plier.tooltip_text = "Afficher ou replier le pilotage"
	tete.add_child(_plier)
	_controle = p
	_pilotage.add_child(_label("Injecter une perturbation (effet au début du jour suivant)", 14))
	var ligne := HBoxContainer.new()
	_pilotage.add_child(ligne)
	_nature = OptionButton.new()
	for n in NATURES:
		_nature.add_item(NATURES[n])
		_nature.set_item_metadata(_nature.item_count - 1, n)
	ligne.add_child(_nature)
	_zone = OptionButton.new()
	ligne.add_child(_zone)
	_description = LineEdit.new()
	_description.placeholder_text = "Ce qui se passe, en une phrase"
	_description.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pilotage.add_child(_description)
	var envoyer := _bouton("Injecter", _injecter)
	ligne.add_child(envoyer)
	_boutons_direct.append(envoyer)
	_retour = _label("", 13)
	_retour.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART  # un long retour ne déborde pas de la fenêtre
	_pilotage.add_child(_retour)

	var rejeu := HBoxContainer.new()
	_pilotage.add_child(rejeu)
	_runs = OptionButton.new()
	_runs.custom_minimum_size.x = 290
	_runs.clip_text = true
	rejeu.add_child(_runs)
	_vitesse = SpinBox.new()
	_vitesse.min_value = 0.2
	_vitesse.max_value = 10
	_vitesse.step = 0.2
	_vitesse.value = 1.0
	_vitesse.suffix = "j/s"
	rejeu.add_child(_vitesse)
	rejeu.add_child(_bouton("Rejouer", func():
		if _runs.item_count > 0:
			rejeu_demande.emit(_runs.get_item_metadata(_runs.selected), _vitesse.value)))
	rejeu.add_child(_bouton("Direct", func(): direct_demande.emit()))
	_pilotage.visible = false  # replié au départ : la scène d'abord (§9) ; un clic le déplie


func deplier_pilotage(oui: bool) -> void:
	_pilotage.visible = oui
	_legende.visible = not oui  # la légende laisse la place au pilotage déplié
	_plier.text = "▾" if oui else "▸"
	_recaler_en_bas.call_deferred(_controle)


func _recaler_en_bas(p: Control) -> void:
	## 17 déc. : le panneau reprend sa taille minimale en restant posé sur le bas de la fenêtre.
	## (`reset_size` gardait le coin haut : le pilotage déplié sortait de la fenêtre par le bas.)
	## Hauteur et largeur nulles : Godot les porte au minimum, vers le haut (`grow_vertical`).
	p.offset_top = p.offset_bottom
	p.offset_right = p.offset_left


func _panneau_minicarte() -> void:
	var p := _panneau(Vector2(426, 16), Vector2(270, 212), Control.PRESET_BOTTOM_RIGHT)
	var col := VBoxContainer.new()
	p.add_child(col)
	col.add_child(_titre_panneau("Mini-carte"))
	minicarte = MiniCarte.new()
	col.add_child(minicarte)


func _injecter() -> void:
	var texte := _description.text.strip_edges()
	if texte == "":
		afficher_retour("Décrire la perturbation avant de l'injecter.")
		return
	injection.emit(_nature.get_item_metadata(_nature.selected), _zone.get_item_metadata(_zone.selected), texte)


# --- pictogrammes de la légende -----------------------------------------------------------------


class Picto extends Control:
	## Petit dessin de légende : disque, porteur, ligne, tirets, anneau ou arc.
	var forme := ""
	var couleur := Color.WHITE

	func _init(f: String, c: Color) -> void:
		forme = f
		couleur = c
		custom_minimum_size = Vector2(30, 16)

	func _draw() -> void:
		var c := Vector2(15, 8)
		match forme:
			"disque":
				draw_circle(c, 6.5, Color(0.05, 0.07, 0.12))
				draw_circle(c, 5.5, couleur)
			"porteur":
				draw_circle(c, 5.0, Color("dfe6ee"))
				draw_arc(c, 6.5, 0, TAU, 24, couleur, 2.5)
			"ligne":
				draw_line(Vector2(2, 8), Vector2(28, 8), couleur, 3.0)
			"tirets":
				for x in [2, 12, 22]:
					draw_line(Vector2(x, 8), Vector2(x + 6, 8), couleur, 2.5)
			"anneau":
				draw_arc(c, 6.0, 0, TAU, 24, couleur, 2.5)
			"arc":
				var points := PackedVector2Array()
				for k in 11:
					var t := k / 10.0
					points.append(Vector2(2 + 26 * t, 13 - 10 * 4 * t * (1 - t)))
				draw_polyline(points, couleur, 2.0)
				draw_circle(points[6], 2.5, couleur)
