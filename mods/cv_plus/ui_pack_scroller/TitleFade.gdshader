shader_type canvas_item;

// Left edge, right edge and unwrapped text width in label coordinates.
uniform vec3 visible_range;
varying float label_x;

void vertex() {
	label_x = VERTEX.x;
}

void fragment() {
	float left = visible_range.x;
	float right = visible_range.y;
	float fade_in = smoothstep(0.0, 14.0, label_x - left);
	float fade_out = smoothstep(0.0, 14.0, right - label_x);
	COLOR.a *= mix(1.0, fade_in, smoothstep(0.0, 10.0, left));
	COLOR.a *= mix(1.0, fade_out, smoothstep(0.0, 10.0, visible_range.z - right));
}
