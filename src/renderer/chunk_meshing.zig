const std = @import("std");
const Atomic = std.atomic.Value;

const main = @import("main");
const blocks = main.blocks;
const Block = blocks.Block;
const chunk = main.chunk;
const game = main.game;
const models = main.models;
const QuadIndex = models.QuadIndex;
const renderer = main.renderer;
const graphics = main.graphics;
const SSBO = graphics.SSBO;
const lighting = @import("lighting.zig");
const settings = main.settings;
const vec = main.vec;
const Vec2f = vec.Vec2f;
const Vec3i = vec.Vec3i;
const Vec3f = vec.Vec3f;
const Vec3d = vec.Vec3d;
const Mat4f = vec.Mat4f;
const gpu_performance_measuring = main.gui.windowlist.gpu_performance_measuring;

const c = @import("c");

const mesh_storage = @import("mesh_storage.zig");

var pipeline: graphics.Pipeline = undefined;
var transparentPipeline: graphics.Pipeline = undefined;
const UniformStruct = struct {
	screenSize: c_int,
	ambientLight: c_int,
	contrast: c_int,
	@"fog.color": c_int,
	@"fog.density": c_int,
	@"fog.fogLower": c_int,
	@"fog.fogHigher": c_int,
	reflectionMapSize: c_int,
	lodDistance: c_int,
	zNear: c_int,
	zFar: c_int,
};
pub const Uniforms = extern struct {
	ambientLight: [3]f32 align(16),
	contrast: f32,
	fog: graphics.Fog.GlslData,
	reflectionMapSize: f32,
	lodDistance: f32,
	zNear: f32,
	zFar: f32,
};

var uniforms: UniformStruct = undefined;
var transparentUniforms: UniformStruct = undefined;
pub var commandPipeline: graphics.ComputePipeline = undefined;
pub var commandUniforms: struct {
	chunkIDIndex: c_int,
	commandIndexStart: c_int,
	size: c_int,
	isTransparent: c_int,
	onlyDrawPreviouslyInvisible: c_int,
	lodDistance: c_int,
} = undefined;
pub const CommandUniforms = extern struct {
	chunkIDIndex: c_uint,
	commandIndexStart: c_uint,
	size: c_uint,
	isTransparent: c_int,
	onlyDrawPreviouslyInvisible: c_int,
	lodDistance: f32,
};
pub var occlusionTestPipeline: graphics.Pipeline = undefined;
pub var vao: graphics.VertexArray = undefined;
pub var faceBuffers: [settings.highestSupportedLod + 1]graphics.LargeBuffer(FaceData) = undefined;
pub var lightBuffers: [settings.highestSupportedLod + 1]graphics.LargeBuffer(u32) = undefined;
pub var chunkBuffer: graphics.LargeBuffer(ChunkData) = undefined;
pub var transformMaskBuffer: graphics.LargeBuffer(u32) = undefined;
pub var commandBuffer: graphics.LargeBuffer(IndirectData) = undefined;
pub var chunkIDBuffer: graphics.LargeBuffer(u32) = undefined;
pub var quadsDrawn: usize = 0;
pub var transparentQuadsDrawn: usize = 0;
pub const maxQuadsInIndexBuffer = 3 << (3*chunk.chunkShift); // maximum 3 faces/block

pub fn init() void {
	pipeline = graphics.Pipeline.init(
		"assets/cubyz/shaders/chunks/chunk_vertex.vert",
		"assets/cubyz/shaders/chunks/chunk_fragment.frag",
		"",
		&uniforms,
		graphics.VertexArray.EmptyVertex,
		.{
			.bindings = &.{
				.sampler(0, .{.fragment = true}),
				.sampler(1, .{.fragment = true}),
				.sampler(2, .{.fragment = true}),
				.sampler(5, .{.fragment = true}),
				.sampler(11, .{.fragment = true}),
				.ssbo(3, .{.vertex = true}),
				.ssbo(4, .{.vertex = true}),
				.ssbo(6, .{.vertex = true}),
				.ssbo(7, .{}),
				.ssbo(10, .{.vertex = true}),
				.ssbo(12, .{.fragment = true}),
				.ssbo(13, .{.vertex = true}),
			},
			.rasterState = .{},
			.depthStencilState = .{.depthTest = true, .depthWrite = true},
			.blendState = .{.attachments = &.{.noBlending}, .formats = &.{.world}},
			.pushConstantSize = @sizeOf(Uniforms),
		},
	);
	transparentPipeline = graphics.Pipeline.init(
		"assets/cubyz/shaders/chunks/chunk_vertex.vert",
		"assets/cubyz/shaders/chunks/transparent_fragment.frag",
		"#define transparent\n",
		&transparentUniforms,
		graphics.VertexArray.EmptyVertex,
		.{
			.bindings = &.{
				.sampler(0, .{.fragment = true}),
				.sampler(1, .{.fragment = true}),
				.sampler(2, .{.fragment = true}),
				.sampler(5, .{.fragment = true}),
				.sampler(11, .{.fragment = true}),
				.ssbo(3, .{.vertex = true}),
				.ssbo(4, .{.vertex = true}),
				.ssbo(6, .{.vertex = true}),
				.ssbo(7, .{.fragment = true}),
				.ssbo(10, .{.vertex = true}),
				.ssbo(12, .{.fragment = true}),
				.ssbo(13, .{.vertex = true}),
			},
			.rasterState = .{},
			.depthStencilState = .{.depthTest = true, .depthWrite = false, .depthCompare = .lessOrEqual},
			.blendState = .{.attachments = &.{.{
				.srcColorBlendFactor = .one,
				.dstColorBlendFactor = .src1Color,
				.colorBlendOp = .add,
				.srcAlphaBlendFactor = .one,
				.dstAlphaBlendFactor = .src1Alpha,
				.alphaBlendOp = .add,
			}}, .formats = &.{.world}},
			.pushConstantSize = @sizeOf(Uniforms),
		},
	);
	commandPipeline = graphics.ComputePipeline.init("assets/cubyz/shaders/chunks/fillIndirectBuffer.comp", "", &commandUniforms, .{
		.bindings = &.{
			.ssbo(6, .{.compute = true}),
			.ssbo(8, .{.compute = true}),
			.ssbo(9, .{.compute = true}),
		},
		.pushConstantSize = @sizeOf(CommandUniforms),
	});
	occlusionTestPipeline = graphics.Pipeline.init(
		"assets/cubyz/shaders/chunks/occlusionTestVertex.vert",
		"assets/cubyz/shaders/chunks/occlusionTestFragment.frag",
		"",
		null,
		graphics.VertexArray.EmptyVertex,
		.{
			.bindings = &.{
				.ssbo(6, .{.vertex = true, .fragment = true}),
				.ssbo(9, .{.vertex = true}),
			},
			.rasterState = .{},
			.depthStencilState = .{.depthTest = true, .depthWrite = false},
			.blendState = .{.attachments = &.{.{
				.enabled = false,
				.srcColorBlendFactor = .zero,
				.dstColorBlendFactor = .zero,
				.colorBlendOp = .add,
				.srcAlphaBlendFactor = .zero,
				.dstAlphaBlendFactor = .zero,
				.alphaBlendOp = .add,
				.colorWriteMask = .none,
			}}, .formats = &.{.world}},
		},
	);

	var rawData: [6*maxQuadsInIndexBuffer]u32 = undefined;
	const lut = [_]u32{0, 2, 1, 1, 2, 3};
	for (0..rawData.len) |i| {
		rawData[i] = @as(u32, @intCast(i))/6*4 + lut[i%6];
	}

	vao = .init(graphics.VertexArray.EmptyVertex, &.{}, &rawData);

	for (0..settings.highestSupportedLod + 1) |i| {
		faceBuffers[i].init(main.globalAllocator, 1 << 20, 3, .{});
		lightBuffers[i].init(main.globalAllocator, 1 << 20, 10, .{});
	}
	chunkBuffer.init(main.globalAllocator, 1 << 20, 6, .{});
	transformMaskBuffer.init(main.globalAllocator, 1 << 16, 13, .{});
	commandBuffer.init(main.globalAllocator, 1 << 10, 8, .{.extraUsageFlags = c.VK_BUFFER_USAGE_INDIRECT_BUFFER_BIT});
	chunkIDBuffer.init(main.globalAllocator, 1 << 20, 9, .{});
}

pub fn deinit() void {
	pipeline.deinit();
	transparentPipeline.deinit();
	occlusionTestPipeline.deinit();
	commandPipeline.deinit();
	vao.deinit();
	for (0..settings.highestSupportedLod + 1) |i| {
		faceBuffers[i].deinit();
		lightBuffers[i].deinit();
	}
	chunkBuffer.deinit();
	transformMaskBuffer.deinit();
	commandBuffer.deinit();
	chunkIDBuffer.deinit();
}

pub fn beginRender() void {
	for (0..settings.highestSupportedLod + 1) |i| {
		faceBuffers[i].beginRender();
		lightBuffers[i].beginRender();
	}
	chunkBuffer.beginRender();
	transformMaskBuffer.beginRender();
	commandBuffer.beginRender();
	chunkIDBuffer.beginRender();
}

pub fn endRender() void {
	for (0..settings.highestSupportedLod + 1) |i| {
		faceBuffers[i].endRender();
		lightBuffers[i].endRender();
	}
	chunkBuffer.endRender();
	transformMaskBuffer.endRender();
	commandBuffer.endRender();
	chunkIDBuffer.endRender();
}

fn bindCommonUniforms(vulkanUniforms: *Uniforms, locations: *UniformStruct, ambient: Vec3f, contrast: f32) void {
	vulkanUniforms.reflectionMapSize = renderer.reflectionCubeMapSize;
	vulkanUniforms.contrast = contrast;
	vulkanUniforms.lodDistance = main.settings.@"lod0.5Distance";
	vulkanUniforms.ambientLight = ambient;
	vulkanUniforms.zNear = renderer.zNear;
	vulkanUniforms.zFar = renderer.zFar;

	if (!main.settings.launch_config.vulkanTestingMode) {
		c.glUniform1f(locations.reflectionMapSize, renderer.reflectionCubeMapSize);
		c.glUniform1f(locations.contrast, contrast);
		c.glUniform1f(locations.lodDistance, main.settings.@"lod0.5Distance");
		c.glUniform3f(locations.ambientLight, ambient[0], ambient[1], ambient[2]);
		c.glUniform1f(locations.zNear, renderer.zNear);
		c.glUniform1f(locations.zFar, renderer.zFar);
	}
}

fn bindVulkan(selectedPipeline: graphics.Pipeline, commands: graphics.CommandBuffer, currentFrame: *graphics.vulkan.Frame, frameUbo: ?graphics.frame_uniforms.StaticUbo, vulkanUniforms: *Uniforms, lod: usize) void {
	commands.bindPipeline(currentFrame, selectedPipeline, null);
	commands.pushConstants(selectedPipeline, vulkanUniforms);
	commands.bindVertexArray(vao);
	commands.bindDescriptors(selectedPipeline, &.{
		.{.image = .{.binding = 0, .image = main.blocks.meshes.blockTextureArray.?.vulkanImage}},
		.{.image = .{.binding = 1, .image = main.blocks.meshes.emissionTextureArray.?.vulkanImage}},
		.{.image = .{.binding = 2, .image = main.blocks.meshes.reflectivityAndAbsorptionTextureArray.?.vulkanImage}},
		.{.image = .{.binding = 5, .image = main.blocks.meshes.ditherTexture.vulkanImage}},
		.{.image = .{.binding = 11, .image = main.renderer.reflectionCubeMap.vulkanImage}},
		.{.ssbo = .{.binding = 3, .ssbo = faceBuffers[lod].ssbo}},
		.{.ssbo = .{.binding = 4, .ssbo = main.models.quadSsbo.?}},
		.{.ssbo = .{.binding = 6, .ssbo = chunkBuffer.ssbo}},
		.{.ssbo = .{.binding = 7, .ssbo = main.blocks.meshes.fogSsbo.?}},
		.{.ssbo = .{.binding = 10, .ssbo = lightBuffers[lod].ssbo}},
		.{.ssbo = .{.binding = 12, .ssbo = main.blocks.meshes.animatedTextureSsbo.?}},
		.{.ssbo = .{.binding = 13, .ssbo = transformMaskBuffer.ssbo}},
	});
	if (frameUbo) |ubo| {
		ubo.bindToPipeline(commands, selectedPipeline);
	} else {
		graphics.frame_uniforms.bindToPipeline(commands, selectedPipeline);
	}
}

pub fn bindShaderAndUniforms(commands: graphics.CommandBuffer, currentFrame: *graphics.vulkan.Frame, frameUbo: ?graphics.frame_uniforms.StaticUbo, ambient: Vec3f, contrast: f32, lod: usize) void {
	if (!main.settings.launch_config.vulkanTestingMode) {
		pipeline.bind(null);
		vao.bind();
	}

	var vulkanUniforms: Uniforms = undefined;
	bindCommonUniforms(&vulkanUniforms, &uniforms, ambient, contrast);

	if (main.settings.launch_config.vulkanTestingMode) {
		bindVulkan(pipeline, commands, currentFrame, frameUbo, &vulkanUniforms, lod);
	}
}

pub fn bindTransparentShaderAndUniforms(commands: graphics.CommandBuffer, currentFrame: *graphics.vulkan.Frame, frameUbo: ?graphics.frame_uniforms.StaticUbo, depthTexture: graphics.vulkan.Image, ambient: Vec3f, contrast: f32, lod: usize) void {
	if (!main.settings.launch_config.vulkanTestingMode) {
		transparentPipeline.bind(null);
		c.glUniform3fv(transparentUniforms.@"fog.color", 1, @ptrCast(&game.world.?.dayTime.fog.fogColor));
		c.glUniform1f(transparentUniforms.@"fog.density", game.world.?.dayTime.fog.density);
		c.glUniform1f(transparentUniforms.@"fog.fogLower", game.world.?.dayTime.fog.fogLower);
		c.glUniform1f(transparentUniforms.@"fog.fogHigher", game.world.?.dayTime.fog.fogHigher);
		vao.bind();
	}

	var vulkanUniforms: Uniforms = undefined;
	vulkanUniforms.fog = game.world.?.dayTime.fog.toGlsl();

	bindCommonUniforms(&vulkanUniforms, &transparentUniforms, ambient, contrast);

	if (main.settings.launch_config.vulkanTestingMode) {
		bindVulkan(transparentPipeline, commands, currentFrame, frameUbo, &vulkanUniforms, lod);
		commands.bindDescriptors(transparentPipeline, &.{
			.{.image = .{.binding = 5, .image = depthTexture}},
		});
	}
}

fn bindBuffers(lod: usize) void {
	faceBuffers[lod].ssbo.bind(faceBuffers[lod].binding);
	lightBuffers[lod].ssbo.bind(lightBuffers[lod].binding);
	transformMaskBuffer.ssbo.bind(transformMaskBuffer.binding);
}

pub fn drawChunksIndirect(currentFrame: *graphics.vulkan.Frame, currentFrameBuffer: *graphics.FrameBuffer, chunkIds: *const [main.settings.highestSupportedLod + 1]main.ListManaged(u32), ambient: Vec3f, transparent: bool) void {
	for (0..chunkIds.len) |i| {
		const lod = if (transparent) main.settings.highestSupportedLod - i else i;
		if (!main.settings.launch_config.vulkanTestingMode) {
			bindBuffers(lod);
		}
		drawChunksOfLod(currentFrame, currentFrameBuffer, chunkIds[lod].items, ambient, transparent, lod);
	}
}

fn drawChunksOfLod(currentFrame: *graphics.vulkan.Frame, currentFrameBuffer: *graphics.FrameBuffer, chunkIDs: []const u32, ambient: Vec3f, transparent: bool, lod: usize) void {
	if (chunkIDs.len == 0) return;
	const drawCallsEstimate: u31 = @intCast(if (transparent) chunkIDs.len else chunkIDs.len*8);
	var chunkIDAllocation: main.graphics.SubAllocation = .{.start = 0, .len = 0};
	chunkIDBuffer.uploadData(chunkIDs, &chunkIDAllocation);
	defer chunkIDBuffer.free(chunkIDAllocation);
	const allocation = commandBuffer.rawAlloc(drawCallsEstimate);
	defer commandBuffer.free(allocation);
	var vulkanUniforms: CommandUniforms = .{
		.chunkIDIndex = chunkIDAllocation.start,
		.commandIndexStart = allocation.start,
		.size = @intCast(chunkIDs.len),
		.lodDistance = main.settings.@"lod0.5Distance",
		.isTransparent = if (transparent) c.VK_TRUE else c.VK_FALSE,
		.onlyDrawPreviouslyInvisible = undefined,
	};
	if (!transparent) {
		vulkanUniforms.onlyDrawPreviouslyInvisible = c.VK_FALSE;

		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.renderCommands.endRendering();
			defer currentFrameBuffer.bindAndClear(currentFrame.renderCommands, .{.clearColor = .load, .clearDepth = .load, .transitionImageLayout = false});

			currentFrame.renderCommands.bindComputePipeline(commandPipeline);
			currentFrame.renderCommands.pushConstants(commandPipeline, &vulkanUniforms);
			currentFrame.renderCommands.bindDescriptors(commandPipeline, &.{
				.{.ssbo = .{.binding = 6, .ssbo = chunkBuffer.ssbo}},
				.{.ssbo = .{.binding = 8, .ssbo = commandBuffer.ssbo}},
				.{.ssbo = .{.binding = 9, .ssbo = chunkIDBuffer.ssbo}},
			});
			graphics.frame_uniforms.bindToPipeline(currentFrame.renderCommands, commandPipeline);
			currentFrame.renderCommands.dispatchCompute(@intCast(@divCeil(chunkIDs.len, 64)), 1, 1);
			currentFrame.renderCommands.pipelineBarrier(.{.bufferMemoryBarriers = &.{.{
				.sType = c.VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER_2,
				.srcStageMask = c.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
				.srcAccessMask = c.VK_ACCESS_2_SHADER_STORAGE_WRITE_BIT,
				.dstStageMask = c.VK_PIPELINE_STAGE_2_DRAW_INDIRECT_BIT,
				.dstAccessMask = c.VK_ACCESS_2_INDIRECT_COMMAND_READ_BIT,
				.buffer = commandBuffer.ssbo.buffer.?.handle,
				.offset = 0,
				.size = c.VK_WHOLE_SIZE,
			}}});
		} else {
			commandPipeline.bind();
			c.glUniform1i(commandUniforms.onlyDrawPreviouslyInvisible, 0);
			c.glUniform1f(commandUniforms.lodDistance, main.settings.@"lod0.5Distance");
			c.glUniform1ui(commandUniforms.chunkIDIndex, chunkIDAllocation.start);
			c.glUniform1ui(commandUniforms.commandIndexStart, allocation.start);
			c.glUniform1ui(commandUniforms.size, @intCast(chunkIDs.len));
			c.glUniform1i(commandUniforms.isTransparent, @intFromBool(transparent));
			c.glDispatchCompute(@intCast(@divCeil(chunkIDs.len, 64)), 1, 1);
			c.glMemoryBarrier(c.GL_SHADER_STORAGE_BARRIER_BIT | c.GL_COMMAND_BARRIER_BIT);
		}

		bindShaderAndUniforms(if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined, currentFrame, null, ambient, main.settings.blockContrast, lod);
		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.renderCommands.drawIndexedIndirect(commandBuffer.ssbo.buffer.?, @as(usize, allocation.start)*@sizeOf(IndirectData), drawCallsEstimate, @sizeOf(IndirectData));
		} else {
			c.glBindBuffer(c.GL_DRAW_INDIRECT_BUFFER, commandBuffer.ssbo.bufferID);
			c.glMultiDrawElementsIndirect(c.GL_TRIANGLES, c.GL_UNSIGNED_INT, @ptrFromInt(allocation.start*@sizeOf(IndirectData)), drawCallsEstimate, 0);
		}
	}

	// Occlusion tests:
	if (main.settings.launch_config.vulkanTestingMode) {
		currentFrame.renderCommands.bindPipeline(currentFrame, occlusionTestPipeline, null);
		currentFrame.renderCommands.bindDescriptors(occlusionTestPipeline, &.{
			.{.ssbo = .{.binding = 6, .ssbo = chunkBuffer.ssbo}},
			.{.ssbo = .{.binding = 9, .ssbo = chunkIDBuffer.ssbo}},
		});
		main.graphics.frame_uniforms.bindToPipeline(currentFrame.renderCommands, occlusionTestPipeline);
		currentFrame.renderCommands.bindVertexArray(vao);
		currentFrame.renderCommands.drawIndexed(@intCast(6*6*chunkIDs.len), .{.firstVertex = chunkIDAllocation.start*24});
		currentFrame.renderCommands.endRendering();
		currentFrame.renderCommands.pipelineBarrier(.{.bufferMemoryBarriers = &.{.{
			.sType = c.VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER_2,
			.srcStageMask = c.VK_PIPELINE_STAGE_2_FRAGMENT_SHADER_BIT,
			.srcAccessMask = c.VK_ACCESS_2_SHADER_STORAGE_WRITE_BIT,
			.dstStageMask = c.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
			.dstAccessMask = c.VK_ACCESS_2_SHADER_STORAGE_READ_BIT,
			.buffer = chunkBuffer.ssbo.buffer.?.handle,
			.offset = 0,
			.size = c.VK_WHOLE_SIZE,
		}}});
	} else {
		occlusionTestPipeline.bind(null);
		vao.bind();
		c.glDrawElementsBaseVertex(c.GL_TRIANGLES, @intCast(6*6*chunkIDs.len), c.GL_UNSIGNED_INT, null, chunkIDAllocation.start*24);
		c.glMemoryBarrier(c.GL_SHADER_STORAGE_BARRIER_BIT);
	}

	// Draw again:
	vulkanUniforms.onlyDrawPreviouslyInvisible = c.VK_TRUE;
	if (main.settings.launch_config.vulkanTestingMode) {
		currentFrame.renderCommands.bindComputePipeline(commandPipeline);
		currentFrame.renderCommands.pushConstants(commandPipeline, &vulkanUniforms);
		currentFrame.renderCommands.bindDescriptors(commandPipeline, &.{
			.{.ssbo = .{.binding = 6, .ssbo = chunkBuffer.ssbo}},
			.{.ssbo = .{.binding = 8, .ssbo = commandBuffer.ssbo}},
			.{.ssbo = .{.binding = 9, .ssbo = chunkIDBuffer.ssbo}},
		});
		graphics.frame_uniforms.bindToPipeline(currentFrame.renderCommands, commandPipeline);
		currentFrame.renderCommands.dispatchCompute(@intCast(@divCeil(chunkIDs.len, 64)), 1, 1);
		currentFrame.renderCommands.pipelineBarrier(.{.bufferMemoryBarriers = &.{.{
			.sType = c.VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER_2,
			.srcStageMask = c.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
			.srcAccessMask = c.VK_ACCESS_2_SHADER_STORAGE_WRITE_BIT,
			.dstStageMask = c.VK_PIPELINE_STAGE_2_DRAW_INDIRECT_BIT,
			.dstAccessMask = c.VK_ACCESS_2_INDIRECT_COMMAND_READ_BIT,
			.buffer = commandBuffer.ssbo.buffer.?.handle,
			.offset = 0,
			.size = c.VK_WHOLE_SIZE,
		}}});

		currentFrameBuffer.bindAndClear(currentFrame.renderCommands, .{.clearColor = .load, .clearDepth = .load, .transitionImageLayout = false});
	} else {
		commandPipeline.bind();
		c.glUniform1i(commandUniforms.onlyDrawPreviouslyInvisible, 1);
		c.glUniform1f(commandUniforms.lodDistance, main.settings.@"lod0.5Distance");
		c.glUniform1ui(commandUniforms.chunkIDIndex, chunkIDAllocation.start);
		c.glUniform1ui(commandUniforms.commandIndexStart, allocation.start);
		c.glUniform1ui(commandUniforms.size, @intCast(chunkIDs.len));
		c.glUniform1i(commandUniforms.isTransparent, @intFromBool(transparent));
		c.glDispatchCompute(@intCast(@divCeil(chunkIDs.len, 64)), 1, 1);
		c.glMemoryBarrier(c.GL_SHADER_STORAGE_BARRIER_BIT | c.GL_COMMAND_BARRIER_BIT);
	}

	if (transparent) {
		bindTransparentShaderAndUniforms(if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined, currentFrame, null, currentFrameBuffer.depth, ambient, main.settings.blockContrast, lod);
	} else {
		bindShaderAndUniforms(if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined, currentFrame, null, ambient, main.settings.blockContrast, lod);
	}
	if (main.settings.launch_config.vulkanTestingMode) {
		currentFrame.renderCommands.drawIndexedIndirect(commandBuffer.ssbo.buffer.?, @as(usize, allocation.start)*@sizeOf(IndirectData), drawCallsEstimate, @sizeOf(IndirectData));
	} else {
		c.glBindBuffer(c.GL_DRAW_INDIRECT_BUFFER, commandBuffer.ssbo.bufferID);
		c.glMultiDrawElementsIndirect(c.GL_TRIANGLES, c.GL_UNSIGNED_INT, @ptrFromInt(allocation.start*@sizeOf(IndirectData)), drawCallsEstimate, 0);
	}
}

pub const FaceData = extern struct {
	position: packed struct(u32) {
		x: u5,
		y: u5,
		z: u5,
		isBackFace: bool,
		lightIndex: u16 = 0,
	},
	blockAndQuad: packed struct(u32) {
		texture: u16,
		quadIndex: QuadIndex,
	},

	pub inline fn init(texture: u16, quadIndex: QuadIndex, pos: chunk.BlockPos, comptime backFace: bool) FaceData {
		return FaceData{
			.position = .{.x = pos.x, .y = pos.y, .z = pos.z, .isBackFace = backFace},
			.blockAndQuad = .{.texture = texture, .quadIndex = quadIndex},
		};
	}
};

pub const ChunkData = extern struct {
	position: [3]i32 align(16),
	min: [3]f32 align(16),
	max: [3]f32 align(16),
	voxelSize: i32 align(16),
	lightStart: u32,
	transformMaskStart: u32 = 0xffffffff,
	vertexStartOpaque: u32,
	faceCountsByNormalOpaque: [14]u32,
	vertexStartTransparent: u32,
	vertexCountTransparent: u32,
	visibilityState: u32,
	oldVisibilityState: u32,
};

pub const IndirectData = extern struct {
	count: u32,
	instanceCount: u32,
	firstIndex: u32,
	baseVertex: i32,
	baseInstance: u32,
};

const FaceGroups = enum(u32) {
	core,
	neighbor0,
	neighbor1,
	neighbor2,
	neighbor3,
	neighbor4,
	neighbor5,
	neighborLod0,
	neighborLod1,
	neighborLod2,
	neighborLod3,
	neighborLod4,
	neighborLod5,
	optional,

	pub fn neighbor(n: main.chunk.Neighbor) FaceGroups {
		return @fromBackingInt(@backingInt(FaceGroups.neighbor0) + @backingInt(n));
	}

	pub fn neighborLod(n: main.chunk.Neighbor) FaceGroups {
		return @fromBackingInt(@backingInt(FaceGroups.neighborLod0) + @backingInt(n));
	}
};

const PrimitiveMesh = struct { // MARK: PrimitiveMesh
	completeList: main.MultiArray(FaceData, FaceGroups) = .{},
	bufferAllocation: graphics.SubAllocation = .{.start = 0, .len = 0},
	vertexCount: u31 = 0,
	byNormalCount: [14]u32 = @splat(0),
	wasChanged: bool = false,
	min: Vec3f = undefined,
	max: Vec3f = undefined,
	lod: u3,

	fn deinit(self: *PrimitiveMesh) void {
		faceBuffers[self.lod].free(self.bufferAllocation);
		self.completeList.deinit(main.globalAllocator);
	}

	fn replaceRange(self: *PrimitiveMesh, group: FaceGroups, items: []const FaceData) void {
		self.completeList.replaceRange(main.globalAllocator, group, items);
	}

	fn finish(self: *PrimitiveMesh, parent: *ChunkMesh, lightList: *main.ListManaged(u32), lightMap: *std.AutoHashMap([4]u32, u16)) void {
		self.min = @splat(std.math.floatMax(f32));
		self.max = @splat(-std.math.floatMax(f32));

		for (self.completeList.getEverything()) |*face| {
			const light = lighting.getLight(parent, .{face.position.x, face.position.y, face.position.z}, face.blockAndQuad.texture, face.blockAndQuad.quadIndex);
			const result = lightMap.getOrPut(light) catch unreachable;
			if (!result.found_existing) {
				result.value_ptr.* = @intCast(lightList.items.len/4);
				lightList.appendSlice(&light);
			}
			face.position.lightIndex = result.value_ptr.*;
			const basePos: Vec3f = .{
				@floatFromInt(face.position.x),
				@floatFromInt(face.position.y),
				@floatFromInt(face.position.z),
			};
			for (face.blockAndQuad.quadIndex.quadInfo().corners) |cornerPos| {
				self.min = @min(self.min, basePos + cornerPos);
				self.max = @max(self.max, basePos + cornerPos);
			}
		}
	}

	fn uploadData(self: *PrimitiveMesh, isNeighborLod: [6]bool) void {
		var len: usize = 0;
		const coreList = self.completeList.getRange(.core);
		len += coreList.len;
		const optionalList = self.completeList.getRange(.optional);
		len += optionalList.len;
		var list: [6][]FaceData = undefined;
		for (0..6) |i| {
			if (!isNeighborLod[i]) {
				list[i] = self.completeList.getRange(.neighbor(@fromBackingInt(@intCast(i))));
			} else {
				list[i] = self.completeList.getRange(.neighborLod(@fromBackingInt(@intCast(i))));
			}
			len += list[i].len;
		}

		const fullBuffer = faceBuffers[self.lod].allocateAndMapRange(len, &self.bufferAllocation);
		defer faceBuffers[self.lod].unmapRange(fullBuffer, self.bufferAllocation);
		// Sort the faces by normal to allow for backface culling on the GPU:
		var i: u32 = 0;
		var iStart = i;
		for (0..7) |normal| {
			for (coreList) |face| {
				if (face.blockAndQuad.quadIndex.extraQuadInfo().alignedNormalDirection) |normalDir| {
					if (normalDir.toInt() == normal) {
						fullBuffer[i] = face;
						i += 1;
					}
				} else if (normal == 6) {
					fullBuffer[i] = face;
					i += 1;
				}
			}
			if (normal < 6) {
				const normalDir: chunk.Neighbor = @fromBackingInt(@intCast(normal));
				@memcpy(fullBuffer[i..][0..list[normalDir.reverse().toInt()].len], list[normalDir.reverse().toInt()]);
				i += @intCast(list[normalDir.reverse().toInt()].len);
			}
			self.byNormalCount[normal] = i - iStart;
			iStart = i;
		}
		for (0..7) |normal| {
			for (optionalList) |face| {
				if (face.blockAndQuad.quadIndex.extraQuadInfo().alignedNormalDirection) |normalDir| {
					if (normalDir.toInt() == normal) {
						fullBuffer[i] = face;
						i += 1;
					}
				} else if (normal == 6) {
					fullBuffer[i] = face;
					i += 1;
				}
			}
			self.byNormalCount[normal + 7] = i - iStart;
			iStart = i;
		}
		std.debug.assert(i == fullBuffer.len);
		self.vertexCount = @intCast(6*fullBuffer.len);
		self.wasChanged = true;
	}
};

const SortingData = struct { // MARK: SortingData
	face: FaceData,
	distance: u32,
	isBackFace: bool,
	shouldBeCulled: bool,

	pub fn update(self: *SortingData, chunkDx: i32, chunkDy: i32, chunkDz: i32) void {
		const x: i32 = self.face.position.x;
		const y: i32 = self.face.position.y;
		const z: i32 = self.face.position.z;
		const dx = x + chunkDx;
		const dy = y + chunkDy;
		const dz = z + chunkDz;
		self.isBackFace = self.face.position.isBackFace;
		const quadIndex = self.face.blockAndQuad.quadIndex;
		const normalVector: Vec3f = quadIndex.quadInfo().normal;
		self.shouldBeCulled = vec.dot(normalVector, @floatFromInt(Vec3i{dx, dy, dz})) > 0; // TODO: Adjust for arbitrary voxel models.
		const fullDx = dx - @as(i32, @trunc(normalVector[0])); // TODO: This calculation should only be done for border faces.
		const fullDy = dy - @as(i32, @trunc(normalVector[1]));
		const fullDz = dz - @as(i32, @trunc(normalVector[2]));
		self.distance = @abs(fullDx) + @abs(fullDy) + @abs(fullDz);
	}
};

pub const ChunkMesh = struct { // MARK: ChunkMesh
	pos: chunk.ChunkPosition,
	size: i32,
	chunk: *chunk.Chunk,
	lightingData: [2]*lighting.ChannelChunk,

	opaqueMesh: PrimitiveMesh,
	transparentMesh: PrimitiveMesh,
	meshUploadMutex: main.utils.Mutex = .{},
	finishedLightingMeshData: bool = false,
	chunkAllocation: graphics.SubAllocation = .{.start = 0, .len = 0},

	lightList: []u32 = &.{},
	lightAllocation: graphics.SubAllocation = .{.start = 0, .len = 0},

	// One bit per block (index x*32 + y, bit z) marking blocks whose internal quads get a random transform in the vertex shader. Empty if no such block exists.
	transformMask: []u32 = &.{},
	transformMaskAllocation: graphics.SubAllocation = .{.start = 0, .len = 0},
	blockUpdateQueue: main.utils.CircularBufferQueue(Vec3i) = undefined,

	lastNeighborsSameLod: [6]?*const ChunkMesh = @splat(null),
	lastNeighborsHigherLod: [6]?*const ChunkMesh = @splat(null),
	isNeighborLod: [6]bool = @splat(false),

	currentSorting: []SortingData = &.{},
	sortingOutputBuffer: []FaceData = &.{},
	culledSortingCount: u31 = 0,
	lastTransparentUpdatePos: Vec3i = Vec3i{0, 0, 0},

	needsLightRefresh: std.atomic.Value(bool) = .init(false),
	needsMeshUpdate: bool = false,
	finishedMeshing: bool = false, // Must be synced with node.finishedMeshing in mesh_storage.zig
	finishedLighting: bool = false,
	litNeighbors: Atomic(u32) = .init(0),
	mutex: main.utils.Mutex = .{},
	min: Vec3f = undefined,
	max: Vec3f = undefined,

	blockBreakingFaces: main.ListManaged(FaceData),
	blockBreakingFacesSortingData: []SortingData = &.{},
	blockBreakingFacesChanged: bool = false,

	pub fn init(pos: chunk.ChunkPosition, chunkData: []const u8) !*ChunkMesh {
		const self = mesh_storage.meshMemoryPool.create();
		errdefer mesh_storage.meshMemoryPool.destroy(self);
		self.chunk = .init(pos);
		errdefer self.chunk.deinit();
		try main.server.storage.chunk_compression.loadChunk(self.chunk, .client, chunkData);
		self.* = ChunkMesh{
			.pos = pos,
			.size = chunk.chunkSize*pos.voxelSize,
			.opaqueMesh = .{
				.lod = @intCast(std.math.log2_int(u32, pos.voxelSize)),
			},
			.transparentMesh = .{
				.lod = @intCast(std.math.log2_int(u32, pos.voxelSize)),
			},
			.blockUpdateQueue = .init(main.globalAllocator, 8),
			.chunk = self.chunk,
			.lightingData = .{
				lighting.ChannelChunk.init(self.chunk, false),
				lighting.ChannelChunk.init(self.chunk, true),
			},
			.blockBreakingFaces = .init(main.globalAllocator),
		};
		return self;
	}

	fn privateDeinit(self: *ChunkMesh) void {
		chunkBuffer.free(self.chunkAllocation);
		self.opaqueMesh.deinit();
		self.transparentMesh.deinit();
		self.chunk.unloadBlockEntities(.client);
		self.chunk.deinit();
		main.globalAllocator.free(self.currentSorting);
		main.globalAllocator.free(self.sortingOutputBuffer);
		for (self.lightingData) |lightingChunk| {
			lightingChunk.deinit();
		}
		self.blockBreakingFaces.deinit();
		main.globalAllocator.free(self.blockBreakingFacesSortingData);
		main.globalAllocator.free(self.lightList);
		main.globalAllocator.free(self.transformMask);
		transformMaskBuffer.free(self.transformMaskAllocation);
		lightBuffers[std.math.log2_int(u32, self.pos.voxelSize)].free(self.lightAllocation);
		self.blockUpdateQueue.deinit();
		mesh_storage.meshMemoryPool.destroy(self);
	}

	pub fn deferredDeinit(self: *ChunkMesh) void {
		main.heap.garbage_collection.deferredFree(.{.ptr = self, .freeFunction = main.meta.castFunctionSelfToAnyopaque(privateDeinit)});
	}

	pub fn isEmpty(self: *const ChunkMesh) bool {
		return self.opaqueMesh.vertexCount == 0 and self.transparentMesh.vertexCount == 0;
	}

	fn initLight(self: *ChunkMesh, lightRefreshList: *main.ListManaged(chunk.ChunkPosition)) void {
		self.mutex.lock();
		var lightEmittingBlocks = main.ListManaged(chunk.BlockPos).init(main.stackAllocator);
		defer lightEmittingBlocks.deinit();
		for (0..chunk.chunkVolume) |index| {
			const block = self.chunk.data.getValue(index);
			if (block.light() != 0) lightEmittingBlocks.append(.fromIndex(@intCast(index)));
		}
		self.mutex.unlock();
		self.lightingData[0].propagateLights(lightEmittingBlocks.items, true, lightRefreshList);
		sunLight: {
			var allSun: bool = self.chunk.data.palette().len == 1 and self.chunk.data.palette()[0].load(.unordered).typ == 0;
			var sunStarters: [chunk.chunkSize*chunk.chunkSize]chunk.BlockPos = undefined;
			var index: usize = 0;
			const lightStartMap = mesh_storage.getLightMapPiece(self.pos.wx, self.pos.wy, self.pos.voxelSize) orelse break :sunLight;
			var x: u8 = 0;
			while (x < chunk.chunkSize) : (x += 1) {
				var y: u8 = 0;
				while (y < chunk.chunkSize) : (y += 1) {
					if (self.chunk.getBlock(x, y, chunk.chunkSize - 1).absorption() != 0) continue;
					const startHeight: i32 = lightStartMap.getHeight(self.pos.wx + x*self.pos.voxelSize, self.pos.wy + y*self.pos.voxelSize);
					const relHeight = startHeight -% self.pos.wz;
					if (relHeight < chunk.chunkSize*self.pos.voxelSize) {
						sunStarters[index] = .fromCoords(@intCast(x), @intCast(y), chunk.chunkSize - 1);
						index += 1;
					} else {
						allSun = false;
					}
				}
			}
			if (allSun) {
				self.lightingData[1].propagateUniformSun(lightRefreshList);
			} else {
				self.lightingData[1].propagateLights(sunStarters[0..index], true, lightRefreshList);
			}
		}
	}

	pub fn generateLightingData(self: *ChunkMesh) error{ AlreadyStored, NoLongerNeeded }!void {
		try mesh_storage.addMeshToStorage(self);

		var lightRefreshList = main.ListManaged(chunk.ChunkPosition).init(main.stackAllocator);
		defer lightRefreshList.deinit();
		self.initLight(&lightRefreshList);

		self.mutex.lock();
		self.finishedLighting = true;
		self.mutex.unlock();

		// Only generate a mesh if the surrounding 27 chunks finished the light generation steps.
		var dx: i32 = -1;
		while (dx <= 1) : (dx += 1) {
			var dy: i32 = -1;
			while (dy <= 1) : (dy += 1) {
				var dz: i32 = -1;
				while (dz <= 1) : (dz += 1) {
					var pos = self.pos;
					pos.wx +%= pos.voxelSize*chunk.chunkSize*dx;
					pos.wy +%= pos.voxelSize*chunk.chunkSize*dy;
					pos.wz +%= pos.voxelSize*chunk.chunkSize*dz;
					const neighborMesh = mesh_storage.getMesh(pos) orelse continue;

					const shiftSelf: u5 = @intCast(((dx + 1)*3 + dy + 1)*3 + dz + 1);
					const shiftOther: u5 = @intCast(((-dx + 1)*3 + -dy + 1)*3 + -dz + 1);
					if (neighborMesh.litNeighbors.fetchOr(@as(u27, 1) << shiftOther, .monotonic) ^ @as(u27, 1) << shiftOther == ~@as(u27, 0)) { // Trigger mesh creation for neighbor
						neighborMesh.generateMesh(&lightRefreshList);
					}
					neighborMesh.mutex.lock();
					const neighborFinishedLighting = neighborMesh.finishedLighting;
					neighborMesh.mutex.unlock();
					if (neighborFinishedLighting and self.litNeighbors.fetchOr(@as(u27, 1) << shiftSelf, .monotonic) ^ @as(u27, 1) << shiftSelf == ~@as(u27, 0)) {
						self.generateMesh(&lightRefreshList);
					}
				}
			}
		}

		for (lightRefreshList.items) |pos| {
			scheduleLightRefresh(pos);
		}
	}

	// --------------------------------------------------------------------------------------------
	// MARK: mesh generation
	// --------------------------------------------------------------------------------------------

	fn canBeSeenThroughOtherBlock(block: Block, other: Block, neighbor: chunk.Neighbor) bool {
		const rotatedModel = blocks.meshes.model(block).model();
		_ = rotatedModel; // TODO: Check if the neighbor model occludes this one. (maybe not that relevant)
		return block.typ != 0 and (other.typ == 0 or (block != other and other.viewThrough()) or other.alwaysViewThrough() or !blocks.meshes.model(other).model().isNeighborOccluded[neighbor.reverse().toInt()]);
	}

	fn appendInternalQuads(block: Block, pos: chunk.BlockPos, comptime backFace: bool, list: *main.ListManaged(FaceData)) void {
		const model = blocks.meshes.model(block).model();
		model.appendInternalQuadsToList(list, block, pos, backFace);
	}

	fn appendNeighborFacingQuads(block: Block, neighbor: chunk.Neighbor, pos: chunk.BlockPos, comptime backFace: bool, list: *main.ListManaged(FaceData)) void {
		const model = blocks.meshes.model(block).model();
		model.appendNeighborFacingQuadsToList(list, block, neighbor, pos, backFace);
	}

	fn replaceRanges(self: *ChunkMesh, group: FaceGroups, opaqueFaces: []const FaceData, transparentFaces: []const FaceData) void {
		self.meshUploadMutex.lock();
		defer self.meshUploadMutex.unlock();
		self.opaqueMesh.replaceRange(group, opaqueFaces);
		self.transparentMesh.replaceRange(group, transparentFaces);
		self.finishedLightingMeshData = false;
	}

	pub fn generateMesh(self: *ChunkMesh, lightRefreshList: *main.ListManaged(chunk.ChunkPosition)) void {
		var alwaysViewThroughMask: [chunk.chunkSize][chunk.chunkSize]u32 = undefined;
		@memset(std.mem.asBytes(&alwaysViewThroughMask), 0);
		var alwaysViewThroughMask2: [chunk.chunkSize][chunk.chunkSize]u32 = undefined;
		var canSeeNeighbor: [6][chunk.chunkSize][chunk.chunkSize]u32 = undefined;
		@memset(std.mem.asBytes(&canSeeNeighbor), 0);
		var canSeeAllNeighbors: [chunk.chunkSize][chunk.chunkSize]u32 = undefined;
		@memset(std.mem.asBytes(&canSeeAllNeighbors), 0);
		var hasFaces: [chunk.chunkSize][chunk.chunkSize]u32 = undefined;
		@memset(std.mem.asBytes(&hasFaces), 0);
		var transformMask: [chunk.chunkSize][chunk.chunkSize]u32 = undefined;
		@memset(std.mem.asBytes(&transformMask), 0);
		var hasTransformedBlocks = false;
		self.mutex.lock();

		var transparentCore: main.ListManaged(FaceData) = .init(main.stackAllocator);
		defer transparentCore.deinit();
		var opaqueCore: main.ListManaged(FaceData) = .init(main.stackAllocator);
		defer opaqueCore.deinit();
		var transparentOptional: main.ListManaged(FaceData) = .init(main.stackAllocator);
		defer transparentOptional.deinit();
		var opaqueOptional: main.ListManaged(FaceData) = .init(main.stackAllocator);
		defer opaqueOptional.deinit();

		const OcclusionInfo = packed struct {
			canSeeNeighbor: u6 = 0,
			canSeeAllNeighbors: bool = false,
			hasExternalQuads: bool = false,
			hasInternalQuads: bool = false,
			alwaysViewThrough: bool = false,
		};
		var paletteCache = main.stackAllocator.alloc(OcclusionInfo, self.chunk.data.palette().len);
		defer main.stackAllocator.free(paletteCache);
		for (0..self.chunk.data.palette().len) |i| {
			const block = self.chunk.data.palette()[i].load(.unordered);
			const model = blocks.meshes.model(block).model();
			var result: OcclusionInfo = .{};
			if (model.noNeighborsOccluded or block.viewThrough()) {
				result.canSeeAllNeighbors = true;
			} else if (!model.allNeighborsOccluded) {
				for (chunk.Neighbor.iterable) |neighbor| {
					if (!model.isNeighborOccluded[neighbor.toInt()]) {
						result.canSeeNeighbor |= neighbor.bitMask();
					}
				}
			}
			if (model.hasNeighborFacingQuads) {
				result.hasExternalQuads = true;
			}
			if (model.internalQuads.len != 0) {
				result.hasInternalQuads = true;
			}
			result.alwaysViewThrough = block.alwaysViewThrough() and block.opaqueVariant() != block.typ;
			paletteCache[i] = result;
		}
		// Generate the bitMasks:
		for (0..chunk.chunkVolume) |index| {
			const pos = chunk.BlockPos.fromIndex(@intCast(index));
			const paletteId = self.chunk.data.impl.raw.data.getValue(index);
			const occlusionInfo = paletteCache[paletteId];
			const setBit = @as(u32, 1) << pos.z;
			if (occlusionInfo.alwaysViewThrough or (!occlusionInfo.canSeeAllNeighbors and occlusionInfo.canSeeNeighbor == 0)) {
				alwaysViewThroughMask[pos.x][pos.y] |= setBit;
			}
		}
		const initialAlwaysViewThroughMask = alwaysViewThroughMask;
		const depthFilteredViewThroughMask = blk: {
			var a = &alwaysViewThroughMask;
			var b = &alwaysViewThroughMask2;
			for (0..main.settings.leavesQuality) |_| {
				for (0..chunk.chunkSize) |_x| {
					const x: u5 = @intCast(_x);
					for (0..chunk.chunkSize) |_y| {
						const y: u5 = @intCast(_y);
						var mask = a[x][y];
						mask &= mask << 1;
						mask &= mask >> 1;
						if (x == 0) mask = 0 else mask &= a[x - 1][y];
						if (x == chunk.chunkSize - 1) mask = 0 else mask &= a[x + 1][y];
						if (y == 0) mask = 0 else mask &= a[x][y - 1];
						if (y == chunk.chunkSize - 1) mask = 0 else mask &= a[x][y + 1];
						b[x][y] = mask;
					}
				}
				const swap = a;
				a = b;
				b = swap;
			}
			break :blk a;
		};
		for (0..chunk.chunkVolume) |index| {
			const pos = chunk.BlockPos.fromIndex(@intCast(index));
			const paletteId = self.chunk.data.impl.raw.data.getValue(index);
			const occlusionInfo = paletteCache[paletteId];
			const setBit = @as(u32, 1) << pos.z;
			if (depthFilteredViewThroughMask[pos.x][pos.y] & setBit != 0) {} else if (occlusionInfo.canSeeAllNeighbors) {
				canSeeAllNeighbors[pos.x][pos.y] |= setBit;
			} else if (occlusionInfo.canSeeNeighbor != 0) {
				for (chunk.Neighbor.iterable) |neighbor| {
					if (occlusionInfo.canSeeNeighbor & neighbor.bitMask() != 0) {
						canSeeNeighbor[neighbor.toInt()][pos.x][pos.y] |= setBit;
					}
				}
			}
			if (occlusionInfo.hasExternalQuads) {
				hasFaces[pos.x][pos.y] |= setBit;
			}
			if (occlusionInfo.hasInternalQuads) {
				const block = self.chunk.data.palette()[paletteId].load(.unordered);
				if (blocks.meshes.hasRandomTransform(block)) {
					transformMask[pos.x][pos.y] |= setBit;
					hasTransformedBlocks = true;
				}
				if (block.transparent()) {
					appendInternalQuads(block, pos, false, &transparentCore);
				} else {
					appendInternalQuads(block, pos, false, &opaqueCore);
				}
			}
		}
		// Generate the meshes:
		{
			const neighbor = chunk.Neighbor.dirNegX;
			for (1..chunk.chunkSize) |x| {
				for (0..chunk.chunkSize) |y| {
					var bitMask = hasFaces[x][y] & (canSeeNeighbor[comptime neighbor.reverse().toInt()][x - 1][y] | canSeeAllNeighbors[x - 1][y]);
					while (bitMask != 0) {
						const z: u5 = @intCast(@ctz(bitMask));
						const pos: chunk.BlockPos = .fromCoords(@intCast(x), @intCast(y), z);
						const neighborPos: chunk.BlockPos = .fromCoords(@intCast(x - 1), @intCast(y), z);
						const setBit = @as(u32, 1) << z;
						bitMask &= ~setBit;
						var block = self.chunk.data.getValue(pos.toIndex());
						if (depthFilteredViewThroughMask[x][y] & setBit != 0) block.typ = block.opaqueVariant();
						if (block.viewThrough() and !block.alwaysViewThrough()) { // Needs to check the neighbor block
							const neighborBlock = self.chunk.data.getValue(neighborPos.toIndex());
							if (block == neighborBlock) continue;
						}
						if (block.transparent()) {
							if (block.hasBackFace()) {
								appendNeighborFacingQuads(block, neighbor.reverse(), pos, true, &transparentCore);
							}
							appendNeighborFacingQuads(block, neighbor, neighborPos, false, &transparentCore);
						} else {
							appendNeighborFacingQuads(block, neighbor, neighborPos, false, if (initialAlwaysViewThroughMask[x - 1][y] & setBit != 0) &opaqueOptional else &opaqueCore);
						}
					}
				}
			}
		}
		{
			const neighbor = chunk.Neighbor.dirPosX;
			for (0..chunk.chunkSize - 1) |x| {
				for (0..chunk.chunkSize) |y| {
					var bitMask = hasFaces[x][y] & (canSeeNeighbor[comptime neighbor.reverse().toInt()][x + 1][y] | canSeeAllNeighbors[x + 1][y]);
					while (bitMask != 0) {
						const z: u5 = @intCast(@ctz(bitMask));
						const pos: chunk.BlockPos = .fromCoords(@intCast(x), @intCast(y), z);
						const neighborPos: chunk.BlockPos = .fromCoords(@intCast(x + 1), @intCast(y), z);
						const setBit = @as(u32, 1) << z;
						bitMask &= ~setBit;
						var block = self.chunk.data.getValue(pos.toIndex());
						if (depthFilteredViewThroughMask[x][y] & setBit != 0) block.typ = block.opaqueVariant();
						if (block.viewThrough() and !block.alwaysViewThrough()) { // Needs to check the neighbor block
							const neighborBlock = self.chunk.data.getValue(neighborPos.toIndex());
							if (block == neighborBlock) continue;
						}
						if (block.transparent()) {
							if (block.hasBackFace()) {
								appendNeighborFacingQuads(block, neighbor.reverse(), pos, true, &transparentCore);
							}
							appendNeighborFacingQuads(block, neighbor, neighborPos, false, &transparentCore);
						} else {
							appendNeighborFacingQuads(block, neighbor, neighborPos, false, if (initialAlwaysViewThroughMask[x + 1][y] & setBit != 0) &opaqueOptional else &opaqueCore);
						}
					}
				}
			}
		}
		{
			const neighbor = chunk.Neighbor.dirNegY;
			for (0..chunk.chunkSize) |x| {
				for (1..chunk.chunkSize) |y| {
					var bitMask = hasFaces[x][y] & (canSeeNeighbor[comptime neighbor.reverse().toInt()][x][y - 1] | canSeeAllNeighbors[x][y - 1]);
					while (bitMask != 0) {
						const z: u5 = @intCast(@ctz(bitMask));
						const pos: chunk.BlockPos = .fromCoords(@intCast(x), @intCast(y), z);
						const neighborPos: chunk.BlockPos = .fromCoords(@intCast(x), @intCast(y - 1), z);
						const setBit = @as(u32, 1) << z;
						bitMask &= ~setBit;
						var block = self.chunk.data.getValue(pos.toIndex());
						if (depthFilteredViewThroughMask[x][y] & setBit != 0) block.typ = block.opaqueVariant();
						if (block.viewThrough() and !block.alwaysViewThrough()) { // Needs to check the neighbor block
							const neighborBlock = self.chunk.data.getValue(neighborPos.toIndex());
							if (block == neighborBlock) continue;
						}
						if (block.transparent()) {
							if (block.hasBackFace()) {
								appendNeighborFacingQuads(block, neighbor.reverse(), pos, true, &transparentCore);
							}
							appendNeighborFacingQuads(block, neighbor, neighborPos, false, &transparentCore);
						} else {
							appendNeighborFacingQuads(block, neighbor, neighborPos, false, if (initialAlwaysViewThroughMask[x][y - 1] & setBit != 0) &opaqueOptional else &opaqueCore);
						}
					}
				}
			}
		}
		{
			const neighbor = chunk.Neighbor.dirPosY;
			for (0..chunk.chunkSize) |x| {
				for (0..chunk.chunkSize - 1) |y| {
					var bitMask = hasFaces[x][y] & (canSeeNeighbor[comptime neighbor.reverse().toInt()][x][y + 1] | canSeeAllNeighbors[x][y + 1]);
					while (bitMask != 0) {
						const z: u5 = @intCast(@ctz(bitMask));
						const pos: chunk.BlockPos = .fromCoords(@intCast(x), @intCast(y), z);
						const neighborPos: chunk.BlockPos = .fromCoords(@intCast(x), @intCast(y + 1), z);
						const setBit = @as(u32, 1) << z;
						bitMask &= ~setBit;
						var block = self.chunk.data.getValue(pos.toIndex());
						if (depthFilteredViewThroughMask[x][y] & setBit != 0) block.typ = block.opaqueVariant();
						if (block.viewThrough() and !block.alwaysViewThrough()) { // Needs to check the neighbor block
							const neighborBlock = self.chunk.data.getValue(neighborPos.toIndex());
							if (block == neighborBlock) continue;
						}
						if (block.transparent()) {
							if (block.hasBackFace()) {
								appendNeighborFacingQuads(block, neighbor.reverse(), pos, true, &transparentCore);
							}
							appendNeighborFacingQuads(block, neighbor, neighborPos, false, &transparentCore);
						} else {
							appendNeighborFacingQuads(block, neighbor, neighborPos, false, if (initialAlwaysViewThroughMask[x][y + 1] & setBit != 0) &opaqueOptional else &opaqueCore);
						}
					}
				}
			}
		}
		{
			const neighbor = chunk.Neighbor.dirDown;
			for (0..chunk.chunkSize) |x| {
				for (0..chunk.chunkSize) |y| {
					var bitMask = hasFaces[x][y] & (canSeeNeighbor[comptime neighbor.reverse().toInt()][x][y] | canSeeAllNeighbors[x][y]) << 1;
					while (bitMask != 0) {
						const z: u5 = @intCast(@ctz(bitMask));
						const pos: chunk.BlockPos = .fromCoords(@intCast(x), @intCast(y), z);
						const neighborPos: chunk.BlockPos = .fromCoords(@intCast(x), @intCast(y), z - 1);
						const setBit = @as(u32, 1) << z;
						bitMask &= ~setBit;
						var block = self.chunk.data.getValue(pos.toIndex());
						if (depthFilteredViewThroughMask[x][y] & setBit != 0) block.typ = block.opaqueVariant();
						if (block.viewThrough() and !block.alwaysViewThrough()) { // Needs to check the neighbor block
							const neighborBlock = self.chunk.data.getValue(neighborPos.toIndex());
							if (block == neighborBlock) continue;
						}
						if (block.transparent()) {
							if (block.hasBackFace()) {
								appendNeighborFacingQuads(block, neighbor.reverse(), pos, true, &transparentCore);
							}
							appendNeighborFacingQuads(block, neighbor, neighborPos, false, &transparentCore);
						} else {
							appendNeighborFacingQuads(block, neighbor, neighborPos, false, if (initialAlwaysViewThroughMask[x][y] << 1 & setBit != 0) &opaqueOptional else &opaqueCore);
						}
					}
				}
			}
		}
		{
			const neighbor = chunk.Neighbor.dirUp;
			for (0..chunk.chunkSize) |x| {
				for (0..chunk.chunkSize) |y| {
					var bitMask = hasFaces[x][y] & (canSeeNeighbor[comptime neighbor.reverse().toInt()][x][y] | canSeeAllNeighbors[x][y]) >> 1;
					while (bitMask != 0) {
						const z: u5 = @intCast(@ctz(bitMask));
						const pos: chunk.BlockPos = .fromCoords(@intCast(x), @intCast(y), z);
						const neighborPos: chunk.BlockPos = .fromCoords(@intCast(x), @intCast(y), z + 1);
						const setBit = @as(u32, 1) << z;
						bitMask &= ~setBit;
						var block = self.chunk.data.getValue(pos.toIndex());
						if (depthFilteredViewThroughMask[x][y] & setBit != 0) block.typ = block.opaqueVariant();
						if (block.viewThrough() and !block.alwaysViewThrough()) { // Needs to check the neighbor block
							const neighborBlock = self.chunk.data.getValue(neighborPos.toIndex());
							if (block == neighborBlock) continue;
						}
						if (block.transparent()) {
							if (block.hasBackFace()) {
								appendNeighborFacingQuads(block, neighbor.reverse(), pos, true, &transparentCore);
							}
							appendNeighborFacingQuads(block, neighbor, neighborPos, false, &transparentCore);
						} else {
							appendNeighborFacingQuads(block, neighbor, neighborPos, false, if (initialAlwaysViewThroughMask[x][y] >> 1 & setBit != 0) &opaqueOptional else &opaqueCore);
						}
					}
				}
			}
		}

		self.mutex.unlock();

		{
			self.meshUploadMutex.lock();
			defer self.meshUploadMutex.unlock();
			self.transformMask = main.globalAllocator.realloc(self.transformMask, if (hasTransformedBlocks) chunk.chunkSize*chunk.chunkSize else 0);
			if (hasTransformedBlocks) @memcpy(self.transformMask, @as(*const [chunk.chunkSize*chunk.chunkSize]u32, @ptrCast(&transformMask)));
		}

		self.replaceRanges(.core, opaqueCore.items, transparentCore.items);
		self.replaceRanges(.optional, opaqueOptional.items, transparentOptional.items);

		self.finishNeighbors(lightRefreshList);
	}

	fn finishNeighbors(self: *ChunkMesh, lightRefreshList: *main.ListManaged(chunk.ChunkPosition)) void {
		for (chunk.Neighbor.iterable) |neighbor| {
			const nullNeighborMesh = mesh_storage.getNeighbor(self.pos, self.pos.voxelSize, neighbor);
			if (nullNeighborMesh) |neighborMesh| sameLodBlock: {
				std.debug.assert(neighborMesh != self);
				deadlockFreeDoubleLock(&self.mutex, &neighborMesh.mutex);
				defer self.mutex.unlock();
				defer neighborMesh.mutex.unlock();
				if (self.lastNeighborsSameLod[neighbor.toInt()] == neighborMesh) break :sameLodBlock;
				self.lastNeighborsSameLod[neighbor.toInt()] = neighborMesh;
				neighborMesh.lastNeighborsSameLod[neighbor.reverse().toInt()] = self;

				var transparentSelf: main.ListManaged(FaceData) = .init(main.stackAllocator);
				defer transparentSelf.deinit();
				var opaqueSelf: main.ListManaged(FaceData) = .init(main.stackAllocator);
				defer opaqueSelf.deinit();
				var transparentNeighbor: main.ListManaged(FaceData) = .init(main.stackAllocator);
				defer transparentNeighbor.deinit();
				var opaqueNeighbor: main.ListManaged(FaceData) = .init(main.stackAllocator);
				defer opaqueNeighbor.deinit();

				const x3: i32 = if (neighbor.isPositive()) chunk.chunkMask else 0;
				var x1: i32 = 0;
				while (x1 < chunk.chunkSize) : (x1 += 1) {
					var x2: i32 = 0;
					while (x2 < chunk.chunkSize) : (x2 += 1) {
						var x: i32 = undefined;
						var y: i32 = undefined;
						var z: i32 = undefined;
						if (neighbor.relX() != 0) {
							x = x3;
							y = x1;
							z = x2;
						} else if (neighbor.relY() != 0) {
							x = x1;
							y = x3;
							z = x2;
						} else {
							x = x2;
							y = x1;
							z = x3;
						}
						const pos: chunk.BlockPos = .fromCoords(@intCast(x), @intCast(y), @intCast(z));
						const neighborPos, _ = pos.neighbor(neighbor);
						var block = self.chunk.data.getValue(pos.toIndex());
						if (settings.leavesQuality == 0) block.typ = block.opaqueVariant();
						var otherBlock = neighborMesh.chunk.data.getValue(neighborPos.toIndex());
						if (settings.leavesQuality == 0) otherBlock.typ = otherBlock.opaqueVariant();
						if (canBeSeenThroughOtherBlock(block, otherBlock, neighbor)) {
							if (block.transparent()) {
								if (block.hasBackFace()) {
									appendNeighborFacingQuads(block, neighbor.reverse(), pos, true, &transparentSelf);
								}
								appendNeighborFacingQuads(block, neighbor, neighborPos, false, &transparentNeighbor);
							} else {
								appendNeighborFacingQuads(block, neighbor, neighborPos, false, &opaqueNeighbor);
							}
						}
						if (canBeSeenThroughOtherBlock(otherBlock, block, neighbor.reverse())) {
							if (otherBlock.transparent()) {
								if (otherBlock.hasBackFace()) {
									appendNeighborFacingQuads(otherBlock, neighbor, neighborPos, true, &transparentNeighbor);
								}
								appendNeighborFacingQuads(otherBlock, neighbor.reverse(), pos, false, &transparentSelf);
							} else {
								appendNeighborFacingQuads(otherBlock, neighbor.reverse(), pos, false, &opaqueSelf);
							}
						}
					}
				}
				self.replaceRanges(.neighbor(neighbor), opaqueSelf.items, transparentSelf.items);
				neighborMesh.replaceRanges(.neighbor(neighbor.reverse()), opaqueNeighbor.items, transparentNeighbor.items);

				_ = neighborMesh.needsLightRefresh.store(true, .release);
				lightRefreshList.append(neighborMesh.pos);
			} else {
				self.mutex.lock();
				defer self.mutex.unlock();
				if (self.lastNeighborsSameLod[neighbor.toInt()] != null) {
					self.replaceRanges(.neighbor(neighbor), &.{}, &.{});
					self.lastNeighborsSameLod[neighbor.toInt()] = null;
				}
			}
			// lod border:
			if (self.pos.voxelSize == @as(u31, 1) << settings.highestLod) continue;
			const neighborMesh = mesh_storage.getNeighbor(self.pos, 2*self.pos.voxelSize, neighbor) orelse {
				self.mutex.lock();
				defer self.mutex.unlock();
				if (self.lastNeighborsHigherLod[neighbor.toInt()] != null) {
					self.replaceRanges(.neighborLod(neighbor), &.{}, &.{});
					self.lastNeighborsHigherLod[neighbor.toInt()] = null;
				}
				continue;
			};
			deadlockFreeDoubleLock(&self.mutex, &neighborMesh.mutex);
			defer self.mutex.unlock();
			defer neighborMesh.mutex.unlock();
			if (self.lastNeighborsHigherLod[neighbor.toInt()] == neighborMesh) continue;
			self.lastNeighborsHigherLod[neighbor.toInt()] = neighborMesh;

			var transparentSelf: main.ListManaged(FaceData) = .init(main.stackAllocator);
			defer transparentSelf.deinit();
			var opaqueSelf: main.ListManaged(FaceData) = .init(main.stackAllocator);
			defer opaqueSelf.deinit();

			const x3: i32 = if (neighbor.isPositive()) chunk.chunkMask else 0;
			const offsetX = @divExact(self.pos.wx, self.pos.voxelSize) & chunk.chunkSize;
			const offsetY = @divExact(self.pos.wy, self.pos.voxelSize) & chunk.chunkSize;
			const offsetZ = @divExact(self.pos.wz, self.pos.voxelSize) & chunk.chunkSize;
			var x1: i32 = 0;
			while (x1 < chunk.chunkSize) : (x1 += 1) {
				var x2: i32 = 0;
				while (x2 < chunk.chunkSize) : (x2 += 1) {
					var x: i32 = undefined;
					var y: i32 = undefined;
					var z: i32 = undefined;
					if (neighbor.relX() != 0) {
						x = x3;
						y = x1;
						z = x2;
					} else if (neighbor.relY() != 0) {
						x = x1;
						y = x3;
						z = x2;
					} else {
						x = x2;
						y = x1;
						z = x3;
					}
					const pos: chunk.BlockPos = .fromCoords(@intCast(x), @intCast(y), @intCast(z));
					const otherX = (x +% neighbor.relX() +% offsetX >> 1) & chunk.chunkMask;
					const otherY = (y +% neighbor.relY() +% offsetY >> 1) & chunk.chunkMask;
					const otherZ = (z +% neighbor.relZ() +% offsetZ >> 1) & chunk.chunkMask;
					const neighborPos: chunk.BlockPos = .fromCoords(@intCast(otherX), @intCast(otherY), @intCast(otherZ));
					var block = self.chunk.data.getValue(pos.toIndex());
					if (settings.leavesQuality == 0) block.typ = block.opaqueVariant();
					var otherBlock = neighborMesh.chunk.data.getValue(neighborPos.toIndex());
					if (settings.leavesQuality == 0) otherBlock.typ = otherBlock.opaqueVariant();
					if (canBeSeenThroughOtherBlock(otherBlock, block, neighbor.reverse())) {
						if (otherBlock.transparent()) {
							appendNeighborFacingQuads(otherBlock, neighbor.reverse(), pos, false, &transparentSelf);
						} else {
							appendNeighborFacingQuads(otherBlock, neighbor.reverse(), pos, false, &opaqueSelf);
						}
					}
					if (block.hasBackFace()) {
						if (canBeSeenThroughOtherBlock(block, otherBlock, neighbor)) {
							appendNeighborFacingQuads(block, neighbor.reverse(), pos, true, &transparentSelf);
						}
					}
				}
			}
			self.replaceRanges(.neighborLod(neighbor), opaqueSelf.items, transparentSelf.items);
		}
		self.mutex.lock();
		defer self.mutex.unlock();
		_ = self.needsLightRefresh.swap(false, .acq_rel);
		self.finishData();
		mesh_storage.finishMesh(self.pos);
	}

	fn deadlockFreeDoubleLock(m1: *main.utils.Mutex, m2: *main.utils.Mutex) void {
		if (@intFromPtr(m1) < @intFromPtr(m2)) {
			m1.lock();
			m2.lock();
		} else {
			m2.lock();
			m1.lock();
		}
	}

	// --------------------------------------------------------------------------------------------
	// MARK: block updates
	// --------------------------------------------------------------------------------------------

	fn updateBlockLight(self: *ChunkMesh, pos: chunk.BlockPos, newBlock: Block, lightRefreshList: *main.ListManaged(chunk.ChunkPosition)) void {
		for (self.lightingData[0..]) |lightingData| {
			lightingData.propagateLightsDestructive(&.{pos}, lightRefreshList);
		}
		if (newBlock.light() != 0) {
			self.lightingData[0].propagateLights(&.{pos}, false, lightRefreshList);
		}
	}

	fn updateBlockLightAndMesh(self: *ChunkMesh, blockUpdatePos: Vec3i, lightRefreshList: *main.ListManaged(chunk.ChunkPosition), regenerateMeshList: *main.ListManaged(*ChunkMesh)) void {
		const blockPos = chunk.BlockPos.fromWorldCoords(blockUpdatePos[0], blockUpdatePos[1], blockUpdatePos[2]);
		self.mutex.lock();
		var newBlock = self.chunk.data.getValue(blockPos.toIndex());
		self.mutex.unlock();

		var neighborBlocks: [6]Block = @splat(.{.typ = 0, .data = 0});

		for (chunk.Neighbor.iterable) |neighbor| {
			const neighborPos, const chunkLocation = blockPos.neighbor(neighbor);

			if (chunkLocation == .inNeighborChunk) {
				const neighborChunkMesh = mesh_storage.getNeighbor(self.pos, self.pos.voxelSize, neighbor) orelse continue;

				neighborChunkMesh.mutex.lock();
				var neighborBlock = neighborChunkMesh.chunk.data.getValue(neighborPos.toIndex());

				if (neighborBlock.mode().dependsOnNeighbors and neighborBlock.mode().updateData(&neighborBlock, neighbor.reverse(), newBlock)) {
					neighborChunkMesh.chunk.data.setValue(neighborPos.toIndex(), neighborBlock);
					neighborChunkMesh.mutex.unlock();
					neighborChunkMesh.updateBlockLight(neighborPos, neighborBlock, lightRefreshList);
					appendIfNotContained(regenerateMeshList, neighborChunkMesh);
					neighborChunkMesh.mutex.lock();
				}
				neighborChunkMesh.mutex.unlock();
				neighborBlocks[neighbor.toInt()] = neighborBlock;
			} else {
				self.mutex.lock();
				var neighborBlock = self.chunk.data.getValue(neighborPos.toIndex());
				if (neighborBlock.mode().dependsOnNeighbors and neighborBlock.mode().updateData(&neighborBlock, neighbor.reverse(), newBlock)) {
					self.chunk.data.setValue(neighborPos.toIndex(), neighborBlock);
					self.updateBlockLight(neighborPos, neighborBlock, lightRefreshList);
				}
				self.mutex.unlock();
				neighborBlocks[neighbor.toInt()] = neighborBlock;
			}
		}
		if (newBlock.mode().dependsOnNeighbors) {
			for (chunk.Neighbor.iterable) |neighbor| {
				_ = newBlock.mode().updateData(&newBlock, neighbor, neighborBlocks[neighbor.toInt()]);
			}
		}

		self.updateBlockLight(blockPos, newBlock, lightRefreshList);

		self.mutex.lock();
		// Update neighbor chunks:
		if (blockPos.x == 0) {
			self.lastNeighborsHigherLod[chunk.Neighbor.dirNegX.toInt()] = null;
			self.lastNeighborsSameLod[chunk.Neighbor.dirNegX.toInt()] = null;
		} else if (blockPos.x == 31) {
			self.lastNeighborsHigherLod[chunk.Neighbor.dirPosX.toInt()] = null;
			self.lastNeighborsSameLod[chunk.Neighbor.dirPosX.toInt()] = null;
		}
		if (blockPos.y == 0) {
			self.lastNeighborsHigherLod[chunk.Neighbor.dirNegY.toInt()] = null;
			self.lastNeighborsSameLod[chunk.Neighbor.dirNegY.toInt()] = null;
		} else if (blockPos.y == 31) {
			self.lastNeighborsHigherLod[chunk.Neighbor.dirPosY.toInt()] = null;
			self.lastNeighborsSameLod[chunk.Neighbor.dirPosY.toInt()] = null;
		}
		if (blockPos.z == 0) {
			self.lastNeighborsHigherLod[chunk.Neighbor.dirDown.toInt()] = null;
			self.lastNeighborsSameLod[chunk.Neighbor.dirDown.toInt()] = null;
		} else if (blockPos.z == 31) {
			self.lastNeighborsHigherLod[chunk.Neighbor.dirUp.toInt()] = null;
			self.lastNeighborsSameLod[chunk.Neighbor.dirUp.toInt()] = null;
		}
		self.mutex.unlock();

		appendIfNotContained(regenerateMeshList, self);
	}

	fn appendIfNotContained(list: *main.ListManaged(*ChunkMesh), mesh: *ChunkMesh) void {
		for (list.items) |other| {
			if (other == mesh) {
				return;
			}
		}
		list.append(mesh);
	}

	pub fn updateBlock(self: *ChunkMesh, blockUpdate: mesh_storage.BlockUpdate) void {
		const blockPos = chunk.BlockPos.fromWorldCoords(blockUpdate.pos[0], blockUpdate.pos[1], blockUpdate.pos[2]);
		var newBlock = blockUpdate.newBlock;
		self.mutex.lock();
		const oldBlock = self.chunk.data.getValue(blockPos.toIndex());

		if (oldBlock == newBlock) {
			if (newBlock.blockEntity()) |blockEntity| {
				var reader = main.utils.BinaryReader.init(blockUpdate.blockEntityData);
				blockEntity.updateClientData(blockUpdate.pos, self.chunk, .{.update = &reader}) catch |err| {
					std.log.err("Got error {s} while trying to apply block entity data {any} in position {} for block {s}", .{@errorName(err), blockUpdate.blockEntityData, blockUpdate.pos, newBlock.id()});
				};
			}
			self.mutex.unlock();
			return;
		}

		if (oldBlock.blockEntity()) |blockEntity| {
			blockEntity.updateClientData(blockUpdate.pos, self.chunk, .remove) catch |err| {
				std.log.err("Got error {s} while trying to remove entity data in position {} for block {s}", .{@errorName(err), blockUpdate.pos, oldBlock.id()});
			};
		}

		self.chunk.data.setValue(blockPos.toIndex(), newBlock);

		self.blockUpdateQueue.pushBack(blockUpdate.pos);
		if (self.blockUpdateQueue.len == 1) {
			BlockUpdateTask.schedule(self.pos);
		}
		self.mutex.unlock();
	}
	const BlockUpdateTask = struct {
		pos: chunk.ChunkPosition,

		pub const vtable = main.utils.ThreadPool.VTable{
			.getPriority = main.meta.castFunctionSelfToAnyopaque(getPriority),
			.isStillNeeded = main.meta.castFunctionSelfToAnyopaque(isStillNeeded),
			.run = main.meta.castFunctionSelfToAnyopaque(run),
			.clean = main.meta.castFunctionSelfToAnyopaque(clean),
			.taskType = .blockUpdate,
		};

		pub fn schedule(pos: chunk.ChunkPosition) void {
			const task = main.globalAllocator.create(BlockUpdateTask);
			task.* = .{
				.pos = pos,
			};
			main.threadPool.addTask(task, &vtable);
		}

		pub fn getPriority(self: *BlockUpdateTask) f32 {
			return 1000000 + self.pos.getPriority(game.player.getPosBlocking()); // TODO: This is called in loop, find a way to do this without calling the mutex every time.
		}

		pub fn isStillNeeded(_: *BlockUpdateTask) bool {
			if (main.game.world == null or main.game.world.?.paused) return false;
			return true;
		}

		pub fn run(self: *BlockUpdateTask) void {
			defer main.globalAllocator.destroy(self);

			var lightRefreshList: main.ListManaged(chunk.ChunkPosition) = .init(main.stackAllocator);
			defer lightRefreshList.deinit();

			var regenerateMeshList: main.ListManaged(*ChunkMesh) = .init(main.stackAllocator);
			defer regenerateMeshList.deinit();

			{
				const mesh = mesh_storage.getMesh(self.pos) orelse return;

				while (true) {
					const blockUpdatePos = blk: {
						mesh.mutex.lock();
						defer mesh.mutex.unlock();
						break :blk mesh.blockUpdateQueue.popFront() orelse break;
					};

					mesh.updateBlockLightAndMesh(blockUpdatePos, &lightRefreshList, &regenerateMeshList);
				}
			}

			for (regenerateMeshList.items) |mesh| {
				mesh.generateMesh(&lightRefreshList);
			}
			for (lightRefreshList.items) |pos| {
				ChunkMesh.scheduleLightRefresh(pos);
			}
			for (regenerateMeshList.items) |mesh| {
				mesh_storage.addToUpdateList(mesh);
			}
		}

		pub fn clean(self: *BlockUpdateTask) void {
			main.globalAllocator.destroy(self);
		}
	};

	// --------------------------------------------------------------------------------------------
	// MARK: light refresh
	// --------------------------------------------------------------------------------------------

	pub fn scheduleLightRefresh(pos: chunk.ChunkPosition) void {
		if (mesh_storage.getMesh(pos)) |mesh| {
			mesh.needsLightRefresh.store(true, .release);
		}
		LightRefreshTask.schedule(pos);
	}
	const LightRefreshTask = struct {
		pos: chunk.ChunkPosition,

		pub const vtable = main.utils.ThreadPool.VTable{
			.getPriority = main.meta.castFunctionSelfToAnyopaque(getPriority),
			.isStillNeeded = main.meta.castFunctionSelfToAnyopaque(isStillNeeded),
			.run = main.meta.castFunctionSelfToAnyopaque(run),
			.clean = main.meta.castFunctionSelfToAnyopaque(clean),
			.taskType = .misc,
		};

		pub fn schedule(pos: chunk.ChunkPosition) void {
			const task = main.globalAllocator.create(LightRefreshTask);
			task.* = .{
				.pos = pos,
			};
			main.threadPool.addTask(task, &vtable);
		}

		pub fn getPriority(_: *LightRefreshTask) f32 {
			return 1000000;
		}

		pub fn isStillNeeded(_: *LightRefreshTask) bool {
			if (main.game.world == null or main.game.world.?.paused) return false;
			return true;
		}

		pub fn run(self: *LightRefreshTask) void {
			defer main.globalAllocator.destroy(self);
			const mesh = mesh_storage.getMesh(self.pos) orelse return;
			if (mesh.needsLightRefresh.swap(false, .acq_rel)) {
				mesh.mutex.lock();
				mesh.finishData();
				mesh.mutex.unlock();
				mesh_storage.addToUpdateList(mesh);
			}
		}

		pub fn clean(self: *LightRefreshTask) void {
			main.globalAllocator.destroy(self);
		}
	};

	pub fn finishData(self: *ChunkMesh) void {
		self.mutex.assertLocked();

		var lightList: main.ListManaged(u32) = .init(main.stackAllocator);
		defer lightList.deinit();
		var lightMap = std.AutoHashMap([4]u32, u16).init(main.stackAllocator.allocator);
		defer lightMap.deinit();

		{
			self.meshUploadMutex.lock();
			defer self.meshUploadMutex.unlock();
			self.opaqueMesh.finish(self, &lightList, &lightMap);
			self.transparentMesh.finish(self, &lightList, &lightMap);

			self.lightList = main.globalAllocator.realloc(self.lightList, lightList.items.len);
			@memcpy(self.lightList, lightList.items);
			self.finishedLightingMeshData = true;
		}

		self.min = @min(self.opaqueMesh.min, self.transparentMesh.min);
		self.max = @max(self.opaqueMesh.max, self.transparentMesh.max);
	}

	// --------------------------------------------------------------------------------------------
	// MARK: data upload
	// --------------------------------------------------------------------------------------------

	pub fn uploadData(self: *ChunkMesh) void {
		if (!self.meshUploadMutex.tryLock()) return;
		defer self.meshUploadMutex.unlock();
		if (!self.finishedLightingMeshData) return;

		self.opaqueMesh.uploadData(self.isNeighborLod);
		self.transparentMesh.uploadData(self.isNeighborLod);
		self.updateTransparencyDataAfterMeshUpload();

		lightBuffers[std.math.log2_int(u32, self.pos.voxelSize)].uploadData(self.lightList, &self.lightAllocation);
		if (self.transformMask.len != 0) {
			transformMaskBuffer.uploadData(self.transformMask, &self.transformMaskAllocation);
		} else {
			transformMaskBuffer.free(self.transformMaskAllocation);
			self.transformMaskAllocation = .{.start = 0, .len = 0};
		}

		self.uploadChunkPosition();
	}

	fn uploadChunkPosition(self: *ChunkMesh) void {
		chunkBuffer.uploadData(&.{ChunkData{
			.position = .{self.pos.wx, self.pos.wy, self.pos.wz},
			.voxelSize = self.pos.voxelSize,
			.lightStart = self.lightAllocation.start,
			.transformMaskStart = if (self.transformMask.len != 0) self.transformMaskAllocation.start else 0xffffffff,
			.vertexStartOpaque = self.opaqueMesh.bufferAllocation.start*4,
			.faceCountsByNormalOpaque = self.opaqueMesh.byNormalCount,
			.vertexStartTransparent = self.transparentMesh.bufferAllocation.start*4,
			.vertexCountTransparent = self.transparentMesh.bufferAllocation.len*6,
			.min = self.min,
			.max = self.max,
			.visibilityState = 0,
			.oldVisibilityState = 0,
		}}, &self.chunkAllocation);
	}

	// --------------------------------------------------------------------------------------------
	// MARK: rendering
	// --------------------------------------------------------------------------------------------

	pub fn prepareRendering(self: *ChunkMesh, chunkLists: *[main.settings.highestSupportedLod + 1]main.ListManaged(u32)) void {
		if (self.opaqueMesh.vertexCount == 0) return;

		chunkLists[std.math.log2_int(u32, self.pos.voxelSize)].append(self.chunkAllocation.start);

		quadsDrawn += self.opaqueMesh.vertexCount/6;
	}

	fn updateTransparencyDataAfterMeshUpload(self: *ChunkMesh) void {
		self.meshUploadMutex.assertLocked();
		var len: usize = 0;
		const coreList = self.transparentMesh.completeList.getRange(.core);
		len += coreList.len;
		var list: [6][]FaceData = undefined;
		for (0..6) |i| {
			if (!self.isNeighborLod[i]) {
				list[i] = self.transparentMesh.completeList.getRange(.neighbor(@fromBackingInt(@intCast(i))));
			} else {
				list[i] = self.transparentMesh.completeList.getRange(.neighborLod(@fromBackingInt(@intCast(i))));
			}
			len += list[i].len;
		}
		self.currentSorting = main.globalAllocator.realloc(self.currentSorting, len);
		self.sortingOutputBuffer = main.globalAllocator.realloc(self.sortingOutputBuffer, len + self.blockBreakingFaces.items.len);
		for (0..coreList.len) |i| {
			self.currentSorting[i].face = coreList[i];
		}
		var offset = coreList.len;
		for (0..6) |n| {
			for (0..list[n].len) |i| {
				self.currentSorting[offset + i].face = list[n][i];
			}
			offset += list[n].len;
		}
	}

	pub fn prepareTransparentRendering(self: *ChunkMesh, playerPosition: Vec3d, chunkLists: *[main.settings.highestSupportedLod + 1]main.ListManaged(u32)) void {
		if (self.transparentMesh.vertexCount == 0 and self.blockBreakingFaces.items.len == 0) return;

		var needsUpdate: bool = false;
		if (self.transparentMesh.wasChanged) {
			self.transparentMesh.wasChanged = false;
			needsUpdate = true;
		}

		var relativePos = Vec3d{
			@as(f64, @floatFromInt(self.pos.wx)) - playerPosition[0],
			@as(f64, @floatFromInt(self.pos.wy)) - playerPosition[1],
			@as(f64, @floatFromInt(self.pos.wz)) - playerPosition[2],
		}/@as(Vec3d, @splat(@as(f64, @floatFromInt(self.pos.voxelSize))));
		relativePos = @min(relativePos, @as(Vec3d, @splat(0)));
		relativePos = @max(relativePos, @as(Vec3d, @splat(-32)));
		const updatePos: Vec3i = @trunc(relativePos);
		if (@reduce(.Or, updatePos != self.lastTransparentUpdatePos)) {
			self.lastTransparentUpdatePos = updatePos;
			needsUpdate = true;
		}
		if (self.blockBreakingFacesChanged) {
			self.blockBreakingFacesChanged = false;
			self.sortingOutputBuffer = main.globalAllocator.realloc(self.sortingOutputBuffer, self.currentSorting.len + self.blockBreakingFaces.items.len);
			self.blockBreakingFacesSortingData = main.globalAllocator.realloc(self.blockBreakingFacesSortingData, self.blockBreakingFaces.items.len);
			for (0..self.blockBreakingFaces.items.len) |i| {
				self.blockBreakingFacesSortingData[i].face = self.blockBreakingFaces.items[i];
			}
			needsUpdate = true;
		}
		if (needsUpdate) {
			for (self.currentSorting) |*val| {
				val.update(
					updatePos[0],
					updatePos[1],
					updatePos[2],
				);
			}
			for (0..self.blockBreakingFaces.items.len) |i| {
				self.blockBreakingFacesSortingData[i].update(updatePos[0], updatePos[1], updatePos[2]);
			}

			// Sort by back vs front face:
			var backFaceStart: usize = 0;
			{
				var i: usize = 0;
				var culledStart: usize = self.currentSorting.len;
				while (culledStart > 0) {
					if (!self.currentSorting[culledStart - 1].shouldBeCulled) {
						break;
					}
					culledStart -= 1;
				}
				while (i < culledStart) : (i += 1) {
					if (self.currentSorting[i].shouldBeCulled) {
						culledStart -= 1;
						std.mem.swap(SortingData, &self.currentSorting[i], &self.currentSorting[culledStart]);
						while (culledStart > 0) {
							if (!self.currentSorting[culledStart - 1].shouldBeCulled) {
								break;
							}
							culledStart -= 1;
						}
					}
					if (!self.currentSorting[i].isBackFace) {
						std.mem.swap(SortingData, &self.currentSorting[i], &self.currentSorting[backFaceStart]);
						backFaceStart += 1;
					}
				}
				self.culledSortingCount = @intCast(culledStart);
			}

			// Sort it using bucket sort:
			var buckets: [34*3]u32 = undefined;
			@memset(&buckets, 0);
			for (self.blockBreakingFacesSortingData) |val| {
				buckets[34*3 - 1 - val.distance] += 1;
			}
			for (self.currentSorting[0..self.culledSortingCount]) |val| {
				buckets[34*3 - 1 - val.distance] += 1;
			}
			var prefixSum: u32 = 0;
			for (&buckets) |*val| {
				const copy = val.*;
				val.* = prefixSum;
				prefixSum += copy;
			}
			// Move it over into a new buffer:
			for (0..backFaceStart) |i| {
				const bucket = 34*3 - 1 - self.currentSorting[i].distance;
				self.sortingOutputBuffer[buckets[bucket]] = self.currentSorting[i].face;
				buckets[bucket] += 1;
			}
			// Block breaking faces should be drawn after front faces, but before the corresponding backfaces.
			for (self.blockBreakingFacesSortingData) |val| {
				const bucket = 34*3 - 1 - val.distance;
				self.sortingOutputBuffer[buckets[bucket]] = val.face;
				buckets[bucket] += 1;
			}
			for (backFaceStart..self.culledSortingCount) |i| {
				const bucket = 34*3 - 1 - self.currentSorting[i].distance;
				self.sortingOutputBuffer[buckets[bucket]] = self.currentSorting[i].face;
				buckets[bucket] += 1;
			}
			self.culledSortingCount += @intCast(self.blockBreakingFaces.items.len);
			// Upload:
			faceBuffers[self.transparentMesh.lod].uploadData(self.sortingOutputBuffer[0..self.culledSortingCount], &self.transparentMesh.bufferAllocation);
			self.uploadChunkPosition();
		}

		chunkLists[std.math.log2_int(u32, self.pos.voxelSize)].append(self.chunkAllocation.start);
		transparentQuadsDrawn += self.culledSortingCount;
	}
};
