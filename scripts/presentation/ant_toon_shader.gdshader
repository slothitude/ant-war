shader_type spatial;
render_mode unshaded, shadows_disabled;

// ANT WAR — Cel/Toon Shader for Ants
// Clean, readable, performant. Works at all LODs.

uniform sampler2D ramp_texture : hint_black, hint_white;
uniform vec4 base_color : source_color = vec4(0.4, 0.2, 0.1, 1.0);
uniform vec4 highlight_color : source_color = vec4(0.65, 0.3, 0.15, 1.0);
uniform vec4 shadow_color : source_color = vec4(0.15, 0.08, 0.05, 1.0);
uniform vec4 outline_color : source_color = vec4(0.05, 0.03, 0.02, 1.0);

// Outline
uniform bool enable_outline = true;
uniform float outline_width = 0.03;
uniform float outline_threshold = 0.5;

// Lighting bands (toon steps)
uniform int light_bands = 4;
uniform float light_smooth = 0.02;  // 0 = hard steps, >0 = slight AA

// Specular (stylized glint)
uniform bool enable_specular = true;
uniform float specular_power = 64.0;
uniform float specular_intensity = 0.3;
uniform vec4 specular_color : source_color = vec4(1.0, 0.9, 0.7, 1.0);

// Rim light (edge highlight)
uniform bool enable_rim = true;
uniform float rim_power = 3.0;
uniform float rim_intensity = 0.4;
uniform vec4 rim_color : source_color = vec4(0.8, 0.5, 0.3, 1.0);

// Vertex displacement for outline (back-face extrusion)
varying vec3 v_normal;
varying vec3 v_view_dir;
varying vec3 v_light_dir;

void vertex() {
    v_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
    v_view_dir = normalize(CAMERA_MATRIX[3].xyz - VERTEX.xyz);
    v_light_dir = normalize(LIGHT_DIRECTION);
    
    // Outline via back-face extrusion
    if (enable_outline) {
        float facing = dot(v_normal, v_view_dir);
        if (facing < outline_threshold) {
            VERTEX.xyz += v_normal * outline_width * (1.0 - facing);
        }
    }
}

void fragment() {
    // Base lighting (N·L)
    float NdotL = max(dot(v_normal, v_light_dir), 0.0);
    
    // Toon banding
    float banded = NdotL;
    if (light_bands > 1) {
        banded = floor(NdotL * float(light_bands) + light_smooth) / float(light_bands - 1);
    }
    
    // Ramp lookup (if texture provided) else computed
    vec3 diffuse;
    if (ramp_texture != 0) {
        diffuse = texture(ramp_texture, vec2(banded, 0.5)).rgb;
    } else {
        // Computed 3-tone: shadow / base / highlight
        diffuse = mix(shadow_color.rgb, base_color.rgb, banded);
        diffuse = mix(diffuse, highlight_color.rgb, smoothstep(0.7, 0.85, banded));
    }
    
    // Specular glint (Blinn-Phong, toon-banded)
    vec3 spec = vec3(0.0);
    if (enable_specular && NdotL > 0.0) {
        vec3 half_vec = normalize(v_light_dir + v_view_dir);
        float NdotH = max(dot(v_normal, half_vec), 0.0);
        float spec_band = pow(NdotH, specular_power);
        if (light_bands > 1) {
            spec_band = floor(spec_band * float(light_bands)) / float(light_bands - 1);
        }
        spec = specular_color.rgb * spec_band * specular_intensity;
    }
    
    // Rim light (fresnel-like edge glow)
    vec3 rim = vec3(0.0);
    if (enable_rim) {
        float facing = dot(v_normal, v_view_dir);
        float rim_factor = pow(1.0 - abs(facing), rim_power);
        rim = rim_color.rgb * rim_factor * rim_intensity;
    }
    
    // Combine
    vec3 final_color = diffuse + spec + rim;
    
    // Outline color on back faces
    if (enable_outline) {
        float facing = dot(v_normal, v_view_dir);
        if (facing < 0.0) {
            final_color = outline_color.rgb;
            ALPHA = outline_color.a;
        }
    }
    
    ALBEDO = final_color;
    ALPHA = 1.0;
    
    // Disable lighting (we do it manually)
    // render_mode unshaded handles this
}