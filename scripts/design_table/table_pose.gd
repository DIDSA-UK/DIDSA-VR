extends RefCounted
## The numbers behind handling the part that is on the design table: moving it, turning and
## scaling it with two hands, spinning it with the stick, pushing it nearer or farther, and
## deciding whether letting go keeps it on the table. Pure functions over vectors and bases,
## no scene tree, so tests can pin them. Everything is in the CONSOLE's own frame (origin the
## middle of the slab, +X right, +Y up out of the slab, +Z towards you), so moving or turning the
## console itself never changes a thing here, and none of it touches the arena.

## How large the part may be shown: only there to keep the numbers sound, so they are sizes in the WORLD and not multiples of the fitted size.
const LARGEST := 0.25 ## metres for one mm of the part. On a part of 10 m its middle is then more than a km away, and single precision makes its end shake by up to 0.8 mm (measured in tests/table_sight_logic.gd)
const SMALLEST_WHOLE := 0.03 ## metres: the whole part is never smaller than this...
const SMALLEST_SKETCHING := 3e-5 ## ...except while there is a sketch to draw, which may be much larger than the part so far: metres for one mm, 20 m over a slab of 0.6 m
const SPREAD_GAIN := 1.0 ## hands twice as far apart = twice the size (the arena's own two-hand scale uses 3: far too twitchy for a part you're sketching on)


static func scale_limits(fitted: float, whole_mm: float, sketching: bool) -> Vector2:
	## The least and the most the part may be scaled to, as multiples of the fitted size (`fitted`: metres for one mm). `whole_mm`: how large all of it is.
	## The fitted size itself is always allowed.
	var least := SMALLEST_WHOLE / maxf(whole_mm, 1e-6)
	if sketching:
		least = minf(least, SMALLEST_SKETCHING)
	fitted = maxf(fitted, 1e-9)
	return Vector2(minf(least / fitted, 1.0), maxf(LARGEST / fitted, 1.0))


static func centre_about(at: Vector3, offset: Vector3, rotation: Basis, scale: float) -> Vector3:
	## Where the part's middle goes so that the spot `offset` from it (in the pivot's own frame, at scale 1) is at `at`.
	return at - rotation * offset * scale


static func offset_of(at: Vector3, centre: Vector3, rotation: Basis, scale: float) -> Vector3:
	## The other way round: which spot of the part is at `at`.
	return rotation.inverse() * (at - centre) / scale


static func between(from: Dictionary, to: Dictionary, offset: Vector3, t: float) -> Dictionary:
	## A pose ({centre, rotation, scale}) on the way from one to another. The spot `offset` from the middle goes in a straight line, and the size by equal shares, so
	## that what is in view does not swing about when the middle is far away.
	if t >= 1.0:
		return to
	var rotation := Basis((from["rotation"] as Basis).get_rotation_quaternion().slerp((to["rotation"] as Basis).get_rotation_quaternion(), t))
	var scale: float = from["scale"] * pow(to["scale"] / from["scale"], t)
	var at: Vector3 = (from["centre"] + from["rotation"] * offset * from["scale"]).lerp(to["centre"] + to["rotation"] * offset * to["scale"], t)
	return {"centre": centre_about(at, offset, rotation, scale), "rotation": rotation, "scale": scale}


static func swing(from_vec: Vector3, to_vec: Vector3) -> Basis:
	## The turn that carries one hand-to-hand line onto the next: shortest arc, so it never rolls about the line.
	var a := from_vec.normalized()
	var b := to_vec.normalized()
	if a.length() < 0.5 or b.length() < 0.5:
		return Basis.IDENTITY
	var d := a.dot(b)
	if d > 0.99999:
		return Basis.IDENTITY
	if d < -0.9999:
		var axis := a.cross(Vector3.UP)
		if axis.length() < 0.001:
			axis = a.cross(Vector3.RIGHT)
		return Basis(axis.normalized(), PI)
	return Basis(Quaternion(a, b))


static func two_hand(prev_left: Vector3, prev_right: Vector3, left: Vector3, right: Vector3, centre: Vector3, rotation: Basis, scale: float, allow_turn: bool = true, top: float = INF, bottom: float = 0.0) -> Dictionary:
	## One frame of a two-hand grip on the part: it moves with the midpoint between your hands, turns as the line between them
	## swings and grows as they spread, all about the midpoint, as if it were pinned between your fists. Returns the new
	## {centre, rotation, scale}; the scale is clamped, and a spread blocked by the clamp neither moves nor turns it oddly.
	var prev_vec := prev_right - prev_left
	var vec := right - left
	if prev_vec.length() < 0.02 or vec.length() < 0.02:
		return {"centre": centre + ((left + right) - (prev_left + prev_right)) * 0.5, "rotation": rotation, "scale": scale}
	var turn := swing(prev_vec, vec) if allow_turn else Basis.IDENTITY ## a locked part (a sketch is open) only moves and scales
	var wanted := scale * pow(vec.length() / prev_vec.length(), SPREAD_GAIN)
	var new_scale := clampf(wanted, minf(bottom, scale), maxf(top, scale)) # (a size that is out of bounds already, as after a sketch was closed, does not jump back)
	var factor := new_scale / scale
	var prev_mid := (prev_left + prev_right) * 0.5
	var mid := (left + right) * 0.5
	return {
		"centre": mid + (turn * (centre - prev_mid)) * factor,
		"rotation": (turn * rotation).orthonormalized(),
		"scale": new_scale,
	}


static func stick_turn(rotation: Basis, stick: Vector2, delta: float, degrees_per_second: float) -> Basis:
	## The right stick: left/right spins the part about the slab's up axis, up/down tips it away from / towards you about the
	## slab's right axis (the same directions as turning a selected part in the arena).
	var step := deg_to_rad(degrees_per_second) * delta
	var spin := Basis(Vector3.UP, stick.x * step)
	var tip := Basis(Vector3.RIGHT, -stick.y * step)
	return (spin * tip * rotation).orthonormalized()


static func held_in_zone(point: Vector3, from: Vector3, slab_size: Vector2, floor_y: float, ceiling_y: float) -> Vector3:
	## The same for a point that is moved from `from`: when it was outside already it is not pulled in, only not let further out.
	var in_zone := clamp_to_zone(point, slab_size, floor_y, ceiling_y)
	return point.clamp(in_zone.min(from), in_zone.max(from))


static func clamp_to_zone(point: Vector3, slab_size: Vector2, floor_y: float, ceiling_y: float) -> Vector3:
	## Pulls a point back over the slab's footprint and between the two heights (a nudge never walks the part off the table).
	return Vector3(
		clampf(point.x, -slab_size.x * 0.5, slab_size.x * 0.5),
		clampf(point.y, floor_y, ceiling_y),
		clampf(point.z, -slab_size.y * 0.5, slab_size.y * 0.5))


static func nudge(centre: Vector3, hand: Vector3, aim: Vector3, direction: float, speed: float, delta: float, min_distance: float) -> Vector3:
	## A (direction -1) pulls the part towards your hand, B (+1) pushes it away, along the line from your hand through the part
	## (or along where you point when the part is right at your hand). Stops `min_distance` short of the hand when pulling.
	var offset := centre - hand
	var dist := offset.length()
	var dir := offset / dist if dist > 0.02 else aim.normalized()
	var new_dist := dist + direction * speed * delta
	if direction < 0.0:
		if dist <= min_distance:
			return centre
		new_dist = maxf(new_dist, min_distance)
	return hand + dir * new_dist


static func fit_scale(bounds_mm: Vector2, window_m: Vector2, fill: float, fitted: float, top: float, bottom: float = 0.0) -> float:
	## The user_scale (a multiple of the fitted size) at which a sketch `bounds_mm` big fills `fill` (0..1) of a window `window_m` metres across, clamped.
	var need := minf(window_m.x * fill / maxf(bounds_mm.x, 0.001), window_m.y * fill / maxf(bounds_mm.y, 0.001)) # metres per mm
	return clampf(need / maxf(fitted, 0.000001), bottom, top)


static func ray_near_sphere(origin: Vector3, dir: Vector3, centre: Vector3, radius: float) -> bool:
	## True if the laser passes within `radius` of `centre`, in front of the hand: the cheap "am I pointing at the part" test.
	var to_centre := centre - origin
	var along := to_centre.dot(dir.normalized())
	if along < 0.0:
		return false
	var closest := origin + dir.normalized() * along
	return closest.distance_to(centre) <= radius

