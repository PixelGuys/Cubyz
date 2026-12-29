#version 460

layout(location = 0) in vec2 vertex_pos;

layout(location = 0) flat out vec4 color;

layout(push_constant, std430) uniform _ {
	vec2 start;
	vec2 direction;
	vec2 screen;
	int lineColor;
};

void main() {
	vec2 position_percentage = (start + vertex_pos*direction)/screen;

	vec2 position = position_percentage*2 + vec2(-1, -1);

	gl_Position = vec4(position, 0, 1);

	color = vec4((lineColor & 0xff0000)>>16, (lineColor & 0xff00)>>8, lineColor & 0xff, (lineColor>>24) & 255)/255.0;
}
