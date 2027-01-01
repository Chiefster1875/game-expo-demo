extends Control

@onready var anim_eyes: AnimationPlayer = $AnimationPlayer
@onready var anim_menu: AnimationPlayer = $AnimationPlayer2
@onready var start_button: Button = $start # Adjust path if your button is nested deeper

@export var game_scene_path := "res://game.tscn" # Update if your scene lives in a subfolder
@export var eyes_wait_time := 1.2 # Seconds to let the Eyes animation play before fading out
@export var fade_duration := 0.8 # Seconds for the fade-out to black

var _is_starting := false
var _menu_reverse := false
var _fade_overlay: ColorRect


func _ready() -> void:
	_setup_fade_overlay()

	var menu_anim := anim_menu.get_animation("Menu/new_animation")
	if menu_anim != null:
		menu_anim.loop_mode = Animation.LOOP_PINGPONG
	anim_menu.play("Menu/new_animation")
	if not anim_menu.animation_finished.is_connected(_on_menu_anim_finished):
		anim_menu.animation_finished.connect(_on_menu_anim_finished)


func _setup_fade_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 100
	add_child(layer)

	_fade_overlay = ColorRect.new()
	_fade_overlay.color = Color(0.0, 0.0, 0.0, 0.0)
	_fade_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fade_overlay.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(_fade_overlay)


func _on_menu_anim_finished(anim_name: StringName) -> void:
	if _is_starting:
		return
	# Fallback if a saved/imported animation ignores loop_mode
	if anim_name == &"Menu/new_animation":
		if _menu_reverse:
			anim_menu.play("Menu/new_animation")
		else:
			anim_menu.play_backwards("Menu/new_animation")
		_menu_reverse = not _menu_reverse


func _on_start_button_down() -> void:
	if _is_starting:
		return
	_is_starting = true
	start_button.disabled = true

	var tween := create_tween()
	tween.tween_property(start_button, "modulate:a", 0.0, 0.35)
	tween.finished.connect(_on_start_fade_finished)


func _on_start_fade_finished() -> void:
	start_button.visible = false
	anim_eyes.play("Eyes")

	await get_tree().create_timer(eyes_wait_time).timeout
	if not is_inside_tree():
		return

	var fade_out := create_tween()
	fade_out.tween_property(_fade_overlay, "color:a", 1.0, fade_duration)
	await fade_out.finished

	get_tree().change_scene_to_file(game_scene_path)
