struct Fog {
	vec3 color;
	float density;
	float fogLower;
	float fogHigher;
};

layout(push_constant, std430) uniform _ {
	mat4 invViewMatrix;
	vec2 tanXY;
	float zNear;
	float zFar;
	Fog fog;
};
