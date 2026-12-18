extends Node

class_name IcePillarAbility

## Ice Pillar mobility ability: while airborne, summons one temporary solid platform under the player.
## It is created and driven by the player (see player_rundas.gd): the player calls `physics_update()`
## once per physics frame, right after move_and_slide(), so the floor state is fresh and the ability
## freezes together with the player (death, victory, presentations).
##
## Rules
## - Activation only while airborne, once per airborne sequence (`available`).
## - Touching PERMANENT ground makes it available again; touching an Ice Pillar does not.
## - Any ground (permanent or ice) restores the dash through the player's `reset_dash()`.
## - If the spot is blocked, nothing is spawned and the ability is NOT consumed.
## The pillar goes under the level's `projectiles` container, which RoomManager clears on every room
## change, so pillars never outlive their room. They also free themselves after `lifetime`.
##
## Default input: action `ice_pillar`, key U (project.godot Input Map).

## A pillar was spawned.
signal pillar_summoned(pillar: IcePillar)
## Activation was requested but refused (blocked spot). Hook for a future "fizzle" sound or flash.
signal summon_failed
signal availability_changed(available: bool)

enum Surface { NONE, PERMANENT, ICE_PILLAR }

const PILLAR_SCENE := preload("res://Scenes/Abilities/ice_pillar.tscn")
## Physics layers (project.godot layer_names): 1 = World, 6 = IcePillar.
const WORLD_LAYER := 1
const ICE_PILLAR_LAYER := 32
## Placement and ground queries shrink their shapes by this much so merely touching a surface is not
## counted as overlapping it.
const QUERY_MARGIN := 1.0

## Gate for a future pickup. On by default so the mechanic can be tested.
@export var unlocked: bool = true
@export var input_action: StringName = &"ice_pillar"
## Seconds the pillar lasts.
@export var lifetime: float = 1.25
@export var pillar_size: Vector2 = Vector2(24, 12)
## Vertical gap between the player's feet and the pillar's top face when summoned.
@export var spawn_gap: float = 8.0
@export var debug_enabled: bool = false

## False after a summon until permanent ground is touched.
var available: bool = true:
	set(value):
		if value == available:
			return
		available = value
		availability_changed.emit(available)

## What the player stood on during the last physics update (NONE while airborne).
var current_surface: Surface = Surface.NONE

# untyped on purpose: it calls player_rundas.gd methods (reset_dash, can_use_mobility_ability, ...)
var _player
var _body_shape: CollisionShape2D


func _ready() -> void:
	# driven by the player, never on its own
	set_physics_process(false)


## Called by the player. `body_shape` is its standing collision shape, used for feet position and width.
func setup(player: CharacterBody2D, body_shape: CollisionShape2D) -> void:
	_player = player
	_body_shape = body_shape


## Back to the initial state (new game, loading a save, respawn).
func reset() -> void:
	available = true
	current_surface = Surface.NONE


## Call once per physics frame after move_and_slide().
func physics_update() -> void:
	if _player == null:
		return
	_update_ground_state()
	if unlocked and Input.is_action_just_pressed(input_action):
		try_summon()


## Tries to spawn a pillar. Returns true on success. A refused attempt never consumes the ability.
func try_summon() -> bool:
	if not unlocked or not available or _player == null:
		return false
	if _player.is_on_floor() or not _player.can_use_mobility_ability():
		return false

	var top := _get_spawn_position()
	if not _is_spot_free(top):
		if debug_enabled:
			print("[IcePillar] spot blocked at ", top)
		summon_failed.emit()
		return false

	var pillar: IcePillar = PILLAR_SCENE.instantiate()
	pillar.size = pillar_size
	pillar.lifetime = lifetime
	# position is set before entering the tree so the pillar never exists at the origin
	pillar.position = top
	var parent: Node = _player.get_temporary_object_parent()
	parent.add_child(pillar)
	# a parent offset (rare) would otherwise move it; global_position is authoritative
	pillar.global_position = top

	available = false
	if debug_enabled:
		print("[IcePillar] summoned at ", top)
	pillar_summoned.emit(pillar)
	return true


# --------------------------------------------------
# Ground tracking
# --------------------------------------------------

func _update_ground_state() -> void:
	if not _player.is_on_floor():
		current_surface = Surface.NONE
		return

	current_surface = _query_surface()
	match current_surface:
		Surface.PERMANENT:
			available = true
			_player.reset_dash()
		Surface.ICE_PILLAR:
			# restores the dash but deliberately NOT the ability
			_player.reset_dash()
		Surface.NONE:
			# floor reported but no body found under the feet (e.g. a one-way edge case): treat as
			# permanent, which is what the player's own floor logic already assumes
			available = true


## Looks at everything directly under the feet. Permanent ground wins over an Ice Pillar when the
## player straddles both. Anything that is not in the `ice_pillar` group counts as permanent.
func _query_surface() -> Surface:
	var rect := RectangleShape2D.new()
	rect.size = Vector2(maxf(_get_body_width() - QUERY_MARGIN * 2.0, 1.0), 4.0)
	var feet := _get_feet_position()
	var query := PhysicsShapeQueryParameters2D.new()
	query.shape = rect
	query.transform = Transform2D(0.0, feet + Vector2(0.0, 1.0))
	query.collision_mask = WORLD_LAYER | ICE_PILLAR_LAYER
	query.exclude = [_player.get_rid()]

	var found_pillar := false
	for hit in _player.get_world_2d().direct_space_state.intersect_shape(query, 8):
		var collider := hit["collider"] as Node
		if collider != null and collider.is_in_group(IcePillar.GROUP):
			found_pillar = true
		else:
			return Surface.PERMANENT
	return Surface.ICE_PILLAR if found_pillar else Surface.NONE


# --------------------------------------------------
# Placement
# --------------------------------------------------

## Top-center of the pillar: straight under the feet, `spawn_gap` below them. Deliberately ignores the
## player's velocity so the spot is predictable.
func _get_spawn_position() -> Vector2:
	var feet := _get_feet_position()
	return Vector2(roundf(feet.x), roundf(feet.y + spawn_gap))


## True when a pillar whose top-center is `top` overlaps no wall, ceiling or other pillar.
func _is_spot_free(top: Vector2) -> bool:
	var rect := RectangleShape2D.new()
	rect.size = pillar_size - Vector2.ONE * QUERY_MARGIN * 2.0
	var query := PhysicsShapeQueryParameters2D.new()
	query.shape = rect
	query.transform = Transform2D(0.0, top + Vector2(0.0, pillar_size.y * 0.5))
	query.collision_mask = WORLD_LAYER | ICE_PILLAR_LAYER
	query.exclude = [_player.get_rid()]
	return _player.get_world_2d().direct_space_state.intersect_shape(query, 1).is_empty()


func _get_feet_position() -> Vector2:
	var rect := _body_shape.shape as RectangleShape2D
	var half_height := rect.size.y * 0.5 * absf(_body_shape.global_scale.y)
	return Vector2(_body_shape.global_position.x, _body_shape.global_position.y + half_height)


func _get_body_width() -> float:
	var rect := _body_shape.shape as RectangleShape2D
	return rect.size.x * absf(_body_shape.global_scale.x)
