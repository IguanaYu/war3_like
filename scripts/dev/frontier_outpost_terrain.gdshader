shader_type canvas_item;
render_mode unshaded;

uniform sampler2D grass : source_color, repeat_enable, filter_linear;
uniform sampler2D forest : source_color, repeat_enable, filter_linear;
uniform sampler2D earth : source_color, repeat_enable, filter_linear;
uniform sampler2D slate : source_color, repeat_enable, filter_linear;
uniform vec2 map_size;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

float noise(vec2 p) {
	vec2 cell = floor(p);
	vec2 mix_factor = smoothstep(0.0, 1.0, fract(p));
	float north = mix(hash(cell), hash(cell + vec2(1, 0)), mix_factor.x);
	float south = mix(hash(cell + vec2(0, 1)), hash(cell + vec2(1, 1)), mix_factor.x);
	return mix(north, south, mix_factor.y);
}

void fragment() {
	vec2 p = UV * map_size;
	vec2 tile = p / 164.0;
	float patches = noise(p / 137.0);
	float edge = 15.0 * noise(p / 26.0) + 60.0 * patches - 37.5;

	float frontier = p.y - 663.0 - (p.x - 1280.0) * 0.34 + edge;
	float outer = 1.0 - smoothstep(-162.0, 92.0, frontier);
	vec3 meadow = texture(grass, tile).rgb * vec3(0.88, 0.93, 0.82);
	vec3 woods = texture(forest, tile).rgb * vec3(0.73, 0.90, 0.92);
	vec3 ground = mix(meadow, woods, outer);
	ground *= 0.87 + 0.24 * patches;

	float bend = p.y - 663.0;
	float route_x = 1280.0 - bend * 0.69 + 28.0 * sin(bend / 100.0);
	float route_dist = abs(p.x - route_x) * 0.81 + edge * 0.27;
	float road = 1.0 - smoothstep(40.0 - 9.0 * outer, 75.0 - 15.0 * outer, route_dist);
	vec2 yard_p = (p - vec2(1246.0, 810.0)) / vec2(362.0, 172.0);
	float yard = 1.0 - smoothstep(0.65, 1.08, length(yard_p) + edge / 112.0);
	vec3 soil = texture(earth, tile).rgb;
	vec3 gravel = texture(slate, tile * 1.17).rgb;
	vec3 paving = mix(soil * vec3(1.10, 1.04, 0.92), gravel * vec3(1.04, 0.99, 0.91), 0.22 + 0.28 * patches);
	vec3 track = mix(soil, gravel * vec3(0.78, 0.91, 0.92), outer * 0.52);
	ground = mix(ground, track, road * 0.94);
	ground = mix(ground, paving, yard * 0.87);

	vec2 gate_light = (p - vec2(1278.0, 710.0)) / vec2(98.0, 78.0);
	vec2 tower_light = (p - vec2(1509.0, 802.0)) / vec2(96.0, 74.0);
	float light = exp(-dot(gate_light, gate_light) * 2.0) + 0.50 * exp(-dot(tower_light, tower_light) * 2.0);
	ground += light * vec3(0.095, 0.043, 0.005);
	COLOR = vec4(ground, 1.0);
}
