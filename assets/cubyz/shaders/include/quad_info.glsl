struct QuadInfo {
	vec3 normal;
	float corners[4][3];
	vec2 cornerUV[4];
	uint textureSlot;
	int opaqueInLod;
	uint preserveUV;
	int _pad2; // This padding exists to sidestep MoltenVK bug. Issue #3826
};

layout(std430, binding = 4) buffer _quads
{
	QuadInfo quads[];
};
