extends CanvasLayer
## Interfaccia a schermo: nome del luogo, tachimetro, suggerimenti.

var place_label: Label
var speed_label: Label
var damage_label: Label
var stars: Control  # livello di ricercato (5 stelle in alto a destra)
var big_label: Label  # "ARRESTATO", "SEMINATI"...
var wanted := 0
var health_bar: Control
var health := 1.0
var flash: ColorRect
var radio_label: Label
var _radio_tw: Tween
var wanted_blink := false
var hint_label: Label
var help_label: Label
var street_label: Label
var _street := ""
var _street_tween: Tween


func _ready() -> void:
	place_label = _label(28, Vector2(24, 18))
	place_label.text = "San Benedetto Val di Sambro"

	speed_label = _label(40, Vector2.ZERO)
	speed_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	speed_label.offset_left = -260
	speed_label.offset_top = -80
	speed_label.offset_right = -24
	speed_label.offset_bottom = -20
	speed_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT

	damage_label = _label(20, Vector2.ZERO)
	damage_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	damage_label.offset_left = -260
	damage_label.offset_top = -112
	damage_label.offset_right = -24
	damage_label.offset_bottom = -84
	damage_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT

	stars = Control.new()
	stars.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	stars.offset_left = -260
	stars.offset_right = -20
	stars.offset_top = 20
	stars.offset_bottom = 64
	stars.draw.connect(_draw_stars)
	add_child(stars)

	health_bar = Control.new()
	health_bar.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	health_bar.offset_left = -250
	health_bar.offset_right = -24
	health_bar.offset_top = 72
	health_bar.offset_bottom = 86
	health_bar.draw.connect(_draw_health)
	add_child(health_bar)

	flash = ColorRect.new()
	flash.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	flash.color = Color(0.8, 0.0, 0.0, 0.0)
	flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(flash)

	radio_label = _label(26, Vector2.ZERO)
	radio_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	radio_label.offset_left = -450
	radio_label.offset_right = 450
	radio_label.offset_top = 24
	radio_label.offset_bottom = 100
	radio_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	radio_label.add_theme_color_override("font_color", Color(0.65, 0.9, 1.0))
	radio_label.modulate.a = 0.0

	big_label = _label(64, Vector2.ZERO)
	big_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	big_label.offset_left = -500
	big_label.offset_right = 500
	big_label.offset_top = -120
	big_label.offset_bottom = -30
	big_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	big_label.modulate.a = 0.0

	hint_label = _label(24, Vector2.ZERO)
	hint_label.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	hint_label.offset_left = -300
	hint_label.offset_right = 300
	hint_label.offset_top = -140
	hint_label.offset_bottom = -100
	hint_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	help_label = _label(15, Vector2(24, 60))
	help_label.text = "WASD muovi  ·  Shift corri  ·  Spazio salta / freno a mano  ·  Clic o Q pugno\nE sali/scendi  ·  In auto: Q o rotella radio  ·  R raddrizza auto  ·  Esc libera mouse  ·  F1 nascondi aiuto"
	help_label.modulate = Color(1, 1, 1, 0.8)

	street_label = _label(30, Vector2.ZERO)
	street_label.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	street_label.offset_left = 24
	street_label.offset_top = -86
	street_label.offset_right = 700
	street_label.offset_bottom = -40
	street_label.add_theme_color_override("font_color", Color(1.0, 0.92, 0.55))
	street_label.modulate.a = 0.0

	var credits := _label(12, Vector2.ZERO)
	credits.text = "Mappa © OpenStreetMap contributors · Quote: DTM 5 m Regione Emilia-Romagna, AWS Terrain Tiles"
	credits.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	credits.offset_left = 12
	credits.offset_top = -28
	credits.offset_right = 400
	credits.offset_bottom = -8
	credits.modulate = Color(1, 1, 1, 0.6)


func _label(size: int, pos: Vector2) -> Label:
	var l := Label.new()
	l.position = pos
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	l.add_theme_constant_override("outline_size", 6)
	add_child(l)
	return l


func set_speed(kmh: float) -> void:
	speed_label.text = "" if kmh < 0.0 else "%d km/h" % roundi(kmh)


## Stato della carrozzeria (0 = nuova, 1 = distrutta); negativo = nascosto.
func set_damage(ratio: float) -> void:
	if ratio < 0.0:
		damage_label.text = ""
		return
	var ok := roundi((1.0 - ratio) * 100.0)
	damage_label.text = "Carrozzeria %d%%" % ok
	damage_label.add_theme_color_override("font_color",
			Color(1, 1, 1) if ok > 45 else (Color(1.0, 0.75, 0.3) if ok > 20 else Color(1.0, 0.35, 0.25)))


## Stelle del ricercato; blink = i Carabinieri ti hanno perso di vista.
func set_wanted(level: int, blink: bool) -> void:
	if level != wanted or blink != wanted_blink:
		wanted = level
		wanted_blink = blink
	stars.queue_redraw()


func _draw_stars() -> void:
	if wanted <= 0:
		return
	var on := not wanted_blink or fmod(Time.get_ticks_msec() / 1000.0, 0.8) < 0.45
	for i in 5:
		var c := Vector2(stars.size.x - 22 - (4 - i) * 46, 22)
		var pts := PackedVector2Array()
		for k in 10:
			var a := -PI * 0.5 + k * PI / 5.0
			var r := 19.0 if k % 2 == 0 else 8.0
			pts.append(c + Vector2(cos(a), sin(a)) * r)
		var filled := i < wanted
		var col := Color(1.0, 0.85, 0.25) if (filled and on) else Color(0.2, 0.2, 0.2, 0.55)
		stars.draw_colored_polygon(pts, col)
		pts.append(pts[0])
		stars.draw_polyline(pts, Color(0, 0, 0, 0.9), 2.0)


## Salute del giocatore (0..1): barra in alto a destra, verde -> rossa.
func set_health(ratio: float) -> void:
	if absf(ratio - health) > 0.001:
		health = ratio
		health_bar.queue_redraw()


func _draw_health() -> void:
	var s := health_bar.size
	health_bar.draw_rect(Rect2(Vector2.ZERO, s), Color(0, 0, 0, 0.55))
	var col := Color(0.30, 0.85, 0.35).lerp(Color(0.95, 0.20, 0.15), clampf(1.0 - health * 1.6, 0.0, 1.0))
	health_bar.draw_rect(Rect2(Vector2(2, 2), Vector2((s.x - 4) * health, s.y - 4)), col)


## Lampo rosso quando ci si fa male (piu' forte se il colpo e' grosso).
func hurt_flash(amount: float) -> void:
	flash.color.a = clampf(0.15 + amount / 80.0, 0.15, 0.55)
	var tw := create_tween()
	tw.tween_property(flash, "color:a", 0.0, 0.6)


## Nome della stazione (e del brano) in alto, che sfuma dopo qualche secondo.
func show_radio(station: String, track: String) -> void:
	radio_label.text = station if track == "" else station + "\n" + track
	radio_label.modulate.a = 1.0
	if _radio_tw:
		_radio_tw.kill()
	_radio_tw = create_tween()
	_radio_tw.tween_interval(3.5)
	_radio_tw.tween_property(radio_label, "modulate:a", 0.0, 1.0)


## Scritta grande al centro che sfuma (es. "ARRESTATO").
func show_big(text: String, col: Color) -> void:
	big_label.text = text
	big_label.add_theme_color_override("font_color", col)
	big_label.modulate.a = 1.0
	var tw := create_tween()
	tw.tween_interval(2.2)
	tw.tween_property(big_label, "modulate:a", 0.0, 1.0)


func set_hint(text: String) -> void:
	hint_label.text = text


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and event.keycode == KEY_F1:
		help_label.visible = not help_label.visible


## Mostra il nome della via quando cambia (resta visibile qualche secondo, poi sfuma).
func set_street(street: String) -> void:
	if street == _street:
		return
	_street = street
	if street == "":
		return
	street_label.text = street
	if _street_tween:
		_street_tween.kill()
	_street_tween = create_tween()
	street_label.modulate.a = 0.0
	_street_tween.tween_property(street_label, "modulate:a", 1.0, 0.3)
	_street_tween.tween_interval(4.0)
	_street_tween.tween_property(street_label, "modulate:a", 0.0, 1.2)