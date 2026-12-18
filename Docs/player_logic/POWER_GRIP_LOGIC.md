Power Grip Logic
================

Overview
--------
Power Grip is an unlockable mobility ability. While airborne, the player automatically catches the
edge of a platform, hangs from it and can climb onto it, drop, or jump away. No button is needed
to grab. It lives in its own node, `LedgeGrabAbility`
(`Scripts/Player/ledge_grab_ability.gd`), created and driven by the player like `IcePillarAbility`.

Controls while hanging (each is a fresh press, so keys held while aiming do nothing):

| Action | Key | Result |
|---|---|---|
| `up` | `W` | Climb onto the platform. |
| `down` | `S` | Let go and fall. |
| `jump` | `Space` | Jump away: a normal jump, and the air dash and downward dash are given back. |

A hit also lets go (the usual knockback applies). Shooting, charging, dashing and sliding are
disabled while hanging or climbing (shooting while hanging is a follow-up task).

Unlocking
---------
- `power_grip_unlocked` on the player (exported, default off; tick it to test without the pickup).
  It emits `power_grip_acquired` the first time it turns on, like `dash_acquired`.
- `PowerGripPowerup` (`Scripts/Pickups/power_grip_powerup.gd`, `Scenes/Pickups/power_grip_powerup.tscn`)
  calls `collect_power_grip()`. It uses `save_id` `power_grip_powerup`, and the sprite is a placeholder.
- Saved as `power_grip_unlocked` in the `player` entry of the slot. Slots saved before this feature
  load fine: the key is optional and keeps the scene's value.

When a ledge is caught
----------------------
Detection runs once per physics frame, right after `move_and_slide()` (before the dash wall check), only
when all of this holds:
- Power Grip is unlocked, the regrab cooldown is over, the player is not on the floor or a ceiling.
- The player is not dead, in a sequence, sliding, in knockback or showing the hurt pose
  (`can_start_ledge_grab()`).
- The player is falling at least `min_fall_speed` (20 px/s): the hands catch the edge on the way down.
  Rising or floating at the apex never grabs. During a dash, only a horizontal dash past its windup can
  grab, and the fall speed does not matter.
- A direction is held toward the ledge, or the player is dashing that way (a dash that ended within
  0.1 s still counts). Nothing held means no grab, so walking or falling past a ledge never catches it.

Then three queries against the World layer (layer 1) are made, measured from the standing body shape
(14x29 px):
1. A horizontal ray at hand height finds the wall face (vertical faces only).
2. A downward ray just inside the wall finds the ledge top (flat tops only, so slopes never grab).
   It must start in free air.
3. The top must be within `reach_above` (5 px) above or `reach_below` (6 px) below the top of the head,
   or anywhere the head passed since the last frame, so a fast fall cannot skip the window.

The grab is refused unless the hang spot, the standing spot on top of the platform and the way between
them (up along the wall, then onto the platform) are free of solids, and there is ground under the
standing spot. A tall wall with no ledge in the window, a ledge with less than 29 px of headroom and a
lip with no platform behind it are all refused.

It is also refused when the feet would be within `min_feet_clearance` (6 px) of the ground while
hanging, because that would look like standing, not hanging. With the 29 px body this means ledges up to
2 tiles (32 px) above the floor never grab (the player can simply jump onto them) and ledges of 3 tiles
(48 px) or more always do. Set it to 0 to turn the rule off.

Grabbable and non-grabbable geometry
------------------------------------
Everything on layer 1 is grabbable by default: tiles and plain `StaticBody2D`s. Exceptions:
- **Moving bodies** (`AnimatableBody2D`, e.g. the rising gate and platform bodies) are never grabbable
  in this version.
- **Ice pillars** are on another layer and are never grabbed.
- A `ledge_grabbable` boolean on the collider, or on its parent, set to `false` opts it out. It is an
  exported property, **off by default**, on `RoomGate`, `MissileGate`, `BreakableTile`, `RisingGate` and
  `RisingPlatform`. Tick it on an instance to allow grabbing it.
- Objects with no such property (for example a whole `TileMapLayer`) can opt out with metadata named
  `ledge_grabbable` set to `false` (Inspector > Metadata). It applies to the whole node.
- New solid objects that should not be grabbable by default need the same export.

Hanging
-------
- The player is placed on whole pixels, 1 px from the wall (`wall_gap`), with the ledge `hang_hand_offset`
  (14 px) above the body origin. It eases there over `snap_duration` (0.08 s). Set `hang_hand_offset` to
  the pixel row where the hands touch the ledge in the `ledge_hang` art.
- Velocity is zeroed every frame and gravity is skipped, so the player neither drifts nor slides.
- The player faces the wall and cannot turn. The standing collision shape stays in use.
- The ledge is checked every frame; if it is gone (a breakable tile broke), the player drops.

Climbing
--------
Driven by code, with the animation as visual only. The body rises along the wall (`climb_rise_share`,
70 % of the time) and then moves onto the platform, ending standing on top. The way is checked with a
shape cast when the grab happens and again when `up` is pressed. If it is blocked, nothing happens and
the player keeps hanging. The length comes from the `ledge_climb` animation (frame durations over its
speed), or `climb_duration` (0.45 s) when the animation does not exist.

Letting go and regrab prevention
--------------------------------
After a release (let go, jump away, hit) or a finished climb:
- no ledge can be caught for `regrab_cooldown` (0.3 s), and
- the same ledge is ignored until the player lands or leaves its grab window by 6 px, so floaty falls
  (for example underwater later) cannot re-catch it.

Interaction with other systems
------------------------------
- **Dash:** a grab ends the dash (`cancel_dash()`) and leaves no velocity. The dash cooldown and the
  per-jump flags are not refunded by a grab. A dash that passes over a ledge never touches its wall, so
  it does not grab. A ledge jump calls `reset_dash()`.
- **Jump:** the ledge jump uses the same takeoff as the ground jump (`_start_jump(false)`), without the spin.
- **Ice Pillar:** `can_use_mobility_ability()` is false while hanging.
- **Damage:** `take_damage()` calls `on_damaged()`, which only changes state (safe in physics callbacks).
- **Death, victory, presentations and loading a save** call `reset()`.
- **Underwater:** there is no water system yet. The ability only reads live velocity and the player's
  own jump and apex values, so a future water movement profile applies to it automatically.

Animations
----------
Add these to the player's `SpriteFrames` (`Scenes/Player/player.tscn`). A missing one falls back to
`idle` and warns once.

| Animation | Loop | Notes |
|---|---|---|
| `ledge_hang` | on | Required. 1-2 frames. Hands on the ledge. |
| `ledge_climb` | off | Required. About 4-6 frames at about 10 fps. In-place poses; the code moves the body. |
| `ledge_grab` | off | Optional. Plays first, for its own length, as soon as the ledge is caught. Without `ledge_hang`, its last frame is held for the whole hang. |

Left and right use `flip_h`. Letting go reuses `fall` and the ledge jump reuses `jump`. Use a 32x32
frame like `spin_jump` and `slide`.

Tuning (exports on the ability node)
------------------------------------
`reach_above`, `reach_below`, `min_fall_speed`, `min_feet_clearance`, `wall_reach`, `wall_gap`,
`hang_hand_offset`, `snap_duration`, `climb_duration`, `climb_rise_share`, `regrab_cooldown`,
`debug_enabled` (prints grab, climb and release).

Level design starting points (validate in the test room)
--------------------------------------------------------
- Platforms at least 16 px thick and 16 px wide, with at least 32 px clear above the ledge.
- Plain jump reach is about 66 px, spin jump about 78 px. A ledge 5 tiles (80 px) above the takeoff
  floor needs Power Grip. Ledges of 2 tiles or less are never grabbed (see `min_feet_clearance`);
  3 tiles and up are.
- Dash + Power Grip: a gap of 5-6 tiles at the same height is comfortable; the theoretical maximum is
  about 7.5 tiles.
- Do not put a hang spot inside a `SavePoint` area (`up` is its interact key too).

Testing
-------
`Scenes/Levels/test_power_grip.tscn` has the player with dash and Power Grip unlocked, two 5-tile
ledges (left and right), a tall wall, a shelf with only 28 px of headroom, a shelf with
`ledge_grabbable` off and a 2-tile step on the far right that must never grab. There are no
automated tests in the project.

Files
-----
- `Scripts/Player/ledge_grab_ability.gd` (`class_name LedgeGrabAbility`) - detection, hang, climb, release.
- `Scripts/Player/player_rundas.gd` - unlock flag and save keys, guards, `on_ledge_grabbed`,
  `start_ledge_jump`, `cancel_dash`, `can_start_ledge_grab`, `_start_jump`.
- `Scripts/Pickups/power_grip_powerup.gd`, `Scenes/Pickups/power_grip_powerup.tscn`.
- `Scripts/Environment/{room_gate,missile_gate,breakable_tile,rising_gate,rising_platform}.gd` - the
  `ledge_grabbable` export.
- `Scenes/Levels/test_power_grip.tscn`.
