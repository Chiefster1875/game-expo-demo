extends Control

@export var start_button: Button
@export var vbox2: Control
@export var hud_panel: Control
@export var boss_balance_label: Label
@export var boss_mask_texture: Texture2D
@export var boss_face1_texture: Texture2D
@export var boss_face2_texture: Texture2D
@export var card_back: Texture2D = preload("res://Cards/back_dark.png")
@export var anim_player: AnimationPlayer
@export var breathing_player: AnimationPlayer
@export var breathing_anim_name: String = "Breathing"
@export var boss_anim_name: String = "Bossio"
@export var deal_delay: float = 0.4

@export var table_limit_label: Label
@export var player_total_label: Label
@export var dealer_total_label: Label
@export var card_counter_label: Label
@export var deck_counter_label: Label
@export var bet_label: Label
@export var balance_label: Label

@export var button_wrap_min_chars: int = 9

@export var mode_selection: int = 2 # 0 = Normal, 1 = High Roller, 2 = Boss
@export var min_bet: int = 100
@export var max_bet: int = 1000

@export var boss_starting_balance: int = 10000
@export var boss_face1_threshold: int = 6666
@export var boss_face2_threshold: int = 3333
@export var always_show_boss_balance: bool = true

@export var starting_balance: int = 10000
@export var starting_reroll_charges: int = 3
@export var starting_peek_charges: int = 3
@export var show_card_counter: bool = true
@export var show_deck_counter: bool = true
@export var win_bonus_ratio: float = 0.0
@export var loss_protection_ratio: float = 0.0
@export var quit_scene_path: String = ""
@export var testing_scene_path: String = ""

@export var card_bend_amount: float = 0.14
@export var card_edge_darken: float = 0.22
@export var peek_curl_amount: float = 0.45

const CARD_SIZE := Vector2(90, 130)
const CARD_GAP: int = 18
const CARD_STEP: int = 108 # 90px card + 18px gap for tapered edges

const SUITS = ["clubs", "diamonds", "hearts", "spades"]
const RANKS = ["2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K", "A"]
const RESHUFFLE_THRESHOLD: int = 12

const CARD_MESH_BEND_SHADER := """
shader_type canvas_item;

uniform sampler2D card_tex : source_color;
uniform vec4 tint : source_color = vec4(1.0);
uniform float bend : hint_range(-0.4, 0.4) = 0.14;
uniform float curl : hint_range(0.0, 1.0) = 0.0;
uniform float edge_darken : hint_range(0.0, 0.7) = 0.22;
uniform float taper = 1.5; // subtle table perspective without heavy skew

varying vec2 card_uv;

void vertex() {
	card_uv = UV;
	float nx = UV.x * 2.0 - 1.0;

	VERTEX.x += nx * (UV.y * 2.0 - 1.0) * taper;
	VERTEX.y -= (1.0 - nx * nx) * bend * 28.0;

	float lift = smoothstep(0.25, 1.0, UV.x) * smoothstep(0.25, 1.0, UV.y) * curl;
	VERTEX.y -= lift * 28.0;
	VERTEX.x += lift * 12.0;
}

void fragment() {
	vec4 tex = texture(card_tex, card_uv);
	float nx = card_uv.x * 2.0 - 1.0;
	float shade = 1.0 - edge_darken * (nx * nx);
	tex.rgb *= shade;
	COLOR = tex * tint;
}
"""

const HUD_SPECS := {
	"balance": {
		"export_prop": "balance_label",
		"names": ["BalanceLabel", "Balance"],
	},
	"bet": {
		"export_prop": "bet_label",
		"names": ["BetLabel", "CurBet", "CurrentBet"],
	},
	"table_limits": {
		"export_prop": "table_limit_label",
		"names": ["TableMinMax", "Table limits", "TableLimits"],
	},
	"player_total": {
		"export_prop": "player_total_label",
		"names": ["PlayerTotal"],
	},
	"dealer_total": {
		"export_prop": "dealer_total_label",
		"names": ["DealerTotal"],
	},
	"card_counter": {
		"export_prop": "card_counter_label",
		"names": ["cardcounter", "CardCounter"],
	},
	"deck_counter": {
		"export_prop": "deck_counter_label",
		"names": ["deckcounter", "DeckCounter"],
	},
}

var _hud_labels: Dictionary = {}
var _hud_warned: Dictionary = {}
var _card_mesh: ArrayMesh = null
var _card_mesh_shader: Shader = null

var draw_pile: Array[Dictionary] = []
var discard_pile: Array[Dictionary] = []

var player_hands: Array = [[]]
var player_bets: Array[int] = []
var current_hand_index: int = 0
var player_hand_node_list: Array[Control] = []

var dealer_hand: Array[Dictionary] = []
var dealer_hidden_card_node: Control = null

var is_awaiting_card_select: bool = false
var is_processing_turn: bool = false
var running_count: int = 0

var balance: int = 10000
var reroll_charges: int = 3
var peek_charges: int = 3
var swap_cooldown: int = 0
var peek_cooldown: int = 0

var is_boss_round: bool = false
var is_high_roller_round: bool = false

var boss_balance: int = 10000
var boss_cumulative_won: int = 0
var boss_face_stage: int = 0
var boss_defeated: bool = false
var _boss_initial_mask_node: Node = null

var hud_panel_node: Control = null
var player_hand_node: Control = null
var dealer_hand_node: Control = null
var boss_balance_label_node: Label = null

var current_bet: int = 0
var betting_phase: bool = false


func _ready() -> void:
	print("SCRIPT RUNNING on ", get_path())
	process_priority = 100
	balance = starting_balance
	reroll_charges = starting_reroll_charges
	peek_charges = starting_peek_charges
	swap_cooldown = 0
	peek_cooldown = 0

	is_high_roller_round = (mode_selection == 1)
	is_boss_round = (mode_selection == 2)
	boss_balance = boss_starting_balance
	boss_cumulative_won = 0
	boss_face_stage = 0
	boss_defeated = false

	_rebuild_hud_registry()
	boss_balance_label_node = _resolve_boss_balance_label()

	var normal_dealer: Node = _find_relative_node("Normal dealer")
	var hr_dealer: Node = _find_relative_node("HR dealer")
	var boss_dealer: Node = _find_relative_node("Boss dealer")

	if normal_dealer and normal_dealer is Control:
		normal_dealer.visible = not is_high_roller_round and not is_boss_round
	if hr_dealer and hr_dealer is Control:
		hr_dealer.visible = is_high_roller_round
	if boss_dealer and boss_dealer is Control:
		boss_dealer.visible = is_boss_round

	if is_boss_round:
		var boss_node: Node = _find_relative_node("Boss")
		if boss_node and boss_node is Control:
			boss_node.visible = true
		_prepare_boss_faces()
		min_bet = 2500
		max_bet = 50000
		dealer_hand_node = _find_relative_node("BS_Dealerhand") as Control
		player_hand_node_list = [
			_find_relative_node("BS_PlayerHand") as Control,
			_find_relative_node("BS_PlayerHand2") as Control,
			_find_relative_node("BS_PlayerHand3") as Control,
			_find_relative_node("BS_PlayerHand4") as Control
		]
	elif is_high_roller_round:
		min_bet = 1000
		max_bet = 10000
		dealer_hand_node = _find_relative_node("HR_Dealerhand") as Control
		player_hand_node_list = [
			_find_relative_node("HR_PlayerHand") as Control,
			_find_relative_node("HR_PlayerHand2") as Control,
			_find_relative_node("HR_PlayerHand3") as Control,
			_find_relative_node("HR_PlayerHand4") as Control
		]
	else:
		dealer_hand_node = _find_relative_node("DealerHand") as Control
		player_hand_node_list = [
			_find_relative_node("PlayerHand") as Control,
			_find_relative_node("PlayerHand2") as Control,
			_find_relative_node("PlayerHand3") as Control,
			_find_relative_node("PlayerHand4") as Control
		]

	player_hand_node = player_hand_node_list[0] if not player_hand_node_list.is_empty() else null
	current_bet = 0
	betting_phase = true
	is_awaiting_card_select = false
	is_processing_turn = false

	if not anim_player:
		anim_player = _find_relative_node("AnimationPlayer") as AnimationPlayer
	if not breathing_player:
		breathing_player = _find_relative_node("AnimationPlayer2") as AnimationPlayer

	_setup_button_constraints()

	var s_btn: Button = _get_start_button()
	if s_btn:
		_clean_connect(s_btn.pressed, Callable(self, "_on_action_pressed").bind("start"))

	for act in ["hit", "stand", "double", "split", "fold", "quit"]:
		var btn: Button = _get_action_button(act)
		if btn:
			_clean_connect(btn.pressed, Callable(self, "_on_action_pressed").bind(act))

	_connect_button("min bet", _on_min_bet_pressed)
	_connect_button("max bet", _on_max_bet_pressed)
	_connect_button("half bet", _on_half_bet_pressed)

	var swap_btn: Button = _get_swap_button()
	if swap_btn:
		_clean_connect(swap_btn.pressed, _on_swapcard_pressed)

	var peek_btn: Button = _get_peek_button()
	if peek_btn:
		_clean_connect(peek_btn.pressed, _on_seecard_pressed)

	var bet_in: Node = _find_relative_node("BetInput")
	if bet_in and bet_in is LineEdit:
		_clean_connect(bet_in.text_submitted, _on_bet_input_text_submitted)

	var clear_btn: Node = _find_relative_node("clear_bet")
	if clear_btn and clear_btn is Button:
		_clean_connect(clear_btn.pressed, _clear_bet)

	_wrap_all_known_buttons()
	_reset_deck()
	_reset_game_to_idle()
	_start_background_breathing()


func _resolve_breathing_anim_name() -> String:
	if not breathing_player or not is_instance_valid(breathing_player):
		return ""
	if breathing_player.has_animation(breathing_anim_name):
		return breathing_anim_name
	for anim_name in breathing_player.get_animation_list():
		var name_str := String(anim_name)
		if name_str == breathing_anim_name or name_str.ends_with("/" + breathing_anim_name):
			return name_str
	return ""


func _start_background_breathing() -> void:
	if not breathing_player or not is_instance_valid(breathing_player):
		breathing_player = _find_relative_node("AnimationPlayer2") as AnimationPlayer
	if not breathing_player or not is_instance_valid(breathing_player):
		return

	var resolved_name := _resolve_breathing_anim_name()
	if resolved_name == "":
		return

	var anim := breathing_player.get_animation(resolved_name)
	if anim:
		anim.loop_mode = Animation.LOOP_LINEAR

	if not breathing_player.is_playing() or breathing_player.current_animation != resolved_name:
		breathing_player.play(resolved_name)


func _get_card_mesh(size := CARD_SIZE, cols := 12, rows := 16) -> ArrayMesh:
	if _card_mesh != null:
		return _card_mesh

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var half := size * 0.5
	for y in range(rows):
		for x in range(cols):
			var u0 := float(x) / float(cols)
			var u1 := float(x + 1) / float(cols)
			var v0 := float(y) / float(rows)
			var v1 := float(y + 1) / float(rows)

			var p00 := Vector3(u0 * size.x - half.x, v0 * size.y - half.y, 0.0)
			var p10 := Vector3(u1 * size.x - half.x, v0 * size.y - half.y, 0.0)
			var p11 := Vector3(u1 * size.x - half.x, v1 * size.y - half.y, 0.0)
			var p01 := Vector3(u0 * size.x - half.x, v1 * size.y - half.y, 0.0)

			st.set_uv(Vector2(u0, v0)); st.add_vertex(p00)
			st.set_uv(Vector2(u1, v0)); st.add_vertex(p10)
			st.set_uv(Vector2(u1, v1)); st.add_vertex(p11)

			st.set_uv(Vector2(u0, v0)); st.add_vertex(p00)
			st.set_uv(Vector2(u1, v1)); st.add_vertex(p11)
			st.set_uv(Vector2(u0, v1)); st.add_vertex(p01)

	_card_mesh = st.commit()
	return _card_mesh


func _make_card_slot(tex: Texture2D, card_index: int, is_player: bool, bend: float, curl: float) -> Control:
	if _card_mesh_shader == null:
		_card_mesh_shader = Shader.new()
		_card_mesh_shader.code = CARD_MESH_BEND_SHADER

	var slot := Control.new()
	slot.custom_minimum_size = CARD_SIZE
	slot.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slot.size = CARD_SIZE
	slot.clip_contents = false
	slot.mouse_filter = Control.MOUSE_FILTER_STOP if is_player else Control.MOUSE_FILTER_IGNORE
	slot.set_meta("card_index", card_index)

	var mat := ShaderMaterial.new()
	mat.shader = _card_mesh_shader
	mat.set_shader_parameter("card_tex", tex)
	mat.set_shader_parameter("tint", Color(0, 0, 0, 1) if not is_player else Color.WHITE)
	mat.set_shader_parameter("bend", bend)
	mat.set_shader_parameter("curl", curl)
	mat.set_shader_parameter("edge_darken", card_edge_darken)
	mat.set_shader_parameter("taper", 1.5)

	var mesh_node := MeshInstance2D.new()
	mesh_node.name = "CardMesh"
	mesh_node.mesh = _get_card_mesh(CARD_SIZE)
	mesh_node.material = mat
	mesh_node.position = CARD_SIZE * 0.5
	slot.add_child(mesh_node)
	slot.set_meta("card_mat", mat)

	if is_player:
		slot.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		slot.gui_input.connect(func(event: InputEvent):
			if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
				if is_instance_valid(slot) and is_awaiting_card_select:
					_select_card_to_swap(int(slot.get_meta("card_index")))
		)

	return slot


func _tween_slot_curl(slot: Control, target_curl: float, duration: float = 0.25) -> void:
	if not slot or not is_instance_valid(slot) or not slot.has_meta("card_mat"):
		return
	var mat := slot.get_meta("card_mat") as ShaderMaterial
	if not mat:
		return
	var tween := create_tween()
	tween.tween_method(
		func(v: float):
			if is_instance_valid(mat):
				mat.set_shader_parameter("curl", v),
		float(mat.get_shader_parameter("curl")),
		target_curl,
		duration
	).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func _set_slot_tint(slot: Control, tint_color: Color) -> void:
	if not slot or not is_instance_valid(slot) or not slot.has_meta("card_mat"):
		return
	var mat := slot.get_meta("card_mat") as ShaderMaterial
	if mat:
		mat.set_shader_parameter("tint", tint_color)


func _rebuild_hud_registry() -> void:
	hud_panel_node = _find_hud_panel()
	_hud_labels.clear()
	for slot in HUD_SPECS.keys():
		var lbl := _resolve_hud_label(slot)
		if lbl:
			_hud_labels[slot] = lbl


func _resolve_hud_label(slot: String) -> Label:
	var spec: Dictionary = HUD_SPECS.get(slot, {})
	var prop_name: String = spec.get("export_prop", "")
	if prop_name != "":
		var exported = get(prop_name)
		if exported is Label and is_instance_valid(exported):
			return exported

	var dealer_node: Node = _find_relative_node("Dealer")
	var names: Array = spec.get("names", [])

	for candidate_name in names:
		if dealer_node:
			var direct := dealer_node.get_node_or_null(NodePath(str(candidate_name))) as Label
			if direct and is_instance_valid(direct):
				return direct

	for candidate_name in names:
		var found := _find_relative_node(str(candidate_name)) as Label
		if found and is_instance_valid(found):
			return found

	if not _hud_warned.has(slot):
		_hud_warned[slot] = true
		push_warning("HUD slot unresolved: " + slot)
	return null


func _hud_label(slot: String) -> Label:
	var lbl: Label = _hud_labels.get(slot) as Label
	if lbl and is_instance_valid(lbl):
		return lbl
	lbl = _resolve_hud_label(slot)
	if lbl:
		_hud_labels[slot] = lbl
	return lbl


func _set_hud_text(slot: String, text: String, should_show: bool = true) -> void:
	var lbl := _hud_label(slot)
	if not lbl:
		return
	lbl.visible = should_show
	lbl.clip_text = false
	if lbl.text != text:
		lbl.text = text


func _find_hud_panel() -> Control:
	if hud_panel and is_instance_valid(hud_panel):
		return hud_panel

	var root: Node = get_tree().current_scene
	if root:
		var panel: Control = root.get_node_or_null("ButtonUI/Button area") as Control
		if panel and is_instance_valid(panel):
			return panel

		panel = root.get_node_or_null("ButtonUI/Dealer/Button area") as Control
		if panel and is_instance_valid(panel):
			return panel

		var found: Node = root.find_child("Button area", true, false)
		if found is Control:
			return found as Control

	return null


func _setup_button_constraints() -> void:
	for node in player_hand_node_list:
		if node and is_instance_valid(node):
			node.mouse_filter = Control.MOUSE_FILTER_PASS
			node.clip_contents = false
			if node is BoxContainer:
				(node as BoxContainer).vertical = false
				node.add_theme_constant_override("separation", CARD_GAP)

	if dealer_hand_node and is_instance_valid(dealer_hand_node):
		dealer_hand_node.clip_contents = false
		if dealer_hand_node is BoxContainer:
			(dealer_hand_node as BoxContainer).vertical = false
			dealer_hand_node.add_theme_constant_override("separation", CARD_GAP)

	var v2: Control = _get_vbox2()
	if v2:
		v2.mouse_filter = Control.MOUSE_FILTER_PASS

	var v1: Control = _get_vbox1()
	if v1:
		v1.mouse_filter = Control.MOUSE_FILTER_PASS

	var swap_btn: Button = _get_swap_button()
	if swap_btn and swap_btn.custom_minimum_size.x <= 0:
		swap_btn.custom_minimum_size = Vector2(180, 40)

	var peek_btn: Button = _get_peek_button()
	if peek_btn and peek_btn.custom_minimum_size.x <= 0:
		peek_btn.custom_minimum_size = Vector2(180, 40)


func _format_button_text_wrapped(raw_text: String) -> String:
	var cleaned: String = raw_text.replace("\n", " ").strip_edges()
	while "  " in cleaned:
		cleaned = cleaned.replace("  ", " ")

	var limit: int = max(button_wrap_min_chars, 1)
	if cleaned.length() <= limit:
		return cleaned

	var paren_idx: int = cleaned.find(" (")
	if paren_idx > 0:
		var head: String = cleaned.substr(0, paren_idx)
		var tail: String = cleaned.substr(paren_idx + 1).replace(" ", "\u00A0")
		if head.length() <= limit + 2:
			return head + "\n" + tail

	var break_idx: int = cleaned.rfind(" ", limit)
	if break_idx <= 0:
		break_idx = limit

	var first_line: String = cleaned.substr(0, break_idx).strip_edges()
	var second_line: String = cleaned.substr(break_idx).strip_edges().replace(" ", "\u00A0")
	return first_line + "\n" + second_line


func _set_button_label(btn: Button, raw_text: String) -> void:
	if not btn or not is_instance_valid(btn):
		return
	var wrapped: String = _format_button_text_wrapped(raw_text)
	btn.text = wrapped
	btn.clip_text = false
	btn.autowrap_mode = TextServer.AUTOWRAP_OFF if "\n" in wrapped else TextServer.AUTOWRAP_WORD_SMART
	if "\n" in wrapped:
		btn.custom_minimum_size.y = max(btn.custom_minimum_size.y, 64.0)


func _wrap_all_known_buttons() -> void:
	var btns: Array[Button] = []
	var s_btn: Button = _get_start_button()
	if s_btn:
		btns.append(s_btn)
	for act in ["hit", "stand", "double", "split", "fold", "quit"]:
		var b: Button = _get_action_button(act)
		if b:
			btns.append(b)
	for n in ["min bet", "max bet", "half bet", "clear_bet"]:
		var node: Node = _find_relative_node(n)
		if node is Button:
			btns.append(node as Button)
	var swap_btn: Button = _get_swap_button()
	if swap_btn:
		btns.append(swap_btn)
	var peek_btn: Button = _get_peek_button()
	if peek_btn:
		btns.append(peek_btn)

	for btn in btns:
		_set_button_label(btn, btn.text)


func _clean_connect(sig: Signal, callable: Callable) -> void:
	for conn in sig.get_connections():
		if conn.callable == callable:
			sig.disconnect(conn.callable)
	sig.connect(callable)


func _connect_button(node_name: String, callable: Callable) -> void:
	var btn: Node = _find_relative_node(node_name)
	if btn and btn is Button:
		_clean_connect(btn.pressed, callable)


func _get_start_button() -> Button:
	if start_button:
		return start_button
	for name_variant in ["start", "Start", "StartButton", "start_button", "Deal", "DealButton", "deal", "DealBtn"]:
		var btn: Node = _find_relative_node(name_variant)
		if btn and btn is Button:
			return btn as Button
	return null


func _get_action_button(primary_name: String) -> Button:
	var variants: Array[String] = []
	match primary_name.to_lower():
		"hit": variants = ["hit", "Hit", "HitButton", "hit_button", "HitBtn"]
		"stand": variants = ["stand", "Stand", "StandButton", "stand_button", "StandBtn"]
		"double": variants = ["double", "Double", "DoubleButton", "double_down", "DoubleBtn"]
		"split": variants = ["split", "Split", "SplitButton", "split_button", "SplitBtn"]
		"fold": variants = ["fold", "Fold", "FoldButton", "fold_button", "FoldBtn"]
		"quit": variants = ["quit", "Quit", "QuitButton", "quit_button", "QuitBtn", "Exit"]

	for variant in variants:
		var btn: Node = _find_relative_node(variant)
		if btn and btn is Button:
			return btn as Button
	return null


func _get_vbox1() -> Control:
	var node: Node = _find_relative_node("VBoxContainer")
	return node as Control if node is Control else null


func _get_vbox2() -> Control:
	if vbox2 and is_instance_valid(vbox2):
		return vbox2
	var node: Node = _find_relative_node("VBoxContainer2")
	return node as Control if node is Control else null


func _on_bet_input_text_submitted(_new_text: String) -> void:
	_on_place_bet_pressed()


func _process(_delta: float) -> void:
	_update_swapcard_button_ui()
	_update_peek_button_ui()
	_update_counter_ui()
	_update_table_limit_label()
	_update_betting_button_ui()
	_update_score_labels()
	_update_boss_ui()
	_update_money_display()


func _resolve_boss_balance_label() -> Label:
	if boss_balance_label and is_instance_valid(boss_balance_label):
		return boss_balance_label
	var lbl: Label = _find_relative_node("Boss/BossBalance") as Label
	if not lbl:
		lbl = _find_relative_node("BossBalance") as Label
	if not lbl and get_tree().current_scene:
		lbl = get_tree().current_scene.find_child("BossBalance", true, false) as Label
	return lbl


func _update_boss_ui() -> void:
	if not boss_balance_label_node or not is_instance_valid(boss_balance_label_node):
		boss_balance_label_node = _resolve_boss_balance_label()
	if not boss_balance_label_node:
		return

	boss_balance_label_node.text = "YOU WIN!" if boss_balance < 0 else "Boss Balance: $" + str(boss_balance)
	if is_boss_round or always_show_boss_balance:
		boss_balance_label_node.visible = true


func _find_boss_mask_node() -> Node:
	var mask_node: Node = _find_relative_node("AspectRatioContainer/Mask")
	if not mask_node:
		mask_node = _find_relative_node("Boss/AspectRatioContainer/Mask")
	if not mask_node:
		mask_node = _find_relative_node("Mask")
	return mask_node


func _set_node_texture(node: Node, tex: Texture2D) -> bool:
	if not node or not tex:
		return false
	if node is TextureRect:
		node.texture = tex
		return true
	if node is Sprite2D:
		node.texture = tex
		return true
	for child in node.get_children():
		if _set_node_texture(child, tex):
			return true
	return false


func _get_node_texture(node: Node) -> Texture2D:
	if not node:
		return null
	if node is TextureRect:
		return node.texture
	if node is Sprite2D:
		return node.texture
	for child in node.get_children():
		var found: Texture2D = _get_node_texture(child)
		if found:
			return found
	return null


func _prepare_boss_faces() -> void:
	var mask_node: Node = _find_boss_mask_node()
	if mask_node and is_instance_valid(mask_node):
		_boss_initial_mask_node = mask_node
		if not boss_mask_texture:
			boss_mask_texture = _get_node_texture(mask_node)
		else:
			_set_node_texture(mask_node, boss_mask_texture)
		if mask_node is CanvasItem:
			mask_node.visible = true

	for face_name in ["Face1", "Face2"]:
		var face_node: Node = _find_relative_node(face_name)
		if face_node and face_node is CanvasItem:
			face_node.visible = false


func _check_boss_face() -> void:
	if boss_balance < 0 and not boss_defeated:
		boss_defeated = true
		_disable_gameplay_buttons()
		_set_betting_controls_enabled(false)
		var s_btn: Button = _get_start_button()
		if s_btn:
			_set_button_visual_state(s_btn, false, true)
		_update_boss_ui()
		await get_tree().create_timer(1.5).timeout
		_reset_boss_for_replay()
		return

	if boss_balance <= boss_face2_threshold and boss_face_stage < 2:
		boss_face_stage = 2
		_replace_mask_with_face("Face2")
	elif boss_balance <= boss_face1_threshold and boss_face_stage < 1:
		boss_face_stage = 1
		_replace_mask_with_face("Face1")


func _reset_boss_for_replay() -> void:
	boss_defeated = false
	boss_balance = boss_starting_balance
	boss_cumulative_won = 0
	boss_face_stage = 0
	_prepare_boss_faces()
	_reset_game_to_idle()


func _replace_mask_with_face(face_name: String) -> void:
	var mask_node: Node = _boss_initial_mask_node if (_boss_initial_mask_node and is_instance_valid(_boss_initial_mask_node)) else _find_boss_mask_node()
	if not mask_node:
		push_warning("Boss face swap skipped: Mask node not found.")
		return

	var target_tex: Texture2D = null
	match face_name:
		"Face1":
			target_tex = boss_face1_texture
		"Face2":
			target_tex = boss_face2_texture
		_:
			target_tex = boss_mask_texture

	var face_node: Node = _find_relative_node(face_name)
	if not target_tex and face_node:
		target_tex = _get_node_texture(face_node)

	if target_tex and _set_node_texture(mask_node, target_tex):
		if mask_node is CanvasItem:
			mask_node.visible = true
		return

	if face_node and face_node is CanvasItem:
		for other_name in ["Face1", "Face2"]:
			var other: Node = _find_relative_node(other_name)
			if other is CanvasItem:
				other.visible = (other_name == face_name)
		if mask_node is CanvasItem:
			mask_node.visible = false


func _update_score_labels() -> void:
	var player_text := "Player: 0"
	if not player_hands.is_empty() and not player_hands[0].is_empty():
		var active_hand: Array = player_hands[current_hand_index] if current_hand_index < player_hands.size() else player_hands[0]
		player_text = "Player: " + str(calculate_score(active_hand))
		if player_hands.size() > 1:
			player_text += " (Hand %d/%d)" % [current_hand_index + 1, player_hands.size()]
	_set_hud_text("player_total", player_text, true)

	var dealer_text := "Dealer: 0"
	if not dealer_hand.is_empty():
		var is_hidden := false
		if dealer_hidden_card_node and is_instance_valid(dealer_hidden_card_node) and dealer_hidden_card_node.has_meta("card_mat"):
			var mat := dealer_hidden_card_node.get_meta("card_mat") as ShaderMaterial
			is_hidden = mat != null and mat.get_shader_parameter("card_tex") == card_back
		if is_hidden:
			var visible_cards: Array[Dictionary] = dealer_hand.slice(1)
			dealer_text = "Dealer: " + str(calculate_score(visible_cards))
		else:
			dealer_text = "Dealer: " + str(calculate_score(dealer_hand))
	_set_hud_text("dealer_total", dealer_text, true)


func _set_button_visual_state(btn: BaseButton, enabled: bool, visible_state: bool = true) -> void:
	if not btn or not is_instance_valid(btn):
		return
	btn.visible = visible_state
	btn.disabled = not enabled
	btn.mouse_filter = Control.MOUSE_FILTER_STOP if enabled else Control.MOUSE_FILTER_IGNORE
	if btn is Button:
		_set_button_label(btn as Button, btn.text)
	if enabled:
		btn.modulate = Color(1, 1, 1, 1.0)
		btn.self_modulate = Color(1, 1, 1, 1.0)
	else:
		btn.modulate = Color(0.55, 0.55, 0.55, 0.65)
		btn.self_modulate = Color(0.55, 0.55, 0.55, 0.65)


func _update_swapcard_button_ui() -> void:
	var btn: Button = _get_swap_button()
	if not btn:
		return

	var hit_btn: Button = _get_action_button("hit")
	var active_hand: Array = player_hands[current_hand_index] if current_hand_index < player_hands.size() else []
	var is_player_turn: bool = not betting_phase and hit_btn and not hit_btn.disabled and active_hand.size() == 2

	if not is_player_turn or reroll_charges <= 0 or is_processing_turn:
		_set_button_label(btn, "Swap Card")
		_set_button_visual_state(btn, false, true)
		return

	if swap_cooldown <= 0:
		var lbl: String = "Tap Card (%d)" % reroll_charges if is_awaiting_card_select else "Swap Card (%d)" % reroll_charges
		_set_button_label(btn, lbl)
		_set_button_visual_state(btn, true, true)
	else:
		var rnd_label: String = "r" if swap_cooldown == 1 else "rs"
		_set_button_label(btn, "Swap Card (%d | %d%s)" % [reroll_charges, swap_cooldown, rnd_label])
		_set_button_visual_state(btn, false, true)


func _update_peek_button_ui() -> void:
	var btn: Button = _get_peek_button()
	if not btn:
		return

	var hit_btn: Button = _get_action_button("hit")
	var active_hand: Array = player_hands[current_hand_index] if current_hand_index < player_hands.size() else []
	var is_player_turn: bool = not betting_phase and hit_btn and not hit_btn.disabled and active_hand.size() >= 2

	if not is_player_turn or peek_charges <= 0 or is_processing_turn:
		_set_button_label(btn, "Peek Card")
		_set_button_visual_state(btn, false, true)
		return

	if peek_cooldown <= 0:
		_set_button_label(btn, "Peek Card (%d)" % peek_charges)
		_set_button_visual_state(btn, true, true)
	else:
		var rnd_label: String = "r" if peek_cooldown == 1 else "rs"
		_set_button_label(btn, "Peek Card (%d | %d%s)" % [peek_charges, peek_cooldown, rnd_label])
		_set_button_visual_state(btn, false, true)


func _update_counter_ui() -> void:
	_set_hud_text("card_counter", "Count: %+d" % running_count, show_card_counter)
	_set_hud_text("deck_counter", "Cards Left: %d" % draw_pile.size(), show_deck_counter)


func _update_table_limit_label() -> void:
	_set_hud_text("table_limits", "$%d - $%d" % [min_bet, max_bet], true)


func _on_swapcard_pressed() -> void:
	if is_processing_turn or betting_phase or boss_defeated:
		return

	var active_hand: Array = player_hands[current_hand_index] if current_hand_index < player_hands.size() else []
	if swap_cooldown <= 0 and reroll_charges > 0 and active_hand.size() == 2 and not draw_pile.is_empty():
		if not is_awaiting_card_select:
			is_awaiting_card_select = true
			var current_container: Control = player_hand_node_list[current_hand_index]
			if current_container:
				for child in current_container.get_children():
					if child is Control:
						_set_slot_tint(child, Color(1.3, 1.3, 0.7))
						_tween_slot_curl(child, 0.22, 0.15)
		else:
			_reset_card_highlights()


func _select_card_to_swap(index: int) -> void:
	if is_processing_turn or not is_awaiting_card_select or boss_defeated:
		return
	var active_hand: Array = player_hands[current_hand_index] if current_hand_index < player_hands.size() else []
	if active_hand.size() != 2 or index < 0 or index >= active_hand.size():
		return
	if swap_cooldown > 0 or reroll_charges <= 0:
		return
	_execute_swap(index)


func _execute_swap(target_index: int) -> void:
	is_processing_turn = true
	is_awaiting_card_select = false

	reroll_charges -= 1
	swap_cooldown = 3

	var active_hand: Array = player_hands[current_hand_index]
	var removed_card: Dictionary = active_hand[target_index]
	discard_pile.append(removed_card)
	active_hand.remove_at(target_index)

	_reset_card_highlights()
	_play_anim()

	if not draw_pile.is_empty():
		var new_card: Dictionary = draw_pile.pop_back()
		active_hand.append(new_card)
		_update_running_count(new_card["value"])

	_refresh_all_player_hands_ui()

	var current_score: int = calculate_score(active_hand)
	if current_score > 21:
		_disable_gameplay_buttons()
		await get_tree().create_timer(deal_delay).timeout

		if is_boss_round:
			boss_balance += player_bets[current_hand_index]
			await _check_boss_face()
		if boss_defeated:
			return

		if current_hand_index < player_hands.size() - 1:
			current_hand_index += 1
			is_processing_turn = false
			_enable_gameplay_buttons()
		else:
			var all_busted: bool = true
			for h in player_hands:
				if calculate_score(h) <= 21:
					all_busted = false
					break
			if all_busted:
				reveal_dealer_card()
				_end_round()
			else:
				_run_dealer_ai()
	elif current_score == 21:
		_disable_gameplay_buttons()
		await get_tree().create_timer(deal_delay).timeout
		if current_hand_index < player_hands.size() - 1:
			current_hand_index += 1
			is_processing_turn = false
			_enable_gameplay_buttons()
		else:
			_run_dealer_ai()
	else:
		is_processing_turn = false


func _on_seecard_pressed() -> void:
	if is_processing_turn or betting_phase or boss_defeated:
		return

	var hit_btn: Button = _get_action_button("hit")
	if not hit_btn or hit_btn.disabled:
		return

	if peek_cooldown <= 0 and peek_charges > 0:
		peek_charges -= 1
		peek_cooldown = 3
		if dealer_hidden_card_node and is_instance_valid(dealer_hidden_card_node):
			_tween_slot_curl(dealer_hidden_card_node, peek_curl_amount, 0.25)
			await get_tree().create_timer(0.25).timeout
		reveal_dealer_card()
		if dealer_hidden_card_node and is_instance_valid(dealer_hidden_card_node):
			_tween_slot_curl(dealer_hidden_card_node, 0.0, 0.25)


func _calculate_win_payout(base_win_amount: int) -> int:
	return base_win_amount + int(base_win_amount * win_bonus_ratio)


func _apply_loss_reduction() -> void:
	if current_bet > 0 and loss_protection_ratio > 0.0:
		balance += int(current_bet * loss_protection_ratio)


func _update_running_count(card_val: int) -> void:
	if card_val in [2, 3, 4, 5, 6]:
		running_count += 1
	elif card_val in [10, 11]:
		running_count -= 1


func _reset_card_highlights() -> void:
	is_awaiting_card_select = false
	for container in player_hand_node_list:
		if container and is_instance_valid(container):
			container.modulate = Color.WHITE
			for child in container.get_children():
				if child is Control:
					_set_slot_tint(child, Color.WHITE)
					_tween_slot_curl(child, 0.0, 0.15)


func _show_vbox2_gameplay_buttons() -> void:
	var v2: Control = _get_vbox2()
	if v2:
		v2.visible = true
		v2.show()
	for act in ["hit", "stand", "double", "split", "fold"]:
		var btn: Button = _get_action_button(act)
		if btn:
			btn.visible = true
			btn.show()
	var swap_btn: Button = _get_swap_button()
	if swap_btn:
		swap_btn.visible = true
		swap_btn.show()
	var peek_btn: Button = _get_peek_button()
	if peek_btn:
		peek_btn.visible = true
		peek_btn.show()


func _disable_gameplay_buttons() -> void:
	var v2: Control = _get_vbox2()
	if v2:
		v2.visible = true
	for act in ["hit", "stand", "double", "split", "fold"]:
		var btn: Button = _get_action_button(act)
		if btn:
			_set_button_visual_state(btn, false, true)
	var swap_btn: Button = _get_swap_button()
	if swap_btn:
		_set_button_visual_state(swap_btn, false, true)
	var peek_btn: Button = _get_peek_button()
	if peek_btn:
		_set_button_visual_state(peek_btn, false, true)


func _enable_gameplay_buttons() -> void:
	if boss_defeated:
		return
	_show_vbox2_gameplay_buttons()

	var active_hand: Array = player_hands[current_hand_index] if current_hand_index < player_hands.size() else []
	var active_bet: int = player_bets[current_hand_index] if current_hand_index < player_bets.size() else current_bet

	_set_button_visual_state(_get_action_button("hit"), true, true)
	_set_button_visual_state(_get_action_button("stand"), true, true)

	var can_double: bool = balance >= active_bet and active_hand.size() == 2
	_set_button_visual_state(_get_action_button("double"), can_double, true)

	var can_split: bool = false
	if player_hands.size() < 4 and active_hand.size() == 2 and balance >= active_bet:
		if active_hand[0]["value"] == active_hand[1]["value"]:
			if active_hand[0]["rank"] == "A":
				can_split = (player_hands.size() == 1 and current_hand_index == 0)
			else:
				can_split = true
	_set_button_visual_state(_get_action_button("split"), can_split, true)

	var can_fold: bool = active_hand.size() == 2 and player_hands.size() == 1
	_set_button_visual_state(_get_action_button("fold"), can_fold, true)

	_update_swapcard_button_ui()
	_update_peek_button_ui()


func _set_betting_controls_enabled(enabled: bool) -> void:
	if boss_defeated:
		return
	var node_names: Array[String] = ["BetInput", "clear_bet", "min bet", "max bet", "half bet", "quit"]
	for n_name in node_names:
		var node: Node = _find_relative_node(n_name) if n_name != "quit" else _get_action_button("quit")
		if node and is_instance_valid(node):
			if node is LineEdit:
				node.visible = true
				node.editable = enabled
				node.modulate = Color(1, 1, 1, 1.0) if enabled else Color(0.55, 0.55, 0.55, 0.65)
			elif node is BaseButton:
				if n_name == "quit":
					_set_button_visual_state(node, true, true)
				else:
					_set_button_visual_state(node, enabled, true)


func _reset_game_to_idle() -> void:
	if boss_defeated:
		return
	betting_phase = true
	is_awaiting_card_select = false
	is_processing_turn = false
	current_hand_index = 0
	player_bets = []

	_disable_gameplay_buttons()
	_set_betting_controls_enabled(true)

	var s_btn: Button = _get_start_button()
	if s_btn:
		_set_button_label(s_btn, "Start Game" if current_bet < min_bet else "Deal Cards")
		var can_start: bool = current_bet >= min_bet and current_bet <= max_bet
		_set_button_visual_state(s_btn, can_start, true)

	_update_money_display()
	_update_score_labels()
	_update_boss_ui()


func _update_money_display() -> void:
	_set_hud_text("balance", "Balance: $" + str(balance), true)

	var total_displayed_bet: int = current_bet
	if not player_bets.is_empty():
		total_displayed_bet = 0
		for b in player_bets:
			total_displayed_bet += b
	_set_hud_text("bet", "Current Bet: $" + str(total_displayed_bet), true)


func _on_place_bet_pressed() -> void:
	if is_processing_turn or not betting_phase_active() or boss_defeated:
		return

	var bet_in: Node = _find_relative_node("BetInput")
	if not bet_in or not (bet_in is LineEdit):
		return

	var text: String = bet_in.text.strip_edges()
	if not text.is_valid_int() or text.to_int() <= 0:
		return

	_add_bet_amount(text.to_int())
	bet_in.text = ""


func _add_bet_amount(amount: int) -> void:
	if amount <= 0 or boss_defeated:
		return

	var remaining_to_max: int = max_bet - current_bet
	var amount_to_add: int = min(amount, remaining_to_max)
	amount_to_add = min(amount_to_add, balance)

	if amount_to_add <= 0:
		_update_betting_button_ui()
		return

	balance -= amount_to_add
	current_bet += amount_to_add

	_update_money_display()
	_update_betting_button_ui()
	_refresh_start_button_state()


func _apply_bet_amount(target_bet: int) -> void:
	if boss_defeated:
		return
	target_bet = clamp(target_bet, 0, max_bet)
	var needed: int = target_bet - current_bet

	if needed > 0:
		var amount_to_add: int = min(needed, balance)
		balance -= amount_to_add
		current_bet += amount_to_add
	elif needed < 0:
		var refund: int = abs(needed)
		balance += refund
		current_bet -= refund

	_update_money_display()
	_update_betting_button_ui()
	_refresh_start_button_state()


func _refresh_start_button_state() -> void:
	var s_btn: Button = _get_start_button()
	if not s_btn:
		return
	_set_button_label(s_btn, "Deal Cards" if current_bet >= min_bet else "Start Game")
	var can_start: bool = betting_phase and not is_processing_turn and current_bet >= min_bet and current_bet <= max_bet
	_set_button_visual_state(s_btn, can_start, true)


func betting_phase_active() -> bool:
	return betting_phase and not is_processing_turn and not boss_defeated


func _on_min_bet_pressed() -> void:
	if not betting_phase_active():
		return
	_add_bet_amount(min_bet)


func _on_max_bet_pressed() -> void:
	if not betting_phase_active():
		return
	var available_max: int = min(max_bet, current_bet + balance)
	if available_max > current_bet:
		_apply_bet_amount(available_max)


func _on_half_bet_pressed() -> void:
	if not betting_phase_active():
		return
	var half_amount: int = int(balance / 2)
	var room_left: int = max_bet - current_bet
	var amount: int = int(min(half_amount, room_left))
	if amount > 0:
		_add_bet_amount(amount)


func _clear_bet() -> void:
	if not betting_phase_active():
		return
	balance += current_bet
	current_bet = 0
	_update_money_display()
	_update_betting_button_ui()
	_refresh_start_button_state()


func _update_betting_button_ui() -> void:
	var min_btn: BaseButton = _find_relative_node("min bet") as BaseButton
	var half_btn: BaseButton = _find_relative_node("half bet") as BaseButton
	var max_btn: BaseButton = _find_relative_node("max bet") as BaseButton
	var clear_btn: BaseButton = _find_relative_node("clear_bet") as BaseButton

	if not betting_phase_active():
		for btn in [min_btn, half_btn, max_btn, clear_btn]:
			if btn:
				_set_button_visual_state(btn, false, true)
		return

	var can_add: bool = current_bet < max_bet and balance > 0
	_set_button_visual_state(min_btn, can_add, true)

	var half_amount: int = int(balance / 2)
	_set_button_visual_state(half_btn, can_add and half_amount > 0, true)
	_set_button_visual_state(max_btn, can_add, true)
	_set_button_visual_state(clear_btn, current_bet > 0, true)


func _reset_deck() -> void:
	draw_pile.clear()
	discard_pile.clear()
	running_count = 0

	for suit in SUITS:
		for i in range(RANKS.size()):
			var rank_str: String = RANKS[i]
			var val: int = (i + 2) if i < 9 else (10 if i < 12 else 11)
			var tex_path: String = "res://Cards/%s_%s.png" % [suit, rank_str]
			var tex: Texture2D = load(tex_path) if ResourceLoader.exists(tex_path) else null

			draw_pile.append({
				"texture": tex,
				"value": val,
				"rank": rank_str,
				"suit": suit
			})

	draw_pile.shuffle()


func _clear_table() -> void:
	for hand in player_hands:
		for card in hand:
			discard_pile.append(card)
	for card in dealer_hand:
		discard_pile.append(card)

	player_hands = [[]]
	player_bets = [current_bet]
	current_hand_index = 0
	dealer_hand.clear()
	dealer_hidden_card_node = null
	is_awaiting_card_select = false

	for container in player_hand_node_list:
		if container and is_instance_valid(container):
			container.show()
			container.modulate = Color.WHITE
			for child in container.get_children():
				child.queue_free()

	if dealer_hand_node:
		for child in dealer_hand_node.get_children():
			child.queue_free()

	_update_score_labels()


func _refresh_all_player_hands_ui() -> void:
	for i in range(player_hand_node_list.size()):
		var container: Control = player_hand_node_list[i]
		if not container or not is_instance_valid(container):
			continue

		for child in container.get_children():
			child.queue_free()

		if i < player_hands.size() and not player_hands[i].is_empty():
			container.show()
			container.clip_contents = false
			if container is BoxContainer:
				(container as BoxContainer).vertical = false
				container.add_theme_constant_override("separation", CARD_GAP)

			var hand: Array = player_hands[i]
			var is_active_hand: bool = (i == current_hand_index and not betting_phase)
			container.modulate = Color(1.15, 1.12, 0.95, 1.0) if (is_active_hand and player_hands.size() > 1) else Color.WHITE

			for card_idx in range(hand.size()):
				var card: Dictionary = hand[card_idx]
				var rect := _make_card_slot(card["texture"], card_idx, true, card_bend_amount, 0.0)
				rect.custom_minimum_size = CARD_SIZE
				rect.size_flags_vertical = Control.SIZE_SHRINK_CENTER
				rect.z_index = card_idx + 1
				container.add_child(rect)
		else:
			container.hide()


func _deal_card_to_active_hand(is_hidden: bool = false) -> void:
	if draw_pile.is_empty():
		_reset_deck()

	var card: Dictionary = draw_pile.pop_back()
	player_hands[current_hand_index].append(card)

	if not is_hidden:
		_update_running_count(card["value"])

	_refresh_all_player_hands_ui()
	_update_score_labels()


func _deal_dealer_card(is_hidden: bool = false) -> void:
	if draw_pile.is_empty():
		_reset_deck()

	var card: Dictionary = draw_pile.pop_back()
	dealer_hand.append(card)

	if not is_hidden:
		_update_running_count(card["value"])

	if dealer_hand_node and is_instance_valid(dealer_hand_node):
		if dealer_hand_node is BoxContainer:
			(dealer_hand_node as BoxContainer).vertical = false
			dealer_hand_node.add_theme_constant_override("separation", CARD_GAP)

		var tex: Texture2D = (card_back if card_back else preload("res://Cards/back_dark.png")) if is_hidden else card["texture"]
		var slot := _make_card_slot(tex, dealer_hand.size() - 1, false, card_bend_amount * 0.5, 0.15 if is_hidden else 0.0)
		if is_hidden:
			dealer_hidden_card_node = slot
		dealer_hand_node.add_child(slot)

		var mat := slot.get_meta("card_mat") as ShaderMaterial
		if mat:
			var tween := create_tween()
			tween.tween_method(
				func(c: Color):
					if is_instance_valid(mat):
						mat.set_shader_parameter("tint", c),
				Color(0, 0, 0, 1),
				Color.WHITE,
				0.35
			).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

	_update_score_labels()


func _play_anim() -> void:
	_start_background_breathing()

	if not anim_player:
		anim_player = _find_relative_node("AnimationPlayer") as AnimationPlayer
	if not anim_player:
		return

	if is_boss_round:
		if anim_player == breathing_player:
			push_warning("AnimationPlayer and AnimationPlayer2 point to the same player; skipping Bossio.")
			return
		for anim_name in [boss_anim_name, "Bossio", "bossio"]:
			if anim_player.has_animation(anim_name):
				anim_player.play(anim_name)
				return

	if is_high_roller_round:
		for anim_name in ["test2", "Test2"]:
			if anim_player.has_animation(anim_name):
				anim_player.play(anim_name)
				return

	if anim_player.has_animation("Test"):
		anim_player.play("Test")
	elif anim_player.has_animation("test2"):
		anim_player.play("test2")
	elif anim_player.get_animation_list().size() > 0:
		anim_player.play(anim_player.get_animation_list()[0])


func start_new_round() -> void:
	if boss_defeated:
		return
	if current_bet < min_bet or current_bet > max_bet:
		return

	is_processing_turn = true
	betting_phase = false
	_clear_table()
	player_bets = [current_bet]
	_update_money_display()
	_update_boss_ui()

	if draw_pile.size() < RESHUFFLE_THRESHOLD:
		_reset_deck()

	_set_betting_controls_enabled(false)

	var s_btn: Button = _get_start_button()
	if s_btn:
		_set_button_visual_state(s_btn, false, true)

	_show_vbox2_gameplay_buttons()
	_disable_gameplay_buttons()

	for i in range(1, player_hand_node_list.size()):
		if player_hand_node_list[i]:
			player_hand_node_list[i].hide()

	_play_anim()
	current_hand_index = 0
	_deal_card_to_active_hand(false)
	await get_tree().create_timer(deal_delay).timeout

	_deal_dealer_card(true)
	await get_tree().create_timer(deal_delay).timeout

	_deal_card_to_active_hand(false)
	await get_tree().create_timer(deal_delay).timeout

	_deal_dealer_card(false)
	await get_tree().create_timer(deal_delay).timeout

	if calculate_score(player_hands[0]) == 21 and player_hands.size() == 1:
		reveal_dealer_card()
		if calculate_score(dealer_hand) == 21:
			balance += current_bet
		else:
			var base_payout: int = current_bet + int(current_bet * 1.5)
			var total_payout: int = _calculate_win_payout(base_payout)
			var net_win: int = total_payout - current_bet
			balance += total_payout
			if is_boss_round:
				boss_balance -= net_win
				boss_cumulative_won += net_win
				await _check_boss_face()
		if boss_defeated:
			return
		_end_round()
		return

	is_processing_turn = false
	_enable_gameplay_buttons()


func reveal_dealer_card() -> void:
	if dealer_hidden_card_node and is_instance_valid(dealer_hidden_card_node) and not dealer_hand.is_empty():
		var mat := dealer_hidden_card_node.get_meta("card_mat") as ShaderMaterial
		if mat and mat.get_shader_parameter("card_tex") == card_back:
			_update_running_count(dealer_hand[0]["value"])
			mat.set_shader_parameter("card_tex", dealer_hand[0]["texture"])
			mat.set_shader_parameter("tint", Color(0, 0, 0, 1))

			var tween := create_tween()
			tween.tween_method(
				func(c: Color):
					if is_instance_valid(mat):
						mat.set_shader_parameter("tint", c),
				Color(0, 0, 0, 1),
				Color.WHITE,
				0.3
			).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)

		_update_score_labels()


func calculate_score(hand: Array) -> int:
	var total: int = 0
	var aces: int = 0

	for card in hand:
		total += card["value"]
		if card["value"] == 11:
			aces += 1

	while total > 21 and aces > 0:
		total -= 10
		aces -= 1

	return total


func _run_dealer_ai() -> void:
	is_processing_turn = true
	_disable_gameplay_buttons()
	reveal_dealer_card()

	while calculate_score(dealer_hand) < 17:
		_play_anim()
		_deal_dealer_card(false)
		await get_tree().create_timer(deal_delay).timeout

	await _determine_winners()


func _determine_winners() -> void:
	var d_score: int = calculate_score(dealer_hand)

	for i in range(player_hands.size()):
		var p_score: int = calculate_score(player_hands[i])
		var hand_bet: int = player_bets[i]

		if p_score > 21:
			if is_boss_round:
				boss_balance += hand_bet
				await _check_boss_face()
		elif d_score > 21 or p_score > d_score:
			var total_payout: int = _calculate_win_payout(hand_bet * 2)
			var net_win: int = total_payout - hand_bet
			balance += total_payout
			if is_boss_round:
				boss_balance -= net_win
				boss_cumulative_won += net_win
				await _check_boss_face()
		elif p_score == d_score:
			balance += hand_bet
		else:
			if is_boss_round:
				boss_balance += hand_bet
				await _check_boss_face()
			if hand_bet > 0 and loss_protection_ratio > 0.0:
				balance += int(hand_bet * loss_protection_ratio)

	if boss_defeated:
		return
	_end_round()


func _end_round() -> void:
	if boss_defeated:
		return
	current_bet = 0
	is_processing_turn = false
	current_hand_index = 0

	if swap_cooldown > 0:
		swap_cooldown -= 1
	if peek_cooldown > 0:
		peek_cooldown -= 1

	_update_money_display()
	_update_boss_ui()
	_reset_card_highlights()
	_reset_game_to_idle()


func _on_action_pressed(action: String) -> void:
	if boss_defeated:
		return
	if is_processing_turn and action != "start" and action != "quit":
		return

	match action:
		"start":
			if current_bet >= min_bet and current_bet <= max_bet:
				start_new_round()
			else:
				_reset_game_to_idle()

		"hit":
			is_processing_turn = true
			_reset_card_highlights()
			_play_anim()
			_deal_card_to_active_hand(false)

			var active_hand: Array = player_hands[current_hand_index]
			var current_score: int = calculate_score(active_hand)
			if current_score > 21:
				_disable_gameplay_buttons()
				await get_tree().create_timer(deal_delay).timeout
				if is_boss_round:
					boss_balance += player_bets[current_hand_index]
					await _check_boss_face()
				if boss_defeated:
					return

				if current_hand_index < player_hands.size() - 1:
					current_hand_index += 1
					is_processing_turn = false
					_enable_gameplay_buttons()
				else:
					var all_busted: bool = true
					for h in player_hands:
						if calculate_score(h) <= 21:
							all_busted = false
							break
					if all_busted:
						reveal_dealer_card()
						_end_round()
					else:
						_run_dealer_ai()
			elif current_score == 21:
				_disable_gameplay_buttons()
				await get_tree().create_timer(deal_delay).timeout
				if current_hand_index < player_hands.size() - 1:
					current_hand_index += 1
					is_processing_turn = false
					_enable_gameplay_buttons()
				else:
					_run_dealer_ai()
			else:
				is_processing_turn = false
				_enable_gameplay_buttons()

		"stand":
			_reset_card_highlights()
			if current_hand_index < player_hands.size() - 1:
				current_hand_index += 1
				_enable_gameplay_buttons()
			else:
				_run_dealer_ai()

		"double":
			var active_bet: int = player_bets[current_hand_index] if current_hand_index < player_bets.size() else current_bet
			var active_hand: Array = player_hands[current_hand_index]
			if balance >= active_bet and active_hand.size() == 2:
				is_processing_turn = true
				_reset_card_highlights()
				_disable_gameplay_buttons()

				balance -= active_bet
				player_bets[current_hand_index] *= 2

				_update_money_display()
				_play_anim()
				_deal_card_to_active_hand(false)
				await get_tree().create_timer(deal_delay).timeout
				if boss_defeated:
					return

				if current_hand_index < player_hands.size() - 1:
					current_hand_index += 1
					is_processing_turn = false
					_enable_gameplay_buttons()
				elif calculate_score(player_hands[current_hand_index]) <= 21:
					_run_dealer_ai()
				else:
					if is_boss_round:
						boss_balance += player_bets[current_hand_index]
						await _check_boss_face()
					if boss_defeated:
						return
					var all_busted: bool = true
					for h in player_hands:
						if calculate_score(h) <= 21:
							all_busted = false
							break
					if all_busted:
						reveal_dealer_card()
						_end_round()
					else:
						_run_dealer_ai()

		"split":
			var active_hand: Array = player_hands[current_hand_index]
			var active_bet: int = player_bets[current_hand_index] if current_hand_index < player_bets.size() else current_bet
			if player_hands.size() < 4 and active_hand.size() == 2 and balance >= active_bet:
				if active_hand[0]["value"] == active_hand[1]["value"]:
					is_processing_turn = true
					_reset_card_highlights()
					_disable_gameplay_buttons()

					balance -= active_bet
					var split_card: Dictionary = active_hand.pop_back()
					var new_hand: Array = [split_card]
					player_hands.insert(current_hand_index + 1, new_hand)
					player_bets.insert(current_hand_index + 1, active_bet)

					if not draw_pile.is_empty():
						active_hand.append(draw_pile.pop_back())
					if not draw_pile.is_empty():
						new_hand.append(draw_pile.pop_back())

					_refresh_all_player_hands_ui()
					_update_money_display()
					is_processing_turn = false
					_enable_gameplay_buttons()

		"fold":
			is_processing_turn = true
			_reset_card_highlights()
			_disable_gameplay_buttons()
			reveal_dealer_card()

			var refund: int = int(current_bet * 0.5)
			var boss_gain: int = current_bet - refund
			balance += refund
			if is_boss_round:
				boss_balance += boss_gain
				await _check_boss_face()
			if boss_defeated:
				return

			_apply_loss_reduction()
			_end_round()

		"quit":
			if current_bet > 0 and betting_phase:
				balance += current_bet
				current_bet = 0
			elif current_bet > 0 and not player_hands[0].is_empty():
				_apply_loss_reduction()
				current_bet = 0
			_update_money_display()
			if quit_scene_path != "" and ResourceLoader.exists(quit_scene_path):
				get_tree().change_scene_to_file(quit_scene_path)


func _find_relative_node(node_name: String) -> Node:
	if has_node(node_name):
		return get_node(node_name)

	if "/" in node_name:
		var parts: PackedStringArray = node_name.split("/")
		var base_node: Node = _find_relative_node(parts[0])
		if base_node:
			var current: Node = base_node
			for i in range(1, parts.size()):
				if current.has_node(parts[i]):
					current = current.get_node(parts[i])
				else:
					return null
			return current

	var target: Node = find_child(node_name, true, false)
	if target and is_instance_valid(target):
		return target

	var curr: Node = get_parent()
	while curr:
		target = curr.find_child(node_name, true, false)
		if target and is_instance_valid(target):
			return target
		curr = curr.get_parent()

	if get_tree().current_scene:
		target = get_tree().current_scene.find_child(node_name, true, false)
		if target and is_instance_valid(target):
			return target

	return null


func _get_swap_button() -> Button:
	for n in ["swapcard", "CardSwap", "swap", "Card Swap"]:
		var b: Node = _find_relative_node(n)
		if b is Button:
			return b as Button
	return null


func _get_peek_button() -> Button:
	for n in ["seecard", "SeeCard", "See card", "peek", "PeekCard", "Peek"]:
		var b: Node = _find_relative_node(n)
		if b is Button:
			return b as Button
	return null


func _on_different_pressed() -> void:
	if testing_scene_path != "" and ResourceLoader.exists(testing_scene_path):
		get_tree().change_scene_to_file(testing_scene_path)
