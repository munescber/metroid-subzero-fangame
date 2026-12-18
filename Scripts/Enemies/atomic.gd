extends CharacterBody2D

class_name Atomic

# ==============================================================================
# STATE MACHINE
# ==============================================================================

enum State {
	FLOATING,
	ELECTRIC_CHARGING,
	ELECTRIC_FIELD,
	COOLDOWN,
	DEAD
}

var current_state: State = State.FLOATING

# ==============================================================================
# FEATURE TOGGLES (disable specific behaviors for testing)
# ==============================================================================

@export_category("Feature Toggles")
@export var enable_wandering: bool = true
@export var enable_electric_field: bool = true

@export var max_health: int = 20
@export var contact_damage: int = 10
@onready var health_comp: HealthComponent = $HealthComponent

# ==============================================================================
# DEBUG
# ==============================================================================

@export var debug_enabled: bool = false

# ==============================================================================
# MOVEMENT & FLOATING
# ==============================================================================

@export_category("Movement")
@export var float_speed: float = 40.0
@export var float_change_interval: float = 3.0
@export var seek_speed: float = 28.0
@export var seek_smoothing: float = 4.0

var current_velocity: Vector2 = Vector2.ZERO
var float_target: Vector2 = Vector2.ZERO
var float_timer: float = 0.0

# ==============================================================================
# PLAYER DETECTION
# ==============================================================================

@export_category("Detection")
@export var detection_range: float = 200.0
@export var disengage_range: float = 250.0

var player: Node2D = null
var player_detected: bool = false

# ==============================================================================
# ELECTRIC FIELD
# ==============================================================================

@export_category("Electric Field")
@export var electric_field_interval: float = 10.0  # time spent floating/seeking between activations
@export var electric_charge_duration: float = 1.5
@export var electric_field_duration: float = 2.0
@export var electric_field_radius: float = 24.0
@export var electric_field_damage: int = 20
@export var electric_field_damage_tick: float = 0.1  # how often the field re-checks for player damage
@export var electric_field_cooldown: float = 1.5

var electric_field_interval_timer: float = 0.0
var electric_field_damage_tick_timer: float = 0.0
var _field_hit_landed: bool = false  # the field hits once per activation (charge + active), not every tick
var electric_charge_timer: float = 0.0
var electric_field_timer: float = 0.0
var electric_cooldown_timer: float = 0.0
var field_active: bool = false

# ==============================================================================
# VISUAL & ANIMATION
# ==============================================================================

@export_category("Visual")
@export var glow_intensity: float = 0.0

const GLOW_COLOR_IDLE := Color(1, 1, 1, 1)
const GLOW_COLOR_CHARGED := Color(1, 0.85, 0.15, 1)
const CHARGE_HALO_COLOR := Color(1, 0.9, 0.2, 1)
const CHARGE_HALO_RADIUS := 20.0
const CHARGE_SCALE_PULSE := 0.2  # extra sprite scale at the peak of a pulse, at full charge

var field_visual_base_scale: Vector2 = Vector2.ONE  # scene-authored scale of the field sprite at full size

@onready var visuals: Node2D = $Visuals
@onready var animated_sprite: AnimatedSprite2D = $Visuals/AnimatedSprite2D
@onready var electric_field_visual: AnimatedSprite2D = $ElectricFieldVisual
@onready var electric_field_area: Area2D = $ElectricField
@onready var hurtbox: Area2D = $Hurtbox
@onready var contact_damage_area: Area2D = $ContactDamage
@onready var damage_flash_timer: Timer = $DamageFlashTimer

# ==============================================================================
# SOUNDS
# ==============================================================================

@export_group("Sounds")
## Loops while the electric field is charging up. Leave empty for silence.
@export var sfx_charge_loop: AudioStream
## Loops while the electric field is fully active. Leave empty for silence.
@export var sfx_electric_field_loop: AudioStream
@export_group("")

var _charge_loop_player: AudioStreamPlayer2D
var _field_loop_player: AudioStreamPlayer2D

# ==============================================================================
# DEATH
# ==============================================================================

@export var death_duration: float = 0.5
var is_dying: bool = false
var death_timer: float = 0.0

# ==============================================================================
# DEBUG (moved here for organization)
# ==============================================================================

# @export var debug_enabled: bool = false  # Already declared above with other exports

# ==============================================================================
# LIFECYCLE
# ==============================================================================

func _ready() -> void:
	# Initialize health component
	health_comp.max_health = max_health
	health_comp.current_health = max_health
	health_comp.connect("damaged", Callable(self, "_on_health_damaged"))
	health_comp.connect("died", Callable(self, "_on_health_died"))
	damage_flash_timer.connect("timeout", Callable(self, "_on_damage_flash_timer_timeout"))
	
	# Find player
	player = _find_player()
	if debug_enabled:
		print_debug("[Atomic] Ready. Player found: ", player, " | enable_electric_field=", enable_electric_field)
	if not player and debug_enabled:
		push_warning("Atomic: Player not found in 'player' group")
	
	# Setup collision layers
	collision_layer = 4  # EnemyBody
	collision_mask = 1   # World only
	
	# Setup electric field area
	electric_field_area.collision_layer = 8    # Hitbox
	electric_field_area.collision_mask = 16 | 8 # Hurtbox (player) + Hitbox (missiles)
	electric_field_area.connect("area_entered", Callable(self, "_on_electric_field_entered"))
	
	# electric_field_radius is the single source of truth for the field's actual reach,
	# so the visual, the bullet-blocking area, and the player-damage query all agree
	var electric_field_shape: CollisionShape2D = electric_field_area.get_node("CollisionShape2D")
	if electric_field_shape and electric_field_shape.shape is CircleShape2D:
		electric_field_shape.shape.radius = electric_field_radius
	
	# Setup hurtbox
	hurtbox.collision_layer = 16  # Hurtbox
	hurtbox.collision_mask = 8    # Hitbox
	
	# Setup contact damage so knockback direction and damage source logging work
	if contact_damage_area:
		contact_damage_area.damage = contact_damage
		contact_damage_area.source = self
	
	# Start floating behavior
	_choose_new_float_target()
	animated_sprite.play("default")
	electric_field_visual.play("default")
	electric_field_visual.visible = false
	field_visual_base_scale = electric_field_visual.scale
	electric_field_area.set_deferred("monitoring", false)

func _physics_process(delta: float) -> void:
	if is_dying:
		death_timer += delta
		var fade_progress = death_timer / death_duration
		if animated_sprite:
			animated_sprite.modulate.a = lerp(1.0, 0.0, fade_progress)
		if death_timer >= death_duration:
			queue_free()
		return
	
	if current_state == State.DEAD:
		return
	
	# Electric field runs on its own independent schedule
	if enable_electric_field and current_state != State.ELECTRIC_CHARGING and current_state != State.ELECTRIC_FIELD:
		electric_field_interval_timer += delta
	
	# Update glow intensity based on state
	_update_glow_intensity(delta)
	
	# State machine
	match current_state:
		State.FLOATING:
			_update_floating(delta)
		State.ELECTRIC_CHARGING:
			_update_electric_charging(delta)
		State.ELECTRIC_FIELD:
			_update_electric_field(delta)
		State.COOLDOWN:
			_update_cooldown(delta)
	
	if debug_enabled:
		queue_redraw()
	
	velocity = current_velocity
	move_and_slide()

func _draw() -> void:
	# Electric telegraph: a pulsing halo behind the sprite. It grows and brightens while charging, stays at
	# full strength for as long as the field is on, and fades out with the glow during the cooldown.
	var halo := _halo_strength()
	if halo > 0.0:
		var pulse := _charge_pulse() if current_state == State.ELECTRIC_CHARGING else _steady_pulse()
		for i in 3:
			var ring := 1.0 - i * 0.25
			var alpha := (0.15 + 0.35 * halo) * (0.5 + 0.5 * pulse) * (i + 1) / 3.0
			draw_circle(Vector2.ZERO, CHARGE_HALO_RADIUS * (0.6 + 0.6 * halo) * ring, Color(CHARGE_HALO_COLOR, alpha))
	
	# Visualizes the electric field's actual hit radius (debug_enabled only) since the sprite itself stays a fixed size
	if not debug_enabled or not electric_field_area:
		return
	draw_arc(Vector2.ZERO, _current_field_radius(), 0.0, TAU, 32, Color(1, 1, 0, 0.6), 2.0)

# ==============================================================================
# FLOATING STATE
# ==============================================================================

func _update_floating(delta: float) -> void:
	# Electric field is fully independent of wandering/seeking/attacks and takes priority
	if enable_electric_field and electric_field_interval_timer >= electric_field_interval:
		_transition_to_state(State.ELECTRIC_CHARGING)
		return
	
	# Fallback: re-attempt player lookup if it was never found at _ready()
	if not player:
		player = _find_player()
		if player and debug_enabled:
			print_debug("[Atomic] Player found via fallback lookup: ", player)
	
	# Detect/disengage player (runs regardless of wandering toggle)
	if player:
		var dist_to_player = global_position.distance_to(player.global_position)
		if not player_detected and dist_to_player < detection_range:
			player_detected = true
			if debug_enabled:
				print_debug("[Atomic] Player detected at distance: ", dist_to_player)
		elif player_detected and dist_to_player > disengage_range:
			player_detected = false
			_choose_new_float_target()
			if debug_enabled:
				print_debug("[Atomic] Player disengaged at distance: ", dist_to_player)
	
	# Gravitate slowly toward the player while detected
	if player_detected:
		_update_seeking(delta)
		return
	
	if not enable_wandering:
		current_velocity *= 0.95
		return
	
	# Update float behavior
	float_timer -= delta
	
	if float_timer <= 0.0:
		_choose_new_float_target()
		float_timer = float_change_interval
		if debug_enabled:
			print_debug("[Atomic] New wander target: ", float_target)
	
	# Move toward float target
	var direction_to_target = (float_target - global_position).normalized()
	current_velocity.x = direction_to_target.x * float_speed
	
	# Small upward float bias to prevent sinking
	if abs(current_velocity.y) < float_speed * 0.5:
		current_velocity.y = -float_speed * 0.3

func _update_seeking(delta: float) -> void:
	var to_player = player.global_position - global_position
	var direction_to_player = to_player.normalized()
	var target_velocity = direction_to_player * seek_speed
	current_velocity = current_velocity.lerp(target_velocity, seek_smoothing * delta)
	
	# Avoid a steady downward drift when roughly level with the player
	if abs(to_player.y) < 8.0 and abs(current_velocity.y) < float_speed * 0.5:
		current_velocity.y = -float_speed * 0.3

func _choose_new_float_target() -> void:
	var random_angle = randf() * TAU
	var random_distance = randf_range(50.0, 120.0)
	float_target = global_position + Vector2(cos(random_angle), sin(random_angle)) * random_distance

# The player joins the "player" group in its own _ready(), so this can come back
# empty if Atomic readies first; _physics_process retries until it is found.
func _find_player() -> Node2D:
	return get_tree().get_first_node_in_group("player")

# ==============================================================================
# ELECTRIC CHARGING STATE
# ==============================================================================

func _update_electric_charging(delta: float) -> void:
	# Comes to a complete stop while telegraphing the upcoming field
	current_velocity = Vector2.ZERO
	
	var progress = clamp(electric_charge_timer / electric_charge_duration, 0.0, 1.0)
	glow_intensity = progress * 2.0
	var pulse := _charge_pulse()
	if animated_sprite:
		# The colour flickers toward the charged tint, and the flicker gets stronger as the charge builds
		animated_sprite.modulate = GLOW_COLOR_IDLE.lerp(GLOW_COLOR_CHARGED, progress * (0.5 + 0.5 * pulse))
	visuals.scale = Vector2.ONE * (1.0 + CHARGE_SCALE_PULSE * progress * pulse)
	queue_redraw()
	
	if electric_charge_timer == 0.0 and debug_enabled:
		print_debug("[Atomic] CHARGING electric field! Intensity building...")

	# The growing field already hurts the player; it only blocks projectiles once fully on
	_tick_field_damage(delta)

	electric_charge_timer += delta
	if electric_charge_timer >= electric_charge_duration:
		_transition_to_state(State.ELECTRIC_FIELD)

# ==============================================================================
# ELECTRIC FIELD STATE
# ==============================================================================

# 0..1 strength of the halo for the current state
func _halo_strength() -> float:
	match current_state:
		State.ELECTRIC_CHARGING:
			return clampf(electric_charge_timer / electric_charge_duration, 0.0, 1.0)
		State.ELECTRIC_FIELD:
			return 1.0
		State.COOLDOWN:
			return glow_intensity / 2.0
	return 0.0

# Pulse at the fastest charge rate, for while the field is on
func _steady_pulse() -> float:
	return 0.5 + 0.5 * sin(Time.get_ticks_msec() / 1000.0 * TAU * 6.0)

# 0..1 wave that pulses faster the closer the charge is to completing
func _charge_pulse() -> float:
	var progress := clampf(electric_charge_timer / electric_charge_duration, 0.0, 1.0)
	return 0.5 + 0.5 * sin(electric_charge_timer * TAU * lerpf(2.0, 6.0, progress))

func _update_electric_field(delta: float) -> void:
	current_velocity = Vector2.ZERO
	glow_intensity = 2.0
	if animated_sprite:
		animated_sprite.modulate = GLOW_COLOR_CHARGED
	visuals.scale = Vector2.ONE * (1.0 + CHARGE_SCALE_PULSE * _steady_pulse())
	queue_redraw()
	
	if electric_field_timer == 0.0 and debug_enabled:
		print_debug("[Atomic] ELECTRIC FIELD ACTIVATED! Radius: ", electric_field_radius, " Damage: ", electric_field_damage)
	
	_tick_field_damage(delta)

	electric_field_timer += delta
	if electric_field_timer >= electric_field_duration:
		if debug_enabled:
			print_debug("[Atomic] Electric field deactivating...")
		_transition_to_state(State.COOLDOWN)

# Single source of truth for how big the field is right now (it grows while charging).
# The sprite, the blocking area and the damage query all derive their size from this.
func _field_scale() -> float:
	return 0.5 + (glow_intensity / 4.0)

func _current_field_radius() -> float:
	return electric_field_radius * _field_scale()

# Query overlaps on a fixed tick instead of every frame: area_entered only fires on new overlaps
# (so a stationary player would never be hit), but querying 60x/sec is wasted work and log spam
# once the player's own invulnerability window is already blocking repeat hits.
func _tick_field_damage(delta: float) -> void:
	if _field_hit_landed:
		return
	electric_field_damage_tick_timer -= delta
	if electric_field_damage_tick_timer <= 0.0:
		electric_field_damage_tick_timer = electric_field_damage_tick
		_apply_electric_field_damage()

func _apply_electric_field_damage() -> void:
	var space_state := get_world_2d().direct_space_state
	var shape := CircleShape2D.new()
	shape.radius = _current_field_radius()
	
	var query := PhysicsShapeQueryParameters2D.new()
	query.shape = shape
	query.transform = Transform2D(0.0, global_position)
	query.collision_mask = 16  # Hurtbox layer
	query.collide_with_areas = true
	query.collide_with_bodies = false
	
	for result: Dictionary in space_state.intersect_shape(query):
		var area: Area2D = result.get("collider")
		if area == null:
			continue
		if _try_hit_player_area(area):
			_field_hit_landed = true
			return

func _try_hit_player_area(area: Area2D) -> bool:
	var area_parent: Node = area.get_parent()
	if area_parent == null or area_parent == self:
		return false
	# Group lookup can be unreliable depending on scene load order, so also
	# match by node name (same defensive pattern as missile.gd's explosion damage)
	var is_player: bool = (area_parent.name == "Player" or area_parent.name == "player_rundas" or area_parent.is_in_group("player"))
	if is_player and area.has_method("receive_hit"):
		if debug_enabled:
			print_debug("[Atomic] Electric field hit player for ", electric_field_damage, " damage!")
		area.call("receive_hit", electric_field_damage, self)
		return true
	return false

func _on_electric_field_entered(area: Area2D) -> void:
	# The area monitors from the start of charging so the growing field can spike-hit the player
	if current_state != State.ELECTRIC_CHARGING and current_state != State.ELECTRIC_FIELD:
		return

	# Instant "spike" hit the moment the player's Hurtbox touches the field's edge
	if _try_hit_player_area(area):
		return

	# Projectiles are only blocked once the field is fully on
	if field_active:
		_destroy_projectile(area)

# Stops a player projectile at the field's edge. The whole projectile is removed (not just its
# Hitbox child, which would leave the sprite flying on harmlessly).
func _destroy_projectile(area: Area2D) -> void:
	var projectile: Node = area.get_parent()
	if projectile is Missile:
		if projectile.has_exploded:
			return
		# Detonates at the field's edge, away from the Atomic's body
		projectile.explode(projectile.global_position)
	elif projectile is Bullet:
		projectile._spawn_impact(projectile.global_position)
		projectile.queue_free()
	else:
		return
	if debug_enabled:
		print_debug("[Atomic] Electric field destroyed projectile: ", projectile.name)

# area_entered only fires for overlaps that begin while monitoring is on, so anything that
# drifted into the growing field during the charge is cleared once, the moment it goes fully on.
func _clear_projectiles_in_field() -> void:
	var shape := CircleShape2D.new()
	shape.radius = _current_field_radius()

	var query := PhysicsShapeQueryParameters2D.new()
	query.shape = shape
	query.transform = Transform2D(0.0, global_position)
	query.collision_mask = 8  # Hitbox layer
	query.collide_with_areas = true
	query.collide_with_bodies = false

	for result: Dictionary in get_world_2d().direct_space_state.intersect_shape(query):
		var area: Area2D = result.get("collider")
		if area != null:
			_destroy_projectile(area)

# ==============================================================================
# COOLDOWN STATE
# ==============================================================================

func _update_cooldown(delta: float) -> void:
	current_velocity *= 0.98
	glow_intensity = max(0.0, glow_intensity - 2.0 * delta)
	if animated_sprite:
		animated_sprite.modulate = GLOW_COLOR_IDLE.lerp(GLOW_COLOR_CHARGED, glow_intensity / 2.0)
	queue_redraw()
	
	electric_cooldown_timer += delta
	if electric_cooldown_timer >= electric_field_cooldown:
		player_detected = false
		_transition_to_state(State.FLOATING)

# ==============================================================================
# STATE TRANSITIONS
# ==============================================================================

func _transition_to_state(new_state: State) -> void:
	if debug_enabled:
		print_debug("[Atomic] State transition: %s → %s" % [State.keys()[current_state], State.keys()[new_state]])
	
	current_state = new_state
	visuals.scale = Vector2.ONE
	queue_redraw()
	
	_charge_loop_player = _sync_loop(_charge_loop_player, sfx_charge_loop, new_state == State.ELECTRIC_CHARGING)
	_field_loop_player = _sync_loop(_field_loop_player, sfx_electric_field_loop, new_state == State.ELECTRIC_FIELD)
	
	# Reset timers based on new state
	match new_state:
		State.ELECTRIC_CHARGING:
			electric_charge_timer = 0.0
			electric_field_damage_tick_timer = 0.0
			_field_hit_landed = false
			current_velocity = Vector2.ZERO
			# Monitoring starts with the growing field so it can spike-hit the player on entry
			electric_field_area.set_deferred("monitoring", true)
		State.ELECTRIC_FIELD:
			electric_field_timer = 0.0
			field_active = true
			hurtbox.set_deferred("monitoring", false)
			_clear_projectiles_in_field()
		State.COOLDOWN:
			electric_cooldown_timer = 0.0
			field_active = false
			electric_field_area.set_deferred("monitoring", false)
			hurtbox.set_deferred("monitoring", true)
		State.FLOATING:
			electric_field_interval_timer = 0.0

# Starts or stops a looping sound; returns the (lazily created) player.
func _sync_loop(loop_player: AudioStreamPlayer2D, stream: AudioStream, active: bool) -> AudioStreamPlayer2D:
	if not active:
		if loop_player:
			loop_player.stop()
		return loop_player
	if stream == null:
		return loop_player
	if loop_player == null:
		loop_player = AudioStreamPlayer2D.new()
		loop_player.bus = AudioManager.BUS_SFX
		# restart on finish so it loops even if the imported stream has looping off
		loop_player.finished.connect(_on_loop_finished.bind(loop_player))
		add_child(loop_player)
	loop_player.stream = stream
	loop_player.play()
	return loop_player


func _on_loop_finished(loop_player: AudioStreamPlayer2D) -> void:
	var state_for_loop := State.ELECTRIC_CHARGING if loop_player == _charge_loop_player else State.ELECTRIC_FIELD
	if current_state == state_for_loop:
		loop_player.play()

# ==============================================================================
# GLOW/VISUAL UPDATES
# ==============================================================================

func _update_glow_intensity(_delta: float) -> void:
	# Sprite and blocking area scale together so the visible ring is the real hit radius.
	# Caps at 1.0 so the fully-active field matches its authored size instead of overshooting it.
	var field_scale = _field_scale()

	if electric_field_visual:
		electric_field_visual.visible = glow_intensity > 0.01
		electric_field_visual.modulate.a = glow_intensity / 2.0
		electric_field_visual.scale = field_visual_base_scale * field_scale
	
	if electric_field_area:
		electric_field_area.scale = Vector2(field_scale, field_scale)

# ==============================================================================
# DAMAGE & DEATH
# ==============================================================================

func take_damage(amount: int, source = null) -> void:
	if current_state == State.DEAD:
		return
	
	# Fully immune while the electric field is active (hurtbox is also disabled, this is a backstop)
	if field_active:
		if debug_enabled:
			print_debug("[Atomic] Damage blocked by electric field! Immunity active.")
		return
	
	if debug_enabled:
		print_debug("[Atomic] Taking damage: ", amount, " from source: ", source)
	
	health_comp.take_damage(amount, source)

func _on_health_damaged(amount: int, new_health: int) -> void:
	if debug_enabled:
		print_debug("[Atomic] Took damage: ", amount, " | Health: ", new_health, "/", max_health)
	# Visual feedback: sprite flash red briefly
	if animated_sprite:
		animated_sprite.modulate = Color(1, 0.5, 0.5, 1)
		damage_flash_timer.start(0.12)

func _on_damage_flash_timer_timeout() -> void:
	if animated_sprite:
		animated_sprite.modulate = GLOW_COLOR_IDLE.lerp(GLOW_COLOR_CHARGED, glow_intensity / 2.0)

## Optional drop override; empty uses the default DropManager table.
@export var drop_table: DropTable

func _on_health_died() -> void:
	DropManager.try_drop(self, drop_table)
	if debug_enabled:
		print_debug("[Atomic] Defeated!")
	_transition_to_state(State.DEAD)
	is_dying = true
	death_timer = 0.0
	
	# Disable collision and visibility
	for child in get_children():
		if child is CollisionShape2D:
			child.set_deferred("disabled", true)
		elif child is Area2D:
			child.set_deferred("monitoring", false)
