extends Pickup

class_name PowerGripPowerup

## Unlocks Power Grip: the player automatically catches the edges of platforms while jumping or falling,
## can hang from them and climb up (W), drop (S) or jump away (Space). Until collected, ledges are
## ignored. A progression item; set save_id so it stays collected after saving.

func _try_collect(body: Node) -> bool:
	if not body.has_method("collect_power_grip"):
		return false
	body.collect_power_grip()
	_play_pickup_sound()
	_notify("POWER GRIP ACQUIRED", "Grab ledges automatically. W climbs, S drops, Space jumps away.")
	return true
