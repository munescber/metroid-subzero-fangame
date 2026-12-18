extends Camera2D

class_name DebugCamera

## Camera for experimental/sandbox scenes that have no RoomCamera / RoomManager.
## - Follows the player (pixel-snapped) until you pan.
## - Mouse wheel: zoom through ZOOM_LEVELS.
## - Middle mouse drag: pan freely (switches to free mode).
## - Tab: toggle follow / free.
## - T: teleport the player to the mouse cursor.

const ZOOM_LEVELS: Array[float] = [0.5, 1.0, 2.0, 3.0, 4.0]

@export var player_path: NodePath = ^"../player_rundas"
@export var start_zoom_index: int = 1

var player: CharacterBody2D
var free_mode: bool = false
var _zoom_index: int

func _ready() -> void:
	process_callback = Camera2D.CAMERA2D_PROCESS_PHYSICS
	position_smoothing_enabled = false
	_zoom_index = clampi(start_zoom_index, 0, ZOOM_LEVELS.size() - 1)
	_apply_zoom()
	player = get_node_or_null(player_path) as CharacterBody2D
	if player == null:
		player = get_tree().get_first_node_in_group("player") as CharacterBody2D
	if player == null:
		free_mode = true
		push_warning("[DebugCamera] No player found; starting in free mode.")
	else:
		global_position = player.global_position
	make_current()

func _physics_process(_delta: float) -> void:
	if not free_mode and player != null:
		global_position = player.global_position.round()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			_set_zoom_index(_zoom_index + 1)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_set_zoom_index(_zoom_index - 1)
	elif event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE):
		free_mode = true
		global_position -= event.relative / zoom
	elif event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_TAB:
			free_mode = not free_mode
		elif event.keycode == KEY_T and player != null:
			player.global_position = get_global_mouse_position()
			player.velocity = Vector2.ZERO

func _set_zoom_index(index: int) -> void:
	_zoom_index = clampi(index, 0, ZOOM_LEVELS.size() - 1)
	_apply_zoom()

func _apply_zoom() -> void:
	zoom = Vector2.ONE * ZOOM_LEVELS[_zoom_index]
