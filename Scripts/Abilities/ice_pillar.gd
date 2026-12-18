extends StaticBody2D

class_name IcePillar

## Temporary solid platform summoned by IcePillarAbility. A stationary world object (never a child of
## the player) that frees itself when its lifetime runs out. The node's origin is the TOP-CENTER of the
## pillar, so spawning it at a surface position places the top face exactly there.
## It sits on its own physics layer (IcePillar) and in the `ice_pillar` group, which is how the player
## tells it apart from permanent ground. Only the player's mask includes that layer.

## Emitted when the lifetime runs out, as the break animation starts (the pillar is still on screen).
signal expired
## Emitted right before the pillar frees itself, after the break animation has finished.
signal broken

## Animation lifecycle. Every animation is optional: a missing one is skipped.
## create_pillar (once) -> idle (loop) -> about_to_break (loop, last `warning_fraction` of the
## lifetime) -> break (once) -> freed.
enum State { BUILDING, IDLE, WARNING, BREAKING }

const ANIM_CREATE := &"create_pillar"
const ANIM_IDLE := &"idle"
const ANIM_WARNING := &"about_to_break"
const ANIM_BREAK := &"break"

const GROUP := &"ice_pillar"
## Size of the placeholder texture in the scene; the sprite is scaled to `size`.
const PLACEHOLDER_SIZE := Vector2(24, 12)

## Set both before add_child(); they are applied in _ready().
@export var size: Vector2 = Vector2(24, 12)
## Total time the pillar exists, counted from spawn; the build animation is part of it.
@export var lifetime: float = 1.25
## Share of the lifetime, at its end, spent in the about_to_break warning (0.25 = last quarter).
@export_range(0.0, 1.0) var warning_fraction: float = 0.25

var state: State = State.BUILDING

@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D
@onready var collision: CollisionShape2D = $CollisionShape2D
@onready var timer: Timer = $Timer


func _ready() -> void:
	add_to_group(GROUP)

	var shape := RectangleShape2D.new()
	shape.size = size
	collision.shape = shape
	collision.position = Vector2(0.0, size.y * 0.5)

	sprite.position = collision.position
	sprite.scale = size / PLACEHOLDER_SIZE
	_prepare_animation_loops()
	sprite.animation_finished.connect(_on_animation_finished)

	_set_state(State.BUILDING)

	# first timeout starts the warning, the second one breaks the pillar
	timer.one_shot = true
	timer.timeout.connect(_on_timer_timeout)
	timer.start(maxf(lifetime * (1.0 - warning_fraction), 0.01))


func _set_state(new_state: State) -> void:
	state = new_state
	match state:
		State.BUILDING:
			if not _play(ANIM_CREATE):
				_set_state(State.IDLE)
		State.IDLE:
			_play(ANIM_IDLE)
		State.WARNING:
			# without the animation the idle pose just keeps playing
			_play(ANIM_WARNING)
		State.BREAKING:
			expired.emit()
			if not _play(ANIM_BREAK):
				_finish()


## Plays `anim_name` if the SpriteFrames has it. Returns whether it started.
func _play(anim_name: StringName) -> bool:
	if sprite.sprite_frames == null or not sprite.sprite_frames.has_animation(anim_name):
		return false
	sprite.play(anim_name)
	return true


## One-shot animations must not loop or animation_finished never fires; looping ones must loop.
func _prepare_animation_loops() -> void:
	var frames := sprite.sprite_frames
	if frames == null:
		return
	for anim_name in [ANIM_CREATE, ANIM_BREAK]:
		if frames.has_animation(anim_name):
			frames.set_animation_loop(anim_name, false)
	for anim_name in [ANIM_IDLE, ANIM_WARNING]:
		if frames.has_animation(anim_name):
			frames.set_animation_loop(anim_name, true)


func _on_animation_finished() -> void:
	match state:
		State.BUILDING:
			_set_state(State.IDLE)
		State.BREAKING:
			_finish()


func _on_timer_timeout() -> void:
	if state == State.BREAKING:
		return
	if state != State.WARNING:
		# warning phase starts; the rest of the lifetime is its length
		_set_state(State.WARNING)
		var remaining := lifetime * warning_fraction
		if remaining > 0.0:
			timer.start(remaining)
			return
	_set_state(State.BREAKING)


func _finish() -> void:
	broken.emit()
	queue_free()
