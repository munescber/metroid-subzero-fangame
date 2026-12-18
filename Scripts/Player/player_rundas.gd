extends CharacterBody2D

## Emitted when health changes (damage, heal, new max). Forwarded from HealthComponent.
signal health_changed(current_hp: int, max_hp: int)
## Emitted when missile ammo or capacity changes.
signal missiles_changed(current_ammo: int, max_ammo: int)
## Emitted once, when missiles are first unlocked.
signal missiles_acquired
## Emitted once, when the charge beam is first unlocked.
signal charge_beam_acquired
## Emitted once, when the dash (dash, downward dash and slide) is first unlocked.
signal dash_acquired
## Emitted once, when Power Grip (automatic ledge grabbing) is first unlocked.
signal power_grip_acquired
## Emitted once when health reaches zero, before the Game Over screen is shown.
signal died

# ==================================================
# Player Movement Settings
# ==================================================

const MOVE_SPEED := 80.0
const SHOOT_COOLDOWN := 0.25
const MISSILE_COOLDOWN := 0.20
const BULLET_OFFSET := Vector2(12, 0)
const AIM_UP_ANGLE := PI/4
const AIM_DOWN_ANGLE := -PI/4
const DASH_DISTANCE := 48.0
const DASH_SPEED := 280.0
const DASH_COOLDOWN := 1.0
const DASH_WINDUP := 0.06  # brief mid-air hang before the burst
const DASH_AFTERIMAGE_INTERVAL := 0.04
const DOWN_DASH_DISTANCE := 80.0  # path length along the 45° diagonal
const DOWN_DASH_SPEED := 360.0
const CHARGE_EFFECT_MIN_SCALE := 0.4
const CHARGE_EFFECT_MAX_SCALE := 1.0

# Variable jump height: the jump always starts at jump_velocity (full jump). Releasing
# the button while still rising multiplies the upward speed once by jump_release_multiplier.
# Initial upward speed in px/s (negative = up). More negative = higher full jump.
@export var jump_velocity: float = -320.0
# Fraction of the upward speed kept when jump is released early (0 = stop rising at once,
# 1 = no cut). Lower values give shorter tap jumps. Suggested range: 0.3 - 0.6.
@export_range(0.0, 1.0, 0.05) var jump_release_multiplier: float = 0.5
# True from the jump start until the player lands, starts falling, dashes or gets hit.
# It restricts the cut to the player's own jump, and makes it happen at most once.
var is_jump_rising: bool = false

# Spin jump: a jump taken with enough horizontal speed plays SPIN_JUMP_ANIM and gets a
# slightly stronger takeoff. The style is chosen once at takeoff, never while airborne.
# Minimum |velocity.x| in px/s at takeoff. Run speed is a flat MOVE_SPEED (no acceleration),
# so this currently acts as a "is running" switch; keep it at or below MOVE_SPEED.
@export var spin_jump_speed_threshold: float = 80.0
# Multiplies jump_velocity at takeoff (> 1 = higher, since jump_velocity is negative).
@export_range(1.0, 1.5, 0.01) var spin_jump_velocity_multiplier: float = 1.08
# SpriteFrames animation name for the spin (looping OFF so animation_finished fires).
const SPIN_JUMP_ANIM := "spin_jump"
# SpriteFrames animation played for the whole slide (add it to the AnimatedSprite2D yourself).
const SLIDE_ANIM := "slide"
# True from a spin takeoff until the animation ends, or the player lands, dashes or gets hit.
var is_spin_jumping: bool = false

# The player's own gravity in px/s^2, independent of the project's default_gravity
# (which other bodies, such as the rhinobug, still read).
@export var jump_gravity: float = 750.0
# Near the apex (|velocity.y| below the threshold) gravity is scaled by this multiplier,
# which makes the player hang briefly. It applies to tap and held jumps alike, and it
# never touches velocity, so the jump-release cut keeps working. 1.0 disables it.
@export_range(0.1, 1.0, 0.05) var apex_gravity_multiplier: float = 0.65
# Vertical speed in px/s under which the apex multiplier is active.
@export var apex_velocity_threshold: float = 60.0
# Terminal downward speed in px/s, applied to normal airborne falling only.
@export var max_fall_speed: float = 400.0

# Sound effects (played through AudioManager). Leave empty for silence.
@export_group("Sounds")
@export var sfx_bullet: AudioStream
## Loops while the shoot key is held charging; stops on release or when the beam fires.
@export var sfx_charge_loop: AudioStream
@export var sfx_charge_shot: AudioStream
## Played once on a standing/normal jump (spin jumps use sfx_spin_jump instead).
@export var sfx_jump: AudioStream
## Loops for as long as the spin jump lasts (until the spin ends, landing, a shot, dash or hit).
@export var sfx_spin_jump: AudioStream
@export var sfx_missile: AudioStream
## Played once when touching the floor after being airborne.
@export var sfx_land: AudioStream
## Loops while walking on the floor; stops when standing still, airborne or dashing.
@export var sfx_walk: AudioStream
## Played once each time the player takes damage (not when the hit is ignored during invulnerability).
@export var sfx_hurt: AudioStream
@export_group("")

# Slide collision: a shorter, wider rectangle that replaces the normal body shape while
# sliding. Its bottom edge is aligned at runtime with the bottom of the normal shape
# (scale included), so the feet stay on the floor when switching. Edit the size here;
# the position set on the SlideCollisionShape2D nodes in the scene is overridden at startup.
@export_group("Slide Collision")
## Size in px of the slide collision (body and hurtbox). Keep the height slightly below the
## narrowest gap you want to slide through (9.5 fits a 10 px gap; an exact fit jams on the
## physics safe margin).
@export var slide_collision_size: Vector2 = Vector2(16.0, 9.5):
	set(value):
		slide_collision_size = value.max(Vector2.ONE)
		if is_node_ready():
			_layout_slide_shapes()
@export_group("")

# Ground slide (S + K while grounded). The burst lasts slide_duration; if the player still
# can't stand afterwards (low ceiling) the slide goes on in SLIDE_RECOVERY until they can.
@export_group("Slide")
## Horizontal speed in px/s during the slide and the recovery that follows it.
@export var slide_speed: float = 180.0
## Seconds of the initial burst. The slide continues past this while there is no room to stand.
@export var slide_duration: float = 0.45
## Seconds after the player stands up before another slide can start.
@export var slide_cooldown: float = 0.5
@export_group("")

enum SlideState { NONE, SLIDING, SLIDE_RECOVERY }
var slide_state: SlideState = SlideState.NONE
var slide_direction: float = 1.0
var slide_timer: float = 0.0
var slide_cooldown_timer: float = 0.0
# The clearance query is this much wider (each side) and taller (top) than the shape it tests.
# It must exceed the physics safe margin (0.08 px), or a shape that fits "by a hair" gets nudged
# by the engine's recovery step when it is enabled.
const SLIDE_CLEARANCE_MARGIN := 0.1
# The query's bottom is this much shorter, since the player rests slightly above the floor.
const SLIDE_FLOOR_TOLERANCE := 0.05
var _clearance_shape := RectangleShape2D.new()
@onready var sprite: AnimatedSprite2D = $AnimatedSprite2D
@onready var normal_shape: CollisionShape2D = $CollisionShape2D
@onready var slide_shape: CollisionShape2D = $SlideCollisionShape2D
@onready var normal_hurtbox_shape: CollisionShape2D = $Hurtbox/CollisionShape2D
@onready var slide_hurtbox_shape: CollisionShape2D = $Hurtbox/SlideCollisionShape2D
@onready var muzzle = $Muzzle
# Holds the fixed per-aim Marker2D positions (authored for the right-facing pose)
@onready var muzzle_markers: Node2D = $Muzzles
@onready var charge_effect: Sprite2D = $Muzzle/ChargeEffect

var shoot_timer: float = 0.0
var missile_timer: float = 0.0
var bullet_scene: PackedScene = preload("res://Scenes/Player/bullet.tscn")
var charge_beam_scene: PackedScene = preload("res://Scenes/Player/charge_beam.tscn")
var missile_scene: PackedScene = preload("res://Scenes/Player/missile.tscn")

# Charge beam state: pressing "shoot" starts a charge. On release the player fires
# a normal bullet, or the charge beam if held past charge_time_required.
# While the charge beam is locked, the press only arms a normal bullet: no charge
# time, glow, loop sound, charge beam or pickup magnet.
## Whether the charge beam is unlocked at start (set true to test without the pickup).
@export var charge_beam_unlocked: bool = false:
	set(value):
		var newly_unlocked := value and not charge_beam_unlocked
		charge_beam_unlocked = value
		if newly_unlocked:
			charge_beam_acquired.emit()
@export var charge_time_required: float = 0.8
var is_charging: bool = false
var _charge_loop_player: AudioStreamPlayer
var _spin_loop_player: AudioStreamPlayer
var _walk_loop_player: AudioStreamPlayer
var _was_on_floor: bool = true
const WALK_SFX_MIN_SPEED := 10.0
var is_charged: bool = false
var charge_time: float = 0.0
var aim_angle: float = 0.0
# Held aim actions, oldest press first (see get_aim_direction for the priority rule)
const AIM_ACTIONS: Array[String] = ["up", "down", "aim_diag_up", "aim_diag_down"]
var _aim_press_order: Array[String] = []
var dash_cooldown_timer: float = 0.0
## Whether the dash, downward dash and slide (all on the "dash" action) are unlocked at start
## (set true to test without the pickup).
@export var dash_unlocked: bool = false:
	set(value):
		var newly_unlocked := value and not dash_unlocked
		dash_unlocked = value
		if newly_unlocked:
			dash_acquired.emit()
## Whether Power Grip (automatic ledge grab, hang and climb) is unlocked at start
## (set true to test without the pickup). See LedgeGrabAbility.
@export var power_grip_unlocked: bool = false:
	set(value):
		var newly_unlocked := value and not power_grip_unlocked
		power_grip_unlocked = value
		if newly_unlocked:
			power_grip_acquired.emit()
var dash_remaining_distance: float = 0.0
var dash_direction: float = 1.0
var is_dashing: bool = false
var dash_is_downward: bool = false
# per airborne sequence; both reset on landing
var air_dash_used: bool = false
var down_dash_used: bool = false
var dash_windup_timer: float = 0.0
var dash_afterimage_timer: float = 0.0
var dash_afterimage_scene: PackedScene = preload("res://Scenes/Player/dash_afterimage.tscn")

# Health component (instantiated at runtime)
var health_comp: HealthComponent = null
const GAME_OVER_SCENE := "res://Scenes/UI/game_over_screen.tscn"
## Set once health hits zero; makes the death sequence run a single time.
var _is_dead: bool = false
## Set when the Mission Complete sequence takes over; distinct from _is_dead. See play_victory().
var _is_victory: bool = false
## Name of the optional "victory" animation in the sprite's SpriteFrames (art is added by hand).
const VICTORY_ANIM := &"victory"
## Seconds the victory pose is held before the Mission Complete screen. Set it to the animation length.
@export var victory_duration: float = 4.0
signal victory_started
signal victory_finished

## Mission Start / Continue presentation (see PlayerSequence). While set, controls are off and the
## front-facing animation below is shown.
var _is_presenting: bool = false
var _presentation_flip_h: bool = false
var _presentation_invulnerable: bool = false
## Name of the front-facing animation to add to the sprite's SpriteFrames (art is added by hand).
## Falls back to the idle pose, with a warning, while it does not exist.
const PRESENT_ANIM := &"face_forward"

# Health and damage tuning
@export var max_health: int = 100
## Seconds between dying and the level reloading from the last save.
@export var reload_delay: float = 1.5
@export var debug_enabled: bool = false

## Id under which SaveManager stores this player's stats.
var save_id: String = "player"

# Missiles: unlock state and ammo are independent (unlocked with 0 ammo can't fire).
## Whether missile shooting is unlocked at start (set true to test without a pickup).
@export var missiles_unlocked: bool = false:
	set(value):
		var newly_unlocked := value and not missiles_unlocked
		missiles_unlocked = value
		if newly_unlocked:
			missiles_acquired.emit()
## Maximum missile ammo the player can carry (raise with increase_missile_capacity).
@export_range(0, 9999, 1, "or_greater") var missile_max_ammo: int = 0:
	set(value):
		missile_max_ammo = maxi(value, 0)
		missiles_changed.emit(missile_ammo, missile_max_ammo)
## Current missile ammo. Starting value is editable for testing; never negative.
@export_range(0, 9999, 1, "or_greater") var missile_ammo: int = 0:
	set(value):
		missile_ammo = maxi(value, 0)
		missiles_changed.emit(missile_ammo, missile_max_ammo)

# Damage / invulnerability
@export var invulnerability_time: float = 0.8
var invulnerable: bool = false
var invul_timer: float = 0.0
var invul_blink_interval: float = 0.08
var invul_blink_timer: float = 0.0
var _original_modulate: Color = Color(1,1,1,1)

# Knockback
@export var knockback_x: float = 120.0
@export var knockback_y: float = 140.0
@export var knockback_lock_duration: float = 0.2  # briefly ignores movement input so the knockback is actually felt
var knockback_lock_timer: float = 0.0

# Hurt animation: while hurt_timer > 0 the "hurt" animation overrides every other pose.
# It is skipped if the SpriteFrames has no animation named "hurt".
@export var hurt_animation_duration: float = 0.3
var hurt_timer: float = 0.0

# Player damage tuning for debugging
@export var player_damage_taken: int = 1



# Hold-to-aim. Single source of truth for where bullets, charge beams and missiles go.
#   no key        -> horizontal (facing side)
#   up (W)        -> straight up, any state
#   down (S)      -> airborne only: straight down (ignored on the ground)
#   aim_diag_up   (Q) -> diagonal up, any state
#   aim_diag_down (E) -> diagonal down, ignored while grounded and standing still
# Priority rule: the most recently pressed key that is valid in the current state wins.
# When it is released (or becomes invalid, e.g. S on landing) the next most recent held
# valid key is used, and with none left the aim returns to horizontal.
# Diagonals and horizontal follow the facing side; straight up/down do not.
func get_aim_direction() -> Vector2:
	# horizontal is -1 when facing left, +1 when facing right
	var horizontal: float = -1.0 if sprite.flip_h else 1.0
	var grounded: bool = is_on_floor()

	for i in range(_aim_press_order.size() - 1, -1, -1):
		var action: String = _aim_press_order[i]
		if action == "up":
			return Vector2.UP
		elif action == "down" and not grounded:
			return Vector2.DOWN
		elif action == "aim_diag_up":
			return Vector2(horizontal, -1.0).normalized()
		elif action == "aim_diag_down" and not (grounded and not _is_moving_horizontally()):
			return Vector2(horizontal, 1.0).normalized()

	return Vector2(horizontal, 0.0)


# True while the player is running (move key held) or still carrying horizontal speed,
# e.g. from knockback or a dash. Same "moving" notion as the walk animation.
func _is_moving_horizontally() -> bool:
	return abs(velocity.x) > 0.0 or Input.get_axis("left", "right") != 0.0


# Keeps _aim_press_order sorted by press time (oldest first) for the held aim keys.
func _update_aim_press_order() -> void:
	for action in AIM_ACTIONS:
		if Input.is_action_just_pressed(action):
			_aim_press_order.erase(action)
			_aim_press_order.append(action)
		elif Input.is_action_pressed(action):
			# held but never seen as pressed (e.g. pressed while physics was paused)
			if not _aim_press_order.has(action):
				_aim_press_order.append(action)
		else:
			_aim_press_order.erase(action)


# ==================================================
# Initialization
# ==================================================

var _projectile_parent: Node

## Ice Pillar mobility ability; created in _ready() and updated at the end of _physics_process().
var ice_pillar_ability: IcePillarAbility
## Power Grip mobility ability; created in _ready(). Driven from _physics_process() (see LedgeGrabAbility).
var ledge_grab_ability: LedgeGrabAbility

func _ready():
	# Registered in code (not saved in the scene) so the group survives scene re-saves.
	add_to_group("player")
	add_to_group("saveable")
	_layout_slide_shapes()
	set_slide_collision_active(false)
	ice_pillar_ability = IcePillarAbility.new()
	ice_pillar_ability.name = "IcePillarAbility"
	add_child(ice_pillar_ability)
	ice_pillar_ability.setup(self, normal_shape)
	ledge_grab_ability = LedgeGrabAbility.new()
	ledge_grab_ability.name = "LedgeGrabAbility"
	add_child(ledge_grab_ability)
	ledge_grab_ability.setup(self, normal_shape)
	sprite.play("idle")
	sprite.animation_finished.connect(_on_sprite_animation_finished)
	_update_muzzle_position()

	# initialize HealthComponent with the exported max health before any fight damage occurs
	health_comp = HealthComponent.new()
	health_comp.set_max_health(max_health)
	add_child(health_comp)
	health_comp.connect("damaged", Callable(self, "_on_health_damaged"))
	health_comp.connect("died", Callable(self, "_on_health_died"))
	health_comp.health_changed.connect(func(cur: int, mx: int) -> void: health_changed.emit(cur, mx))

	# save original sprite modulate for blinking
	_original_modulate = sprite.modulate

	# Hurtbox signals are handled by the Hurtbox API (no fallback hookup)

# ==================================================
# Main Physics Loop
# ==================================================

func _physics_process(delta):
	ledge_grab_ability.pre_update(delta)
	apply_gravity(delta)
	handle_slide(delta)
	handle_jump()
	handle_aim()
	handle_shoot(delta)
	handle_dash(delta)
	
	if knockback_lock_timer > 0.0:
		knockback_lock_timer -= delta
	elif not is_dashing and slide_state == SlideState.NONE and not ledge_grab_ability.is_active():
		handle_horizontal_movement()

	hurt_timer = maxf(hurt_timer - delta, 0.0)
	update_animation()
	_update_spin_loop()

	# invulnerability handling (blink + timer)
	if invulnerable:
		invul_timer = max(invul_timer - delta, 0.0)
		invul_blink_timer -= delta
		if invul_blink_timer <= 0.0:
			invul_blink_timer = invul_blink_interval
			# toggle alpha for blink effect
			sprite.modulate = Color(1,1,1, 0.5) if sprite.modulate.a == 1.0 else _original_modulate
		if invul_timer <= 0.0:
			invulnerable = false
			sprite.modulate = _original_modulate

	move_and_slide()
	_update_slide_after_move()
	_update_ground_sfx()
	ice_pillar_ability.physics_update()
	# before the dash wall check below: a dash that reaches a wall can still turn into a ledge grab
	ledge_grab_ability.detect_after_move()

	# the wall check is skipped during the windup, since no dash movement has happened yet
	if is_dashing and dash_windup_timer <= 0.0 and is_on_wall():
		_end_dash()
	# the downward dash also stops on the floor or a ceiling so it can't slide along them
	elif is_dashing and dash_is_downward and (is_on_floor() or is_on_ceiling()):
		_end_dash()


func handle_shoot(delta):
	shoot_timer = max(shoot_timer - delta, 0.0)
	missile_timer = max(missile_timer - delta, 0.0)

	# no shooting or charging while sliding or hanging from a ledge; a charge in progress is dropped
	if slide_state != SlideState.NONE or ledge_grab_ability.is_active():
		if is_charging:
			_reset_charge()
		return
	if Input.is_action_just_pressed("missile_mode") and debug_enabled:
		print_debug("[Player] MISSILE STATE IS ON")
	if Input.is_action_just_released("missile_mode") and debug_enabled:
		print_debug("[Player] MISSILE STATE IS OFF")

	if Input.is_action_just_pressed("shoot"):
		if Input.is_action_pressed("missile_mode"):
			_try_fire_missile()
		else:
			_start_charge()

	_update_charge(delta)


func _play_sfx(stream: AudioStream) -> void:
	AudioManager.play_sfx_2d(stream, global_position)


func _fire_bullet() -> void:
	shoot_timer = SHOOT_COOLDOWN
	_spawn_projectile(bullet_scene)
	_play_sfx(sfx_bullet)


func _fire_charge_beam() -> void:
	_spawn_projectile(charge_beam_scene)
	_play_sfx(sfx_charge_shot)


# Firing ends the spin for the rest of the jump so the shot leaves a normal pose
# (jump/fall) instead of a spinning body. A later jump picks its style again.
func _cancel_spin_for_shot() -> void:
	is_spin_jumping = false


## Shots go to the level's `projectiles` container (cleared by RoomManager between rooms),
## or to the level root when the level has none.
func _get_projectile_parent() -> Node:
	if not is_instance_valid(_projectile_parent):
		_projectile_parent = get_tree().get_first_node_in_group("projectiles")
	return _projectile_parent if _projectile_parent != null else get_parent()


## Where temporary world objects (Ice Pillars) go: the room-cleaned `projectiles` container.
func get_temporary_object_parent() -> Node:
	return _get_projectile_parent()


## True when a mobility ability may start: not dead, in a sequence, dashing, sliding, hanging from a
## ledge or in knockback.
func can_use_mobility_ability() -> bool:
	return not (_is_dead or _is_victory or _is_presenting or is_dashing \
		or slide_state != SlideState.NONE or knockback_lock_timer > 0.0 \
		or ledge_grab_ability.is_active())


## True when Power Grip may catch a ledge now: not dead, in a sequence, sliding, in knockback or showing
## the hurt pose. Dashing is allowed here; LedgeGrabAbility decides which dash phases may grab.
func can_start_ledge_grab() -> bool:
	return not (_is_dead or _is_victory or _is_presenting \
		or slide_state != SlideState.NONE or knockback_lock_timer > 0.0 or hurt_timer > 0.0)


## Called by LedgeGrabAbility when it catches a ledge on side `direction` (-1 left, +1 right).
func on_ledge_grabbed(direction: float) -> void:
	is_jump_rising = false
	is_spin_jumping = false
	velocity = Vector2.ZERO
	sprite.flip_h = direction < 0.0
	_update_muzzle_position()
	if is_charging:
		_reset_charge()


## Ends an active dash without touching the cooldown (used when a dash turns into a ledge grab).
func cancel_dash() -> void:
	if is_dashing:
		_end_dash()


## Jump off a ledge: a normal (non-spin) jump, and it gives the air dash and downward dash back.
func start_ledge_jump() -> void:
	reset_dash()
	_start_jump(false)


func _spawn_projectile(scene: PackedScene) -> void:
	_cancel_spin_for_shot()
	var shot := _get_shot_origin_and_dir()
	var final_dir: Vector2 = shot[1]
	var projectile = scene.instantiate()
	projectile.start(final_dir, self)
	# spawn slightly ahead so it doesn't immediately collide with player
	projectile.global_position = shot[0]
	_get_projectile_parent().add_child(projectile)


func _start_charge() -> void:
	is_charging = true
	is_charged = false
	charge_time = 0.0
	if charge_beam_unlocked:
		_start_charge_loop()


func _update_charge(delta: float) -> void:
	if not is_charging:
		return

	# entering missile mode while holding cancels the charge
	if Input.is_action_pressed("missile_mode"):
		_reset_charge()
		return

	if not Input.is_action_pressed("shoot"):
		var was_charged := is_charged
		_reset_charge()
		if was_charged:
			_fire_charge_beam()
		elif shoot_timer <= 0.0:
			_fire_bullet()
		return

	if not charge_beam_unlocked:
		return

	charge_time += delta
	if not is_charged and charge_time >= charge_time_required:
		is_charged = true
		if debug_enabled:
			print_debug("[Player] Charge beam ready")
	_update_charge_visual()


# Landing one-shot and walking loop, both driven by the post-move floor state.
func _update_ground_sfx() -> void:
	var on_floor := is_on_floor()
	if on_floor and not _was_on_floor:
		_play_sfx(sfx_land)
	_was_on_floor = on_floor

	var walking := on_floor and not is_dashing and slide_state == SlideState.NONE and absf(velocity.x) > WALK_SFX_MIN_SPEED
	if walking and sfx_walk != null:
		if _walk_loop_player == null:
			_walk_loop_player = AudioStreamPlayer.new()
			_walk_loop_player.bus = AudioManager.BUS_SFX
			# restart on finish so it loops even if the imported stream has looping off
			_walk_loop_player.finished.connect(_on_walk_loop_finished)
			add_child(_walk_loop_player)
			_walk_loop_player.stream = sfx_walk
		if not _walk_loop_player.playing:
			_walk_loop_player.play()
	elif _walk_loop_player and _walk_loop_player.playing:
		_walk_loop_player.stop()


func _on_walk_loop_finished() -> void:
	if is_on_floor() and absf(velocity.x) > WALK_SFX_MIN_SPEED:
		_walk_loop_player.play()


# Follows is_spin_jumping, which is cleared from several places, so it is polled once per frame.
func _update_spin_loop() -> void:
	if is_spin_jumping and sfx_spin_jump != null:
		if _spin_loop_player == null:
			_spin_loop_player = AudioStreamPlayer.new()
			_spin_loop_player.bus = AudioManager.BUS_SFX
			# restart on finish so it loops even if the imported stream has looping off
			_spin_loop_player.finished.connect(_on_spin_loop_finished)
			add_child(_spin_loop_player)
			_spin_loop_player.stream = sfx_spin_jump
		if not _spin_loop_player.playing:
			_spin_loop_player.play()
	elif _spin_loop_player and _spin_loop_player.playing:
		_spin_loop_player.stop()


func _on_spin_loop_finished() -> void:
	if is_spin_jumping:
		_spin_loop_player.play()


func _start_charge_loop() -> void:
	if sfx_charge_loop == null:
		return
	if _charge_loop_player == null:
		_charge_loop_player = AudioStreamPlayer.new()
		_charge_loop_player.bus = AudioManager.BUS_SFX
		# restart on finish so it loops even if the imported stream has looping off
		_charge_loop_player.finished.connect(_on_charge_loop_finished)
		add_child(_charge_loop_player)
	_charge_loop_player.stream = sfx_charge_loop
	_charge_loop_player.play()


func _on_charge_loop_finished() -> void:
	if is_charging:
		_charge_loop_player.play()


func _stop_charge_loop() -> void:
	if _charge_loop_player:
		_charge_loop_player.stop()


func _reset_charge() -> void:
	_stop_charge_loop()
	is_charging = false
	is_charged = false
	charge_time = 0.0
	charge_effect.visible = false


func _update_charge_visual() -> void:
	# the glow looks wrong on a spinning body; the charge itself keeps building underneath
	if is_spin_jumping:
		charge_effect.visible = false
		return
	var ratio: float = clampf(charge_time / maxf(charge_time_required, 0.001), 0.0, 1.0)
	charge_effect.visible = true
	if is_charged:
		# fast pulse + brighter flash so "ready" is obvious without a UI timer
		var pulse: float = 0.5 + 0.5 * sin(charge_time * 30.0)
		charge_effect.scale = Vector2.ONE * CHARGE_EFFECT_MAX_SCALE * (1.0 + 0.3 * pulse)
		charge_effect.modulate = Color(1, 1, 1, 1).lerp(Color(1.4, 1.4, 1.4, 1), pulse)
	else:
		# grows and fades in as the charge builds
		var pulse: float = 0.5 + 0.5 * sin(charge_time * 12.0)
		charge_effect.scale = Vector2.ONE * lerpf(CHARGE_EFFECT_MIN_SCALE, CHARGE_EFFECT_MAX_SCALE, ratio)
		charge_effect.modulate = Color(1, 1, 1, lerpf(0.3, 0.8, ratio) * (0.8 + 0.2 * pulse))


## Called by MissileExpansion. Unlocks missiles if needed, then raises capacity
## and ammo by `amount` (existing ammo is kept).
func collect_missile_expansion(amount: int) -> void:
	if not missiles_unlocked:
		missiles_unlocked = true
		print("Missile enabled")
	increase_missile_capacity(amount)
	print("Missile expansion obtained. Count %d/%d" % [missile_ammo, missile_max_ammo])


## Raises missile capacity and, like the classic expansions, grants the same ammo.
func increase_missile_capacity(amount: int) -> void:
	if amount <= 0:
		return
	missile_max_ammo += amount
	missile_ammo += amount


## Called by ChargeBeamPowerup. Unlocks charging and the charge beam.
func collect_charge_beam() -> void:
	if is_charging:
		_reset_charge()  # a press held through the pickup restarts cleanly
	charge_beam_unlocked = true
	print("Charge beam obtained")


## Called by DashPowerup. Unlocks the dash, downward dash and slide.
func collect_dash() -> void:
	dash_unlocked = true
	print("Dash obtained")


## Called by PowerGripPowerup. Unlocks automatic ledge grabbing.
func collect_power_grip() -> void:
	power_grip_unlocked = true
	print("Power Grip obtained")


## True while the player is holding a charge (needs the charge beam); health and
## missile pickups are pulled toward the player (see Pickup magnet exports).
func attracts_pickups() -> bool:
	return is_charging and charge_beam_unlocked


## Returns the HP actually restored (0 when full, dead, or amount <= 0).
func heal(amount: int) -> int:
	if health_comp:
		return health_comp.heal(amount)
	return 0


## Refills missile ammo up to the current max; never unlocks or raises capacity.
## Returns the ammo actually restored (0 when locked, full, or amount <= 0).
func restore_missiles(amount: int) -> int:
	if not missiles_unlocked or amount <= 0:
		return 0
	var restored := mini(amount, missile_max_ammo - missile_ammo)
	if restored <= 0:
		return 0
	missile_ammo += restored
	return restored


## Raises max health and heals by the same amount (energy-tank style).
func increase_max_health(amount: int) -> void:
	if health_comp and amount > 0:
		health_comp.set_max_health(health_comp.max_health + amount)
		health_comp.heal(amount)


## Called by HealthExpansion. Raises max health and heals by `amount`.
func collect_health_expansion(amount: int) -> void:
	increase_max_health(amount)
	if health_comp:
		print("Health expansion obtained. HP %d/%d" % [health_comp.current_health, health_comp.max_health])


## Heals to max health (used by save points with `refill_health_on_save`).
func restore_health_full() -> void:
	if health_comp:
		health_comp.heal(health_comp.max_health)


## Full health and full missiles.
func restore_all() -> void:
	restore_health_full()
	restore_missiles(missile_max_ammo)


func get_save_data() -> Dictionary:
	if health_comp == null:
		return {}
	return {
		"max_health": health_comp.max_health,
		"health": health_comp.current_health,
		"missiles_unlocked": missiles_unlocked,
		"missile_max_ammo": missile_max_ammo,
		"missile_ammo": missile_ammo,
		"charge_beam_unlocked": charge_beam_unlocked,
		"dash_unlocked": dash_unlocked,
		"power_grip_unlocked": power_grip_unlocked,
	}


func load_save_data(data: Dictionary) -> void:
	if health_comp and data.has("max_health"):
		health_comp.set_max_health(int(data["max_health"]))
		health_comp.current_health = clampi(int(data.get("health", health_comp.max_health)), 1, health_comp.max_health)
		health_comp.health_changed.emit(health_comp.current_health, health_comp.max_health)
	missiles_unlocked = bool(data.get("missiles_unlocked", missiles_unlocked))
	missile_max_ammo = int(data.get("missile_max_ammo", missile_max_ammo))
	missile_ammo = int(data.get("missile_ammo", missile_ammo))
	charge_beam_unlocked = bool(data.get("charge_beam_unlocked", charge_beam_unlocked))
	dash_unlocked = bool(data.get("dash_unlocked", dash_unlocked))
	power_grip_unlocked = bool(data.get("power_grip_unlocked", power_grip_unlocked))
	ice_pillar_ability.reset()
	ledge_grab_ability.reset()


func _try_fire_missile() -> void:
	if not missiles_unlocked:
		return

	if missile_timer > 0.0:
		return

	if missile_ammo <= 0:
		if debug_enabled:
			print_debug("[Player] No missile ammo")
		return

	missile_timer = MISSILE_COOLDOWN
	missile_ammo -= 1
	_cancel_spin_for_shot()
	var shot := _get_shot_origin_and_dir()
	var final_dir: Vector2 = shot[1]
	var missile = missile_scene.instantiate()
	missile.start(final_dir, self)
	# spawn slightly ahead so it doesn't immediately collide with player
	missile.global_position = shot[0]
	_get_projectile_parent().add_child(missile)
	_play_sfx(sfx_missile)

	if debug_enabled:
		print_debug("[Player] Missiles left: %d" % missile_ammo)



func handle_dash(delta):
	dash_cooldown_timer = max(dash_cooldown_timer - delta, 0.0)

	# landing recharges the per-jump dashes; the cooldown timers keep running independently
	if is_on_floor():
		reset_dash()
	elif is_dashing and not dash_is_downward:
		# a ground dash that carries the player off a ledge counts as the air dash
		air_dash_used = true

	# a slide owns the movement until it ends (its cooldown timers above keep running)
	if slide_state != SlideState.NONE:
		return

	# a ledge hang owns the movement too: no dash until the player lets go
	if ledge_grab_ability.is_active():
		return

	if is_dashing:
		_update_dash(delta)
		return

	if not dash_unlocked or not Input.is_action_just_pressed("dash") or knockback_lock_timer > 0.0:
		return

	if is_on_floor():
		# on the ground S + K is the slide (handle_slide), never the horizontal dash
		if Input.is_action_pressed("down"):
			return
		if dash_cooldown_timer <= 0.0:
			_start_dash()
	elif Input.is_action_pressed("down"):
		# in the air, S + K only ever means the downward dash, never the horizontal one
		if _can_start_down_dash():
			_start_dash(true)
	elif dash_cooldown_timer <= 0.0 and not air_dash_used:
		_start_dash()


## Recharges the per-jump dashes (horizontal air dash and downward dash). The dash cooldown timer is
## left alone on purpose. Called on any floor contact, and by the Ice Pillar ability.
func reset_dash() -> void:
	air_dash_used = false
	down_dash_used = false


# Independent of the horizontal dash: once per airborne sequence, no cooldown.
func _can_start_down_dash() -> bool:
	return not down_dash_used


func _start_dash(downward: bool = false) -> void:
	is_dashing = true
	dash_is_downward = downward
	dash_afterimage_timer = 0.0
	dash_direction = -1.0 if sprite.flip_h else 1.0
	if downward:
		down_dash_used = true
		dash_remaining_distance = DOWN_DASH_DISTANCE
		dash_windup_timer = 0.0
	else:
		dash_cooldown_timer = DASH_COOLDOWN
		dash_remaining_distance = DASH_DISTANCE
		dash_windup_timer = DASH_WINDUP
		if not is_on_floor():
			air_dash_used = true
	# the dash replaces any jump/fall momentum instead of inheriting it
	velocity = Vector2.ZERO
	is_jump_rising = false
	is_spin_jumping = false


func _update_dash(delta: float) -> void:
	# movement itself is done by the single move_and_slide() in _physics_process
	if not dash_is_downward:
		velocity.y = 0.0

	if dash_windup_timer > 0.0:
		dash_windup_timer -= delta
		velocity.x = 0.0
		return

	if dash_is_downward:
		velocity = Vector2(dash_direction, 1.0).normalized() * DOWN_DASH_SPEED
		dash_remaining_distance -= DOWN_DASH_SPEED * delta
	else:
		velocity.x = dash_direction * DASH_SPEED
		dash_remaining_distance -= DASH_SPEED * delta

	dash_afterimage_timer -= delta
	if dash_afterimage_timer <= 0.0:
		dash_afterimage_timer = DASH_AFTERIMAGE_INTERVAL
		_spawn_afterimage()

	if dash_remaining_distance <= 0.0:
		_end_dash()


func _end_dash() -> void:
	is_dashing = false
	dash_is_downward = false
	dash_windup_timer = 0.0
	# no leftover momentum: gravity takes over from zero if airborne
	velocity = Vector2.ZERO


func _spawn_afterimage() -> void:
	var afterimage: DashAfterimage = dash_afterimage_scene.instantiate()
	_get_projectile_parent().add_child(afterimage)
	afterimage.setup(sprite)


# ==================================================
# Movement
# ==================================================

func apply_gravity(delta):
	if is_dashing or ledge_grab_ability.is_active():
		return
	if is_on_floor():
		return

	var applied_gravity := jump_gravity
	if abs(velocity.y) < apex_velocity_threshold:
		applied_gravity *= apex_gravity_multiplier
	velocity.y = min(velocity.y + applied_gravity * delta, max_fall_speed)


func handle_jump():
	if is_dashing or slide_state != SlideState.NONE:
		return
	if Input.is_action_just_pressed("jump") and is_on_floor():
		# jump style is decided here only, from the speed at takeoff
		_start_jump(abs(velocity.x) >= spin_jump_speed_threshold)
	elif is_on_floor():
		is_spin_jumping = false

	if not is_jump_rising:
		return

	# the jump ends at the apex, so later releases can't touch falling speed
	if velocity.y >= 0.0:
		is_jump_rising = false
	elif not Input.is_action_pressed("jump"):
		velocity.y *= jump_release_multiplier
		is_jump_rising = false


# Takeoff shared by the ground jump and the ledge jump.
func _start_jump(spin: bool) -> void:
	is_spin_jumping = spin
	velocity.y = jump_velocity * (spin_jump_velocity_multiplier if spin else 1.0)
	is_jump_rising = true
	if not spin:
		_play_sfx(sfx_jump)


func handle_horizontal_movement():
	if is_dashing:
		return

	var direction := Input.get_axis("left", "right")

	if direction != 0:
		velocity.x = direction * MOVE_SPEED

		# Flip the sprite depending on movement direction.
		# Assumes the sprite faces RIGHT by default.
		sprite.flip_h = direction < 0
		_update_muzzle_position()

	else:
		velocity.x = move_toward(velocity.x, 0, MOVE_SPEED)


func _update_muzzle_position() -> void:
	handle_aim()


# ==================================================
# Slide collision
# ==================================================

# Bottom edge (local y) of a shape node, taking its scale and the rectangle size into account.
func _shape_bottom(shape_node: CollisionShape2D) -> float:
	var rect := shape_node.shape as RectangleShape2D
	return shape_node.position.y + rect.size.y * 0.5 * absf(shape_node.scale.y)


# Sizes both slide shapes and sits each one on the bottom edge of its normal counterpart.
func _layout_slide_shapes() -> void:
	_layout_slide_shape(slide_shape, normal_shape)
	_layout_slide_shape(slide_hurtbox_shape, normal_hurtbox_shape)


func _layout_slide_shape(slide: CollisionShape2D, normal: CollisionShape2D) -> void:
	(slide.shape as RectangleShape2D).size = slide_collision_size
	slide.position = Vector2(normal.position.x, _shape_bottom(normal) - slide_collision_size.y * 0.5)


## True while the slide collision is the active one (the normal one is then disabled).
func is_slide_collision_active() -> bool:
	return not slide_shape.disabled


## Exactly one body shape (and one hurtbox shape) is enabled at any time.
## Must not be called from a physics callback (signal); use call_deferred there.
func set_slide_collision_active(active: bool) -> void:
	# the shape being enabled goes first so the body is never without collision
	if active:
		slide_shape.disabled = false
		slide_hurtbox_shape.disabled = false
		normal_shape.disabled = true
		normal_hurtbox_shape.disabled = true
	else:
		normal_shape.disabled = false
		normal_hurtbox_shape.disabled = false
		slide_shape.disabled = true
		slide_hurtbox_shape.disabled = true


func handle_aim() -> void:
	# Update aim angle and muzzle from the resolved aim direction
	_update_aim_press_order()
	_apply_aim_to_muzzle(get_aim_direction())


# ==================================================
# Slide
# ==================================================

func is_sliding() -> bool:
	return slide_state != SlideState.NONE


# Runs before handle_dash/handle_jump so a slide start wins over a same-frame dash or jump.
func handle_slide(delta: float) -> void:
	slide_cooldown_timer = maxf(slide_cooldown_timer - delta, 0.0)

	match slide_state:
		SlideState.NONE:
			if _can_start_slide():
				_start_slide()
		SlideState.SLIDING:
			slide_timer -= delta
		SlideState.SLIDE_RECOVERY:
			_steer_recovery()

	# knockback keeps its own velocity until its lock ends
	if slide_state != SlideState.NONE and knockback_lock_timer <= 0.0:
		velocity.x = slide_direction * slide_speed


func _can_start_slide() -> bool:
	return dash_unlocked \
		and Input.is_action_just_pressed("dash") \
		and Input.is_action_pressed("down") \
		and is_on_floor() \
		and not is_dashing \
		and knockback_lock_timer <= 0.0 \
		and slide_cooldown_timer <= 0.0 \
		and _shape_fits(slide_shape)


func _start_slide() -> void:
	slide_state = SlideState.SLIDING
	slide_timer = slide_duration
	slide_direction = -1.0 if sprite.flip_h else 1.0
	set_slide_collision_active(true)
	velocity.y = 0.0
	is_jump_rising = false
	is_spin_jumping = false
	if is_charging:
		_reset_charge()


# Dead-end escape: when the recovery slide is stopped by a wall ahead, pressing the opposite
# direction turns the player around. Otherwise the direction never changes.
func _steer_recovery() -> void:
	if not is_on_wall():
		return
	var away := signf(get_wall_normal().x)
	if away == 0.0 or away == slide_direction:
		return
	if signf(Input.get_axis("left", "right")) == away:
		slide_direction = away
		sprite.flip_h = away < 0.0
		_update_muzzle_position()


# Called right after move_and_slide, so the position checked here is the final one for the
# frame and nothing moves between the clearance check and the shape swap.
func _update_slide_after_move() -> void:
	match slide_state:
		SlideState.SLIDING:
			var hit_wall := is_on_wall()
			if hit_wall:
				velocity.x = 0.0
			if hit_wall or slide_timer <= 0.0 or not is_on_floor():
				slide_state = SlideState.SLIDE_RECOVERY
				if _shape_fits(normal_shape):
					_end_slide()
		SlideState.SLIDE_RECOVERY:
			if _shape_fits(normal_shape):
				_end_slide()


func _end_slide() -> void:
	slide_state = SlideState.NONE
	set_slide_collision_active(false)
	slide_cooldown_timer = slide_cooldown
	# no leftover slide momentum (a knockback in progress keeps its own)
	if knockback_lock_timer <= 0.0:
		velocity.x = 0.0


# True if the given shape node, at its current global position, overlaps no solid body.
# The node may be disabled; only its size, scale and position are used. The player's own
# body is excluded and the player's collision mask is used.
func _shape_fits(shape_node: CollisionShape2D) -> bool:
	var rect := shape_node.shape as RectangleShape2D
	var size := rect.size * shape_node.global_scale.abs()
	var m := SLIDE_CLEARANCE_MARGIN
	var floor_slack := SLIDE_FLOOR_TOLERANCE
	# wider and taller (sides and top) than the real shape, bottom slightly shorter
	_clearance_shape.size = Vector2(size.x + m * 2.0, size.y + m - floor_slack)
	var params := PhysicsShapeQueryParameters2D.new()
	params.shape = _clearance_shape
	params.transform = Transform2D(0.0, shape_node.global_position + Vector2(0.0, (-m - floor_slack) * 0.5))
	params.collision_mask = collision_mask
	params.collide_with_bodies = true
	params.collide_with_areas = false
	params.exclude = [get_rid()]
	return get_world_2d().direct_space_state.intersect_shape(params, 1).is_empty()


func _apply_aim_to_muzzle(dir: Vector2) -> void:
	aim_angle = dir.angle()
	muzzle.rotation = aim_angle
	var marker: Marker2D = _get_muzzle_marker(dir)
	if marker == null:
		return
	# Markers are authored for the right-facing pose; the player node itself never flips
	# (only the sprite does), so mirror x here when facing left.
	var pos: Vector2 = marker.position
	if sprite.flip_h:
		pos.x = -pos.x
	muzzle.position = pos


# Maps the resolved aim direction to its marker. Straight up/down have x == 0,
# horizontal has y == 0, anything else is a diagonal.
func _get_muzzle_marker(dir: Vector2) -> Marker2D:
	var key: StringName
	if is_zero_approx(dir.x):
		key = &"MuzzleUp" if dir.y < 0.0 else &"MuzzleDown"
	elif is_zero_approx(dir.y):
		key = &"MuzzleHorizontal"
	else:
		key = &"MuzzleDiagonalUp" if dir.y < 0.0 else &"MuzzleDiagonalDown"
	var marker := muzzle_markers.get_node_or_null(NodePath(key)) as Marker2D
	if marker == null:
		push_error("[Player] Missing muzzle marker '%s' under Muzzles" % key)
	return marker


# Returns the spawn origin and direction for a shot, with the muzzle synced to the
# current aim and facing (facing may have changed after handle_aim ran this frame).
func _get_shot_origin_and_dir() -> Array:
	var dir: Vector2 = get_aim_direction()
	_apply_aim_to_muzzle(dir)
	return [muzzle.global_position + dir * 6, dir]


# ==================================================
# Animation
# ==================================================

func update_animation():

	if hurt_timer > 0.0 and sprite.sprite_frames.has_animation("hurt"):
		sprite.play("hurt")

	# One pose for the whole slide, recovery included. It starts from its first frame when the
	# slide begins and is never restarted while it lasts: a looping animation keeps looping,
	# a non-looping one holds its last frame. Normal animations resume once the player stands.
	# Without a "slide" animation in the SpriteFrames this falls through to the normal poses.
	elif slide_state != SlideState.NONE and _has_anim(SLIDE_ANIM):
		if sprite.animation != SLIDE_ANIM:
			sprite.play(SLIDE_ANIM)

	# Ledge poses are chosen by the ability. Without art yet: no ledge_hang holds the last frame of
	# ledge_grab, anything else missing falls back to idle.
	elif ledge_grab_ability.is_active():
		var ledge_anim := String(ledge_grab_ability.get_animation_name())
		if not _has_anim(ledge_anim):
			var grab_anim := String(LedgeGrabAbility.ANIM_GRAB)
			ledge_anim = grab_anim if ledge_anim == String(LedgeGrabAbility.ANIM_HANG) \
				and sprite.sprite_frames.has_animation(grab_anim) else "idle"
		if sprite.animation != ledge_anim:
			sprite.play(ledge_anim)

	elif is_dashing and dash_is_downward and sprite.sprite_frames.has_animation("dash_downward"):
		sprite.play("dash_downward")

	elif is_dashing and sprite.sprite_frames.has_animation("dash"):
		sprite.play("dash")

	elif !is_on_floor():
		# the air dash zeroes velocity.y, so keep the current pose instead of flipping to "fall"
		if not is_dashing:
			# the spin wins over aim-up until it finishes, then jump_aim_up/fall resume
			if is_spin_jumping and _has_anim(SPIN_JUMP_ANIM):
				_play_anim(SPIN_JUMP_ANIM)
			elif _is_aiming_straight_up() and _has_anim("jump_aim_up"):
				_play_anim("jump_aim_up")
			elif _is_aiming_straight_down() and _has_anim("jump_aim_down"):
				_play_anim("jump_aim_down")
			elif _is_aiming_diagonal_up() and _has_anim("jump_aim_diagonal_up"):
				_play_anim("jump_aim_diagonal_up")
			else:
				sprite.play("jump" if velocity.y < 0.0 else "fall")

	elif _is_aiming_straight_up() and abs(velocity.x) > 0 and _has_anim("walk_aim_up"):
		_play_anim("walk_aim_up")

	elif _is_aiming_diagonal_up() and abs(velocity.x) > 0 and _has_anim("walk_aim_diagonal_up"):
		_play_anim("walk_aim_diagonal_up")

	elif _is_aiming_straight_up() and _has_anim("idle_aim_up"):
		_play_anim("idle_aim_up")

	elif _is_aiming_diagonal_up() and _has_anim("idle_aim_diagonal_up"):
		_play_anim("idle_aim_diagonal_up")

	elif abs(velocity.x) > 0:
		sprite.play("walk")

	else:
		sprite.play("idle")


# Straight-up aim comes from the centralized aim resolver (W held and winning priority).
func _is_aiming_straight_up() -> bool:
	return get_aim_direction() == Vector2.UP


func _is_aiming_straight_down() -> bool:
	return get_aim_direction() == Vector2.DOWN


# Diagonal-up aim (Q): x follows the facing side, y is up.
func _is_aiming_diagonal_up() -> bool:
	var dir: Vector2 = get_aim_direction()
	return dir.y < 0.0 and not is_zero_approx(dir.x)


var _warned_missing_anims: Dictionary = {}

# True if the animation exists; warns once per missing name instead of every frame.
func _has_anim(anim_name: String) -> bool:
	if sprite.sprite_frames.has_animation(anim_name):
		return true
	if not _warned_missing_anims.has(anim_name):
		_warned_missing_anims[anim_name] = true
		push_warning("[Player] Missing animation '%s' in SpriteFrames; falling back" % anim_name)
	return false


# The spin is a one-shot: once it ends, normal airborne animations take over.
func _on_sprite_animation_finished() -> void:
	if sprite.animation == SPIN_JUMP_ANIM:
		is_spin_jumping = false


func _play_anim(anim_name: String) -> void:
	if sprite.animation != anim_name or not sprite.is_playing():
		sprite.play(anim_name)


### --- Phase 1: Damage shim and handlers ---
func take_damage(amount: int, source = null) -> void:
	if _is_dead or _is_victory:
		return
	if debug_enabled:
		print_debug("[Player] take_damage called. amount=", amount, " source=", source, " invulnerable=", invulnerable)
	if invulnerable:
		if debug_enabled:
			print_debug("[Player] Ignored due to invulnerability.")
		return

	# damage cancels the dash so the knockback isn't overwritten
	if is_dashing:
		_end_dash()

	# a hit knocks the player off a ledge (the hang or climb ends and that ledge is not re-grabbed at once)
	ledge_grab_ability.on_damaged()

	# a hit during the burst drops into recovery (the short shape stays until standing is safe;
	# shapes are never swapped here because damage arrives from physics callbacks)
	if slide_state == SlideState.SLIDING:
		slide_state = SlideState.SLIDE_RECOVERY

	# apply knockback using source if available
	if source and source is Node2D:
		var dir: Vector2 = (global_position - source.global_position).normalized()
		velocity.x = dir.x * knockback_x
		velocity.y = -abs(knockback_y)
	else:
		# generic upward knockback
		velocity.y = -abs(knockback_y)
	knockback_lock_timer = knockback_lock_duration
	# the knockback's upward speed must not be cut by releasing jump
	is_jump_rising = false
	is_spin_jumping = false

	# mark invulnerable and start timers
	invulnerable = true
	invul_timer = invulnerability_time
	invul_blink_timer = invul_blink_interval

	# restart the hurt pose from frame 0 even if it was already playing
	hurt_timer = hurt_animation_duration
	if sprite.sprite_frames.has_animation("hurt"):
		sprite.stop()
		sprite.play("hurt")

	if health_comp:
		health_comp.take_damage(amount, source)

func _on_health_damaged(amount: int, new_health: int) -> void:
	print("Player damaged:", amount, "->", new_health)
	_play_sfx(sfx_hurt)

func is_dead() -> bool:
	return _is_dead

## Victory pose for the Mission Complete sequence (called by MissionManager; await it). Freezes the
## player like death does but keeps the sprite, plays the "victory" animation if the SpriteFrames has
## one (otherwise the idle pose is held) and returns after victory_duration seconds. Nothing else
## plays animations meanwhile: _physics_process, which drives them, is off.
func play_victory() -> void:
	if _is_dead or _is_victory:
		return
	_is_victory = true
	process_mode = Node.PROCESS_MODE_ALWAYS  # the tree is paused for the sequence
	set_physics_process(false)
	set_process_unhandled_input(false)
	set_process_input(false)
	velocity = Vector2.ZERO
	invulnerable = true
	is_dashing = false
	ledge_grab_ability.reset()
	is_spin_jumping = false
	_reset_charge()
	for loop_player in [_walk_loop_player, _spin_loop_player]:
		if loop_player:
			loop_player.stop()
	var hurtbox := get_node_or_null("Hurtbox") as Area2D
	if hurtbox:
		hurtbox.set_deferred("monitorable", false)
		hurtbox.set_deferred("monitoring", false)
	sprite.modulate = _original_modulate
	sprite.stop()
	if sprite.sprite_frames != null and sprite.sprite_frames.has_animation(VICTORY_ANIM):
		sprite.play(VICTORY_ANIM)
	else:
		sprite.play("idle")
	victory_started.emit()
	await get_tree().create_timer(victory_duration, true).timeout
	victory_finished.emit()

## Freezes the player for a presentation (Mission Start / Continue, driven by PlayerSequence) and shows
## the front-facing PRESENT_ANIM. Like death/victory, everything gameplay lives in _physics_process, so
## switching it off blocks movement, jumping, shooting, charging, dashing and the animation controller
## (update_animation) in one go. Hits are ignored meanwhile. Returns false if it cannot start.
func begin_presentation() -> bool:
	if _is_dead or _is_victory or _is_presenting:
		return false
	_is_presenting = true
	_presentation_flip_h = sprite.flip_h
	_presentation_invulnerable = invulnerable
	set_physics_process(false)
	set_process_unhandled_input(false)
	set_process_input(false)
	velocity = Vector2.ZERO
	invulnerable = true
	hurt_timer = 0.0
	knockback_lock_timer = 0.0
	is_dashing = false
	ledge_grab_ability.reset()
	is_spin_jumping = false
	_aim_press_order.clear()
	_reset_charge()
	for loop_player in [_walk_loop_player, _spin_loop_player]:
		if loop_player:
			loop_player.stop()
	sprite.modulate = _original_modulate
	sprite.flip_h = false  # the front pose is symmetric; the real facing is restored afterwards
	sprite.stop()
	if sprite.sprite_frames != null and sprite.sprite_frames.has_animation(PRESENT_ANIM):
		sprite.play(PRESENT_ANIM)
	else:
		push_warning("[Player] Missing animation '%s' in SpriteFrames; holding idle for the presentation." % PRESENT_ANIM)
		sprite.play("idle")
	return true

## Ends the presentation: facing and previous invulnerability come back, the idle pose is shown and
## controls resume. Safe to call when no presentation is running.
func end_presentation() -> void:
	if not _is_presenting:
		return
	_is_presenting = false
	sprite.flip_h = _presentation_flip_h
	invulnerable = _presentation_invulnerable
	if _is_dead or _is_victory:
		return  # those sequences own the controls now
	velocity = Vector2.ZERO
	sprite.play("idle")
	set_physics_process(true)
	set_process_unhandled_input(true)
	set_process_input(true)

func is_presenting() -> bool:
	return _is_presenting

func _on_health_died() -> void:
	if _is_dead or _is_victory:
		return  # one death event only, and never during the victory
	_is_dead = true
	print("Player died")
	# disable physics (movement, jumping, shooting, dashing all live in _physics_process) and input
	set_physics_process(false)
	set_process_unhandled_input(false)
	set_process_input(false)
	velocity = Vector2.ZERO
	invulnerable = true
	is_dashing = false
	ledge_grab_ability.reset()
	is_spin_jumping = false
	_reset_charge()
	for loop_player in [_walk_loop_player, _spin_loop_player]:
		if loop_player:
			loop_player.stop()
	# nothing can touch the player any more
	var hurtbox := get_node_or_null("Hurtbox") as Area2D
	if hurtbox:
		hurtbox.set_deferred("monitorable", false)
		hurtbox.set_deferred("monitoring", false)
	# no death animation exists: fade the sprite out while the delay runs
	sprite.modulate = _original_modulate
	var tween := create_tween()
	tween.tween_property(sprite, "modulate:a", 0.0, reload_delay)
	died.emit()
	await get_tree().create_timer(reload_delay).timeout
	SceneTransition.change_scene(GAME_OVER_SCENE)
# End of player_rundas.gd
