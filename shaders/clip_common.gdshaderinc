// The two clips every part shader shares (section_clip, edge_lines, highlight_clip), so a part, its edge overlay and its hover / selection
// overlays are always cut the same way.
//   1. The SECTION plane (section_tool.gd): a world-space half-space, applied to everything in the world while the tool is on (not to what is on the design table).
//   2. The SKETCH WINDOW box (sketch_clip.gd): while a sketch is open, a box in the sketch plane (the window's rectangle, a depth either side
//      of the plane), so zooming a sketch right in does not fill the room with the part. It applies only to materials that ask for it with
//      the per-material `window_clip` switch (the design table's copy of the part, its edge lines and its overlays), never to the arena's parts.
//      A part larger than the table is cut off at the box over the slab the same way (table_sight.gd). `cut_glow` then lights what is near the box's walls,
//      so that a cut does not look like the part's end.
//   3. ROOM boxes (scripts/room/room_registry.gd, docs/assembly-rooms-scope.md): finite oriented boxes that each hold their own assembly. A material says
//      which room it belongs to with the per-instance `room_slot` (set on the MeshInstance3D, scripts/room/room_clip.gd): a slot >= 0 means "I live in that room: show me only inside its box", -1 means "I am
//      the world: hide me inside every room's box", and the default -2 means "ignore rooms" (the design table's copy, overlays that have not been told).
//      The boxes arrive as one small float texture (`room_clip_tex`, one row per room) so the number of rooms is not baked into the shader;
//      `room_clip_count` is the number of rows in use (0: rooms off, and the test below costs one comparison).
// All world space, metres. Call clipped(world_pos) from fragment() with the position made in vertex() (see section_clip.gdshader).

global uniform vec3 section_plane_origin;
global uniform vec3 section_plane_normal;
global uniform bool section_enabled;

global uniform bool window_clip_enabled;
global uniform vec3 window_clip_origin; // the box's middle
global uniform vec3 window_clip_u; // its axes (unit): across the window,
global uniform vec3 window_clip_v; // up the window,
global uniform vec3 window_clip_n; // and off the sketch plane
global uniform vec3 window_clip_half; // half the box along u, v, n
global uniform float window_clip_soft; // metres before the box's walls over which a cut lights up; 0: not at all

global uniform int room_clip_count;
global uniform sampler2D room_clip_tex; // RGBA float, 4 texels per room (row = slot): three rows of the world -> room-local 3x4 matrix (xyz = basis row, w = translation), then the half extents (xyz); a negative half extent = no room in this slot

uniform bool window_clip = false;
instance uniform int room_slot = -2; // see above: >= 0 a room's content, -1 the world, -2 ignore rooms. PER INSTANCE (set_instance_shader_parameter), so a part's faces, its edge lines and its overlays all carry it without each needing their own material

const int ROOM_CLIP_MAX = 16; // rows the texture holds (room_registry.gd's HARD_MAX)

bool room_contains(int slot, vec3 world_pos) {
	vec4 r0 = texelFetch(room_clip_tex, ivec2(0, slot), 0);
	vec4 r1 = texelFetch(room_clip_tex, ivec2(1, slot), 0);
	vec4 r2 = texelFetch(room_clip_tex, ivec2(2, slot), 0);
	vec3 h = texelFetch(room_clip_tex, ivec2(3, slot), 0).xyz;
	vec3 l = vec3(dot(r0.xyz, world_pos) + r0.w, dot(r1.xyz, world_pos) + r1.w, dot(r2.xyz, world_pos) + r2.w);
	return h.x >= 0.0 && abs(l.x) <= h.x && abs(l.y) <= h.y && abs(l.z) <= h.z;
}

vec3 off_window(vec3 world_pos) { // how far inside the box's walls, along u, v and n; less than 0 is outside
	vec3 d = world_pos - window_clip_origin;
	return window_clip_half - abs(vec3(dot(d, window_clip_u), dot(d, window_clip_v), dot(d, window_clip_n)));
}

bool window_clipped(vec3 world_pos) {
	return window_clip && window_clip_enabled && any(lessThan(off_window(world_pos), vec3(0.0)));
}

const vec3 CUT_COLOUR = vec3(0.08, 0.55, 0.85);

float cut_glow(vec3 world_pos) { // 0, up to 1 where something is cut off
	if (!window_clip || !window_clip_enabled || window_clip_soft <= 0.0) {
		return 0.0;
	}
	vec3 off = off_window(world_pos);
	float x = clamp(1.0 - min(off.x, min(off.y, off.z)) / window_clip_soft, 0.0, 1.0);
	return x * x;
}

bool clipped(vec3 world_pos) {
	if (section_enabled && !window_clip && dot(world_pos - section_plane_origin, section_plane_normal) < 0.0) {
		return true;
	}
	if (window_clipped(world_pos)) {
		return true;
	}
	if (room_clip_count > 0 && room_slot > -2) {
		if (room_slot >= 0) {
			if (!room_contains(room_slot, world_pos)) {
				return true; // a room's own content is cut off at its walls
			}
		} else {
			for (int i = 0; i < ROOM_CLIP_MAX; i++) {
				if (i >= room_clip_count) {
					break;
				}
				if (room_contains(i, world_pos)) {
					return true; // the world does not show through a room
				}
			}
		}
	}
	return false;
}
