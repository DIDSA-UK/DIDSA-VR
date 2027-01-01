// Lines, points and rings of a 3D sketch (scripts/design_table/sketch3d/strokes.gd): flat strips and discs that face the eye. VERTEX is in the sketch's mm;
// widths, dashes and edges are world metres, so they do not change when the part is scaled.
//   CUSTOM0: a line's direction and width, or nothing and a radius.   UV: across (-1 to 1) and mm along, or the corner of a disc.   UV2: dash, kind (0 line, 1 disc, 2 ring).

uniform float edge = 0.0011; // the dark edge, on each side of a line and round a point
uniform vec3 edge_colour : source_color = vec3(0.02, 0.05, 0.10);
uniform float fade = 1.0;
uniform float lift = 0.0; // metres towards the eye: which of two things at the same place is in front
uniform float near = 0.0; // beyond this many metres from the eye every width and radius grows with the distance; 0: never

#include "res://shaders/clip_common.gdshaderinc" // (the design table's box only: neither the section plane nor the rooms cut a sketch)

varying vec3 world_pos;
varying vec2 across;   // -1 to 1
varying float along;   // metres
varying flat vec3 what; // dash, kind, the share of the half width that is not edge

void vertex() {
	vec3 at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 to_eye = normalize(CAMERA_POSITION_WORLD - at);
	float mm = length(MODEL_MATRIX[0].xyz);
	float grown = near > 0.0 ? max(distance(CAMERA_POSITION_WORLD, at) / near, 1.0) : 1.0;
	float size = CUSTOM0.w * grown;
	float rim = edge * grown;
	what = vec3(UV2, 1.0);
	if (UV2.y < 0.5) {
		float half_width = 0.5 * size + (COLOR.a > 0.99 ? rim : 0.0);
		vec3 side = cross(mat3(MODEL_MATRIX) * CUSTOM0.xyz / mm, to_eye);
		at += side / max(length(side), 1e-4) * UV.x * half_width;
		across = vec2(UV.x, 0.0);
		along = UV.y * mm;
		what.z = 0.5 * size / half_width;
	} else {
		float radius = size + (COLOR.a > 0.99 && UV2.y < 1.5 ? rim : 0.0);
		at += (INV_VIEW_MATRIX[0].xyz * UV.x + INV_VIEW_MATRIX[1].xyz * UV.y) * radius + to_eye * size; // in front of the lines that end there
		across = UV;
		along = 0.0;
		what.z = size / radius;
	}
	world_pos = at;
	at += to_eye * lift;
	VERTEX = (VIEW_MATRIX * vec4(at, 1.0)).xyz;
}

void fragment() {
	if (window_clipped(world_pos)) {
		discard;
	}
	float r = what.y < 0.5 ? abs(across.x) : length(across);
	if (r > 1.0 || (what.x > 0.0 && fract(along / (2.0 * what.x)) > 0.5) || (what.y > 1.5 && r < 0.76)) {
		discard;
	}
	ALBEDO = r > what.z ? edge_colour : COLOR.rgb;
	ALPHA = COLOR.a * fade * (1.0 - cut_glow(world_pos));
}
