shader_type spatial;

render_mode cull_disabled, unshaded;

uniform vec2 steps = vec2(10.0,10.0);
uniform vec2 size= vec2(0.002, 0.002);
uniform vec2 offset = vec2(0.001, 0.001);
// A dark well, like the fields and tiles elsewhere (Panel3D.WELL_COLOR), with faint grid lines
uniform vec4 well_color : source_color = vec4(0.07, 0.075, 0.09, 0.96);
uniform vec4 line_color : source_color = vec4(1.0, 1.0, 1.0, 0.1);

void vertex() {
	// Called for every vertex the material is visible on.
}

void fragment() {
	vec2 parts = 1.0 / steps;
	
	float y_mod = mod(UV.y + offset.y, parts.y);
	float x_mod = mod(UV.x + offset.x, parts.x);
	
	if (x_mod < size.x / 2.0 || x_mod > parts.x - size.x / 2.0 || y_mod < size.y || y_mod > parts.y - size.y / 2.0) {
		
		vec3 line = mix(well_color.rgb, line_color.rgb, line_color.a);
		ALBEDO = line;
		ALPHA = well_color.a;
	} else {
		ALBEDO = well_color.rgb;
		ALPHA = well_color.a;
	}
	
}

//void light() {
	// Called for every pixel for every light affecting the material.
	// Uncomment to replace the default light processing function with this one.
//}
