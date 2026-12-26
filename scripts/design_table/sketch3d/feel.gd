extends RefCounted
## How a 3D sketch on the table feels: every size, distance and reach that was GUESSED and has to be tried on a headset, in one place.
## All in world metres (or degrees, or a share), whatever the part's scale is: the hand and the eyes do not shrink with the part.

# The hand.
const TIP_AHEAD := 0.03 ## the tip that draws is this far in front of the controller's own origin
const TIP_IN := 0.06 ## the tip starts to draw when it is this near the sketch and the part...
const TIP_OUT := 0.12 ## ...and leaves it to the laser when it is this far off. The gap between the two is what stops it going to and fro
const TIP_OUT_RUN := 0.25 ## the same while a line is being drawn from somewhere: a line may well go outwards
const LASER_IN := 0.25 ## the laser draws when it passes this near the sketch and the part...
const LASER_OUT := 0.32 ## ...until it passes this far from them. Beyond that it is free for everything else in the room
const TIP_REACH := 0.012 ## how near the tip must be to a point to catch it. Lines, middles and steps are shares of it (aim.gd)
const LASER_REACH_AT_HAND := 0.004 ## the same for the laser at the hand...
const LASER_REACH_PER_METRE := 0.014 ## ...and this much more for each metre away
const DRAG_START := 0.5 ## in Select, a hand with the trigger down on a point that moved less than this share of the reach only picks it. More, and it drags it
const STILL_MOVE := 0.0004 ## a hand that moved less than this, and turned less than STILL_TURN, has not moved: nothing is worked out again
const STILL_TURN := 0.0008 ## radians

# The right stick.
const FLICK_AT := 0.6 ## pushed this far it steps once...
const FLICK_BACK := 0.3 ## ...and not again until it was let back to here

# Lines and points: the 2D sketch's own widths.
const LINE_WIDTH := 0.00294
const CONSTRUCTION_WIDTH := 0.0014
const PREVIEW_WIDTH := 0.00245
const THIN_WIDTH := 0.0011
const PART_WIDTH := 0.0026 ## an edge of the part that the hand is on, and the borders of a face
const GLOW_WIDTH := 0.0085 ## the light round what is selected, pointed at or to blame
const EDGE := 0.0011 ## the dark edge on each side of a line, so that it reads on a white part and on the dark slab
const POINT_RADIUS := 0.0036
const ORIGIN_RADIUS := 0.0044
const RING_RADIUS := 0.0085 ## round what the next pull goes to
const DASH := 0.012 ## a construction line's or a preview's dash; the gap is as long
const DOT := 0.004
const LIFT := 0.002 ## the light behind a line and the next line before it stand this far off it
const BEHIND := 0.28 ## how strong the sketch shows where the part is in front of it
const RAIL := 0.30 ## how far the lines along X, Y and Z go from where the line starts
const SHEET := 0.56 ## the side of the glass sheet that shows the plane
const SHEET_GRID := 0.016 ## the grid on it is about this fine
const AT_REST_WIDTH := 0.0022 ## a closed sketch on the part

# Text.
const LABEL_PIXEL := 0.00035 ## metres for one pixel of a label, as in the 2D sketch
const SAYS_FONT := 40
const KEEPS_FONT := 32
const SIZE_FONT := 40
const MARK_FONT := 32
const SAYS_ABOVE := 0.055 ## the text at the hand is this far above the tip, so that the hand does not hide it
const LABEL_OFF := 0.011 ## a size or a mark stands this far off its line
const NEXT_LABEL_AT := 0.4 ## how far along the next line its length stands
const MOST_NOTES := 140 ## sizes and marks shown at once: each is a thing to draw. What is selected or to blame always shows
const NOTE_SLACK := 0.004 ## a label is caught this far outside its text
