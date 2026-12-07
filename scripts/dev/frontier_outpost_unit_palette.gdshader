shader_type canvas_item;

void fragment() {
	vec4 sprite = COLOR;
	float blue_cloth = smoothstep(0.14, 0.40, sprite.b - max(sprite.r, sprite.g));
	float shade = max(sprite.b, sprite.g);
	vec3 teal = mix(vec3(0.036, 0.095, 0.083), vec3(0.29, 0.58, 0.50), shade);
	COLOR = vec4(mix(sprite.rgb, teal, blue_cloth), sprite.a);
}
