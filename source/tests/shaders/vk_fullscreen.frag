#version 450
// A deterministic checkerboard: 32-pixel cells, blue and orange.
layout(location = 0) out vec4 oColor;

void main()
{
    ivec2 cell = ivec2(floor(gl_FragCoord.xy / 32.0));
    bool odd = (((cell.x + cell.y) & 1) != 0);
    oColor = odd ? vec4(1.0, 0.25, 0.0, 1.0) : vec4(0.0, 0.5, 1.0, 1.0);
}
