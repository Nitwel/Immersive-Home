// The ring around a device card's orb, drawn on a quad: a solid ring, a dashed one
// (unavailable), or a faint track with an arc filled clockwise from the top (progress).
shader_type spatial;
render_mode unshaded, blend_mix, cull_disabled, depth_draw_never;

uniform vec4 ring_color : source_color = vec4(1.0);
uniform vec4 track_color : source_color = vec4(1.0, 1.0, 1.0, 0.18);
// Inner and outer edge, as a fraction of the quad's half width.
uniform float inner = 0.82;
uniform float outer = 0.94;
// 0 for a solid ring, else how many dashes go round.
uniform float dashes = 0.0;
// Part of the ring filled from the top, clockwise; below 0 the whole ring is filled.
uniform float progress = -1.0;

void fragment() {
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	float aa = fwidth(r);
	float band = smoothstep(inner - aa, inner + aa, r) * (1.0 - smoothstep(outer - aa, outer + aa, r));
	if (band <= 0.0) {
		discard;
	}

	// 0 at the top, growing clockwise as the user sees it
	float turn = fract(atan(p.x, -p.y) / 6.2831853);
	vec4 color = ring_color;
	if (dashes > 0.0) {
		float dash = fract(turn * dashes);
		color.a *= step(dash, 0.55);
	}
	if (progress >= 0.0 && turn > progress) {
		color = track_color;
	}

	ALBEDO = color.rgb;
	ALPHA = color.a * band;
}
