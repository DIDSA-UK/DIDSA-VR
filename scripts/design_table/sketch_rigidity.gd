extends RefCounted
## Which parts of a sketch are fully constrained or free, read from the backend's answer (DIDSA-CAD's solve: `free_point_ids`) and never counted here. The backend nudges every
## free point and re-solves, so the set is exact where a count of constraints is not (a redundant constraint cancels a real freedom in a count). The same rules as the flat app:
##
##   * a point the last solve did not list is FREE (just drawn, a response still in flight, an older backend): nothing is green on doubt;
##   * a point the solve listed and did not name free is pinned (it cannot move);
##   * an entity is fully constrained when the last solve converged and none of its defining points is free (an empty entity is not).
##
## What is NOT here: red. The solver's failed constraints and the contradictory pairs are the session's (`failed_point_ids`, `contradictory_points`). The whole-sketch padlock is the
## session's too (`is_fully_constrained`: converged, exact DOF 0).
##
##   var r := SketchRigidity.from_freedom(known, free, converged)    # `known`, `free`: point id -> true, as the session keeps them
##   r.is_free(p) / r.is_pinned(p) / r.is_fully(p)
##   r.entity_state(point_ids) -> "fully" | "free"

var _known := {}
var _free := {}
var _converged := true


static func from_freedom(known: Dictionary, free: Dictionary, converged: bool) -> RefCounted:
	var r = new()
	r._known = known
	r._free = free
	r._converged = converged
	return r


func is_free(p: String) -> bool:
	return not _known.has(p) or _free.has(p)


func is_pinned(p: String) -> bool:
	return not is_free(p)


func is_fully(p: String) -> bool:
	## Green for one point: the last solve converged and the point cannot move.
	return _converged and is_pinned(p)


func entity_state(point_ids: Array) -> String:
	## "fully" when the last solve converged and none of the entity's defining points is free; else "free". No points: free.
	if point_ids.is_empty() or not _converged:
		return "free"
	for p in point_ids:
		if is_free(str(p)):
			return "free"
	return "fully"
