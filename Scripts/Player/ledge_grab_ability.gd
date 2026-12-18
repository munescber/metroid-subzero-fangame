extends Node

class_name LedgeGrabAbility

## Power Grip: while airborne the player automatically catches the edge of a platform, hangs from it and
## climbs onto it. It is created and driven by the player (see player_rundas.gd), like IcePillarAbility:
## - pre_update(delta) runs first in _physics_process: hang/climb input and movement, re-grab timers.
## - detect_after_move() runs right after move_and_slide(), so floor and wall state are fresh.
## While hanging or climbing the player skips gravity, horizontal movement, dash and shooting
## (is_active()); this node holds velocity at zero and places the body itself.
##
## Detection uses physics queries, no nodes. All offsets are measured from the standing body shape:
## 1. a horizontal ray at hand height finds the wall face on the pushed side (vertical normals only),
## 2. a downward ray just inside the wall finds the ledge top (flat surfaces only),
## 3. the top must lie within [reach_above, reach_below] of the top of the head (also anywhere the head
##    passed since the last frame, so a fast fall cannot skip the window),
## 4. the hang spot, the standing spot on top and the way between them must be free of solids, and the
##    feet must not be on the ground while hanging (min_feet_clearance),
## 5. the collider must be grabbable: AnimatableBody2D (moving platforms) never is, and a
##    `ledge_grabbable` property or metadata set to false on the collider or its parent opts it out.
## Anything without that flag (tiles, plain StaticBody2D) is grabbable. See Docs/player_logic/POWER_GRIP_LOGIC.md.
##
## Controls while hanging (each one a fresh press, so keys already held while aiming do nothing):
## up = climb, down = let go, jump = jump away (gives the air dash back). A hit lets go too.

## A ledge was caught.
signal ledge_grabbed
## The hang or climb ended without finishing the climb (let go, jump, hit, ledge gone).
signal ledge_released
## The climb finished and the player stands on the platform.
signal climb_finished

enum State { NONE, HANGING, CLIMBING }

## Physics layer 1 (World). Ice pillars (layer 6) are temporary, so they are never grabbed.
const WORLD_LAYER := 1
## Name of the opt-out property/metadata on solid objects (RoomGate, BreakableTile, ...).
const GRABBABLE_PROPERTY := &"ledge_grabbable"
## Shapes in clearance queries shrink by this much so touching a surface does not count as overlap.
const QUERY_MARGIN := 0.5
## Normals must be this close to straight for a wall face (x) or a flat top (y).
const NORMAL_TOLERANCE := 0.9
## How far inside the wall the ledge-top ray runs, so it lands on the top face.
const TOP_PROBE_INSET := 1.0
## A released ledge counts as left once the head is this far outside the grab window.
const BLOCK_CLEAR_MARGIN := 6.0
## Seconds a finished dash still counts as "moving toward the wall" for the grab.
const DASH_DIRECTION_MEMORY := 0.1
## Largest per-frame head movement (px) used to widen the window; guards against teleports.
const MAX_SWEEP := 16.0

const ANIM_GRAB := &"ledge_grab"
const ANIM_HANG := &"ledge_hang"
const ANIM_CLIMB := &"ledge_climb"

@export_group("Detection")
## Px a ledge top may be above the top of the head (reaching up) and still be caught.
@export var reach_above: float = 5.0
## Px a ledge top may be below the top of the head (already partly over it) and still be caught.
@export var reach_below: float = 6.0
## Minimum downward speed (px/s) to catch a ledge: the hands catch the edge on the way down, not while
## floating at the top of a jump. A dash ignores it. 0 allows grabbing at the apex.
@export var min_fall_speed: float = 20.0
## Px of free space needed under the feet while hanging. Refuses a hang with the feet on the ground, which
## looks like standing (ledges up to 2 tiles high). 0 turns the rule off.
@export var min_feet_clearance: float = 6.0
## Px beyond the body's side where a wall still counts as in reach.
@export var wall_reach: float = 3.0
## Px between the body and the wall, hanging and standing. Must exceed the physics safe margin.
@export var wall_gap: float = 1.0
@export_group("Hang")
## Px from the body origin up to the ledge top while hanging. Match it to the row where the hands touch
## the ledge in the ledge_hang art.
@export var hang_hand_offset: float = 14.0
## Seconds the body takes to ease from where it caught the ledge to the hang spot.
@export var snap_duration: float = 0.08
@export_group("Climb")
## Climb length in seconds when the SpriteFrames has no ledge_climb animation (otherwise its length is used).
@export var climb_duration: float = 0.45
## Share of the climb spent rising along the wall; the rest moves onto the platform.
@export_range(0.1, 0.9, 0.05) var climb_rise_share: float = 0.7
@export_group("Re-grab")
## Seconds after letting go, jumping off, being hit or climbing during which no ledge can be caught.
@export var regrab_cooldown: float = 0.3
@export var debug_enabled: bool = false

var state: State = State.NONE

# untyped on purpose: it calls player_rundas.gd members (power_grip_unlocked, can_start_ledge_grab, ...)
var _player
var _body_shape: CollisionShape2D

var _direction: float = 0.0
var _ledge := Vector2.ZERO  # x of the wall face, y of the ledge top
var _snap_start := Vector2.ZERO
var _hang_origin := Vector2.ZERO
var _stand_origin := Vector2.ZERO
var _snap_elapsed: float = 0.0
var _hang_time: float = 0.0
var _climb_elapsed: float = 0.0
var _climb_total: float = 0.0
var _climb_corner := Vector2.ZERO
var _cooldown: float = 0.0
var _has_blocked_ledge: bool = false
var _blocked_ledge := Vector2.ZERO
var _recent_dash_direction: float = 0.0
var _recent_dash_timer: float = 0.0
var _has_previous_head: bool = false
var _previous_head_y: float = 0.0

func _ready() -> void:
	# driven by the player, never on its own
	set_physics_process(false)


## Called by the player. `body_shape` is its standing collision shape.
func setup(player: CharacterBody2D, body_shape: CollisionShape2D) -> void:
	_player = player
	_body_shape = body_shape


## True while hanging or climbing.
func is_active() -> bool:
	return state != State.NONE


## Back to the initial state (loading a save, death, victory, presentations).
func reset() -> void:
	state = State.NONE
	_cooldown = 0.0
	_has_blocked_ledge = false
	_has_previous_head = false
	_recent_dash_timer = 0.0


## SpriteFrames animation for the current state (empty while inactive).
func get_animation_name() -> StringName:
	match state:
		State.CLIMBING:
			return ANIM_CLIMB
		State.HANGING:
			if _hang_time < _animation_length(ANIM_GRAB):
				return ANIM_GRAB
			return ANIM_HANG
	return &""


## Called by the player when it takes a hit: the hang or climb ends and the knockback takes over.
func on_damaged() -> void:
	release()


## Ends the hang or climb. The ledge is not caught again until the cooldown is over and the player has
## left its grab window (or landed), so letting go next to a ledge cannot loop.
func release() -> void:
	if state == State.NONE:
		return
	state = State.NONE
	_cooldown = regrab_cooldown
	_has_blocked_ledge = true
	_blocked_ledge = _ledge
	if debug_enabled:
		print("[LedgeGrab] released")
	ledge_released.emit()


# --------------------------------------------------
# Per-frame driving
# --------------------------------------------------

## Call first in the player's physics frame.
func pre_update(delta: float) -> void:
	if _player == null:
		return
	_cooldown = maxf(_cooldown - delta, 0.0)
	_recent_dash_timer = maxf(_recent_dash_timer - delta, 0.0)
	if _player.is_dashing and not _player.dash_is_downward:
		_recent_dash_direction = _player.dash_direction
		_recent_dash_timer = DASH_DIRECTION_MEMORY

	match state:
		State.HANGING:
			_update_hanging(delta)
		State.CLIMBING:
			_update_climbing(delta)


func _update_hanging(delta: float) -> void:
	_hang_time += delta
	_player.velocity = Vector2.ZERO
	if not _ledge_still_there():
		release()
		return

	if _snap_elapsed < snap_duration:
		_snap_elapsed += delta
		var t := clampf(_snap_elapsed / snap_duration, 0.0, 1.0)
		var eased := 1.0 - (1.0 - t) * (1.0 - t)
		_player.global_position = _snap_start.lerp(_hang_origin, eased).round()
		return

	if Input.is_action_just_pressed("jump"):
		release()
		_player.start_ledge_jump()
	elif Input.is_action_just_pressed("down"):
		release()
	elif Input.is_action_just_pressed("up"):
		_try_start_climb()


func _try_start_climb() -> void:
	var offset := _body_offset()
	var hang_center: Vector2 = _hang_origin + offset
	var corner_center: Vector2 = _climb_corner + offset
	var stand_center: Vector2 = _stand_origin + offset
	# checked again now: the way may have been blocked since the grab (e.g. an ice pillar appeared)
	if not (_motion_is_clear(hang_center, corner_center - hang_center) \
			and _motion_is_clear(corner_center, stand_center - corner_center)):
		return
	state = State.CLIMBING
	_climb_elapsed = 0.0
	_climb_total = maxf(_climb_length(), 0.05)
	if debug_enabled:
		print("[LedgeGrab] climbing, %.2f s" % _climb_total)


func _update_climbing(delta: float) -> void:
	_player.velocity = Vector2.ZERO
	_climb_elapsed += delta
	var t := clampf(_climb_elapsed / _climb_total, 0.0, 1.0)
	var target: Vector2
	if t < climb_rise_share:
		target = _hang_origin.lerp(_climb_corner, t / climb_rise_share)
	else:
		target = _climb_corner.lerp(_stand_origin, (t - climb_rise_share) / (1.0 - climb_rise_share))
	_player.global_position = target.round()
	if t >= 1.0:
		_finish_climb()


func _finish_climb() -> void:
	state = State.NONE
	_player.global_position = _stand_origin
	_player.velocity = Vector2.ZERO
	_cooldown = regrab_cooldown
	_has_blocked_ledge = true
	_blocked_ledge = _ledge
	if debug_enabled:
		print("[LedgeGrab] climb finished")
	climb_finished.emit()


## Call right after the player's move_and_slide().
func detect_after_move() -> void:
	if _player == null:
		return
	# how far the head moved down since the last frame: the window follows it so a fast fall cannot skip it
	var head_y: float = _body_shape.global_position.y - _body_half_size().y
	var sweep := 0.0
	if _has_previous_head:
		sweep = clampf(head_y - _previous_head_y, 0.0, MAX_SWEEP)
	_has_previous_head = state == State.NONE and not _player.is_on_floor()
	_previous_head_y = head_y
	if state != State.NONE:
		return
	_update_blocked_ledge()
	if not _can_try_grab():
		return
	var direction := _get_grab_direction()
	if direction == 0.0:
		return
	var found := _find_ledge(direction, sweep)
	if found.is_empty():
		return
	_grab(direction, found)


func _can_try_grab() -> bool:
	if not _player.power_grip_unlocked or _cooldown > 0.0:
		return false
	if _player.is_on_floor() or _player.is_on_ceiling() or not _player.can_start_ledge_grab():
		return false
	if _player.is_dashing:
		# the downward dash and the windup (the player hangs still before the burst) never grab
		return not _player.dash_is_downward and _player.dash_windup_timer <= 0.0
	# the hands catch the edge on the way down; rising or floating at the apex never grabs
	return _player.velocity.y >= min_fall_speed


# Which side the player is going for: the dash direction, else the held direction (which also sets the
# facing). Nothing held means no grab, so passing a ledge without pushing toward it never catches it.
func _get_grab_direction() -> float:
	if _player.is_dashing:
		return _player.dash_direction
	var held := signf(Input.get_axis("left", "right"))
	if held != 0.0:
		return held
	return _recent_dash_direction if _recent_dash_timer > 0.0 else 0.0


func _grab(direction: float, found: Dictionary) -> void:
	state = State.HANGING
	_direction = direction
	_ledge = found["ledge"]
	_hang_origin = found["hang"]
	_stand_origin = found["stand"]
	_climb_corner = Vector2(_hang_origin.x, _stand_origin.y)
	_snap_start = _player.global_position
	_snap_elapsed = 0.0 if snap_duration > 0.0 else snap_duration
	_hang_time = 0.0
	_player.cancel_dash()
	_player.on_ledge_grabbed(direction)
	if snap_duration <= 0.0:
		_player.global_position = _hang_origin
	if debug_enabled:
		print("[LedgeGrab] grabbed ledge at ", _ledge, " side ", direction)
	ledge_grabbed.emit()


# --------------------------------------------------
# Ledge search
# --------------------------------------------------

## Returns {"ledge", "hang", "stand"} (positions of the ledge corner and the player origin when hanging and
## when standing on top), or an empty dictionary when there is no valid ledge on side `direction`.
## `sweep` is how far the head moved down this frame (the window reaches that much further up).
func _find_ledge(direction: float, sweep: float) -> Dictionary:
	var half := _body_half_size()
	var center: Vector2 = _body_shape.global_position
	var head_y := center.y - half.y
	var window_top := head_y - sweep - reach_above
	var space: PhysicsDirectSpaceState2D = _player.get_world_2d().direct_space_state

	# 1. wall face, probed low enough that any ledge within the window has wall below it
	var wall_y := head_y + reach_below + 2.0
	var wall := _ray(space, Vector2(center.x, wall_y), Vector2(center.x + direction * (half.x + wall_reach), wall_y))
	if wall.is_empty() or wall["normal"].x * direction > -NORMAL_TOLERANCE or not _is_grabbable(wall["collider"]):
		return {}

	# 2. ledge top, straight down just inside the wall; it must start in free air
	var wall_x: float = wall["position"].x
	var probe_x := wall_x + direction * TOP_PROBE_INSET
	var probe_from := Vector2(probe_x, window_top - 2.0)
	if not _point_is_free(space, probe_from):
		return {}
	var top := _ray(space, probe_from, Vector2(probe_x, head_y + reach_below + 1.0))
	if top.is_empty() or top["normal"].y > -NORMAL_TOLERANCE or not _is_grabbable(top["collider"]):
		return {}
	var top_y: float = top["position"].y
	if top_y < window_top or top_y > head_y + reach_below:
		return {}
	var ledge := Vector2(wall_x, top_y)
	if _is_blocked(ledge):
		return {}

	# 3. positions (whole pixels, so there is no sub-pixel shimmer) and the space they need
	var offset := _body_offset()
	var hang := Vector2(roundf(wall_x - direction * (half.x + wall_gap)), roundf(top_y + hang_hand_offset))
	var stand := Vector2(roundf(wall_x + direction * (half.x + wall_gap)), floorf(top_y - half.y - offset.y))
	var corner := Vector2(hang.x, stand.y)
	if not _fits_at(hang + offset) or not _fits_at(stand + offset):
		return {}
	if not _motion_is_clear(hang + offset, corner - hang) \
			or not _motion_is_clear(corner + offset, stand - corner):
		return {}
	# hanging with the feet on the ground would look like standing, so there must be room under them
	if not _has_feet_clearance(hang + offset, half):
		return {}
	# something to stand on under the landing spot (not just the lip of the corner)
	var support := _ray(space, Vector2(stand.x, top_y - 2.0), Vector2(stand.x, top_y + 2.0))
	if support.is_empty():
		return {}
	return {"ledge": ledge, "hang": hang, "stand": stand}


# While hanging: the ledge must still be solid under the hands (a breakable tile may be gone).
func _ledge_still_there() -> bool:
	var space: PhysicsDirectSpaceState2D = _player.get_world_2d().direct_space_state
	var x := _ledge.x + _direction * TOP_PROBE_INSET
	var hit := _ray(space, Vector2(x, _ledge.y - 2.0), Vector2(x, _ledge.y + 2.0))
	return not hit.is_empty() and absf(hit["position"].y - _ledge.y) <= 1.5 and _is_grabbable(hit["collider"])


func _update_blocked_ledge() -> void:
	if not _has_blocked_ledge:
		return
	var head_y: float = _body_shape.global_position.y - _body_half_size().y
	if _player.is_on_floor() \
			or head_y > _blocked_ledge.y + reach_below + BLOCK_CLEAR_MARGIN \
			or head_y < _blocked_ledge.y - reach_above - BLOCK_CLEAR_MARGIN:
		_has_blocked_ledge = false


func _is_blocked(ledge: Vector2) -> bool:
	return _has_blocked_ledge and absf(ledge.x - _blocked_ledge.x) < 2.0 and absf(ledge.y - _blocked_ledge.y) < 2.0


## Moving bodies are not grabbable yet. Otherwise only an explicit `ledge_grabbable = false` (property or
## metadata) on the collider or its parent rules a collider out.
func _is_grabbable(collider: Object) -> bool:
	var node := collider as Node
	if node == null or node is AnimatableBody2D:
		return false
	for target in [node, node.get_parent()]:
		if target == null:
			continue
		var flag: Variant = target.get(GRABBABLE_PROPERTY)
		if flag is bool and not flag:
			return false
		if target.has_meta(GRABBABLE_PROPERTY) and not bool(target.get_meta(GRABBABLE_PROPERTY)):
			return false
	return true


# --------------------------------------------------
# Physics helpers
# --------------------------------------------------

func _ray(space: PhysicsDirectSpaceState2D, from: Vector2, to: Vector2) -> Dictionary:
	var query := PhysicsRayQueryParameters2D.create(from, to, WORLD_LAYER, [_player.get_rid()])
	return space.intersect_ray(query)


func _point_is_free(space: PhysicsDirectSpaceState2D, point: Vector2) -> bool:
	var query := PhysicsPointQueryParameters2D.new()
	query.position = point
	query.collision_mask = WORLD_LAYER
	query.exclude = [_player.get_rid()]
	return space.intersect_point(query, 1).is_empty()


# The standing body shape at `center` overlaps no solid (uses the player's own collision mask).
func _fits_at(center: Vector2) -> bool:
	var query := _shape_query(center)
	return _player.get_world_2d().direct_space_state.intersect_shape(query, 1).is_empty()


# The standing body shape can move by `motion` from `center` without touching a solid.
func _motion_is_clear(center: Vector2, motion: Vector2) -> bool:
	var query := _shape_query(center)
	query.motion = motion
	var result: PackedFloat32Array = _player.get_world_2d().direct_space_state.cast_motion(query)
	return result.size() > 0 and result[0] >= 1.0


# True when there is at least min_feet_clearance of free space right under the body shape at `center`
# (the player's own collision mask, so an ice pillar counts as ground too).
func _has_feet_clearance(center: Vector2, half: Vector2) -> bool:
	if min_feet_clearance <= 0.0:
		return true
	var rect := RectangleShape2D.new()
	rect.size = Vector2(maxf(half.x * 2.0 - QUERY_MARGIN * 2.0, 1.0), min_feet_clearance)
	var query := PhysicsShapeQueryParameters2D.new()
	query.shape = rect
	query.transform = Transform2D(0.0, center + Vector2(0.0, half.y + min_feet_clearance * 0.5))
	query.collision_mask = _player.collision_mask
	query.collide_with_areas = false
	query.exclude = [_player.get_rid()]
	return _player.get_world_2d().direct_space_state.intersect_shape(query, 1).is_empty()


func _shape_query(center: Vector2) -> PhysicsShapeQueryParameters2D:
	var rect := RectangleShape2D.new()
	rect.size = (_body_half_size() * 2.0 - Vector2.ONE * QUERY_MARGIN * 2.0).max(Vector2.ONE)
	var query := PhysicsShapeQueryParameters2D.new()
	query.shape = rect
	query.transform = Transform2D(0.0, center)
	query.collision_mask = _player.collision_mask
	query.collide_with_areas = false
	query.exclude = [_player.get_rid()]
	return query


func _body_half_size() -> Vector2:
	var rect := _body_shape.shape as RectangleShape2D
	return rect.size * _body_shape.global_scale.abs() * 0.5


# From the player's origin to the centre of the body shape.
func _body_offset() -> Vector2:
	return _body_shape.global_position - _player.global_position


# --------------------------------------------------
# Animation timing
# --------------------------------------------------

# Art drives the length of the climb; the export is only the fallback while the animation is missing.
func _climb_length() -> float:
	var length := _animation_length(ANIM_CLIMB)
	return length if length > 0.0 else climb_duration


# Seconds one play of the animation takes, or 0 when it does not exist.
func _animation_length(anim_name: StringName) -> float:
	var frames: SpriteFrames = _player.sprite.sprite_frames
	if frames == null or not frames.has_animation(anim_name):
		return 0.0
	var speed := frames.get_animation_speed(anim_name)
	if speed <= 0.0:
		return 0.0
	var total := 0.0
	for i in frames.get_frame_count(anim_name):
		total += frames.get_frame_duration(anim_name, i)
	return total / speed
