shader_type canvas_item;
// World-space falling petals. Use on a ColorRect placed in a room: petals only
// exist inside the rect and scroll with the level (not glued to the screen).
//
// The world is split into 48x48 blocks (3x3 tiles of 16px). A block may hold one
// petal (chance = density). Each column of blocks falls at its own speed, and
// each petal sways sideways with its own random phase.

uniform sampler2D petal_sheet : filter_nearest, repeat_disable;

// Sheet layout: 2x2 grid of 16x16 frames (32x32 png), read left-to-right, top-to-bottom.
uniform vec2 frame_grid = vec2(2.0, 2.0);
uniform int frame_count : hint_range(1, 4) = 4;
uniform float tile_size = 16.0;

// Chance (0-1) that a block contains a petal.
uniform float density : hint_range(0.0, 1.0) = 0.6;
// Base fall speed in game pixels per second.
uniform float fall_speed : hint_range(0.0, 60.0) = 12.0;
// Per-column speed variation: 0 = all columns equal, 0.5 = +-50% around fall_speed.
uniform float column_speed_variation : hint_range(0.0, 0.9) = 0.4;
// Animation frames per second.
uniform float animation_fps : hint_range(0.1, 12.0) = 1.0;
// Random resting x offset of each petal inside its block, in pixels (0 = centred).
uniform float scatter : hint_range(0.0, 16.0) = 8.0;
// Sideways sway in game pixels and speed. scatter + sway is clamped to the block.
uniform float sway_amount : hint_range(0.0, 16.0) = 6.0;
uniform float sway_speed : hint_range(0.0, 4.0) = 0.6;
uniform float opacity : hint_range(0.0, 1.0) = 1.0;

varying vec2 world_pos;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 0.0, 1.0)).xy;
}

void fragment() {
	vec2 px = floor(world_pos);
	float block = tile_size * 3.0;

	// Per-column fall speed.
	float col_id = floor(px.x / block);
	float speed = fall_speed * (1.0 + (hash(vec2(col_id, 3.0)) - 0.5) * 2.0 * column_speed_variation);

	// Scroll downward (pixel-snapped to stay crisp).
	vec2 q = vec2(px.x, px.y - floor(TIME * speed));
	vec2 cell = floor(q / block);
	vec2 local = q - cell * block;

	vec4 col = vec4(0.0);
	if (hash(cell + 31.0) < density) {
		float r1 = hash(cell);
		float r2 = hash(cell + 17.0);
		float r3 = hash(cell + 53.0);

		float sway = sin(TIME * sway_speed + r1 * 6.2831) * sway_amount;
		float dx = floor(clamp((r3 - 0.5) * 2.0 * scatter + sway, -tile_size, tile_size));

		vec2 sprite = local - vec2(tile_size + dx, tile_size);
		if (sprite.x >= 0.0 && sprite.y >= 0.0 && sprite.x < tile_size && sprite.y < tile_size) {
			int frame = int(floor(TIME * animation_fps + r2 * float(frame_count))) % frame_count;
			vec2 fxy = vec2(float(frame % int(frame_grid.x)), float(frame / int(frame_grid.x)));
			vec2 sheet_px = fxy * tile_size + floor(sprite) + 0.5;
			col = texture(petal_sheet, sheet_px / vec2(textureSize(petal_sheet, 0)));
			col.a *= opacity;
		}
	}
	COLOR = col;
}
