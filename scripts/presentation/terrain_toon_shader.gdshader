shader_type spatial;
render_mode unshaded, shadows_disabled;

// ANT WAR — Terrain Cel/Toon Shader
// Layered texture splatting with toon lighting

uniform sampler2D texture_soil : hint_albedo;
uniform sampler2D texture_leaf_litter : hint_albedo;
uniform sampler2D texture_moss : hint_albedo;
uniform sampler2D texture_rock : hint_albedo;
uniform sampler2D texture_blend : hint_white;  // RGBA = soil/leaf/moss/rock weights

uniform vec4 soil_color : source_color = vec4(0.25, 0.18, 0.12, 1.0);
uniform vec4 leaf_color : source_color = vec4(0.35, 0.25, 0.12, 1.0);
uniform vec4 moss_color : source_color = vec4(0.20, 0.35, 0.15, 1.0);
uniform vec4 rock_color : source_color = vec4(0.35, 0.35, 0.32, 1.0);

// Lighting
uniform int light_bands = 4;
uniform vec4 shadow_tint : source_color = vec4(0.15, 0.12, 0.10, 1.0);
uniform vec4 highlight_tint : source_color = vec4(1.1, 1.05, 0.95, 1.0);

varying vec3 v_normal;
varying vec3 v_view_dir;
varying vec3 v_light_dir;
varying vec2 v_uv;

void vertex() {
    v_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
    v_view_dir = normalize(CAMERA_MATRIX[3].xyz - VERTEX.xyz);
    v_light_dir = normalize(LIGHT_DIRECTION);
    v_uv = UV;
}

void fragment() {
    // Texture splatting
    vec4 blend = texture(texture_blend, v_uv);
    vec3 albedo = vec3(0.0);
    
    albedo += texture(texture_soil, v_uv * 50.0).rgb * blend.r;
    albedo += texture(texture_leaf_litter, v_uv * 30.0).rgb * blend.g;
    albedo += texture(texture_moss, v_uv * 40.0).rgb * blend.b;
    albedo += texture(texture_rock, v_uv * 60.0).rgb * blend.a;
    
    // Fallback to uniform colors if textures missing
    if (texture_soil == 0) {
        albedo = soil_color.rgb * blend.r + leaf_color.rgb * blend.g + moss_color.rgb * blend.b + rock_color.rgb * blend.a;
    }
    
    // Toon lighting
    float NdotL = max(dot(v_normal, v_light_dir), 0.0);
    float banded = NdotL;
    if (light_bands > 1) {
        banded = floor(NdotL * float(light_bands) + 0.02) / float(light_bands - 1);
    }
    
    // 3-tone shading
    vec3 lit = mix(albedo * shadow_tint.rgb, albedo, banded);
    lit = mix(lit, albedo * highlight_tint.rgb, smoothstep(0.7, 0.85, banded));
    
    // Ambient occlusion simulation (darken crevices)
    float ao = 1.0 - smoothstep(-0.1, 0.3, v_normal.y);
    lit *= mix(1.0, 0.7, ao * 0.3);
    
    ALBEDO = lit;
    ALPHA = 1.0;
}