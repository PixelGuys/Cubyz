#version 460

#include "chunk_data.glsl"
#include "frame_uniforms.glsl"

layout(location = 0) out vec3 mvVertexPos;
layout(location = 1) out vec3 direction;
layout(location = 2) out vec3 light;
layout(location = 3) out vec2 uv;
layout(location = 4) flat out vec3 normal;
layout(location = 5) flat out int textureIndex;
layout(location = 6) flat out int isBackFace;
layout(location = 7) flat out float distanceForLodCheck;
layout(location = 8) flat out int opaqueInLod;

struct Fog {
	vec3 color;
	float density;
	float fogLower;
	float fogHigher;
};

#ifdef OPEN_GL

layout(location = 0) uniform vec3 ambientLight;

#ifdef ENTITY
layout(location = 14) uniform mat4 modelMatrix;
#endif

#else
layout(push_constant, std430) uniform _ {
	vec3 ambientLight;
	float contrast;
	Fog fog;
	float reflectionMapSize;
	float lodDistance;
	float zNear;
	float zFar;
};
#endif

struct FaceData {
	int encodedPositionAndLightIndex;
	int textureAndQuad;
};
layout(std430, binding = 3) buffer _faceData
{
	FaceData faceData[];
};

struct QuadInfo {
	vec3 normal;
	float corners[4][3];
	vec2 cornerUV[4];
	uint textureSlot;
	int opaqueInLod;
	int isInternal;
	int _pad2; // This padding exists to sidestep MoltenVK bug. Issue #3826
};

layout(std430, binding = 4) buffer _quads
{
	QuadInfo quads[];
};

layout(std430, binding = 13) buffer _transformMask
{
	uint transformMask[];
};

layout(std430, binding = 10) buffer _lightData
{
	uint lightData[];
};

vec3 square(vec3 x) {
	return x*x;
}

void main() {
	int faceID = gl_VertexIndex >> 2;
	int vertexID = gl_VertexIndex & 3;
	int chunkID = gl_BaseInstance;
	int voxelSize = chunks[chunkID].voxelSize;
	int encodedPositionAndLightIndex = faceData[faceID].encodedPositionAndLightIndex;
	int textureAndQuad = faceData[faceID].textureAndQuad;
	uint lightIndex = chunks[chunkID].lightStart + 4*(encodedPositionAndLightIndex >> 16);
	uint fullLight = lightData[lightIndex + vertexID];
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
	light = min(sqrt(square(sunLight*ambientLight) + square(blockLight)), vec3(31))/31;
	isBackFace = encodedPositionAndLightIndex>>15 & 1;

	textureIndex = textureAndQuad & 65535;
	int quadIndex = textureAndQuad >> 16;

	vec3 position = vec3(
		encodedPositionAndLightIndex & 31,
		encodedPositionAndLightIndex >> 5 & 31,
		encodedPositionAndLightIndex >> 10 & 31
	);

	normal = quads[quadIndex].normal;

	vec3 corner = vec3(quads[quadIndex].corners[vertexID][0], quads[quadIndex].corners[vertexID][1], quads[quadIndex].corners[vertexID][2]);
	uint transformMaskStart = chunks[chunkID].transformMaskStart;
	if (quads[quadIndex].isInternal != 0 && transformMaskStart != 0xffffffffu) {
		ivec3 blockPos = ivec3(position);
		if ((transformMask[transformMaskStart + (blockPos.x << 5 | blockPos.y)] >> blockPos.z & 1u) != 0) {
			// Cheap hash of the world block position, so the transform is stable and identical for all quads of the block.
			uvec3 worldPos = uvec3(chunks[chunkID].position.xyz + blockPos*voxelSize);
			uint hash = worldPos.x*0x9E3779B1u ^ worldPos.y*0x85EBCA6Bu ^ worldPos.z*0xC2B2AE35u;
			hash ^= hash >> 15;
			hash *= 0x2C1B3C6Du;
			hash ^= hash >> 13;
			// Disjoint bit ranges: 10 bits per offset axis, 12 for the angle.
			vec2 randomOffset = vec2(hash & 1023u, hash >> 10 & 1023u)/1023.0 - 0.5;
			float angle = float(hash >> 20)/4096.0*6.28318530718;
			vec2 rotation = vec2(cos(angle), sin(angle));
			// Rotate around the vertical axis through the block center.
			vec2 centered = corner.xy - 0.5;
			corner.xy = vec2(centered.x*rotation.x - centered.y*rotation.y, centered.x*rotation.y + centered.y*rotation.x) + 0.5 + randomOffset*0.5;
			normal.xy = vec2(normal.x*rotation.x - normal.y*rotation.y, normal.x*rotation.y + normal.y*rotation.x);
		}
	}
	position += corner;
#ifdef ENTITY
	// Offset by one to account for block position in chunk
	position = (modelMatrix*vec4(position - vec3(1), 1)).xyz + vec3(1);
#endif
	position *= voxelSize;
	position += vec3(chunks[chunkID].position.xyz - playerPositionInteger);
	position -= playerPositionFraction;

	direction = position;

	vec4 mvPos = viewMatrix*vec4(position, 1);
	gl_Position = projectionMatrix*mvPos;
	mvVertexPos = mvPos.xyz;
	distanceForLodCheck = length(mvPos.xyz) + voxelSize;
	uv = quads[quadIndex].cornerUV[vertexID]*voxelSize;
	opaqueInLod = quads[quadIndex].opaqueInLod;
}
