#version 460

layout(location = 0, index = 0) out vec4 fragColor;
layout(location = 0, index = 1) out vec4 blendColor;

layout(binding = 0) uniform sampler2D blackTex;
layout(binding = 1) uniform sampler2D whiteTex;

layout(location = 0) in vec2 uv;
layout(location = 1) flat in vec4 fColor;

void main() {
	vec3 rawColor = texture(blackTex, uv).rgb;
	vec3 rawBlend = clamp(texture(whiteTex, uv).rgb - rawColor, 0.0, 1.0);
	fragColor = vec4(rawColor * fColor.rgb * fColor.a, 1.0);
	blendColor = vec4(mix(vec3(1), rawBlend, fColor.a), 1.0);
}
