const std = @import("std");
const Atomic = std.atomic.Value;

const blocks = @import("blocks.zig");
const chunk = @import("chunk.zig");
const entity = @import("entity.zig");
const graphics = @import("graphics.zig");
const vulkan = graphics.vulkan;
const particles = @import("particles.zig");
const game = @import("game.zig");
const World = game.World;
const itemdrop = @import("itemdrop.zig");
const main = @import("main");
const gpu_performance_measuring = main.gui.windowlist.gpu_performance_measuring;
const crosshair = main.gui.windowlist.crosshair;
const Window = main.Window;
const models = @import("models.zig");
const network = @import("network.zig");
const settings = @import("settings.zig");
const vec = @import("vec.zig");
const Vec2f = vec.Vec2f;
const Vec3i = vec.Vec3i;
const Vec3f = vec.Vec3f;
const Vec3d = vec.Vec3d;
const Vec4f = vec.Vec4f;
const Mat4f = vec.Mat4f;

const c = @import("c");

pub const chunk_meshing = @import("renderer/chunk_meshing.zig");
pub const lighting = @import("renderer/lighting.zig");
pub const mesh_storage = @import("renderer/mesh_storage.zig");

/// Time after which no more chunk meshes are created. This allows the game to run smoother on movement.
const maximumMeshTime: std.Io.Duration = .fromMilliseconds(12);
pub const zNear = 0.1;
pub const zFar = 65536.0; // TODO: Fix z-fighting problems.

var deferredRenderPassPipeline: graphics.Pipeline = undefined;
var deferredUniforms: struct {
	@"fog.color": c_int,
	@"fog.density": c_int,
	@"fog.fogLower": c_int,
	@"fog.fogHigher": c_int,
	tanXY: c_int,
	zNear: c_int,
	zFar: c_int,
	invViewMatrix: c_int,
} = undefined;
const DeferredUniforms = extern struct {
	invViewMatrix: [4][4]f32 align(16),
	tanXY: [2]f32 align(8),
	zNear: f32,
	zFar: f32,
	fog: graphics.Fog.GlslData,
};
var fakeReflectionPipeline: graphics.Pipeline = undefined;
var fakeReflectionUniforms: struct {
	normalVector: c_int,
	upVector: c_int,
	rightVector: c_int,
	frequency: c_int,
	reflectionMapSize: c_int,
} = undefined;
const FakeReflectionUniforms = extern struct {
	reflectionMapSize: f32,
	normalVector: [3]f32 align(16),
	upVector: [3]f32 align(16),
	rightVector: [3]f32 align(16),
	frequency: f32,
};

pub var activeFrameBuffer: c_uint = 0;

pub const reflectionCubeMapSize = 64;
pub var reflectionCubeMap: graphics.CubeMapTexture = undefined;

pub const worldFrameBufferFormat = c.VK_FORMAT_R16G16B16A16_SFLOAT;

pub fn init() void {
	deferredRenderPassPipeline = graphics.Pipeline.init(
		"assets/cubyz/shaders/deferred_render_pass.vert",
		"assets/cubyz/shaders/deferred_render_pass.frag",
		"",
		&deferredUniforms,
		graphics.draw.SimpleVertex2D,
		.{
			.bindings = &.{
				.sampler(3, .{.fragment = true}),
				.sampler(4, .{.fragment = true}),
				.sampler(5, .{.fragment = true}),
			},
			.rasterState = .{.cullMode = .none},
			.depthStencilState = .{.depthTest = false, .depthWrite = false},
			.blendState = .{.attachments = &.{.noBlending}, .formats = &.{.swapChain}},
			.inputAssemblyState = .{.topology = .triangleStrip},
			.pushConstantSize = @sizeOf(DeferredUniforms),
		},
	);
	fakeReflectionPipeline = graphics.Pipeline.init(
		"assets/cubyz/shaders/fake_reflection.vert",
		"assets/cubyz/shaders/fake_reflection.frag",
		"",
		&fakeReflectionUniforms,
		graphics.draw.SimpleVertex2D,
		.{
			.rasterState = .{.cullMode = .none},
			.depthStencilState = .{.depthTest = false, .depthWrite = false},
			.blendState = .{.attachments = &.{.noBlending}, .formats = &.{.{.custom = c.VK_FORMAT_R8G8B8A8_UNORM}}},
			.inputAssemblyState = .{.topology = .triangleStrip},
			.pushConstantSize = @sizeOf(FakeReflectionUniforms),
		},
	);
	worldFrameBuffer = .init(Window.width, Window.height, c.VK_FORMAT_R16G16B16A16_SFLOAT, true, .nearest, .clampToEdge);
	bloom.init();
	mesh_selection.init();
	menu_background.init();
	skybox.init();
	chunk_meshing.init();
	mesh_storage.init();
	reflectionCubeMap = .init(reflectionCubeMapSize, reflectionCubeMapSize);
	initReflectionCubeMap();
}

pub fn deinit() void {
	deferredRenderPassPipeline.deinit();
	fakeReflectionPipeline.deinit();
	worldFrameBuffer.deinit();
	bloom.deinit();
	mesh_selection.deinit();
	menu_background.deinit();
	skybox.deinit();
	mesh_storage.deinit();
	chunk_meshing.deinit();
	reflectionCubeMap.deinit();
}

fn initReflectionCubeMap() void {
	var framebuffer: graphics.FrameBuffer = .init(0, 0, c.VK_FORMAT_R8G8B8A8_UNORM, false, .linear, .clampToEdge);
	defer framebuffer.deinit();
	if (main.settings.launch_config.vulkanTestingMode) {
		const oldColor = framebuffer.color;
		defer framebuffer.color = oldColor;
		framebuffer.color = reflectionCubeMap.vulkanImage;

		const commandBuffer = vulkan.upload.commandBuffer();
		var fakeFrame: vulkan.Frame = undefined;
		fakeFrame.extent = .{.width = reflectionCubeMapSize, .height = reflectionCubeMapSize};
		fakeFrame.minDepth = 0;
		fakeFrame.maxDepth = 1;
		commandBuffer.bindPipeline(&fakeFrame, fakeReflectionPipeline, null);
		commandBuffer.bindVertexArray(graphics.draw.rectVao);

		for (0..6) |face| {
			framebuffer.bindAndClear(commandBuffer, .{
				.clearColor = .dontCare,
				.clearDepth = .dontCare,
				.baseArrayLayer = @intCast(face),
			});
			var uniforms: FakeReflectionUniforms = .{
				.reflectionMapSize = reflectionCubeMapSize,
				.frequency = 1,
				.normalVector = graphics.CubeMapTexture.faceNormal(face),
				.upVector = graphics.CubeMapTexture.faceUp(face),
				.rightVector = graphics.CubeMapTexture.faceRight(face),
			};
			commandBuffer.pushConstants(fakeReflectionPipeline, &uniforms);
			commandBuffer.draw(4, 0);

			commandBuffer.endRendering();
		}
		framebuffer.prepareTexturesForBinding(commandBuffer, .{});
	} else {
		c.glViewport(0, 0, reflectionCubeMapSize, reflectionCubeMapSize);
		framebuffer.bind();
		fakeReflectionPipeline.bind(null);
		c.glUniform1f(fakeReflectionUniforms.frequency, 1);
		c.glUniform1f(fakeReflectionUniforms.reflectionMapSize, reflectionCubeMapSize);
		for (0..6) |face| {
			c.glUniform3fv(fakeReflectionUniforms.normalVector, 1, @ptrCast(&graphics.CubeMapTexture.faceNormal(face)));
			c.glUniform3fv(fakeReflectionUniforms.upVector, 1, @ptrCast(&graphics.CubeMapTexture.faceUp(face)));
			c.glUniform3fv(fakeReflectionUniforms.rightVector, 1, @ptrCast(&graphics.CubeMapTexture.faceRight(face)));
			reflectionCubeMap.bindToFramebuffer(framebuffer, @intCast(face));
			graphics.draw.rectVao.bind();
			c.glDrawArrays(c.GL_TRIANGLE_STRIP, 0, 4);
		}
	}
}

var worldFrameBuffer: graphics.FrameBuffer = undefined;

pub var lastWidth: u31 = 0;
pub var lastHeight: u31 = 0;
var lastFov: f32 = 0;
pub fn updateFov(fov: f32) void {
	if (lastFov != fov) {
		lastFov = fov;
		game.projectionMatrix = Mat4f.perspective(std.math.degreesToRadians(fov), @as(f32, @floatFromInt(lastWidth))/@as(f32, @floatFromInt(lastHeight)), zNear, zFar);
	}
}
pub fn updateViewport(width: u31, height: u31) void {
	lastWidth = @trunc(@as(f32, @floatFromInt(width))*main.settings.resolutionScale);
	lastHeight = @trunc(@as(f32, @floatFromInt(height))*main.settings.resolutionScale);
	game.projectionMatrix = Mat4f.perspective(std.math.degreesToRadians(lastFov), @as(f32, @floatFromInt(lastWidth))/@as(f32, @floatFromInt(lastHeight)), zNear, zFar);
	worldFrameBuffer.deinit();
	worldFrameBuffer = .init(lastWidth, lastHeight, c.VK_FORMAT_R16G16B16A16_SFLOAT, true, .nearest, .clampToEdge);
	if (!main.settings.launch_config.vulkanTestingMode) {
		worldFrameBuffer.unbind();
	}
}

pub fn render(currentFrame: *vulkan.Frame, playerPosition: Vec3d, deltaTime: f64) void {
	// TODO: player bobbing
	// TODO: Handle colors and sun position in the world.
	std.debug.assert(game.world != null);

	const nightColor: Vec3f = .{0.3, 0.4, 0.5};
	const ambient = @max(nightColor*@as(Vec3f, @splat(settings.nightBrightness)), @as(Vec3f, @splat(game.world.?.dayTime.ambientLight)));

	itemdrop.item_display_manager.update(deltaTime);
	renderWorld(currentFrame, game.world.?, ambient, game.world.?.dayTime.fog.skyColor, playerPosition);
	const startTime = main.timestamp();
	mesh_storage.updateMeshes(startTime.addDuration(maximumMeshTime));
}

pub fn crosshairDirection(rotationMatrix: Mat4f, fovY: f32, width: u31, height: u31) Vec3f {
	// stolen code from Frustum.init
	const invRotationMatrix = rotationMatrix.transpose();
	const cameraDir = vec.xyz(invRotationMatrix.mulVec(Vec4f{0, 1, 0, 1}));
	const cameraUp = vec.xyz(invRotationMatrix.mulVec(Vec4f{0, 0, 1, 1}));
	const cameraRight = vec.xyz(invRotationMatrix.mulVec(Vec4f{1, 0, 0, 1}));

	const screenSize = Vec2f{@floatFromInt(width), @floatFromInt(height)};
	const screenCoord = (crosshair.window.pos + crosshair.window.contentSize*Vec2f{0.5, 0.5}*@as(Vec2f, @splat(crosshair.window.scale)))*@as(Vec2f, @splat(main.gui.scale*main.settings.resolutionScale));

	const halfVSide = std.math.tan(std.math.degreesToRadians(fovY)*0.5);
	const halfHSide = halfVSide*screenSize[0]/screenSize[1];
	const sides = Vec2f{halfHSide, halfVSide};

	const scale = (Vec2f{-1, 1} + Vec2f{2, -2}*screenCoord/screenSize)*sides;
	const forwards = cameraDir;
	const horizontal = cameraRight*@as(Vec3f, @splat(scale[0]));
	const vertical = cameraUp*@as(Vec3f, @splat(scale[1])); // adjust for y coordinate

	const adjusted = forwards + horizontal + vertical;
	return adjusted;
}

pub fn renderWorld(currentFrame: *vulkan.Frame, world: *World, ambientLight: Vec3f, skyColor: Vec3f, playerPos: Vec3d) void { // MARK: renderWorld()
	var guiExtent: c.VkExtent2D = undefined;
	if (!main.settings.launch_config.vulkanTestingMode) {
		worldFrameBuffer.bind();
		c.glViewport(0, 0, lastWidth, lastHeight);
		gpu_performance_measuring.startQuery(.clear, undefined);
		worldFrameBuffer.clear(Vec4f{skyColor[0], skyColor[1], skyColor[2], 1});
		gpu_performance_measuring.stopQuery(undefined);
	} else {
		guiExtent = currentFrame.extent;
		currentFrame.extent = .{.width = lastWidth, .height = lastHeight};
	}
	game.camera.updateViewMatrix();

	main.graphics.frame_uniforms.uploadNewFrame(.{
		.playerPositionInteger = @as(Vec3i, @floor(playerPos)),
		.playerPositionFraction = @as(Vec3f, @floatCast(@mod(playerPos, Vec3d{1, 1, 1}))),
		.projectionMatrix = game.projectionMatrix.toGl(),
		.viewMatrix = game.camera.viewMatrix.toGl(),
	});

	// Uses FrustumCulling on the chunks.
	const frustum = Frustum.init(Vec3f{0, 0, 0}, game.camera.viewMatrix, lastFov, lastWidth, lastHeight);

	const time: u32 = @intCast(main.timestamp().toMilliseconds() & std.math.maxInt(u32));

	gpu_performance_measuring.startQuery(.animation, if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);
	blocks.meshes.preProcessAnimationData(currentFrame, time);
	gpu_performance_measuring.stopQuery(if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);

	if (main.settings.launch_config.vulkanTestingMode) {
		gpu_performance_measuring.startQuery(.clear, currentFrame.renderCommands);
		worldFrameBuffer.bindAndClear(currentFrame.renderCommands, .{.clearColor = .{.clearColor = .{.float32 = .{skyColor[0], skyColor[1], skyColor[2], 1}}}, .clearDepth = .{.clearDepth = .{.depth = 1}}});
		gpu_performance_measuring.stopQuery(currentFrame.renderCommands);
	}

	gpu_performance_measuring.startQuery(.skybox, if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);
	skybox.render(currentFrame);
	gpu_performance_measuring.stopQuery(if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);

	if (!main.settings.launch_config.vulkanTestingMode) {
		c.glActiveTexture(c.GL_TEXTURE0);
		blocks.meshes.blockTextureArray.?.bind();
		c.glActiveTexture(c.GL_TEXTURE1);
		blocks.meshes.emissionTextureArray.?.bind();
		c.glActiveTexture(c.GL_TEXTURE2);
		blocks.meshes.reflectivityAndAbsorptionTextureArray.?.bind();
		c.glActiveTexture(c.GL_TEXTURE5);
		blocks.meshes.ditherTexture.bind();
		reflectionCubeMap.bindTo(4);
	}

	chunk_meshing.quadsDrawn = 0;
	chunk_meshing.transparentQuadsDrawn = 0;
	const meshes = mesh_storage.updateAndGetRenderChunks(world.conn, &frustum, playerPos, settings.renderDistance);

	gpu_performance_measuring.startQuery(.chunk_rendering_preparation, if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);

	chunk_meshing.beginRender();

	var chunkLists: [main.settings.highestSupportedLod + 1]main.ListManaged(u32) = @splat(main.ListManaged(u32).init(main.stackAllocator));
	defer for (chunkLists) |list| list.deinit();
	for (meshes) |mesh| {
		mesh.prepareRendering(&chunkLists);
	}
	gpu_performance_measuring.stopQuery(if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);
	gpu_performance_measuring.startQuery(.chunk_rendering, if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);
	chunk_meshing.drawChunksIndirect(currentFrame, &worldFrameBuffer, &chunkLists, ambientLight, false);
	gpu_performance_measuring.stopQuery(if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);

	gpu_performance_measuring.startQuery(.entity_rendering, if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);
	main.systems.client.render(currentFrame, ambientLight, playerPos, main.lastDeltaTime.load(.monotonic));

	itemdrop.item_drop_renderer.beginRender();
	itemdrop.item_drop_renderer.renderItemDrops(currentFrame, ambientLight, playerPos);
	gpu_performance_measuring.stopQuery(if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);

	gpu_performance_measuring.startQuery(.block_entity_rendering, if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);
	main.block_entity.renderAll(currentFrame, ambientLight);
	gpu_performance_measuring.stopQuery(if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);

	gpu_performance_measuring.startQuery(.particle_rendering, if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);
	particles.particle_system.render(currentFrame, ambientLight);
	gpu_performance_measuring.stopQuery(if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);

	if (!main.settings.launch_config.vulkanTestingMode) {
		// Rebind block textures back to their original slots
		c.glActiveTexture(c.GL_TEXTURE0);
		blocks.meshes.blockTextureArray.?.bind();
		c.glActiveTexture(c.GL_TEXTURE1);
		blocks.meshes.emissionTextureArray.?.bind();
	}

	mesh_selection.render(currentFrame, playerPos);

	// Render transparent chunk meshes:
	if (!main.settings.launch_config.vulkanTestingMode) {
		worldFrameBuffer.bindDepthTexture(c.GL_TEXTURE5);
	}

	gpu_performance_measuring.startQuery(.transparent_rendering_preparation, if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);
	if (main.settings.launch_config.vulkanTestingMode) {
		currentFrame.renderCommands.endRendering();
		worldFrameBuffer.makeDepthReadOnly(currentFrame.renderCommands);
		worldFrameBuffer.bindAndClear(currentFrame.renderCommands, .{.clearColor = .load, .clearDepth = .load, .transitionImageLayout = false});
	} else {
		c.glTextureBarrier();
	}

	{
		for (&chunkLists) |*list| list.clearRetainingCapacity();
		var i: usize = meshes.len;
		while (true) {
			if (i == 0) break;
			i -= 1;
			meshes[i].prepareTransparentRendering(playerPos, &chunkLists);
		}
		gpu_performance_measuring.stopQuery(if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);
		gpu_performance_measuring.startQuery(.transparent_rendering, if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);
		chunk_meshing.drawChunksIndirect(currentFrame, &worldFrameBuffer, &chunkLists, ambientLight, true);
		gpu_performance_measuring.stopQuery(if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);
	}

	if (main.settings.launch_config.vulkanTestingMode) {
		currentFrame.minDepth = 0;
		currentFrame.maxDepth = 0.001;
		currentFrame.renderCommands.endRendering();
		worldFrameBuffer.makeDepthWritable(currentFrame.renderCommands);
		worldFrameBuffer.bindAndClear(currentFrame.renderCommands, .{.clearColor = .load, .clearDepth = .load, .transitionImageLayout = false});
	} else {
		c.glDepthRange(0, 0.001);
	}
	itemdrop.item_drop_renderer.renderDisplayItems(currentFrame, ambientLight, playerPos);
	itemdrop.item_drop_renderer.endRender();
	if (main.settings.launch_config.vulkanTestingMode) {
		currentFrame.minDepth = 0.001;
		currentFrame.maxDepth = 1;
	} else {
		c.glDepthRange(0.001, 1);
	}

	chunk_meshing.endRender();

	if (main.settings.launch_config.vulkanTestingMode) {
		currentFrame.renderCommands.endRendering();
		worldFrameBuffer.prepareTexturesForBinding(currentFrame.renderCommands, .{});
	} else {
		worldFrameBuffer.bindTexture(c.GL_TEXTURE3);
	}

	const playerBlock = mesh_storage.getBlockFromAnyLodFromRenderThread(@floor(playerPos[0]), @floor(playerPos[1]), @floor(playerPos[2]));

	var bloomImage: vulkan.Image = undefined;
	if (settings.bloom) {
		bloomImage = bloom.render(currentFrame, lastWidth, lastHeight, playerBlock, game.camera.viewMatrix);
	} else {
		bloom.bindReplacementImage();
		bloomImage = bloom.emptyBuffer.vulkanImage;
	}
	gpu_performance_measuring.startQuery(.final_copy, if (main.settings.launch_config.vulkanTestingMode) currentFrame.guiCommands else undefined);
	if (settings.launch_config.vulkanTestingMode) {
		currentFrame.extent = guiExtent;
		currentFrame.guiCommands.bindPipeline(currentFrame, deferredRenderPassPipeline, null);
		currentFrame.guiCommands.bindDescriptors(deferredRenderPassPipeline, &.{
			.{.image = .{.binding = 3, .image = worldFrameBuffer.color}},
			.{.image = .{.binding = 4, .image = worldFrameBuffer.depth}},
			.{.image = .{.binding = 5, .image = bloomImage}},
		});
		graphics.frame_uniforms.bindToPipeline(currentFrame.guiCommands, deferredRenderPassPipeline);
		var uniforms: DeferredUniforms = undefined;
		uniforms.invViewMatrix = game.camera.viewMatrix.transpose().toGl();
		uniforms.tanXY = .{1.0/game.projectionMatrix.rows[0][0], -1.0/game.projectionMatrix.rows[1][2]};
		uniforms.zNear = zNear;
		uniforms.zFar = zFar;
		if (!blocks.meshes.hasFog(playerBlock)) {
			uniforms.fog = game.world.?.dayTime.fog.toGlsl();
		} else {
			const fogColor = blocks.meshes.fogColor(playerBlock);
			uniforms.fog = .{
				.fogColor = .{@as(f32, @floatFromInt(fogColor >> 16 & 255))/255.0, @as(f32, @floatFromInt(fogColor >> 8 & 255))/255.0, @as(f32, @floatFromInt(fogColor >> 0 & 255))/255.0},
				.density = blocks.meshes.fogDensity(playerBlock),
				.fogLower = 1e10,
				.fogHigher = 1e10,
			};
		}
		currentFrame.guiCommands.pushConstants(deferredRenderPassPipeline, &uniforms);
		currentFrame.guiCommands.bindVertexArray(graphics.draw.rectVao);
		currentFrame.guiCommands.draw(4, 0);
	} else {
		if (activeFrameBuffer == 0) c.glViewport(0, 0, main.Window.width, main.Window.height);
		worldFrameBuffer.bindTexture(c.GL_TEXTURE3);
		worldFrameBuffer.bindDepthTexture(c.GL_TEXTURE4);
		worldFrameBuffer.unbind();
		deferredRenderPassPipeline.bind(null);
		if (!blocks.meshes.hasFog(playerBlock)) {
			c.glUniform3fv(deferredUniforms.@"fog.color", 1, @ptrCast(&game.world.?.dayTime.fog.fogColor));
			c.glUniform1f(deferredUniforms.@"fog.density", game.world.?.dayTime.fog.density);
			c.glUniform1f(deferredUniforms.@"fog.fogLower", game.world.?.dayTime.fog.fogLower);
			c.glUniform1f(deferredUniforms.@"fog.fogHigher", game.world.?.dayTime.fog.fogHigher);
		} else {
			const fogColor = blocks.meshes.fogColor(playerBlock);
			c.glUniform3f(deferredUniforms.@"fog.color", @as(f32, @floatFromInt(fogColor >> 16 & 255))/255.0, @as(f32, @floatFromInt(fogColor >> 8 & 255))/255.0, @as(f32, @floatFromInt(fogColor >> 0 & 255))/255.0);
			c.glUniform1f(deferredUniforms.@"fog.density", blocks.meshes.fogDensity(playerBlock));
			c.glUniform1f(deferredUniforms.@"fog.fogLower", 1e10);
			c.glUniform1f(deferredUniforms.@"fog.fogHigher", 1e10);
		}
		c.glUniformMatrix4fv(deferredUniforms.invViewMatrix, 1, c.GL_TRUE, @ptrCast(&game.camera.viewMatrix.transpose()));
		c.glUniform1f(deferredUniforms.zNear, zNear);
		c.glUniform1f(deferredUniforms.zFar, zFar);
		c.glUniform2f(deferredUniforms.tanXY, 1.0/game.projectionMatrix.rows[0][0], -1.0/game.projectionMatrix.rows[1][2]);

		c.glBindFramebuffer(c.GL_FRAMEBUFFER, activeFrameBuffer);

		graphics.draw.rectVao.bind();
		c.glDrawArrays(c.GL_TRIANGLE_STRIP, 0, 4);

		c.glBindFramebuffer(c.GL_FRAMEBUFFER, 0);
	}

	if (!main.gui.hideGui) main.systems.client.renderHud(currentFrame, ambientLight, playerPos);
	gpu_performance_measuring.stopQuery(if (main.settings.launch_config.vulkanTestingMode) currentFrame.guiCommands else undefined);
}

const bloom = struct { // MARK: bloom
	var buffer1: graphics.FrameBuffer = undefined;
	var buffer2: graphics.FrameBuffer = undefined;
	var emptyBuffer: graphics.Texture = undefined;
	var width: u31 = std.math.maxInt(u31);
	var height: u31 = std.math.maxInt(u31);
	var firstPassPipeline: graphics.Pipeline = undefined;
	var secondPassPipeline: graphics.Pipeline = undefined;
	var colorExtractAndDownsamplePipeline: graphics.Pipeline = undefined;
	var colorExtractUniforms: struct {
		zNear: c_int,
		zFar: c_int,
		tanXY: c_int,
		@"fog.color": c_int,
		@"fog.density": c_int,
		@"fog.fogLower": c_int,
		@"fog.fogHigher": c_int,
		invViewMatrix: c_int,
	} = undefined;
	const ColorExtractUniforms = extern struct {
		invViewMatrix: [4][4]f32 align(16),
		tanXY: [2]f32 align(8),
		zNear: f32,
		zFar: f32,
		fog: graphics.Fog.GlslData,
	};

	pub fn init() void {
		buffer1 = .init(0, 0, c.VK_FORMAT_B10G11R11_UFLOAT_PACK32, false, .linear, .clampToEdge);
		buffer2 = .init(0, 0, c.VK_FORMAT_B10G11R11_UFLOAT_PACK32, false, .linear, .clampToEdge);
		emptyBuffer = .initFromImage(graphics.Image.emptyImage);
		firstPassPipeline = graphics.Pipeline.init(
			"assets/cubyz/shaders/bloom/first_pass.vert",
			"assets/cubyz/shaders/bloom/first_pass.frag",
			"",
			null,
			graphics.draw.SimpleVertex2D,
			.{
				.bindings = &.{.sampler(3, .{.fragment = true})},
				.rasterState = .{.cullMode = .none},
				.depthStencilState = .{.depthTest = false, .depthWrite = false},
				.blendState = .{.attachments = &.{.noBlending}, .formats = &.{.{.custom = c.VK_FORMAT_B10G11R11_UFLOAT_PACK32}}},
				.inputAssemblyState = .{.topology = .triangleStrip},
			},
		);
		secondPassPipeline = graphics.Pipeline.init(
			"assets/cubyz/shaders/bloom/second_pass.vert",
			"assets/cubyz/shaders/bloom/second_pass.frag",
			"",
			null,
			graphics.draw.SimpleVertex2D,
			.{
				.bindings = &.{.sampler(3, .{.fragment = true})},
				.rasterState = .{.cullMode = .none},
				.depthStencilState = .{.depthTest = false, .depthWrite = false},
				.blendState = .{.attachments = &.{.noBlending}, .formats = &.{.{.custom = c.VK_FORMAT_B10G11R11_UFLOAT_PACK32}}},
				.inputAssemblyState = .{.topology = .triangleStrip},
			},
		);
		colorExtractAndDownsamplePipeline = graphics.Pipeline.init(
			"assets/cubyz/shaders/bloom/color_extractor_downsample.vert",
			"assets/cubyz/shaders/bloom/color_extractor_downsample.frag",
			"",
			&colorExtractUniforms,
			graphics.draw.SimpleVertex2D,
			.{
				.bindings = &.{
					.sampler(3, .{.fragment = true, .vertex = true}),
					.sampler(4, .{.fragment = true}),
				},
				.rasterState = .{.cullMode = .none},
				.depthStencilState = .{.depthTest = false, .depthWrite = false},
				.blendState = .{.attachments = &.{.noBlending}, .formats = &.{.{.custom = c.VK_FORMAT_B10G11R11_UFLOAT_PACK32}}},
				.inputAssemblyState = .{.topology = .triangleStrip},
				.pushConstantSize = @sizeOf(ColorExtractUniforms),
			},
		);
	}

	pub fn deinit() void {
		buffer1.deinit();
		buffer2.deinit();
		emptyBuffer.deinit();
		firstPassPipeline.deinit();
		secondPassPipeline.deinit();
		colorExtractAndDownsamplePipeline.deinit();
	}

	fn extractImageDataAndDownsample(currentFrame: *vulkan.Frame, playerBlock: blocks.Block, viewMatrix: Mat4f) void {
		if (!main.settings.launch_config.vulkanTestingMode) {
			colorExtractAndDownsamplePipeline.bind(null);
			if (!blocks.meshes.hasFog(playerBlock)) {
				c.glUniform3fv(colorExtractUniforms.@"fog.color", 1, @ptrCast(&game.world.?.dayTime.fog.fogColor));
				c.glUniform1f(colorExtractUniforms.@"fog.density", game.world.?.dayTime.fog.density);
				c.glUniform1f(colorExtractUniforms.@"fog.fogLower", game.world.?.dayTime.fog.fogLower);
				c.glUniform1f(colorExtractUniforms.@"fog.fogHigher", game.world.?.dayTime.fog.fogHigher);
			} else {
				const fogColor = blocks.meshes.fogColor(playerBlock);
				c.glUniform3f(colorExtractUniforms.@"fog.color", @as(f32, @floatFromInt(fogColor >> 16 & 255))/255.0, @as(f32, @floatFromInt(fogColor >> 8 & 255))/255.0, @as(f32, @floatFromInt(fogColor >> 0 & 255))/255.0);
				c.glUniform1f(colorExtractUniforms.@"fog.density", blocks.meshes.fogDensity(playerBlock));
				c.glUniform1f(colorExtractUniforms.@"fog.fogLower", 1e10);
				c.glUniform1f(colorExtractUniforms.@"fog.fogHigher", 1e10);
			}
			c.glUniformMatrix4fv(colorExtractUniforms.invViewMatrix, 1, c.GL_TRUE, @ptrCast(&viewMatrix.transpose()));
			c.glUniform1f(colorExtractUniforms.zNear, zNear);
			c.glUniform1f(colorExtractUniforms.zFar, zFar);
			c.glUniform2f(colorExtractUniforms.tanXY, 1.0/game.projectionMatrix.rows[0][0], 1.0/game.projectionMatrix.rows[1][2]);
		}
		var uniforms: ColorExtractUniforms = undefined;
		if (!blocks.meshes.hasFog(playerBlock)) {
			uniforms.fog = game.world.?.dayTime.fog.toGlsl();
		} else {
			const fogColor = blocks.meshes.fogColor(playerBlock);
			uniforms.fog = (graphics.Fog{
				.fogColor = .{@as(f32, @floatFromInt(fogColor >> 16 & 255))/255.0, @as(f32, @floatFromInt(fogColor >> 8 & 255))/255.0, @as(f32, @floatFromInt(fogColor >> 0 & 255))/255.0},
				.density = blocks.meshes.fogDensity(playerBlock),
				.fogLower = 1e10,
				.fogHigher = 1e10,
				.skyColor = undefined,
			}).toGlsl();
		}

		uniforms.invViewMatrix = viewMatrix.transpose().toGl();
		uniforms.zNear = zNear;
		uniforms.zFar = zFar;
		uniforms.tanXY = .{1.0/game.projectionMatrix.rows[0][0], 1.0/game.projectionMatrix.rows[1][2]};

		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.renderCommands.bindPipeline(currentFrame, colorExtractAndDownsamplePipeline, null);
			currentFrame.renderCommands.bindDescriptors(colorExtractAndDownsamplePipeline, &.{
				.{.image = .{.binding = 3, .image = worldFrameBuffer.color}},
				.{.image = .{.binding = 4, .image = worldFrameBuffer.depth}},
			});
			currentFrame.renderCommands.pushConstants(colorExtractAndDownsamplePipeline, &uniforms);
			graphics.frame_uniforms.bindToPipeline(currentFrame.renderCommands, colorExtractAndDownsamplePipeline);
			buffer1.bindAndClear(currentFrame.renderCommands, .{.clearColor = .dontCare, .clearDepth = .dontCare});
			currentFrame.renderCommands.bindVertexArray(graphics.draw.rectVao);
			currentFrame.renderCommands.draw(4, 0);
			currentFrame.renderCommands.endRendering();
			buffer1.prepareTexturesForBinding(currentFrame.renderCommands, .{});
		} else {
			worldFrameBuffer.bindTexture(c.GL_TEXTURE3);
			worldFrameBuffer.bindDepthTexture(c.GL_TEXTURE4);
			buffer1.bind();
			graphics.draw.rectVao.bind();
			c.glDrawArrays(c.GL_TRIANGLE_STRIP, 0, 4);
		}
	}

	fn firstPass(currentFrame: *vulkan.Frame) void {
		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.renderCommands.bindPipeline(currentFrame, firstPassPipeline, null);
			currentFrame.renderCommands.bindDescriptors(firstPassPipeline, &.{
				.{.image = .{.binding = 3, .image = buffer1.color}},
			});
			buffer2.bindAndClear(currentFrame.renderCommands, .{.clearColor = .dontCare, .clearDepth = .dontCare});
			currentFrame.renderCommands.bindVertexArray(graphics.draw.rectVao);
			currentFrame.renderCommands.draw(4, 0);
			currentFrame.renderCommands.endRendering();
			buffer2.prepareTexturesForBinding(currentFrame.renderCommands, .{});
		} else {
			firstPassPipeline.bind(null);
			buffer1.bindTexture(c.GL_TEXTURE3);
			buffer2.bind();
			graphics.draw.rectVao.bind();
			c.glDrawArrays(c.GL_TRIANGLE_STRIP, 0, 4);
		}
	}

	fn secondPass(currentFrame: *vulkan.Frame) void {
		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.renderCommands.bindPipeline(currentFrame, secondPassPipeline, null);
			currentFrame.renderCommands.bindDescriptors(secondPassPipeline, &.{
				.{.image = .{.binding = 3, .image = buffer2.color}},
			});
			buffer1.bindAndClear(currentFrame.renderCommands, .{.clearColor = .dontCare, .clearDepth = .dontCare});
			currentFrame.renderCommands.bindVertexArray(graphics.draw.rectVao);
			currentFrame.renderCommands.draw(4, 0);
			currentFrame.renderCommands.endRendering();
			buffer1.prepareTexturesForBinding(currentFrame.renderCommands, .{});
		} else {
			secondPassPipeline.bind(null);
			buffer2.bindTexture(c.GL_TEXTURE3);
			buffer1.bind();
			graphics.draw.rectVao.bind();
			c.glDrawArrays(c.GL_TRIANGLE_STRIP, 0, 4);
		}
	}

	fn render(currentFrame: *vulkan.Frame, currentWidth: u31, currentHeight: u31, playerBlock: blocks.Block, viewMatrix: Mat4f) vulkan.Image {
		if (width != currentWidth or height != currentHeight) {
			width = currentWidth;
			height = currentHeight;
			buffer1.deinit();
			buffer1 = .init(width/4, height/4, c.VK_FORMAT_B10G11R11_UFLOAT_PACK32, false, .linear, .clampToEdge);
			if (!main.settings.launch_config.vulkanTestingMode) std.debug.assert(buffer1.validate());
			buffer2.deinit();
			buffer2 = .init(width/4, height/4, c.VK_FORMAT_B10G11R11_UFLOAT_PACK32, false, .linear, .clampToEdge);
			if (!main.settings.launch_config.vulkanTestingMode) std.debug.assert(buffer2.validate());
		}
		gpu_performance_measuring.startQuery(.bloom_extract_downsample, if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);

		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.extent = .{.width = width/4, .height = height/4};
		} else {
			c.glViewport(0, 0, width/4, height/4);
		}
		extractImageDataAndDownsample(currentFrame, playerBlock, viewMatrix);
		gpu_performance_measuring.stopQuery(if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);
		gpu_performance_measuring.startQuery(.bloom_first_pass, if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);
		firstPass(currentFrame);
		gpu_performance_measuring.stopQuery(if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);
		gpu_performance_measuring.startQuery(.bloom_second_pass, if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);
		secondPass(currentFrame);

		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.extent = .{.width = width, .height = height};
		} else {
			c.glViewport(0, 0, width, height);
			buffer1.bindTexture(c.GL_TEXTURE5);
		}

		gpu_performance_measuring.stopQuery(if (main.settings.launch_config.vulkanTestingMode) currentFrame.renderCommands else undefined);
		return buffer1.color;
	}

	fn bindReplacementImage() void {
		if (!main.settings.launch_config.vulkanTestingMode) {
			emptyBuffer.bindTo(5);
		}
	}
};

pub const menu_background = struct { // MARK: menu_background
	var pipeline: graphics.Pipeline = undefined;

	var vao: graphics.VertexArray = undefined;
	var texture: graphics.Texture = undefined;

	var angle: f32 = 0;

	fn init() void {
		const MenuBackgroundVertex = extern struct {
			pos: [3]f32,
			uv: [2]f32,

			pub const attributeDescriptions: []const c.VkVertexInputAttributeDescription = &.{
				.{
					.location = 0,
					.format = c.VK_FORMAT_R32G32B32_SFLOAT,
					.offset = @offsetOf(@This(), "pos"),
				},
				.{
					.location = 1,
					.format = c.VK_FORMAT_R32G32_SFLOAT,
					.offset = @offsetOf(@This(), "uv"),
				},
			};
		};
		pipeline = graphics.Pipeline.init(
			"assets/cubyz/shaders/background/vertex.vert",
			"assets/cubyz/shaders/background/fragment.frag",
			"",
			null,
			MenuBackgroundVertex,
			.{
				.bindings = &.{.sampler(0, .{.fragment = true})},
				.rasterState = .{.cullMode = .none},
				.depthStencilState = .{.depthTest = false, .depthWrite = false},
				.blendState = .{.attachments = &.{.noBlending}, .formats = &.{.swapChain}},
			},
		);
		// 4 sides of a simple cube with some panorama texture on it.
		const rawData = [_]MenuBackgroundVertex{
			.{.pos = .{-1, 1, -1}, .uv = .{1, 1}},
			.{.pos = .{-1, 1, 1}, .uv = .{1, 0}},
			.{.pos = .{-1, -1, -1}, .uv = .{0.75, 1}},
			.{.pos = .{-1, -1, 1}, .uv = .{0.75, 0}},
			.{.pos = .{1, -1, -1}, .uv = .{0.5, 1}},
			.{.pos = .{1, -1, 1}, .uv = .{0.5, 0}},
			.{.pos = .{1, 1, -1}, .uv = .{0.25, 1}},
			.{.pos = .{1, 1, 1}, .uv = .{0.25, 0}},
			.{.pos = .{-1, 1, -1}, .uv = .{0, 1}},
			.{.pos = .{-1, 1, 1}, .uv = .{0, 0}},
		};

		const indices = [_]u32{
			0, 1, 2,
			2, 3, 1,
			2, 3, 4,
			4, 5, 3,
			4, 5, 6,
			6, 7, 5,
			6, 7, 8,
			8, 9, 7,
		};

		vao = .init(MenuBackgroundVertex, &rawData, &indices);

		const backgroundPath = chooseBackgroundImagePath(main.stackAllocator) catch |err| {
			std.log.err("Couldn't open background path: {s}", .{@errorName(err)});
			texture = .initFromImage(.emptyImage);
			return;
		};
		defer main.stackAllocator.free(backgroundPath);
		texture = graphics.Texture.initFromFile(backgroundPath);
	}

	pub fn deinit() void {
		texture.deinit();
		pipeline.deinit();
		vao.deinit();
	}

	fn chooseBackgroundImagePath(allocator: main.heap.NeverFailingAllocator) ![]const u8 {
		var dir = try main.files.cubyzDir().openIterableDir("backgrounds");
		defer dir.close();

		// Whenever the version changes copy over the new background image and display it.
		if (!std.mem.eql(u8, settings.lastVersionString, settings.version.version)) {
			const defaultImageData = try main.files.cwd().read(main.stackAllocator, "assets/cubyz/default_background.png");
			defer main.stackAllocator.free(defaultImageData);
			try dir.write("default_background.png", defaultImageData);

			return allocator.print("{s}/backgrounds/default_background.png", .{main.files.cubyzDirStr()});
		}

		// Otherwise load a random texture from the backgrounds folder. The player may make their own pictures which can be chosen as well.
		var walker = dir.walk(main.stackAllocator);
		defer walker.deinit();
		var fileList: main.List([]const u8) = .empty;
		defer {
			for (fileList.items) |fileName| {
				main.stackAllocator.free(fileName);
			}
			fileList.deinit(main.stackAllocator);
		}

		while (try walker.next(main.io)) |entry| {
			if (entry.kind == .file and std.ascii.endsWithIgnoreCase(entry.basename, ".png")) {
				fileList.append(main.stackAllocator, main.stackAllocator.dupe(u8, entry.path));
			}
		}
		if (fileList.items.len == 0) {
			return error.NoBackgroundImagesFound;
		}
		const theChosenOne = main.random.nextIntBounded(u32, &main.seed, @as(u32, @intCast(fileList.items.len)));
		return allocator.print("{s}/backgrounds/{s}", .{main.files.cubyzDirStr(), fileList.items[theChosenOne]});
	}

	pub fn render(currentFrame: *vulkan.Frame, deltaTime: f64) void {
		// Use a simple rotation around the z axis, with a steadily increasing angle.
		angle += @as(f32, @floatCast(deltaTime))/20.0;
		const viewMatrix = Mat4f.rotationZ(angle);
		main.graphics.frame_uniforms.uploadNewFrame(.{
			.playerPositionInteger = @splat(0),
			.playerPositionFraction = @splat(0),
			.projectionMatrix = game.projectionMatrix.toGl(),
			.viewMatrix = viewMatrix.toGl(),
		});
		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.guiCommands.bindPipeline(currentFrame, pipeline, graphics.draw.getScissor());
			currentFrame.guiCommands.bindDescriptors(pipeline, &.{
				.{.image = .{.binding = 0, .image = texture.vulkanImage}},
			});
			graphics.frame_uniforms.bindToPipeline(currentFrame.guiCommands, pipeline);
			currentFrame.guiCommands.bindVertexArray(vao);
			currentFrame.guiCommands.drawIndexed(24, .{});
		} else {
			c.glViewport(0, 0, main.Window.width, main.Window.height);
			pipeline.bind(null);

			texture.bindTo(0);

			vao.bind();
			c.glDrawElements(c.GL_TRIANGLES, 24, c.GL_UNSIGNED_INT, null);
		}
	}

	pub fn takeBackgroundImage() void {
		const size: usize = 1024; // Use a power of 2 here, to reduce video memory waste.

		// Change the viewport and the matrices to render 4 cube faces:

		const oldResolutionScale = main.settings.resolutionScale;
		main.settings.resolutionScale = 1;
		updateViewport(size, size);
		updateFov(90.0);
		defer updateFov(main.settings.fov);
		main.settings.resolutionScale = oldResolutionScale;
		defer updateViewport(Window.width, Window.height);

		const oldRotation = game.camera.rotation;
		defer game.camera.rotation = oldRotation;

		const angles = [_]f32{std.math.pi/2.0, std.math.pi, std.math.pi*3/2.0, std.math.pi*2};

		// All 4 sides are stored in a single image.
		const image = graphics.Image.init(main.stackAllocator, 4*size, size);
		defer image.deinit(main.stackAllocator);

		for (0..4) |i| {
			game.camera.rotation = .{0, 0, angles[i]};
			if (main.settings.launch_config.vulkanTestingMode) {
				var frame: vulkan.Frame = .init();
				defer frame.deinit();

				const frameBufferImage: vulkan.Image = .init(.{size, size, 1}, .{
					.usage = c.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | c.VK_IMAGE_USAGE_TRANSFER_SRC_BIT,
					.format = c.VK_FORMAT_B8G8R8A8_UNORM,
				});
				defer frameBufferImage.deferredDeinit();

				frame.extent = .{.width = size, .height = size};
				frame.swapChainImage = frameBufferImage.handle;
				frame.swapChainImageView = frameBufferImage.view;

				frame.fence.waitAndReset();
				frame.beginRender();
				main.renderer.render(&frame, game.player.getEyePosBlocking(), 0);
				// Copy the pixels directly from Vulkan
				const tempBuffer: vulkan.Buffer = .init(4*size*size, .{.usage = c.VK_BUFFER_USAGE_TRANSFER_DST_BIT, .hostAccessible = true, .alignment = 4});
				defer tempBuffer.deferredDeinit();
				frame.guiCommands.endRendering();
				frame.guiCommands.pipelineBarrier(.{.imageMemoryBarriers = &.{
					.{
						.sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
						.srcStageMask = c.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
						.srcAccessMask = c.VK_ACCESS_COLOR_ATTACHMENT_READ_BIT | c.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
						.dstStageMask = c.VK_PIPELINE_STAGE_2_ALL_GRAPHICS_BIT,
						.dstAccessMask = c.VK_ACCESS_2_SHADER_READ_BIT,
						.oldLayout = c.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
						.newLayout = c.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
						.image = frameBufferImage.handle,
						.subresourceRange = .{.aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .levelCount = 1, .layerCount = c.VK_REMAINING_ARRAY_LAYERS},
					},
				}});
				frame.guiCommands.copyImageToBuffer(tempBuffer, frameBufferImage, c.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, &.{.{
					.sType = c.VK_STRUCTURE_TYPE_BUFFER_IMAGE_COPY_2,
					.bufferOffset = 0,
					.imageSubresource = .{
						.aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT,
						.mipLevel = 0,
						.baseArrayLayer = 0,
						.layerCount = 1,
					},
					.imageOffset = .{},
					.imageExtent = .{.width = size, .height = size, .depth = 1},
				}});
				frame.guiCommands.beginRendering(.{.renderArea = .{}});

				frame.endRender(.{});

				frame.fence.waitAndReset();

				var gpuMemory: ?*anyopaque = undefined;
				vulkan.checkResult(c.vmaMapMemory(vulkan.gpu_allocator.handle, tempBuffer.allocation, &gpuMemory));
				defer c.vmaUnmapMemory(vulkan.gpu_allocator.handle, tempBuffer.allocation);
				const pixels: []u32 = @as([*]u32, @ptrCast(@alignCast(gpuMemory)))[0 .. size*size];

				for (0..size) |y| {
					for (0..size) |x| {
						const index = x + y*size;
						// Needs to flip the image in y-direction.
						image.setRGB(x + size*i, y, .{
							.r = @truncate(pixels[index] >> 16),
							.g = @truncate(pixels[index] >> 8),
							.b = @truncate(pixels[index]),
							.a = 255,
						});
					}
				}
			} else {
				var buffer: graphics.FrameBuffer = .init(size, size, c.VK_FORMAT_B8G8R8A8_UNORM, false, .nearest, .repeat);
				defer buffer.deinit();

				activeFrameBuffer = buffer.frameBuffer;
				defer activeFrameBuffer = 0;

				c.glDepthFunc(c.GL_LESS);
				c.glDepthMask(c.GL_TRUE);
				c.glDisable(c.GL_SCISSOR_TEST);
				// Draw to frame buffer.
				buffer.bind();
				c.glClear(c.GL_DEPTH_BUFFER_BIT | c.GL_STENCIL_BUFFER_BIT | c.GL_COLOR_BUFFER_BIT);
				main.renderer.render(undefined, game.player.getEyePosBlocking(), 0);

				// Copy the pixels directly from OpenGL
				const pixels: []u32 = main.stackAllocator.alloc(u32, size*size);
				defer main.stackAllocator.free(pixels);
				buffer.bind();
				c.glReadPixels(0, 0, size, size, c.GL_RGBA, c.GL_UNSIGNED_BYTE, pixels.ptr);

				for (0..size) |y| {
					for (0..size) |x| {
						const index = x + y*size;
						// Needs to flip the image in y-direction.
						image.setRGB(x + size*i, size - 1 - y, @bitCast(pixels[index]));
					}
				}
			}
		}
		if (!main.settings.launch_config.vulkanTestingMode) {
			c.glBindFramebuffer(c.GL_FRAMEBUFFER, 0);
		}

		const fileName = main.stackAllocator.print("{s}/backgrounds/{s}_{}.png", .{main.files.cubyzDirStr(), game.world.?.name, game.world.?.gameTime.load(.monotonic)});
		defer main.stackAllocator.free(fileName);
		image.exportToFile(fileName) catch |err| {
			std.log.err("Cannot write file {s} due to {s}", .{fileName, @errorName(err)});
		};
		// TODO: Performance is terrible even with -O3. Consider using qoi instead.
	}
};

pub const skybox = struct { // MARK: skybox
	var starPipeline: graphics.Pipeline = undefined;
	var starUniforms: struct {
		mvp: c_int,
		starOpacity: c_int,
	} = undefined;
	const StarUniforms = extern struct {
		mvp: [4][4]f32 align(16),
		starOpacity: f32,
	};

	var starVao: c_uint = undefined;

	var starSsbo: graphics.SSBO = undefined;

	const numStars = 10000;

	fn getStarPos(seed: *u64) Vec3f {
		const x: f32 = @floatCast(main.random.nextFloatGauss(seed));
		const y: f32 = @floatCast(main.random.nextFloatGauss(seed));
		const z: f32 = @floatCast(main.random.nextFloatGauss(seed));

		const r = std.math.cbrt(main.random.nextFloat(seed))*5000.0;

		return vec.normalize(Vec3f{x, y, z})*@as(Vec3f, @splat(r));
	}

	fn getStarColor(temperature: f32, light: f32, image: graphics.Image) Vec3f {
		const rgbCol = image.getRGB(@trunc(std.math.clamp(temperature/15000.0*@as(f32, @floatFromInt(image.width)), 0.0, @as(f32, @floatFromInt(image.width - 1)))), 0);
		var rgb: Vec3f = @floatFromInt(Vec3i{rgbCol.r, rgbCol.g, rgbCol.b});
		rgb /= @splat(255.0);

		rgb *= @as(Vec3f, @splat(light));

		const m = @reduce(.Max, rgb);
		if (m > 1.0) {
			rgb /= @as(Vec3f, @splat(m));
		}

		return rgb;
	}

	fn init() void {
		const starColorImage = graphics.Image.readFromFile(main.stackAllocator, "assets/cubyz/star.png", .{.orientation = .openGl}) catch |err| {
			std.log.err("Failed to load star image: {s}", .{@errorName(err)});
			return;
		};
		defer starColorImage.deinit(main.stackAllocator);

		starPipeline = graphics.Pipeline.init(
			"assets/cubyz/shaders/skybox/star.vert",
			"assets/cubyz/shaders/skybox/star.frag",
			"",
			&starUniforms,
			graphics.VertexArray.EmptyVertex,
			.{
				.bindings = &.{
					.ssbo(12, .{.vertex = true}),
				},
				.rasterState = .{.cullMode = .none},
				.depthStencilState = .{.depthTest = false, .depthWrite = false},
				.blendState = .{.attachments = &.{.{
					.srcColorBlendFactor = .one,
					.dstColorBlendFactor = .one,
					.colorBlendOp = .add,
					.srcAlphaBlendFactor = .one,
					.dstAlphaBlendFactor = .one,
					.alphaBlendOp = .add,
				}}, .formats = &.{.world}},
				.inputAssemblyState = .{.topology = .triangleList},
				.pushConstantSize = @sizeOf(StarUniforms),
			},
		);

		var starData: [numStars*20]f32 = undefined;

		const starDist = 200.0;

		const off: f32 = @sqrt(3.0)/6.0;

		const triVertA = Vec3f{0.5, starDist, -off};
		const triVertB = Vec3f{-0.5, starDist, -off};
		const triVertC = Vec3f{0.0, starDist, @sqrt(3.0)/2.0 - off};

		var seed: u64 = 0;

		for (0..numStars) |i| {
			var pos: Vec3f = undefined;

			var radius: f32 = undefined;

			var temperature: f32 = undefined;

			var light: f32 = 0;

			while (light < 0.1) {
				pos = getStarPos(&seed);

				radius = @floatCast(main.random.nextFloatExp(&seed)*4 + 0.2);

				temperature = @floatCast(@abs(main.random.nextFloatGauss(&seed)*3000.0 + 5000.0) + 1000.0);

				// 3.6e-12 can be modified to change the brightness of the stars
				light = (3.6e-12*radius*radius*temperature*temperature*temperature*temperature)/(vec.dot(pos, pos));
			}

			pos = vec.normalize(pos)*@as(Vec3f, @splat(starDist));

			const normPos = vec.normalize(pos);

			const color = getStarColor(temperature, light, starColorImage);

			const latitude: f32 = @floatCast(std.math.asin(normPos[2]));
			const longitude: f32 = @floatCast(std.math.atan2(-normPos[0], normPos[1]));

			const mat = Mat4f.rotationZ(longitude).mul(Mat4f.rotationX(latitude));

			const posA = vec.xyz(mat.mulVec(.{triVertA[0], triVertA[1], triVertA[2], 1.0}));
			const posB = vec.xyz(mat.mulVec(.{triVertB[0], triVertB[1], triVertB[2], 1.0}));
			const posC = vec.xyz(mat.mulVec(.{triVertC[0], triVertC[1], triVertC[2], 1.0}));

			starData[i*20 ..][0..3].* = posA;
			starData[i*20 + 4 ..][0..3].* = posB;
			starData[i*20 + 8 ..][0..3].* = posC;

			starData[i*20 + 12 ..][0..3].* = pos;
			starData[i*20 + 16 ..][0..3].* = color;
		}

		starSsbo = graphics.SSBO.initStatic(f32, &starData);

		if (!main.settings.launch_config.vulkanTestingMode) {
			c.glGenVertexArrays(1, &starVao);
		}
	}

	pub fn deinit() void {
		starPipeline.deinit();
		starSsbo.deinit();
		if (!main.settings.launch_config.vulkanTestingMode) {
			c.glDeleteVertexArrays(1, &starVao);
		}
	}

	pub fn render(currentFrame: *vulkan.Frame) void {
		const viewMatrix = game.camera.viewMatrix;

		const starOpacity: f32 = game.world.?.dayTime.getStarOpacity();

		if (starOpacity != 0) {
			const starMatrix = game.projectionMatrix.mul(viewMatrix.mul(Mat4f.rotationY(game.World.DayTime.celestialPoleAltitude).mul(Mat4f.rotationX(2*std.math.pi*game.world.?.dayTime.getDayProgress()))));

			if (main.settings.launch_config.vulkanTestingMode) {
				currentFrame.renderCommands.bindPipeline(currentFrame, starPipeline, null);
				currentFrame.renderCommands.bindDescriptors(starPipeline, &.{
					.{.ssbo = .{.binding = 12, .ssbo = starSsbo}},
				});
				currentFrame.renderCommands.pushConstants(starPipeline, &StarUniforms{
					.mvp = starMatrix.toGl(),
					.starOpacity = starOpacity,
				});
				graphics.frame_uniforms.bindToPipeline(currentFrame.renderCommands, starPipeline);
				currentFrame.renderCommands.draw(numStars*3, 0);
			} else {
				starPipeline.bind(null);

				starSsbo.bind(12);

				c.glUniform1f(starUniforms.starOpacity, starOpacity);
				c.glUniformMatrix4fv(starUniforms.mvp, 1, c.GL_TRUE, @ptrCast(&starMatrix));

				c.glBindVertexArray(starVao);
				c.glDrawArrays(c.GL_TRIANGLES, 0, numStars*3);

				c.glBindBuffer(c.GL_SHADER_STORAGE_BUFFER, 0);
			}
		}
	}
};

pub const Frustum = struct { // MARK: Frustum
	const Plane = struct {
		pos: Vec3f,
		norm: Vec3f,
	};
	planes: [4]Plane, // Who cares about the near/far plane anyways?

	pub fn init(cameraPos: Vec3f, rotationMatrix: Mat4f, fovY: f32, width: u31, height: u31) Frustum {
		const invRotationMatrix = rotationMatrix.transpose();
		const cameraDir = vec.xyz(invRotationMatrix.mulVec(Vec4f{0, 1, 0, 1}));
		const cameraUp = vec.xyz(invRotationMatrix.mulVec(Vec4f{0, 0, 1, 1}));
		const cameraRight = vec.xyz(invRotationMatrix.mulVec(Vec4f{1, 0, 0, 1}));

		const halfVSide = std.math.tan(std.math.degreesToRadians(fovY)*0.5);
		const halfHSide = halfVSide*@as(f32, @floatFromInt(width))/@as(f32, @floatFromInt(height));

		var self: Frustum = undefined;
		self.planes[0] = Plane{.pos = cameraPos, .norm = vec.cross(cameraUp, cameraDir + cameraRight*@as(Vec3f, @splat(halfHSide)))}; // right
		self.planes[1] = Plane{.pos = cameraPos, .norm = vec.cross(cameraDir - cameraRight*@as(Vec3f, @splat(halfHSide)), cameraUp)}; // left
		self.planes[2] = Plane{.pos = cameraPos, .norm = vec.cross(cameraRight, cameraDir - cameraUp*@as(Vec3f, @splat(halfVSide)))}; // top
		self.planes[3] = Plane{.pos = cameraPos, .norm = vec.cross(cameraDir + cameraUp*@as(Vec3f, @splat(halfVSide)), cameraRight)}; // bottom
		return self;
	}

	pub fn testAAB(self: Frustum, pos: Vec3f, dim: Vec3f) bool {
		inline for (self.planes) |plane| {
			var dist: f32 = vec.dot(pos - plane.pos, plane.norm);
			// Find the most positive corner:
			dist += @reduce(.Add, @max(Vec3f{0, 0, 0}, dim*plane.norm));
			if (dist < 0) return false;
		}
		return true;
	}
};

pub const mesh_selection = struct { // MARK: mesh_selection
	var pipeline: graphics.Pipeline = undefined;
	var uniforms: struct {
		projectionMatrix: c_int,
		viewMatrix: c_int,
		modelPosition: c_int,
		lowerBounds: c_int,
		upperBounds: c_int,
		lineSize: c_int,
	} = undefined;

	pub const Uniforms = extern struct {
		modelPosition: [3]f32 align(16),
		lowerBounds: [3]f32 align(16),
		upperBounds: [3]f32 align(16),
		lineSize: f32,
	};

	pub fn init() void {
		pipeline = graphics.Pipeline.init(
			"assets/cubyz/shaders/block_selection_vertex.vert",
			"assets/cubyz/shaders/block_selection_fragment.frag",
			"",
			&uniforms,
			graphics.VertexArray.EmptyVertex,
			.{
				.rasterState = .{.cullMode = .none},
				.depthStencilState = .{.depthTest = true, .depthWrite = true},
				.blendState = .{.attachments = &.{.alphaBlending}, .formats = &.{.world}},
				.inputAssemblyState = .{.topology = .triangleList},
				.pushConstantSize = @sizeOf(Uniforms),
			},
		);
	}

	pub fn deinit() void {
		pipeline.deinit();
	}

	pub const Selection = struct {
		blockPos: Vec3i,
		min: Vec3f,
		max: Vec3f,
		normal: Vec3f,
		posBeforeBlock: Vec3i,
		neighborOfSelection: chunk.Neighbor,
		lastPos: Vec3d,
		lastDir: Vec3f,
	};

	pub fn getSelection(item: main.items.Item, comptime side: main.sync.Side) ?Selection {
		const pos, const _dir = switch (side) {
			.client => .{
				main.game.player.getEyePosBlocking(),
				crosshairDirection(game.camera.viewMatrix, lastFov, lastWidth, lastHeight),
			},
			.server => @compileError("Not yet implemented"),
		};
		const dir: Vec3d = @floatCast(_dir);
		// Test blocks:
		const closestDistance: f64 = 6.0; // selection now limited
		// Implementation of "A Fast Voxel Traversal Algorithm for Ray Tracing"  http://www.cse.yorku.ca/~amana/research/grid.pdf
		const step: Vec3i = std.math.sign(dir);
		const invDir = @as(Vec3d, @splat(1))/dir;
		const tDelta = @abs(invDir);
		var tMax = (@floor(pos) - pos)*invDir;
		tMax = @max(tMax, tMax + tDelta*@as(Vec3f, @floatFromInt(step)));
		tMax = @select(f64, dir == @as(Vec3d, @splat(0)), @as(Vec3d, @splat(std.math.inf(f64))), tMax);
		var voxelPos: Vec3i = @floor(pos);

		var total_tMax: f64 = 0;

		var posBeforeBlock: Vec3i = undefined;
		var neighborOfSelection: chunk.Neighbor = undefined;

		while (total_tMax < closestDistance) {
			const block = mesh_storage.getBlockFromRenderThread(voxelPos[0], voxelPos[1], voxelPos[2]) orelse break;
			if (block.typ != 0) blk: {
				if (!block.isSelectableByItem(item)) break :blk;

				const relativePlayerPos: Vec3f = @floatCast(pos - @as(Vec3d, @floatFromInt(voxelPos)));
				if (block.mode().rayIntersection(block, item, relativePlayerPos, _dir)) |intersection| {
					if (intersection.distance <= closestDistance) {
						return .{
							.blockPos = voxelPos,
							.min = intersection.min,
							.max = intersection.max,
							.normal = intersection.normal,
							.posBeforeBlock = posBeforeBlock,
							.neighborOfSelection = neighborOfSelection,
							.lastPos = pos,
							.lastDir = _dir,
						};
					}
				}
			}
			posBeforeBlock = voxelPos;
			if (tMax[0] < tMax[1]) {
				if (tMax[0] < tMax[2]) {
					voxelPos[0] +%= step[0];
					total_tMax = tMax[0];
					tMax[0] += tDelta[0];
					neighborOfSelection = if (step[0] == 1) .dirPosX else .dirNegX;
				} else {
					voxelPos[2] +%= step[2];
					total_tMax = tMax[2];
					tMax[2] += tDelta[2];
					neighborOfSelection = if (step[2] == 1) .dirUp else .dirDown;
				}
			} else {
				if (tMax[1] < tMax[2]) {
					voxelPos[1] +%= step[1];
					total_tMax = tMax[1];
					tMax[1] += tDelta[1];
					neighborOfSelection = if (step[1] == 1) .dirPosY else .dirNegY;
				} else {
					voxelPos[2] +%= step[2];
					total_tMax = tMax[2];
					tMax[2] += tDelta[2];
					neighborOfSelection = if (step[2] == 1) .dirUp else .dirDown;
				}
			}
		}
		// TODO: Test entities
		return null;
	}

	fn boundingBoxFaceNormal(relativePos: Vec3f, dir: Vec3f, min: Vec3f, max: Vec3f) ?Vec3i {
		var tEnter: f32 = -std.math.inf(f32);
		var result: ?Vec3i = null;
		inline for (0..3) |axis| {
			if (dir[axis] != 0) {
				const t1 = (min[axis] - relativePos[axis])/dir[axis];
				const t2 = (max[axis] - relativePos[axis])/dir[axis];
				const t = @min(t1, t2);
				if (t > tEnter) {
					tEnter = t;
					var normal: Vec3i = .{0, 0, 0};
					normal[axis] = if (dir[axis] > 0) -1 else 1;
					result = normal;
				}
			}
		}
		return if (tEnter >= 0) result else null;
	}

	fn canPlaceBlock(pos: Vec3i, block: main.blocks.Block) bool {
		if (main.physics.collision.collideWithBlock(block, pos[0], pos[1], pos[2], main.game.player.getPosBlocking() + main.game.player.outerBoundingBox.center(), main.game.player.outerBoundingBox.extent(), .{0, 0, 0}) != null) {
			return false;
		}
		return true; // TODO: Check other entities
	}

	pub fn placeBlock(inventory: main.items.Inventory.ClientInventory, slot: u32) void {
		const selection = getSelection(inventory.getItem(slot), .client) orelse return;
		var oldBlock = mesh_storage.getBlockFromRenderThread(selection.blockPos[0], selection.blockPos[1], selection.blockPos[2]) orelse return;
		var block = oldBlock;
		switch (inventory.getItem(slot)) {
			.baseItem => |baseItem| {
				if (baseItem.block()) |itemBlock| {
					const rotationMode = blocks.Block.mode(.{.typ = itemBlock, .data = 0});
					var neighborDir = Vec3i{0, 0, 0};
					// Check if stuff can be added to the block itself:
					if (itemBlock == block.typ) {
						const relPos: Vec3f = @floatCast(selection.lastPos - @as(Vec3d, @floatFromInt(selection.blockPos)));
						if (rotationMode.generateData(main.game.world.?, selection.blockPos, relPos, selection.lastDir, neighborDir, null, &block, .{.typ = 0, .data = 0}, false)) {
							if (!canPlaceBlock(selection.blockPos, block)) return;
							updateBlockAndSendUpdate(inventory, slot, selection, oldBlock, block);
							return;
						}
					} else {
						if (rotationMode.modifyBlock(&block, itemBlock)) {
							if (!canPlaceBlock(selection.blockPos, block)) return;
							updateBlockAndSendUpdate(inventory, slot, selection, oldBlock, block);
							return;
						}
					}
					// Check the block in front of it:
					const selectedRelPos: Vec3f = @floatCast(selection.lastPos - @as(Vec3d, @floatFromInt(selection.blockPos)));
					const boxFaceNormal: ?Vec3i = if (oldBlock.placementMode() == .boundingBox) boundingBoxFaceNormal(selectedRelPos, selection.lastDir, selection.min, selection.max) else null;
					const neighborPos = if (boxFaceNormal) |normal| selection.blockPos + normal else selection.posBeforeBlock;
					neighborDir = if (boxFaceNormal) |normal| -normal else selection.blockPos - selection.posBeforeBlock;
					const neighborOfSelectionValue = if (boxFaceNormal != null) chunk.Neighbor.fromRelPos(neighborDir).? else selection.neighborOfSelection;
					const relPos: Vec3f = @floatCast(selection.lastPos - @as(Vec3d, @floatFromInt(neighborPos)));
					const neighborBlock = block;
					oldBlock = mesh_storage.getBlockFromRenderThread(neighborPos[0], neighborPos[1], neighborPos[2]) orelse return;
					block = oldBlock;
					if (block.typ == itemBlock) {
						if (rotationMode.generateData(main.game.world.?, neighborPos, relPos, selection.lastDir, neighborDir, neighborOfSelectionValue, &block, neighborBlock, false)) {
							if (!canPlaceBlock(neighborPos, block)) return;
							var neighborSelection = selection;
							neighborSelection.blockPos = neighborPos;
							updateBlockAndSendUpdate(inventory, slot, neighborSelection, oldBlock, block);
							return;
						}
					} else {
						if (!block.replaceable()) return;
						block.typ = itemBlock;
						block.data = 0;
						if (rotationMode.generateData(main.game.world.?, neighborPos, relPos, selection.lastDir, neighborDir, neighborOfSelectionValue, &block, neighborBlock, true)) {
							if (!canPlaceBlock(neighborPos, block)) return;
							var neighborSelection = selection;
							neighborSelection.blockPos = neighborPos;
							updateBlockAndSendUpdate(inventory, slot, neighborSelection, oldBlock, block);
							return;
						}
					}
				}
				if (std.mem.eql(u8, baseItem.id(), "cubyz:selection_wand")) {
					game.player.selectionPosition2 = selection.blockPos;
					main.network.protocols.generic_update.sendWorldEditPos(main.game.world.?.conn, .selectedPos2, selection.blockPos);
					return;
				}
			},
			.proceduralItem => |proceduralItem| {
				_ = proceduralItem; // TODO: Tools might change existing blocks.
			},
			.null => {},
		}
	}

	pub fn breakBlock(inventory: main.items.Inventory.ClientInventory, slot: u32, deltaTime: f64) void {
		const swinging = main.entity.components.@"cubyz:swinging".client.get(main.game.player.id) orelse blk: {
			main.entity.components.@"cubyz:swinging".client.put(main.game.player.id);
			break :blk main.entity.components.@"cubyz:swinging".client.get(main.game.player.id).?;
		};

		const selection = getSelection(inventory.getItem(slot), .client) orelse return;
		const breaking = main.entity.components.@"cubyz:breaking".client.get(main.game.player.id) orelse blk: {
			main.entity.components.@"cubyz:breaking".client.put(main.game.player.id, selection.blockPos);
			break :blk main.entity.components.@"cubyz:breaking".client.get(main.game.player.id).?;
		};
		const stack = inventory.getStack(slot);
		const isSelectionWand = stack.item == .baseItem and std.mem.eql(u8, stack.item.baseItem.id(), "cubyz:selection_wand");
		if (isSelectionWand) {
			game.player.selectionPosition1 = selection.blockPos;
			main.network.protocols.generic_update.sendWorldEditPos(main.game.world.?.conn, .selectedPos1, selection.blockPos);
			return;
		}

		if (@reduce(.Or, breaking.blockPos != selection.blockPos)) {
			mesh_storage.removeBreakingAnimation(breaking.blockPos);
			main.entity.components.@"cubyz:breaking".client.put(main.game.player.id, selection.blockPos);
			swinging.currentSwingProgress = 0;
			swinging.currentSwingTime = 0;
		}
		const block = mesh_storage.getBlockFromRenderThread(selection.blockPos[0], selection.blockPos[1], selection.blockPos[2]) orelse return;
		const holdingTargetedBlock = stack.item == .baseItem and stack.item.baseItem.block() == block.typ;
		if ((block.hasTag(.fluid) or block.hasTag(.air)) and !holdingTargetedBlock) return;

		const relPos: Vec3f = @floatCast(selection.lastPos - @as(Vec3d, @floatFromInt(selection.blockPos)));

		main.sync.client.mutex.lock();
		if (game.player.getGamemode() != .creative) {
			var damage: f32 = main.game.player.defaultBlockDamage;
			const isProceduralItem = stack.item == .proceduralItem;
			if (isProceduralItem) {
				damage = stack.item.proceduralItem.getBlockDamage(block);
			}
			damage -= block.blockResistance();
			if (damage > 0) {
				const swingTime = if (isProceduralItem and stack.item.proceduralItem.isEffectiveOn(block)) 1.0/stack.item.proceduralItem.getProperty(.swingSpeed) else 0.5;
				if (swinging.currentSwingTime > swingTime) {
					swinging.currentSwingProgress = 0;
					swinging.currentSwingTime = 0;
				}
				if (swinging.currentSwingTime == 0) {
					const swings = @ceil(block.blockHealth()/damage);
					const damagePerSwing = block.blockHealth()/swings;
					swinging.currentSwingTime = damagePerSwing/damage*swingTime;
				}
				swinging.currentSwingProgress += @floatCast(deltaTime);
				while (swinging.currentSwingProgress > swinging.currentSwingTime) {
					swinging.currentSwingProgress -= swinging.currentSwingTime;
					breaking.progress += damage*swinging.currentSwingTime/swingTime/block.blockHealth();
					if (breaking.progress > 0.9999) break;
					const swings = @ceil(block.blockHealth()/damage);
					const damagePerSwing = block.blockHealth()/swings;
					swinging.currentSwingTime = damagePerSwing/damage*swingTime;
				}
				if (breaking.progress < 0.9999) {
					mesh_storage.removeBreakingAnimation(breaking.blockPos);
					if (breaking.progress != 0) {
						mesh_storage.addBreakingAnimation(breaking.blockPos, breaking.progress);
					}
					main.sync.client.mutex.unlock();

					return;
				} else {
					swinging.currentSwingProgress = 0;
					mesh_storage.removeBreakingAnimation(breaking.blockPos);
					breaking.progress = 0;
					swinging.currentSwingTime = 0;
				}
			} else {
				main.sync.client.mutex.unlock();
				return;
			}
		} else {
			mesh_storage.removeBreakingAnimation(breaking.blockPos);
		}

		var newBlock = block;
		block.mode().onBlockBreaking(inventory.getStack(slot).item, relPos, selection.lastDir, &newBlock);
		main.sync.client.mutex.unlock();

		if (newBlock != block) {
			updateBlockAndSendUpdate(inventory, slot, selection, block, newBlock);
		}
	}

	fn updateBlockAndSendUpdate(source: main.items.Inventory.ClientInventory, slot: u32, selection: Selection, oldBlock: blocks.Block, newBlock: blocks.Block) void {
		main.sync.client.executeCommand(.{
			.updateBlock = .{
				.source = .{.inv = source.super, .slot = slot},
				.dropLocation = .{
					.worldPos = selection.blockPos,
					.normalDir = selection.normal,
					.min = selection.min,
					.max = selection.max,
				},
				.oldBlock = oldBlock,
				.newBlock = newBlock,
			},
		});
		mesh_storage.updateBlock(.{.pos = selection.blockPos, .newBlock = newBlock, .blockEntityData = &.{}});
	}

	pub fn drawCube(currentFrame: *vulkan.Frame, relativePositionToPlayer: Vec3d, min: Vec3f, max: Vec3f) void {
		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.renderCommands.bindPipeline(currentFrame, pipeline, null);
			currentFrame.renderCommands.pushConstants(pipeline, &Uniforms{
				.modelPosition = .{
					@floatCast(relativePositionToPlayer[0]),
					@floatCast(relativePositionToPlayer[1]),
					@floatCast(relativePositionToPlayer[2]),
				},
				.lowerBounds = .{min[0], min[1], min[2]},
				.upperBounds = .{max[0], max[1], max[2]},
				.lineSize = 1.0/128.0,
			});
			graphics.frame_uniforms.bindToPipeline(currentFrame.renderCommands, pipeline);
			currentFrame.renderCommands.bindVertexArray(main.renderer.chunk_meshing.vao);
			currentFrame.renderCommands.drawIndexed(12*6*6, .{});
		} else {
			pipeline.bind(null);

			c.glUniform3f(
				uniforms.modelPosition,
				@floatCast(relativePositionToPlayer[0]),
				@floatCast(relativePositionToPlayer[1]),
				@floatCast(relativePositionToPlayer[2]),
			);
			c.glUniform3f(uniforms.lowerBounds, min[0], min[1], min[2]);
			c.glUniform3f(uniforms.upperBounds, max[0], max[1], max[2]);
			c.glUniform1f(uniforms.lineSize, 1.0/128.0);

			main.renderer.chunk_meshing.vao.bind();
			c.glDrawElements(c.GL_TRIANGLES, 12*6*6, c.GL_UNSIGNED_INT, null);
		}
	}

	pub fn render(currentFrame: *vulkan.Frame, playerPos: Vec3d) void {
		if (main.gui.hideGui) return;
		if (getSelection(main.game.player.inventory.getItem(main.game.player.selectedSlot), .client)) |selection| {
			drawCube(currentFrame, @as(Vec3d, @floatFromInt(selection.blockPos)) - playerPos, selection.min, selection.max);
		}
		if (game.player.selectionPosition1) |pos1| {
			if (game.player.selectionPosition2) |pos2| {
				const bottomLeft: Vec3i = @min(pos1, pos2);
				const topRight: Vec3i = @max(pos1, pos2);
				drawCube(currentFrame, @as(Vec3d, @floatFromInt(bottomLeft)) - playerPos, .{0, 0, 0}, @floatFromInt(topRight - bottomLeft + Vec3i{1, 1, 1}));
			}
		}
	}
};
