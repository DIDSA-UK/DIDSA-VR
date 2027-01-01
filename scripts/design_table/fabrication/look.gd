extends RefCounted
## How a frame on the table looks and how it is caught: every size, colour and place that was GUESSED and has to be tried on a headset, in one file. World metres,
## whatever the part's scale is, unless it says otherwise.

const MEMBER := Color(0.70, 0.60, 0.38) ## the members of the open frame...
const CHOSEN := Color(0.35, 0.72, 1.00) ## ...and those the panel or the cut list is about
const EDGE := Color(0.10, 0.09, 0.07)
const GROW_MM := 0.25 ## (in the part's mm) the chosen ones stand this far outside the others
const OF_JOINT: Array[Color] = [Color("e09a3c"), Color("6f9bc8"), Color("8db36b"), Color("b583c2"), Color("c7b24e"), Color("72b5ae")] ## the members of one corner, in its pictures

const DOT := 0.0050 ## the radius of a dot at a joint
const DOT_HOVERED := 0.0072
const DOT_BEHIND := 0.9 ## how strong it shows through the members round it
const DOT_REACH := 0.012 ## how near the laser must pass to catch one
const DOT_USUAL := Color(0.93, 0.95, 0.98)
const DOT_MADE := Color(0.45, 0.90, 0.60) ## the user chose how it is made
const DOT_WARNED := Color(1.0, 0.45, 0.30)

const LINE_REACH := 0.012 ## the same for a line; a member is caught anywhere on its section

const PLATE := Vector2(0.135, 0.165) ## what a small model of a corner stands on
const PLATE_GAP := 0.012
const CORNER_SIZE := 0.120 ## the diagonal of the box round a model
static var CORNER_TILT := Basis(Vector3.RIGHT, 0.38) * Basis(Vector3.UP, -0.50)
const WINDOW_HEIGHT := 0.60 ## the middle of the section window, above the slab: over what stands on it
const ROW_HEIGHT := 0.44 ## the middle of the row, above the slab, over its back edge
const PLATE_COLOUR := Color(0.10, 0.12, 0.15, 0.72)
const PLATE_HOVERED := Color(0.20, 0.27, 0.34, 0.85)
const PLATE_CHOSEN := Color(0.12, 0.36, 0.52, 0.88)
const PLATE_REACH := 4.0

# At true size in the world (frame_in_world.gd).
const WORLD_NEAR := 0.6 ## metres: beyond this a dot, and the reach for it, grow with the distance
const WORLD_REACH := 12.0 ## metres: how far off a joint or a member can be pulled on
const WORLD_LINE := 0.012 ## the line through the member that the laser is on
const WORLD_GROW_MM := 1.0 ## (in the part's mm) as GROW_MM
const ROW_AWAY := 0.75 ## the small models of a joint opened there: metres from the eye, level,...
const ROW_NEAREST := 0.45 ## ...or this for a joint that is nearer
const ROW_UNDER_SIGHT := 0.17 ## this far under the line on which the joint is seen (a plate is half as high)
const ROW_LOWEST := 0.45 ## that line is taken to go down at most so far

# The guests of a live session fetch the whole part again at each change they are told of, from the same server.
const GUESTS_REST_MS := 2000 ## they are told when nothing was changed for this long...
const GUESTS_MOST_MS := 15000 ## ...and at least this often while changes go on
