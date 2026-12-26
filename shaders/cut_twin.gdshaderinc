// A StandardMaterial3D that can be cut off at the design table's box (scripts/design_table/sketch_clip.gd writes the render modes and SEE_THROUGH before this, and
// keeps the colours the same as the material it stands in for). The section plane and the rooms leave it alone, as they do the material itself.
uniform vec4 albedo : source_color = vec4(1.0);
uniform vec4 emission : source_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float roughness = 1.0;
uniform float grow = 0.0; // along the normals, in the mesh's own units

#include "res://shaders/clip_common.gdshaderinc"

varying vec3 world_pos;

void vertex() {
	VERTEX += NORMAL * grow;
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	if (window_clipped(world_pos)) {
		discard;
	}
	float glow = cut_glow(world_pos);
	ALBEDO = albedo.rgb;
	ROUGHNESS = roughness;
	EMISSION = emission.rgb;
#ifdef SEE_THROUGH
	ALPHA = albedo.a * (1.0 - glow);
#endif
}
