#version 460

#include "frame_uniforms.glsl"

layout(location = 0) out vec3 mvVertexPos;
layout(location = 1) out vec3 direction;
layout(location = 2) out vec3 light;
layout(location = 3) out vec2 uv;
layout(location = 4) flat out vec3 normal;

layout(push_constant, std430) uniform _ {
	vec3 ambientLight;
	uvec4 lightData;
	ivec3 chunkPos;
	ivec3 blockPos;
	int quadIndex;
	float contrast;
};

#include "quad_info.glsl"

void main() {
	int vertexID = gl_VertexIndex & 3;
	uint fullLight = lightData[vertexID];
	vec3 sunLight = vec3(
		fullLight >> 25 & 31u,
		fullLight >> 20 & 31u,
		fullLight >> 15 & 31u
	);
	vec3 blockLight = vec3(
		fullLight >> 10 & 31u,
		fullLight >> 5 & 31u,
		fullLight >> 0 & 31u
	);
	light = max(sunLight*ambientLight, blockLight)/31;

	vec3 position = vec3(blockPos);

	normal = quads[quadIndex].normal;

	position += vec3(quads[quadIndex].corners[vertexID][0], quads[quadIndex].corners[vertexID][1], quads[quadIndex].corners[vertexID][2]);
	position += vec3(chunkPos - playerPositionInteger);
	position -= playerPositionFraction;

	direction = position;

	vec4 mvPos = viewMatrix*vec4(position, 1);
	gl_Position = projectionMatrix*mvPos;
	mvVertexPos = mvPos.xyz;
	vec2 maxUv = quads[quadIndex].cornerUV[0];
	for(int i = 1; i < 4; i++) {
		maxUv = max(maxUv, quads[quadIndex].cornerUV[i]);
	}
	uv.x = (quads[quadIndex].cornerUV[vertexID].x == maxUv.x) ? 1 : 0;
	uv.y = (quads[quadIndex].cornerUV[vertexID].y == maxUv.y) ? 0 : 1;
}
