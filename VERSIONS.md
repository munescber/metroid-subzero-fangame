# Component Versions

Tracks the version and status of implemented game components.

## Enemies

### Atomic
- **Current Version:** 1.2
- **Status:** Electric field mechanics implemented and tuned
- **Last Updated:** 2026-09-30
- **Changes in 1.2:**
  - Electric field collision detection via direct physics query (handles pre-existing overlaps)
  - Instant area_entered signal path for immediate "spike" damage on field touch
  - Knockback visual feedback on damage via knockback lock timer (0.2s)
  - Field collision radius scaled to match visible sprite (no invisible oversizing)
  - Animation playback on electric field visual
  - Phosphorescent shader colors (white, yellow, green)
  - Reduced log spam via throttled damage ticks (0.5s intervals)
  - Debug-only radius outline when debug_enabled = true
  - Independent electric field schedule (runs every 10s, regardless of enable_attacks)

### Ghost Covern
- **Current Version:** 1.0
- **Status:** Core implementation stable
- **Last Updated:** TBD

### Phantoon
- **Current Version:** 1.0
- **Status:** Core implementation stable
- **Last Updated:** TBD

### Rhinobug
- **Current Version:** 1.0
- **Status:** Core implementation stable
- **Last Updated:** TBD

## Player

### Player (player_rundas)
- **Current Version:** 1.3.0
- **Status:** Power Grip (ledge grab) added; needs manual testing and the ledge animations
- **Last Updated:** 2026-12-18
- **Changes in 1.3.0:**
  - Power Grip: automatic ledge grab, hang, climb, drop and jump away (`Scripts/Player/ledge_grab_ability.gd`)
  - `power_grip_unlocked` saved with the player; `PowerGripPowerup` pickup
  - `ledge_grabbable` export (off by default) on gates, breakable tiles and rising bodies
  - Ground/ledge jump takeoff shared in `_start_jump()`
  - See `Docs/player_logic/POWER_GRIP_LOGIC.md`
- **Changes in 1.2.0:**
  - Dedicated `jump_gravity` (800), independent of the project's `default_gravity`
  - Soft apex: reduced gravity (x0.65) while `abs(velocity.y)` is under 60 px/s
  - `max_fall_speed` cap (400 px/s) on normal airborne falling
  - New `fall` animation, played when descending
  - 16x16 player archived to `Scenes/Player/Archive/player_v1.tscn` (git tag `player-v1-16px`)
  - See `Docs/player_logic/PLAYER_LOGIC.md`
- **Changes in 1.1:**
  - Added knockback lock timer (0.2s) to preserve knockback visual feedback
  - Prevents player input from immediately canceling knockback velocity

## Systems

### Health/Damage System
- **Current Version:** 1.0
- **Status:** Stable
- **Last Updated:** TBD

### Hitbox/Hurtbox System
- **Current Version:** 1.0
- **Status:** Stable
- **Last Updated:** TBD
