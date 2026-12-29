#version 460

layout(push_constant, std430) uniform _ {
	vec2 start;
	vec2 dimension;
	vec2 screen;
	int points;
	int offset;
	vec3 lineColor;
};

layout(std430, binding = 5) buffer _data
{
	float data[];
};


void main() {
	float x = gl_VertexIndex;
	float y = -data[(gl_VertexIndex + offset)%points];
	vec2 position_percentage = (start + dimension*vec2(x/points, y))/screen;

	vec2 position = position_percentage*2 + vec2(-1, -1);

	gl_Position = vec4(position, 0, 1);
}
