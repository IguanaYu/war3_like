shader_type canvas_item;
render_mode unshaded;

uniform sampler2D meadow : source_color, repeat_enable, filter_linear;
uniform sampler2D light_grass : source_color, repeat_enable, filter_linear;
uniform sampler2D forest : source_color, repeat_enable, filter_linear;
uniform sampler2D worn_grass : source_color, repeat_enable, filter_linear;
uniform sampler2D earth : source_color, repeat_enable, filter_linear;
uniform sampler2D slate : source_color, repeat_enable, filter_linear;
uniform vec2 tile_count;

void fragment() {
	vec4 layers = texture(TEXTURE, UV);
	vec2 tile_uv = UV * tile_count;
	vec3 ground = texture(meadow, tile_uv).rgb;
	float vegetation = 2.0 * layers.r - 1.0;
	if (vegetation > 0.006) {
		ground = mix(ground, texture(light_grass, tile_uv).rgb, vegetation);
	} else if (vegetation < -0.006) {
		ground = mix(ground, texture(forest, tile_uv).rgb, -vegetation);
	}
	if (layers.g > 0.006) {
		ground = mix(ground, texture(worn_grass, tile_uv).rgb, layers.g);
	}
	if (layers.b > 0.006) {
		ground = mix(ground, texture(earth, tile_uv).rgb, layers.b);
	}
	if (layers.a > 0.006) {
		float rock = layers.a * (1.0 - 0.75 * max(layers.g, layers.b));
		ground = mix(ground, texture(slate, tile_uv).rgb, rock);
	}
	COLOR = vec4(ground, 1.0);
}

