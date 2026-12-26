shader_type spatial;
render_mode unshaded, blend_mix, cull_back, depth_draw_never;
// The occurrence trees' light-only overlay (scripts/tree/occurrence_tree_cues.gd, Tree D8): a see-through copy of a part's whole mesh, grown a hair along its normals so it
// sits just outside the part, clipped by the same section plane, sketch window and room walls as the part (clip_common.gdshaderinc, as highlight_clip.gdshader is).
uniform vec4 colour : source_color = vec4(1.0);
uniform float grow_m = 0.0015; // metres the copy stands off the surface, whatever the part's scale

#include "res://shaders/clip_common.gdshaderinc"

varying vec3 world_pos;

void vertex() {
	float scale = max(length(MODEL_MATRIX[0].xyz), 0.000001);
	VERTEX += NORMAL * (grow_m / scale);
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (clipped(world_pos)) {
		discard;
	}
	ALBEDO = colour.rgb;
	ALPHA = colour.a * (1.0 - cut_glow(world_pos));
}
