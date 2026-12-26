shader_type spatial;
render_mode unshaded, cull_disabled, skip_vertex_transform, shadows_disabled;
// The lines of a part's sketches in the world (scripts/world_sketches.gd): flat strips that face the eye, from the mesh design_table/sketch3d/strokes.gd makes
// (CUSTOM0: a line's direction; UV.x: across, -1 to 1). Cut like the part they belong to: the section plane, the room walls.

uniform vec4 line_colour : source_color = vec4(0.3, 0.6, 0.8, 1.0);
uniform float width = 0.0011; // metres
uniform float per_metre = 0.0011; // but never thinner than this for each metre away: a line far off must not fall between two pixels
uniform float lit_wider = 1.7;
uniform float bias_metres = 0.0015; // towards the eye, so that a line on a face is not eaten by it

#include "res://shaders/clip_common.gdshaderinc"

instance uniform vec4 light : source_color = vec4(0.0); // what the whole part is lit with (its grip, its laser, its selection), or nothing

varying vec3 world_pos;

void vertex() {
	vec3 at = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_pos = at;
	vec3 to_eye = CAMERA_POSITION_WORLD - at;
	float away = max(length(to_eye), 1e-4);
	to_eye /= away;
	vec3 side = cross(normalize(mat3(MODEL_MATRIX) * CUSTOM0.xyz), to_eye);
	float half_width = 0.5 * max(width, per_metre * away) * (light.a > 0.0 ? lit_wider : 1.0);
	at += side / max(length(side), 1e-4) * UV.x * half_width + to_eye * bias_metres;
	VERTEX = (VIEW_MATRIX * vec4(at, 1.0)).xyz;
}

void fragment() {
	if (clipped(world_pos)) {
		discard;
	}
	ALBEDO = light.a > 0.0 ? light.rgb : line_colour.rgb;
}
