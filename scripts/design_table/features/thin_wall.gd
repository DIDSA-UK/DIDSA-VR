extends RefCounted
## The wall buttons Extrude and Sweep share. A closed shape's wall is Out / In / Mid; one open line's is Side 1 / Side 2 / Both sides
## (`thickness_direction` outward / inward / symmetric: Side 1 is the left of the line as drawn, the preview shows which is which).

static func buttons(prefix: String, chosen: String, open: bool) -> Array:
	var list: Array = []
	for d in [["outward", "Side 1" if open else "Out"], ["inward", "Side 2" if open else "In"], ["symmetric", "Both sides" if open else "Mid"]]:
		list.append({"id": prefix + d[0], "text": d[1], "toggle": true, "pressed": chosen == d[0]})
	return list
