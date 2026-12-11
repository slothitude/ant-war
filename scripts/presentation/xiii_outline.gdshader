shader_type spatial;
render_mode unshaded, cull_front, shadows_disabled;

// XIII-style outline: inverted hull — the same geometry drawn from inside
// out, pushed along normals, so only the rim shows. Pure near-black.
uniform float width = 0.05;

void vertex() {
	VERTEX += NORMAL * width;
}

void fragment() {
	ALBEDO = vec3(0.04);
}
