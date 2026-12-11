@tool
extends Node
class_name ToonRampGenerator

## Generates 1D toon ramp textures for cel shading
## Call once at startup or export as .png for runtime use

static func create_ramp_texture(colors: Array, width: int = 256, height: int = 4) -> ImageTexture:
    var img = Image.create(width, height, false, Image.FORMAT_RGBA8)
    img.lock()
    
    var steps = colors.size() - 1
    for x in range(width):
        var t = float(x) / float(width - 1)
        var idx = int(t * steps)
        idx = clamp(idx, 0, steps - 1)
        var local_t = (t * steps) - idx
        var c = colors[idx].lerp(colors[idx + 1], local_t)
        for y in range(height):
            img.set_pixel(x, y, c)
    
    img.unlock()
    var tex = ImageTexture.create_from_image(img)
    return tex

static func create_ant_ramp(species: int) -> ImageTexture:
    # Species: 0=Fire, 1=Carpenter, 2=Leafcutter, 3=Army
    match species:
        0:  # Fire ant - warm red-brown
            return create_ramp_texture([
                Color(0.15, 0.06, 0.03),  # Deep shadow
                Color(0.30, 0.12, 0.06),  # Shadow
                Color(0.44, 0.19, 0.11),  # Base (0x71301d)
                Color(0.55, 0.25, 0.15),  # Mid-light
                Color(0.65, 0.30, 0.15),  # Highlight (0xA64C27)
                Color(0.80, 0.40, 0.20),  # Specular peak
            ])
        1:  # Carpenter ant - dark brown/black
            return create_ramp_texture([
                Color(0.04, 0.03, 0.02),  # Deep shadow
                Color(0.08, 0.06, 0.04),  # Shadow
                Color(0.15, 0.11, 0.09),  # Base (0x261B17)
                Color(0.22, 0.17, 0.13),  # Mid-light
                Color(0.35, 0.25, 0.20),  # Highlight (0x594033)
                Color(0.50, 0.38, 0.30),  # Specular peak
            ])
        2:  # Leafcutter - reddish brown
            return create_ramp_texture([
                Color(0.08, 0.05, 0.03),  # Deep shadow
                Color(0.18, 0.11, 0.07),  # Shadow
                Color(0.29, 0.19, 0.15),  # Base (0x493027)
                Color(0.38, 0.25, 0.19),  # Mid-light
                Color(0.50, 0.33, 0.23),  # Highlight (0x80533B)
                Color(0.65, 0.45, 0.30),  # Specular peak
            ])
        3:  # Army ant - medium brown
            return create_ramp_texture([
                Color(0.07, 0.04, 0.02),  # Deep shadow
                Color(0.15, 0.09, 0.05),  # Shadow
                Color(0.25, 0.15, 0.10),  # Base
                Color(0.32, 0.20, 0.13),  # Mid-light
                Color(0.40, 0.25, 0.15),  # Highlight
                Color(0.55, 0.35, 0.22),  # Specular peak
            ])
    return create_ant_ramp(0)

static func create_terrain_ramp() -> ImageTexture:
    return create_ramp_texture([
        Color(0.12, 0.09, 0.06),  # Deep shadow
        Color(0.20, 0.15, 0.10),  # Shadow
        Color(0.28, 0.20, 0.13),  # Base
        Color(0.35, 0.26, 0.17),  # Mid-light
        Color(0.42, 0.32, 0.22),  # Highlight
        Color(0.55, 0.42, 0.30),  # Specular peak
    ])

# Example usage at startup:
# func _ready():
#     var fire_ramp = create_ant_ramp(0)
#     var terrain_ramp = create_terrain_ramp()
#     # Assign to shader uniforms