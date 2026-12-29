# PROTOTYPE, throwaway. Checks the generator over many seeds, without a window:
#   godot --headless --path prototype/village -s check.gd -- <first> <last>
extends SceneTree

const Layout := preload("res://layout.gd")


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var first := int(args[0])
	var last := int(args[1])
	var seen := {}
	var failed := 0
	var differs := 0
	var attempts: Array[int] = []
	var why := {}
	var near := []
	var start := Time.get_ticks_msec()
	for s in range(first, last + 1):
		var a := Layout.new()
		if not a.generate(s):
			failed += 1
			print("seed %d FAILED %s" % [s, a.why])
			continue
		var b := Layout.new()
		b.generate(s)
		differs += int(a.fingerprint() != b.fingerprint())
		seen[a.fingerprint()] = true
		attempts.append(a.attempts)
		for k in a.why:
			why[k] = why.get(k, 0) + a.why[k]
		assert(a.places.size() == 10)
		near.append(a.buildings[-1].pos.distance_to(a.square_rect.get_center()))
	attempts.sort()
	near.sort()
	print("seeds %d-%d: %d without a village, %d differ on the second run, %d distinct villages | attempts median %d, worst %d | smithy to square centre median %.0f m, worst %.0f m | %d ms per village | retries %s | first run id %s" % [
		first, last, failed, differs, seen.size(), attempts[attempts.size() / 2], attempts[-1], near[near.size() / 2], near[-1],
		(Time.get_ticks_msec() - start) / ((last - first + 1) * 2), why, str(seen.keys()).md5_text().left(8)])
	quit()
