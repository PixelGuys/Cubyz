/// A collection of things that should make dealing with opengl easier.
/// Also contains some basic 2d drawing stuff.
const std = @import("std");

const vec = @import("vec.zig");
const Mat4f = vec.Mat4f;
const Vec4i = vec.Vec4i;
const Vec4f = vec.Vec4f;
const Vec2f = vec.Vec2f;
const Vec2i = vec.Vec2i;
const Vec3f = vec.Vec3f;

const main = @import("main");
const Window = main.Window;
const NeverFailingAllocator = main.heap.NeverFailingAllocator;

const c = @import("c");

const pipelines = @import("graphics/pipelines.zig");
pub const ComputePipeline = pipelines.ComputePipeline;
pub const Pipeline = pipelines.Pipeline;

pub const CommandBuffer = @import("graphics/CommandBuffer.zig");
pub const vulkan = @import("graphics/vulkan.zig");

pub const draw = struct { // MARK: draw
	var color: Vec4f = @splat(1);
	var clip: ?Vec4i = null;
	var translation: Vec2f = Vec2f{0, 0};
	var scale: f32 = 1;

	pub fn setColor(newColorRgba: u32) Vec4f {
		const newColor: Color = @bitCast(newColorRgba);
		const oldColor = color;
		color[0] *= @as(f32, @floatFromInt(newColor.r))/255.0;
		color[1] *= @as(f32, @floatFromInt(newColor.g))/255.0;
		color[2] *= @as(f32, @floatFromInt(newColor.b))/255.0;
		color[3] *= @as(f32, @floatFromInt(newColor.a))/255.0;
		return oldColor;
	}
	pub fn restoreColor(oldColor: Vec4f) void {
		color = oldColor;
	}
	pub fn getColor() Color {
		return .{
			.r = @round(color[0]*255.0),
			.g = @round(color[1]*255.0),
			.b = @round(color[2]*255.0),
			.a = @round(color[3]*255.0),
		};
	}

	/// Returns the previous translation.
	pub fn setTranslation(newTranslation: Vec2f) Vec2f {
		const oldTranslation = translation;
		translation += newTranslation*@as(Vec2f, @splat(scale));
		return oldTranslation;
	}

	pub fn restoreTranslation(previousTranslation: Vec2f) void {
		translation = previousTranslation;
	}

	/// Returns the previous scale.
	pub fn setScale(newScale: f32) f32 {
		std.debug.assert(newScale >= 0);
		const oldScale = scale;
		scale *= newScale;
		return oldScale;
	}

	pub fn restoreScale(previousScale: f32) void {
		scale = previousScale;
	}

	/// Returns the previous clip.
	pub fn setClip(clipRect: Vec2f) ?Vec4i {
		std.debug.assert(@reduce(.And, clipRect >= Vec2f{0, 0}));
		var newClip = Vec4i{
			std.math.lossyCast(i32, translation[0]),
			std.math.lossyCast(i32, translation[1]),
			std.math.lossyCast(i32, clipRect[0]*scale),
			std.math.lossyCast(i32, clipRect[1]*scale),
		};
		if (clip) |oldClip| {
			if (newClip[0] < oldClip[0]) {
				newClip[2] -= oldClip[0] - newClip[0];
				newClip[0] += oldClip[0] - newClip[0];
			}
			if (newClip[1] < oldClip[1]) {
				newClip[3] -= oldClip[1] - newClip[1];
				newClip[1] += oldClip[1] - newClip[1];
			}
			if (newClip[0] + newClip[2] > oldClip[0] + oldClip[2]) {
				newClip[2] -= (newClip[0] + newClip[2]) - (oldClip[0] + oldClip[2]);
			}
			if (newClip[1] + newClip[3] > oldClip[1] + oldClip[3]) {
				newClip[3] -= (newClip[1] + newClip[3]) - (oldClip[1] + oldClip[3]);
			}
			newClip[2] = @max(newClip[2], 0);
			newClip[3] = @max(newClip[3], 0);
		}
		const oldClip = clip;
		clip = newClip;
		return oldClip;
	}

	pub fn getScissor() ?c.VkRect2D {
		const clipRect = clip orelse return null;
		return .{
			.offset = .{
				.x = clipRect[0],
				.y = clipRect[1],
			},
			.extent = .{
				.width = @intCast(clipRect[2]),
				.height = @intCast(clipRect[3]),
			},
		};
	}

	/// Should be used to restore the old clip when leaving the render function.
	pub fn restoreClip(previousClip: ?Vec4i) void {
		clip = previousClip;
	}

	pub const SimpleVertex2D = struct {
		pos: [2]f32,

		pub const attributeDescriptions: []const c.VkVertexInputAttributeDescription = &.{
			.{
				.location = 0,
				.format = c.VK_FORMAT_R32G32_SFLOAT,
				.offset = @offsetOf(@This(), "pos"),
			},
		};
	};

	// ----------------------------------------------------------------------------
	// MARK: fillRect()
	var rectUniforms: struct {
		screen: c_int,
		start: c_int,
		size: c_int,
		rectColor: c_int,
	} = undefined;
	const RectUniforms = extern struct {
		start: [2]f32 align(8),
		size: [2]f32 align(8),
		screen: [2]f32 align(8),
		rectColor: i32,
	};
	var rectPipeline: Pipeline = undefined;
	pub var rectVao: VertexArray = undefined;

	fn initRect() void {
		rectPipeline = Pipeline.init(
			"assets/cubyz/shaders/graphics/Rect.vert",
			"assets/cubyz/shaders/graphics/Rect.frag",
			"",
			&rectUniforms,
			SimpleVertex2D,
			.{
				.rasterState = .{.cullMode = .none},
				.depthStencilState = .{.depthTest = false, .depthWrite = false},
				.blendState = .{.attachments = &.{.alphaBlending}, .formats = &.{.swapChain}},
				.inputAssemblyState = .{.topology = .triangleStrip},
				.pushConstantSize = @sizeOf(RectUniforms),
			},
		);
		const rawData = [_]SimpleVertex2D{
			.{.pos = .{0, 0}},
			.{.pos = .{0, 1}},
			.{.pos = .{1, 0}},
			.{.pos = .{1, 1}},
		};

		rectVao = .init(SimpleVertex2D, &rawData, null);
	}

	fn deinitRect() void {
		rectPipeline.deinit();
		rectVao.deinit();
	}

	pub fn rect(currentFrame: *vulkan.Frame, _pos: Vec2f, _dim: Vec2f) void {
		var pos = _pos;
		var dim = _dim;
		pos *= @splat(scale);
		pos += translation;
		dim *= @splat(scale);

		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.guiCommands.bindPipeline(currentFrame, rectPipeline, getScissor());
			currentFrame.guiCommands.pushConstants(rectPipeline, &RectUniforms{
				.start = pos,
				.size = dim,
				.screen = .{@floatFromInt(currentFrame.extent.width), @floatFromInt(currentFrame.extent.height)},
				.rectColor = @bitCast(getColor()),
			});
			currentFrame.guiCommands.bindVertexArray(rectVao);
			currentFrame.guiCommands.draw(4, 0);
		} else {
			var viewport: [4]c_int = undefined;
			c.glGetIntegerv(c.GL_VIEWPORT, &viewport);
			rectPipeline.bind(getScissor());

			c.glUniform2f(rectUniforms.screen, @floatFromInt(viewport[2]), @floatFromInt(viewport[3]));
			c.glUniform2f(rectUniforms.start, pos[0], pos[1]);
			c.glUniform2f(rectUniforms.size, dim[0], dim[1]);
			c.glUniform1i(rectUniforms.rectColor, @bitCast(getColor()));

			rectVao.bind();
			c.glDrawArrays(c.GL_TRIANGLE_STRIP, 0, 4);
		}
	}

	// ----------------------------------------------------------------------------
	// MARK: fillRectBorder()
	var rectBorderUniforms: struct {
		screen: c_int,
		start: c_int,
		size: c_int,
		rectColor: c_int,
		lineWidth: c_int,
	} = undefined;
	const RectBorderUniforms = extern struct {
		start: [2]f32 align(8),
		size: [2]f32 align(8),
		screen: [2]f32 align(8),
		lineWidth: f32,
		rectColor: i32,
	};
	var rectBorderPipeline: Pipeline = undefined;
	var rectBorderVao: VertexArray = undefined;

	fn initRectBorder() void {
		const RectBorderVertex = struct {
			pos: [4]f32,

			pub const attributeDescriptions: []const c.VkVertexInputAttributeDescription = &.{
				.{
					.location = 0,
					.format = c.VK_FORMAT_R32G32B32A32_SFLOAT,
					.offset = @offsetOf(@This(), "pos"),
				},
			};
		};
		rectBorderPipeline = Pipeline.init(
			"assets/cubyz/shaders/graphics/RectBorder.vert",
			"assets/cubyz/shaders/graphics/RectBorder.frag",
			"",
			&rectBorderUniforms,
			RectBorderVertex,
			.{
				.rasterState = .{.cullMode = .none},
				.depthStencilState = .{.depthTest = false, .depthWrite = false},
				.blendState = .{.attachments = &.{.alphaBlending}, .formats = &.{.swapChain}},
				.inputAssemblyState = .{.topology = .triangleStrip},
				.pushConstantSize = @sizeOf(RectUniforms),
			},
		);
		const rawData = [_]RectBorderVertex{
			.{.pos = .{0, 0, 0, 0}},
			.{.pos = .{0, 0, 1, 1}},
			.{.pos = .{0, 1, 0, 0}},
			.{.pos = .{0, 1, 1, -1}},
			.{.pos = .{1, 1, 0, 0}},
			.{.pos = .{1, 1, -1, -1}},
			.{.pos = .{1, 0, 0, 0}},
			.{.pos = .{1, 0, -1, 1}},
			.{.pos = .{0, 0, 0, 0}},
			.{.pos = .{0, 0, 1, 1}},
		};

		rectBorderVao = .init(RectBorderVertex, &rawData, null);
	}

	fn deinitRectBorder() void {
		rectBorderPipeline.deinit();
		rectBorderVao.deinit();
	}

	pub fn rectBorder(currentFrame: *vulkan.Frame, _pos: Vec2f, _dim: Vec2f, _width: f32) void {
		var pos = _pos;
		var dim = _dim;
		var width = _width;
		pos *= @splat(scale);
		pos += translation;
		dim *= @splat(scale);
		width *= scale;

		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.guiCommands.bindPipeline(currentFrame, rectBorderPipeline, getScissor());
			currentFrame.guiCommands.pushConstants(rectBorderPipeline, &RectBorderUniforms{
				.start = pos,
				.size = dim,
				.screen = .{@floatFromInt(currentFrame.extent.width), @floatFromInt(currentFrame.extent.height)},
				.lineWidth = width,
				.rectColor = @bitCast(getColor()),
			});
			currentFrame.guiCommands.bindVertexArray(rectBorderVao);
			currentFrame.guiCommands.draw(10, 0);
		} else {
			var viewport: [4]c_int = undefined;
			c.glGetIntegerv(c.GL_VIEWPORT, &viewport);
			rectBorderPipeline.bind(getScissor());

			c.glUniform2f(rectBorderUniforms.screen, @floatFromInt(viewport[2]), @floatFromInt(viewport[3]));
			c.glUniform2f(rectBorderUniforms.start, pos[0], pos[1]);
			c.glUniform2f(rectBorderUniforms.size, dim[0], dim[1]);
			c.glUniform1i(rectBorderUniforms.rectColor, @bitCast(getColor()));
			c.glUniform1f(rectBorderUniforms.lineWidth, width);

			rectBorderVao.bind();
			c.glDrawArrays(c.GL_TRIANGLE_STRIP, 0, 10);
		}
	}

	// ----------------------------------------------------------------------------
	// MARK: drawLine()
	var lineUniforms: struct {
		screen: c_int,
		start: c_int,
		direction: c_int,
		lineColor: c_int,
	} = undefined;
	const LineUniforms = extern struct {
		start: [2]f32 align(8),
		direction: [2]f32 align(8),
		screen: [2]f32 align(8),
		lineColor: i32,
	};
	var linePipeline: Pipeline = undefined;
	var lineVao: VertexArray = undefined;

	fn initLine() void {
		linePipeline = Pipeline.init(
			"assets/cubyz/shaders/graphics/Line.vert",
			"assets/cubyz/shaders/graphics/Line.frag",
			"",
			&lineUniforms,
			SimpleVertex2D,
			.{
				.rasterState = .{.cullMode = .none},
				.depthStencilState = .{.depthTest = false, .depthWrite = false},
				.blendState = .{.attachments = &.{.alphaBlending}, .formats = &.{.swapChain}},
				.inputAssemblyState = .{.topology = .lineStrip},
				.pushConstantSize = @sizeOf(RectUniforms),
			},
		);
		const rawData = [_]SimpleVertex2D{
			.{.pos = .{0, 0}},
			.{.pos = .{1, 1}},
		};

		lineVao = .init(SimpleVertex2D, &rawData, null);
	}

	fn deinitLine() void {
		linePipeline.deinit();
		lineVao.deinit();
	}

	pub fn line(currentFrame: *vulkan.Frame, _pos1: Vec2f, _pos2: Vec2f) void {
		var pos1 = _pos1;
		var pos2 = _pos2;
		pos1 *= @splat(scale);
		pos1 += translation;
		pos2 *= @splat(scale);
		pos2 += translation;

		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.guiCommands.bindPipeline(currentFrame, linePipeline, getScissor());
			currentFrame.guiCommands.pushConstants(linePipeline, &LineUniforms{
				.start = pos1,
				.direction = pos2 - pos1,
				.screen = .{@floatFromInt(currentFrame.extent.width), @floatFromInt(currentFrame.extent.height)},
				.lineColor = @bitCast(getColor()),
			});
			currentFrame.guiCommands.bindVertexArray(rectBorderVao);
			currentFrame.guiCommands.draw(10, 0);
		} else {
			var viewport: [4]c_int = undefined;
			c.glGetIntegerv(c.GL_VIEWPORT, &viewport);
			linePipeline.bind(getScissor());

			c.glUniform2f(lineUniforms.screen, @floatFromInt(viewport[2]), @floatFromInt(viewport[3]));
			c.glUniform2f(lineUniforms.start, pos1[0], pos1[1]);
			c.glUniform2f(lineUniforms.direction, pos2[0] - pos1[0], pos2[1] - pos1[1]);
			c.glUniform1i(lineUniforms.lineColor, @bitCast(getColor()));

			lineVao.bind();
			c.glDrawArrays(c.GL_LINE_STRIP, 0, 2);
		}
	}

	// ----------------------------------------------------------------------------
	// MARK: drawImage()
	// Luckily the vao of the regular rect can used.
	var imageUniforms: struct {
		screen: c_int,
		start: c_int,
		size: c_int,
		color: c_int,
		uvOffset: c_int,
		uvDim: c_int,
	} = undefined;
	const ImageUniforms = extern struct {
		start: [2]f32 align(8),
		size: [2]f32 align(8),
		screen: [2]f32 align(8),
		color: i32,
		uvOffset: [2]f32 align(8),
		uvDim: [2]f32 align(8),
	};
	var imagePipeline: Pipeline = undefined;
	var itemImagePipeline: Pipeline = undefined;

	fn initImage() void {
		imagePipeline = Pipeline.init(
			"assets/cubyz/shaders/graphics/Image.vert",
			"assets/cubyz/shaders/graphics/Image.frag",
			"",
			&imageUniforms,
			SimpleVertex2D,
			.{
				.bindings = &.{.sampler(0, .{.fragment = true})},
				.rasterState = .{.cullMode = .none},
				.depthStencilState = .{.depthTest = false, .depthWrite = false},
				.blendState = .{.attachments = &.{.alphaBlending}, .formats = &.{.swapChain}},
				.inputAssemblyState = .{.topology = .triangleStrip},
				.pushConstantSize = @sizeOf(ImageUniforms),
			},
		);
		itemImagePipeline = Pipeline.init(
			"assets/cubyz/shaders/graphics/Image.vert",
			"assets/cubyz/shaders/graphics/ItemImage.frag",
			"",
			&imageUniforms,
			SimpleVertex2D,
			.{
				.bindings = &.{.sampler(0, .{.fragment = true}), .sampler(1, .{.fragment = true})},
				.rasterState = .{.cullMode = .none},
				.depthStencilState = .{.depthTest = false, .depthWrite = false},
				.blendState = .{.attachments = &.{.{
					.srcColorBlendFactor = .one,
					.dstColorBlendFactor = .src1Color,
					.colorBlendOp = .add,
					.srcAlphaBlendFactor = .one,
					.dstAlphaBlendFactor = .src1Alpha,
					.alphaBlendOp = .add,
				}}, .formats = &.{.swapChain}},
				.inputAssemblyState = .{.topology = .triangleStrip},
				.pushConstantSize = @sizeOf(ImageUniforms),
			},
		);
	}

	fn deinitImage() void {
		imagePipeline.deinit();
		itemImagePipeline.deinit();
	}

	pub fn image(currentFrame: *vulkan.Frame, texture: Texture, _pos: Vec2f, _dim: Vec2f) void {
		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.guiCommands.bindPipeline(currentFrame, imagePipeline, getScissor());
			currentFrame.guiCommands.bindDescriptors(imagePipeline, &.{
				.{.image = .{.binding = 0, .image = texture.vulkanImage}},
			});
			customShadedImage(currentFrame, @as(ImageUniforms, undefined), imagePipeline, _pos, _dim);
		} else {
			texture.bindTo(0);
			imagePipeline.bind(getScissor());
			customShadedImageOpenGl(imageUniforms, _pos, _dim);
		}
	}

	pub fn itemImage(currentFrame: *vulkan.Frame, texture: ItemTexture, _pos: Vec2f, _dim: Vec2f) void {
		if (texture.white == null) {
			image(currentFrame, texture.black, _pos, _dim);
			return;
		}

		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.guiCommands.bindPipeline(currentFrame, itemImagePipeline, getScissor());
			currentFrame.guiCommands.bindDescriptors(itemImagePipeline, &.{
				.{.image = .{.binding = 0, .image = texture.black.vulkanImage}},
				.{.image = .{.binding = 1, .image = texture.white.?.vulkanImage}},
			});
			customShadedImage(currentFrame, @as(ImageUniforms, undefined), itemImagePipeline, _pos, _dim);
		} else {
			texture.black.bindTo(0);
			texture.white.?.bindTo(1);
			itemImagePipeline.bind(getScissor());
			customShadedImageOpenGl(imageUniforms, _pos, _dim);
		}
	}

	pub fn subImage(currentFrame: *vulkan.Frame, texture: Texture, _pos: Vec2f, _dim: Vec2f, uvOffset: Vec2f, uvDim: Vec2f) void {
		var pos = _pos;
		var dim = _dim;
		pos *= @splat(scale);
		pos += translation;
		dim *= @splat(scale);
		pos = @floor(pos);
		dim = @ceil(dim);

		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.guiCommands.bindPipeline(currentFrame, imagePipeline, getScissor());
			currentFrame.guiCommands.bindDescriptors(imagePipeline, &.{
				.{.image = .{.binding = 0, .image = texture.vulkanImage}},
			});
			currentFrame.guiCommands.pushConstants(imagePipeline, &ImageUniforms{
				.start = pos,
				.size = dim,
				.screen = .{@floatFromInt(currentFrame.extent.width), @floatFromInt(currentFrame.extent.height)},
				.color = @bitCast(getColor()),
				.uvOffset = .{uvOffset[0], uvOffset[1]},
				.uvDim = .{uvDim[0], uvDim[1]},
			});
			currentFrame.guiCommands.bindVertexArray(rectVao);
			currentFrame.guiCommands.draw(4, 0);
		} else {
			var viewport: [4]c_int = undefined;
			c.glGetIntegerv(c.GL_VIEWPORT, &viewport);
			imagePipeline.bind(getScissor());
			texture.bindTo(0);

			c.glUniform2f(imageUniforms.screen, @floatFromInt(viewport[2]), @floatFromInt(viewport[3]));
			c.glUniform2f(imageUniforms.start, pos[0], pos[1]);
			c.glUniform2f(imageUniforms.size, dim[0], dim[1]);
			c.glUniform1i(imageUniforms.color, @bitCast(getColor()));
			c.glUniform2f(imageUniforms.uvOffset, uvOffset[0], uvOffset[1]);
			c.glUniform2f(imageUniforms.uvDim, uvDim[0], uvDim[1]);

			rectVao.bind();
			c.glDrawArrays(c.GL_TRIANGLE_STRIP, 0, 4);
		}
	}

	fn drawSlice(currentFrame: *vulkan.Frame, texture: Texture, destMin: Vec2f, destMax: Vec2f, uvMin: Vec2f, uvMax: Vec2f) void {
		subImage(currentFrame, texture, destMin, destMax - destMin, uvMin, uvMax - uvMin);
	}

	pub fn nineSliceImage(currentFrame: *vulkan.Frame, texture: Texture, pos: Vec2f, dim: Vec2f, textureSize: Vec2f, slices: Vec2f, sliceScale: f32) void {
		const widthSlice = slices[0]*sliceScale;
		const heightSlice = slices[1]*sliceScale;

		// Construct UV
		const u: Vec2f = .{slices[0]/textureSize[0], (textureSize[0] - slices[0])/textureSize[0]};
		const v: Vec2f = .{slices[1]/textureSize[1], (textureSize[1] - slices[1])/textureSize[1]};

		// Draw all Slices
		drawSlice(currentFrame, texture, .{pos[0], pos[1]}, .{pos[0] + widthSlice, pos[1] + heightSlice}, .{0, 0}, .{u[0], v[0]});
		drawSlice(currentFrame, texture, .{pos[0] + widthSlice, pos[1]}, .{pos[0] + dim[0] - widthSlice, pos[1] + heightSlice}, .{u[0], 0}, .{u[1], v[0]});
		drawSlice(currentFrame, texture, .{pos[0] + dim[0] - widthSlice, pos[1]}, .{pos[0] + dim[0], pos[1] + heightSlice}, .{u[1], 0}, .{1, v[0]});
		drawSlice(currentFrame, texture, .{pos[0], pos[1] + heightSlice}, .{pos[0] + widthSlice, pos[1] + dim[1] - heightSlice}, .{0, v[0]}, .{u[0], v[1]});
		drawSlice(currentFrame, texture, .{pos[0] + widthSlice, pos[1] + heightSlice}, .{pos[0] + dim[0] - widthSlice, pos[1] + dim[1] - heightSlice}, .{u[0], v[0]}, .{u[1], v[1]});
		drawSlice(currentFrame, texture, .{pos[0] + dim[0] - widthSlice, pos[1] + heightSlice}, .{pos[0] + dim[0], pos[1] + dim[1] - heightSlice}, .{u[1], v[0]}, .{1, v[1]});
		drawSlice(currentFrame, texture, .{pos[0], pos[1] + dim[1] - heightSlice}, .{pos[0] + widthSlice, pos[1] + dim[1]}, .{0, v[1]}, .{u[0], 1});
		drawSlice(currentFrame, texture, .{pos[0] + widthSlice, pos[1] + dim[1] - heightSlice}, .{pos[0] + dim[0] - widthSlice, pos[1] + dim[1]}, .{u[0], v[1]}, .{u[1], 1});
		drawSlice(currentFrame, texture, .{pos[0] + dim[0] - widthSlice, pos[1] + dim[1] - heightSlice}, .{pos[0] + dim[0], pos[1] + dim[1]}, .{u[1], v[1]}, .{1, 1});
	}

	pub fn customShadedImageOpenGl(uniforms: anytype, _pos: Vec2f, _dim: Vec2f) void {
		var pos = _pos;
		var dim = _dim;
		pos *= @splat(scale);
		pos += translation;
		dim *= @splat(scale);
		pos = @floor(pos);
		dim = @ceil(dim);

		var viewport: [4]c_int = undefined;
		c.glGetIntegerv(c.GL_VIEWPORT, &viewport);
		c.glUniform2f(uniforms.screen, @floatFromInt(viewport[2]), @floatFromInt(viewport[3]));
		c.glUniform2f(uniforms.start, pos[0], pos[1]);
		c.glUniform2f(uniforms.size, dim[0], dim[1]);
		c.glUniform1i(uniforms.color, @bitCast(getColor()));
		c.glUniform2f(uniforms.uvOffset, 0, 0);
		c.glUniform2f(uniforms.uvDim, 1, 1);

		rectVao.bind();
		c.glDrawArrays(c.GL_TRIANGLE_STRIP, 0, 4);
	}

	pub fn customShadedImage(currentFrame: *vulkan.Frame, _uniforms: anytype, pipeline: Pipeline, _pos: Vec2f, _dim: Vec2f) void {
		var pos = _pos;
		var dim = _dim;
		pos *= @splat(scale);
		pos += translation;
		dim *= @splat(scale);
		pos = @floor(pos);
		dim = @ceil(dim);

		var uniforms = _uniforms;
		uniforms.start = pos;
		uniforms.size = dim;
		uniforms.screen = .{@floatFromInt(currentFrame.extent.width), @floatFromInt(currentFrame.extent.height)};
		uniforms.color = @bitCast(getColor());
		uniforms.uvOffset = .{0, 0};
		uniforms.uvDim = .{1, 1};

		currentFrame.guiCommands.pushConstants(pipeline, &uniforms);
		currentFrame.guiCommands.bindVertexArray(rectVao);
		currentFrame.guiCommands.draw(4, 0);
	}

	// ----------------------------------------------------------------------------
	// MARK: customShadedRect()

	pub fn customShadedRectOpenGl(uniforms: anytype, _pos: Vec2f, _dim: Vec2f) void {
		var pos = _pos;
		var dim = _dim;
		pos *= @splat(scale);
		pos += translation;
		dim *= @splat(scale);
		pos = @floor(pos);
		dim = @ceil(dim);

		var viewport: [4]c_int = undefined;
		c.glGetIntegerv(c.GL_VIEWPORT, &viewport);
		c.glUniform2f(uniforms.screen, @floatFromInt(viewport[2]), @floatFromInt(viewport[3]));
		c.glUniform2f(uniforms.start, pos[0], pos[1]);
		c.glUniform2f(uniforms.size, dim[0], dim[1]);
		c.glUniform1i(uniforms.color, @bitCast(getColor()));
		c.glUniform1f(uniforms.scale, scale);

		rectVao.bind();
		c.glDrawArrays(c.GL_TRIANGLE_STRIP, 0, 4);
	}

	pub fn customShadedRect(currentFrame: *vulkan.Frame, _uniforms: anytype, pipeline: Pipeline, _pos: Vec2f, _dim: Vec2f) void {
		var pos = _pos;
		var dim = _dim;
		pos *= @splat(scale);
		pos += translation;
		dim *= @splat(scale);
		pos = @floor(pos);
		dim = @ceil(dim);

		var uniforms = _uniforms;
		uniforms.start = pos;
		uniforms.size = dim;
		uniforms.screen = .{@floatFromInt(currentFrame.extent.width), @floatFromInt(currentFrame.extent.height)};
		uniforms.color = @bitCast(getColor());
		uniforms.scale = scale;

		currentFrame.guiCommands.pushConstants(pipeline, &uniforms);
		currentFrame.guiCommands.bindVertexArray(rectVao);
		currentFrame.guiCommands.draw(4, 0);
	}

	// ----------------------------------------------------------------------------
	// MARK: text()

	pub fn text(currentFrame: *vulkan.Frame, _text: []const u8, x: f32, y: f32, fontSize: f32) void {
		text_rendering.renderText(currentFrame, _text, x, y, fontSize, .{});
	}

	pub inline fn print(currentFrame: *vulkan.Frame, comptime format: []const u8, args: anytype, x: f32, y: f32, fontSize: f32) void {
		const string = main.stackAllocator.print(format, args);
		defer main.stackAllocator.free(string);
		text(currentFrame, string, x, y, fontSize);
	}
};

pub const TextBuffer = struct { // MARK: TextBuffer

	pub const Alignment = enum {
		left,
		center,
		right,
	};

	pub const FontEffect = packed struct(u28) {
		color: u24 = 0xffffff,
		bold: bool = false,
		italic: bool = false,
		underline: bool = false,
		strikethrough: bool = false,

		fn hasLine(self: FontEffect, comptime isUnderline: bool) bool {
			if (isUnderline) return self.underline;
			return self.strikethrough;
		}
	};

	const Line = struct {
		start: f32,
		end: f32,
		color: u24,
		isUnderline: bool,
	};

	const LineBreak = struct {
		index: u32,
		width: f32,
	};

	const GlyphData = struct {
		x_advance: f32,
		y_advance: f32,
		x_offset: f32,
		y_offset: f32,
		character: u21,
		index: u32,
		cluster: u32,
		fontEffect: FontEffect,
		characterIndex: u32,
	};

	alignment: Alignment,
	width: f32,
	buffer: ?*c.hb_buffer_t,
	glyphs: []GlyphData,
	lines: main.ListManaged(Line),
	lineBreaks: main.ListManaged(LineBreak),

	fn addLine(self: *TextBuffer, line: Line) void {
		if (line.start != line.end) {
			self.lines.append(line);
		}
	}

	fn initLines(self: *TextBuffer, comptime isUnderline: bool) void {
		var line: Line = Line{.start = 0, .end = 0, .color = 0, .isUnderline = isUnderline};
		var lastFontEffect: FontEffect = .{};
		for (self.glyphs) |glyph| {
			const fontEffect = glyph.fontEffect;
			if (lastFontEffect.hasLine(isUnderline)) {
				if (fontEffect.color != lastFontEffect.color) {
					self.addLine(line);
					line.color = fontEffect.color;
					line.start = line.end;
				} else if (!fontEffect.hasLine(isUnderline)) {
					self.addLine(line);
				}
			} else if (fontEffect.hasLine(isUnderline)) {
				line.start = line.end;
				line.color = fontEffect.color;
			}
			lastFontEffect = fontEffect;
			line.end += glyph.x_advance;
		}
		if (lastFontEffect.hasLine(isUnderline)) {
			self.addLine(line);
		}
	}

	pub const Parser = struct { // MARK: Parser
		unicodeIterator: std.unicode.Utf8Iterator,
		currentFontEffect: FontEffect,
		parsedText: main.ListManaged(u32),
		fontEffects: main.ListManaged(FontEffect),
		characterIndex: main.ListManaged(u32),
		showControlCharacters: bool,
		curChar: u21 = undefined,
		curIndex: u32 = 0,

		fn appendControlGetNext(self: *Parser) ?void {
			if (self.showControlCharacters) {
				self.fontEffects.append(.{.color = 0x808080});
				self.parsedText.append(self.curChar);
				self.characterIndex.append(self.curIndex);
			}
			self.curIndex = @intCast(self.unicodeIterator.i);
			self.curChar = self.unicodeIterator.nextCodepoint() orelse return null;
		}

		fn appendGetNext(self: *Parser) ?void {
			self.fontEffects.append(self.currentFontEffect);
			self.parsedText.append(self.curChar);
			self.characterIndex.append(self.curIndex);
			self.curIndex = @intCast(self.unicodeIterator.i);
			self.curChar = self.unicodeIterator.nextCodepoint() orelse return null;
		}

		fn peekNextByte(self: *Parser) u8 {
			const next = self.unicodeIterator.peek(1);
			if (next.len == 0) return 0;
			return next[0];
		}

		pub fn parse(self: *Parser) void {
			self.curIndex = @intCast(self.unicodeIterator.i);
			self.curChar = self.unicodeIterator.nextCodepoint() orelse return;
			while (true) {
				switch (self.curChar) {
					'*' => {
						self.appendControlGetNext() orelse return;
						if (self.curChar == '*') {
							self.appendControlGetNext() orelse return;
							self.currentFontEffect.bold = !self.currentFontEffect.bold;
						} else {
							self.currentFontEffect.italic = !self.currentFontEffect.italic;
						}
					},
					'_' => {
						if (self.peekNextByte() == '_') {
							self.appendControlGetNext() orelse return;
							self.appendControlGetNext() orelse return;
							self.currentFontEffect.underline = !self.currentFontEffect.underline;
						} else {
							self.appendGetNext() orelse return;
						}
					},
					'~' => {
						if (self.peekNextByte() == '~') {
							self.appendControlGetNext() orelse return;
							self.appendControlGetNext() orelse return;
							self.currentFontEffect.strikethrough = !self.currentFontEffect.strikethrough;
						} else {
							self.appendGetNext() orelse return;
						}
					},
					'\\' => {
						self.appendControlGetNext() orelse return;
						self.appendGetNext() orelse return;
					},
					'#' => {
						self.appendControlGetNext() orelse return;
						var shift: u5 = 20;
						while (true) : (shift -= 4) {
							self.currentFontEffect.color = (self.currentFontEffect.color & ~(@as(u24, 0xf) << shift)) | @as(u24, switch (self.curChar) {
								'0', '1', '2', '3', '4', '5', '6', '7', '8', '9' => self.curChar - '0',
								'a', 'b', 'c', 'd', 'e', 'f' => self.curChar - 'a' + 10,
								'A', 'B', 'C', 'D', 'E', 'F' => self.curChar - 'A' + 10,
								else => 0,
							}) << shift;
							self.appendControlGetNext() orelse return;
							if (shift == 0) break;
						}
					},
					'§' => {
						self.currentFontEffect = .{.color = self.currentFontEffect.color};
						self.appendControlGetNext() orelse return;
					},
					else => {
						self.appendGetNext() orelse return;
					},
				}
			}
		}

		pub fn countVisibleCharacters(text: []const u8) usize {
			var unicodeIterator = std.unicode.Utf8Iterator{.bytes = text, .i = 0};
			var count: usize = 0;
			var curChar = unicodeIterator.nextCodepoint() orelse return count;
			outer: while (true) {
				switch (curChar) {
					'*' => {
						curChar = unicodeIterator.nextCodepoint() orelse break;
					},
					'_' => {
						curChar = unicodeIterator.nextCodepoint() orelse break;
						if (curChar == '_') {
							curChar = unicodeIterator.nextCodepoint() orelse break;
						} else {
							count += 1;
						}
					},
					'~' => {
						curChar = unicodeIterator.nextCodepoint() orelse break;
						if (curChar == '~') {
							curChar = unicodeIterator.nextCodepoint() orelse break;
						} else {
							count += 1;
						}
					},
					'\\' => {
						curChar = unicodeIterator.nextCodepoint() orelse break;
						curChar = unicodeIterator.nextCodepoint() orelse break;
						count += 1;
					},
					'#' => {
						for (0..7) |_| curChar = unicodeIterator.nextCodepoint() orelse break :outer;
					},
					'§' => {
						curChar = unicodeIterator.nextCodepoint() orelse break;
					},
					else => {
						count += 1;
						curChar = unicodeIterator.nextCodepoint() orelse break;
					},
				}
			}
			return count;
		}
	};

	pub fn init(allocator: NeverFailingAllocator, text: []const u8, initialFontEffect: FontEffect, showControlCharacters: bool, alignment: Alignment) TextBuffer {
		var self: TextBuffer = .{
			.alignment = alignment,
			.width = 1e9,
			.buffer = null,
			.glyphs = &.{},
			.lines = .init(allocator),
			.lineBreaks = .init(allocator),
		};
		// Parse the input text:
		var parser = Parser{
			.unicodeIterator = std.unicode.Utf8Iterator{.bytes = text, .i = 0},
			.currentFontEffect = initialFontEffect,
			.parsedText = .init(main.stackAllocator),
			.fontEffects = .init(allocator),
			.characterIndex = .init(allocator),
			.showControlCharacters = showControlCharacters,
		};
		defer parser.fontEffects.deinit();
		defer parser.parsedText.deinit();
		defer parser.characterIndex.deinit();
		parser.parse();
		if (parser.parsedText.items.len == 0) {
			self.lineBreaks.append(.{.index = 0, .width = 0});
			return self;
		}

		// Let harfbuzz do its thing:
		const buffer = c.hb_buffer_create() orelse @panic("Out of Memory while creating harfbuzz buffer");
		defer c.hb_buffer_destroy(buffer);
		c.hb_buffer_add_utf32(buffer, parser.parsedText.items.ptr, @intCast(parser.parsedText.items.len), 0, @intCast(parser.parsedText.items.len));
		c.hb_buffer_set_direction(buffer, c.HB_DIRECTION_LTR);
		c.hb_buffer_set_script(buffer, c.HB_SCRIPT_COMMON);
		c.hb_buffer_set_language(buffer, c.hb_language_get_default());
		c.hb_shape(text_rendering.harfbuzzFont, buffer, null, 0);
		var glyphInfos: []c.hb_glyph_info_t = undefined;
		var glyphPositions: []c.hb_glyph_position_t = undefined;
		{
			var len: c_uint = 0;
			glyphInfos.ptr = c.hb_buffer_get_glyph_infos(buffer, &len).?;
			glyphPositions.ptr = c.hb_buffer_get_glyph_positions(buffer, &len).?;
			glyphInfos.len = len;
			glyphPositions.len = len;
		}

		// Guess the text index from the given cluster indices. Only works if the number of glyphs and the number of characters in a cluster is the same.
		const textIndexGuess = main.stackAllocator.alloc(u32, glyphInfos.len);
		defer main.stackAllocator.free(textIndexGuess);
		for (textIndexGuess, 0..) |*index, i| {
			if (i == 0 or glyphInfos[i - 1].cluster != glyphInfos[i].cluster) {
				index.* = glyphInfos[i].cluster;
			} else {
				index.* = @min(textIndexGuess[i - 1] + 1, @as(u32, @intCast(parser.parsedText.items.len - 1)));
				for (glyphInfos[i..]) |glyphInfo| {
					if (glyphInfo.cluster != glyphInfos[i].cluster) {
						index.* = @min(index.*, glyphInfo.cluster - 1);
						break;
					}
				}
			}
		}

		// Merge it all together:
		self.glyphs = allocator.alloc(GlyphData, glyphInfos.len);
		for (self.glyphs, 0..) |*glyph, i| {
			glyph.x_advance = @as(f32, @floatFromInt(glyphPositions[i].x_advance))/text_rendering.fontUnitsPerPixel;
			glyph.y_advance = @as(f32, @floatFromInt(glyphPositions[i].y_advance))/text_rendering.fontUnitsPerPixel;
			glyph.x_offset = @as(f32, @floatFromInt(glyphPositions[i].x_offset))/text_rendering.fontUnitsPerPixel;
			glyph.y_offset = @as(f32, @floatFromInt(glyphPositions[i].y_offset))/text_rendering.fontUnitsPerPixel;
			glyph.character = @intCast(parser.parsedText.items[textIndexGuess[i]]);
			glyph.index = glyphInfos[i].codepoint;
			glyph.cluster = glyphInfos[i].cluster;
			glyph.fontEffect = parser.fontEffects.items[textIndexGuess[i]];
			glyph.characterIndex = parser.characterIndex.items[textIndexGuess[i]];
		}

		// Find the lines:
		self.initLines(true);
		self.initLines(false);
		self.lineBreaks.append(.{.index = 0, .width = 0});
		self.lineBreaks.append(.{.index = @intCast(self.glyphs.len), .width = 0});
		return self;
	}

	pub fn deinit(self: TextBuffer) void {
		self.lines.allocator.free(self.glyphs);
		self.lines.deinit();
		self.lineBreaks.deinit();
	}

	fn getLineOffset(self: TextBuffer, line: usize) f32 {
		const factor: f32 = switch (self.alignment) {
			.left => 0,
			.center => 0.5,
			.right => 1,
		};
		const diff = self.width - self.lineBreaks.items[line + 1].width;
		return diff*factor;
	}

	pub fn mousePosToIndex(self: TextBuffer, mousePos: Vec2f, bufferLen: usize) u32 {
		var line: usize = @trunc(@max(0, mousePos[1]/16.0));
		line = @min(line, self.lineBreaks.items.len - 2);
		var x: f32 = self.getLineOffset(line);
		const start = self.lineBreaks.items[line].index;
		const end = self.lineBreaks.items[line + 1].index;
		for (self.glyphs[start..end]) |glyph| {
			if (mousePos[0] < x + glyph.x_advance/2) {
				return @intCast(glyph.characterIndex);
			}

			x += glyph.x_advance;
		}
		return @intCast(if (end < self.glyphs.len) self.glyphs[end - 1].characterIndex else bufferLen);
	}

	pub fn indexToCursorPos(self: TextBuffer, index: u32) Vec2f {
		var x: f32 = 0;
		var y: f32 = 0;
		var i: usize = 0;
		while (true) {
			x = self.getLineOffset(i);
			for (self.glyphs[self.lineBreaks.items[i].index..self.lineBreaks.items[i + 1].index]) |glyph| {
				if (glyph.characterIndex == index) {
					return .{x, y};
				}

				x += glyph.x_advance;
				y -= glyph.y_advance;
			}
			i += 1;
			if (i >= self.lineBreaks.items.len - 1) {
				return .{x, y};
			}
			y += 16;
		}
	}

	/// Returns the calculated dimensions of the text block.
	pub fn calculateLineBreaks(self: *TextBuffer, fontSize: f32, maxLineWidth: f32) Vec2f {
		self.lineBreaks.clearRetainingCapacity();
		const spaceCharacterWidth = 8;
		self.lineBreaks.append(.{.index = 0, .width = 0});
		const scaledMaxWidth = maxLineWidth/fontSize*16.0;
		var lineWidth: f32 = 0;
		var lastSpaceWidth: f32 = 0;
		var lastSpaceIndex: u32 = 0;
		for (self.glyphs, 0..) |glyph, i| {
			lineWidth += glyph.x_advance;
			if (glyph.character == ' ') {
				lastSpaceWidth = lineWidth;
				lastSpaceIndex = @intCast(i + 1);
			}
			if (glyph.character == '\n') {
				self.lineBreaks.append(.{.index = @intCast(i + 1), .width = lineWidth - spaceCharacterWidth});
				lineWidth = 0;
				lastSpaceIndex = 0;
				lastSpaceWidth = 0;
			}
			if (lineWidth > scaledMaxWidth) {
				if (lastSpaceIndex != 0) {
					lineWidth -= lastSpaceWidth;
					self.lineBreaks.append(.{.index = lastSpaceIndex, .width = lastSpaceWidth - spaceCharacterWidth});
					lastSpaceIndex = 0;
					lastSpaceWidth = 0;
				} else {
					self.lineBreaks.append(.{.index = @intCast(i), .width = lineWidth - glyph.x_advance});
					lineWidth = glyph.x_advance;
					lastSpaceIndex = 0;
					lastSpaceWidth = 0;
				}
			}
		}
		self.width = maxLineWidth;
		self.lineBreaks.append(.{.index = @intCast(self.glyphs.len), .width = lineWidth});
		return Vec2f{maxLineWidth*fontSize/16.0, @as(f32, @floatFromInt(self.lineBreaks.items.len - 1))*fontSize};
	}

	pub fn drawSelection(self: TextBuffer, currentFrame: *vulkan.Frame, pos: Vec2f, selectionStart: u32, selectionEnd: u32) void {
		std.debug.assert(selectionStart <= selectionEnd);
		var x: f32 = self.getLineOffset(0);
		var y: f32 = 0;
		var i: usize = 0;
		var j: usize = 0;
		// Find the start row:
		outer: while (i < self.lineBreaks.items.len - 1) : (i += 1) {
			x = self.getLineOffset(i);
			while (j < self.lineBreaks.items[i + 1].index) : (j += 1) {
				const glyph = self.glyphs[j];
				if (glyph.characterIndex >= selectionStart) break :outer;
				x += glyph.x_advance;
				y -= glyph.y_advance;
			}
			y += 16;
		}
		while (i < self.lineBreaks.items.len - 1) {
			const startX = x;
			while (j < self.lineBreaks.items[i + 1].index and j < selectionEnd) : (j += 1) {
				const glyph = self.glyphs[j];
				if (glyph.characterIndex >= selectionEnd) break;
				x += glyph.x_advance;
				y -= glyph.y_advance;
			}
			draw.rect(currentFrame, pos + Vec2f{startX, y}, .{x - startX, 16});
			i += 1;
			if (i >= self.lineBreaks.items.len - 1) break;
			x = self.getLineOffset(i);
			y += 16;
		}
	}

	pub fn uploadRequiredGlyphTextures(self: TextBuffer) void {
		for (self.glyphs) |glyph| {
			if (glyph.character != '\n') {
				_ = text_rendering.getGlyph(glyph.index) catch continue;
			}
		}
	}

	pub fn render(self: TextBuffer, currentFrame: *vulkan.Frame, _x: f32, _y: f32, _fontSize: f32) void {
		self.renderShadow(currentFrame, _x, _y, _fontSize);
		self.renderTextWithoutShadow(currentFrame, _x, _y, _fontSize);
	}

	pub fn renderTextWithoutShadow(self: TextBuffer, currentFrame: *vulkan.Frame, _x: f32, _y: f32, _fontSize: f32) void {
		const oldTranslation = draw.setTranslation(.{_x, _y});
		defer draw.restoreTranslation(oldTranslation);
		const oldScale = draw.setScale(_fontSize/16.0);
		defer draw.restoreScale(oldScale);
		var x: f32 = 0;
		var y: f32 = 0;

		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.guiCommands.bindPipeline(currentFrame, text_rendering.pipeline, draw.getScissor());
			currentFrame.guiCommands.pushConstants(text_rendering.pipeline, &text_rendering.CompleteUniforms{
				.glyphData = undefined,
				.scene = .{@floatFromInt(currentFrame.extent.width), @floatFromInt(currentFrame.extent.height)},
				.ratio = draw.scale,
				.inColor = @bitCast(draw.getColor()),
				.fontSize = .{@floatFromInt(text_rendering.textureWidth), @floatFromInt(text_rendering.textureHeight)},
			});
			currentFrame.guiCommands.bindDescriptors(text_rendering.pipeline, &.{
				.{.image = .{.binding = 0, .image = text_rendering.glyphTexture[0].vulkanImage}},
			});

			currentFrame.guiCommands.bindVertexArray(draw.rectVao);
		} else {
			var viewport: [4]c_int = undefined;
			c.glGetIntegerv(c.GL_VIEWPORT, &viewport);
			text_rendering.pipeline.bind(draw.getScissor());

			c.glUniform2f(text_rendering.uniforms.scene, @floatFromInt(viewport[2]), @floatFromInt(viewport[3]));
			c.glUniform1f(text_rendering.uniforms.ratio, draw.scale);
			c.glUniform1ui(text_rendering.uniforms.inColor, @bitCast(draw.getColor()));
			c.glActiveTexture(c.GL_TEXTURE0);
			c.glBindTexture(c.GL_TEXTURE_2D, text_rendering.glyphTexture[0].textureID);

			draw.rectVao.bind();
		}
		const lineWraps: []f32 = main.stackAllocator.alloc(f32, self.lineBreaks.items.len - 1);
		defer main.stackAllocator.free(lineWraps);
		var i: usize = 0;
		while (i < self.lineBreaks.items.len - 1) : (i += 1) {
			x = self.getLineOffset(i);
			for (self.glyphs[self.lineBreaks.items[i].index..self.lineBreaks.items[i + 1].index]) |glyph| {
				if (glyph.character != '\n') {
					const ftGlyph = text_rendering.getGlyph(glyph.index) catch continue;
					text_rendering.drawGlyph(currentFrame, ftGlyph, x + glyph.x_offset, y - glyph.y_offset, @bitCast(glyph.fontEffect));
				}
				x += glyph.x_advance;
				y -= glyph.y_advance;
			}
			lineWraps[i] = x - self.getLineOffset(i);
			x = 0;
			y += 16;
		}

		for (self.lines.items) |_line| {
			var line: Line = _line;
			y = 0;
			y += if (line.isUnderline) 15 else 8;
			const oldColor = draw.setColor(line.color | (@as(u32, 0xff000000)));
			defer draw.restoreColor(oldColor);
			for (lineWraps, 0..) |lineWrap, j| {
				const lineStart = @max(0, line.start);
				const lineEnd = @min(lineWrap, line.end);
				if (lineStart < lineEnd) {
					const start = Vec2f{lineStart + self.getLineOffset(j), y};
					const dim = Vec2f{lineEnd - lineStart, 1};
					draw.rect(currentFrame, start, dim);
				}
				line.start -= lineWrap;
				line.end -= lineWrap;
				y += 16;
			}
		}
	}

	fn shadowColor(color: u24) u24 {
		const r: f32 = @floatFromInt(color >> 16);
		const g: f32 = @floatFromInt(color >> 8 & 255);
		const b: f32 = @floatFromInt(color & 255);
		const perceivedBrightness = @sqrt(0.299*r*r + 0.587*g*g + 0.114*b*b);
		if (perceivedBrightness < 64) {
			return 0xffffff; // Make shadows white for better readability.
		} else {
			return 0;
		}
	}

	fn renderShadow(self: TextBuffer, currentFrame: *vulkan.Frame, _x: f32, _y: f32, _fontSize: f32) void { // Basically a copy of render with some color and position changes.
		const oldTranslation = draw.setTranslation(.{_x + _fontSize/16.0, _y + _fontSize/16.0});
		defer draw.restoreTranslation(oldTranslation);
		const oldScale = draw.setScale(_fontSize/16.0);
		defer draw.restoreScale(oldScale);
		var x: f32 = 0;
		var y: f32 = 0;

		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.guiCommands.bindPipeline(currentFrame, text_rendering.pipeline, draw.getScissor());
			currentFrame.guiCommands.pushConstants(text_rendering.pipeline, &text_rendering.CompleteUniforms{
				.glyphData = undefined,
				.scene = .{@floatFromInt(currentFrame.extent.width), @floatFromInt(currentFrame.extent.height)},
				.ratio = draw.scale,
				.inColor = @bitCast(draw.getColor()),
				.fontSize = .{@floatFromInt(text_rendering.textureWidth), @floatFromInt(text_rendering.textureHeight)},
			});
			currentFrame.guiCommands.bindDescriptors(text_rendering.pipeline, &.{
				.{.image = .{.binding = 0, .image = text_rendering.glyphTexture[0].vulkanImage}},
			});

			currentFrame.guiCommands.bindVertexArray(draw.rectVao);
		} else {
			var viewport: [4]c_int = undefined;
			c.glGetIntegerv(c.GL_VIEWPORT, &viewport);
			text_rendering.pipeline.bind(draw.getScissor());

			c.glUniform2f(text_rendering.uniforms.scene, @floatFromInt(viewport[2]), @floatFromInt(viewport[3]));
			c.glUniform1f(text_rendering.uniforms.ratio, draw.scale);
			c.glUniform1ui(text_rendering.uniforms.inColor, @bitCast(draw.getColor()));
			c.glActiveTexture(c.GL_TEXTURE0);
			c.glBindTexture(c.GL_TEXTURE_2D, text_rendering.glyphTexture[0].textureID);
			draw.rectVao.bind();
		}
		const lineWraps: []f32 = main.stackAllocator.alloc(f32, self.lineBreaks.items.len - 1);
		defer main.stackAllocator.free(lineWraps);
		var i: usize = 0;
		while (i < self.lineBreaks.items.len - 1) : (i += 1) {
			x = self.getLineOffset(i);
			for (self.glyphs[self.lineBreaks.items[i].index..self.lineBreaks.items[i + 1].index]) |glyph| {
				if (glyph.character != '\n') {
					const ftGlyph = text_rendering.getGlyph(glyph.index) catch continue;
					var fontEffect = glyph.fontEffect;
					fontEffect.color = shadowColor(fontEffect.color);
					text_rendering.drawGlyph(currentFrame, ftGlyph, x + glyph.x_offset, y - glyph.y_offset, @bitCast(fontEffect));
				}
				x += glyph.x_advance;
				y -= glyph.y_advance;
			}
			lineWraps[i] = x - self.getLineOffset(i);
			x = 0;
			y += 16;
		}

		for (self.lines.items) |_line| {
			var line: Line = _line;
			y = 0;
			y += if (line.isUnderline) 15 else 8;
			const oldColor = draw.setColor(shadowColor(line.color) | (@as(u32, 0xff000000)));
			defer draw.restoreColor(oldColor);
			for (lineWraps, 0..) |lineWrap, j| {
				const lineStart = @max(0, line.start);
				const lineEnd = @min(lineWrap, line.end);
				if (lineStart < lineEnd) {
					const start = Vec2f{lineStart + self.getLineOffset(j), y};
					const dim = Vec2f{lineEnd - lineStart, 1};
					draw.rect(currentFrame, start, dim);
				}
				line.start -= lineWrap;
				line.end -= lineWrap;
				y += 16;
			}
		}
	}
};

const text_rendering = struct { // MARK: text_rendering
	const Glyph = struct {
		textureX: i32,
		size: Vec2i,
		bearing: Vec2i,
		advance: f32,
	};
	var pipeline: Pipeline = undefined;
	var uniforms: struct {
		textureBounds: c_int,
		textureRect: c_int,
		scene: c_int,
		offset: c_int,
		ratio: c_int,
		fontEffects: c_int,
		inColor: c_int,
		fontSize: c_int,
	} = undefined;

	const CompleteUniforms = extern struct {
		glyphData: GlypUniforms,
		scene: [2]f32 align(8),
		ratio: f32,
		inColor: c_uint,
		fontSize: [2]f32 align(8),
	};

	const GlypUniforms = extern struct {
		textureRect: [4]f32 align(16),
		offset: [2]f32 align(8),
		fontEffects: c_int,
		textureBounds: [4]f32 align(16),
	};

	var freetypeLib: c.FT_Library = undefined;
	var freetypeFace: c.FT_Face = undefined;
	var harfbuzzFace: ?*c.hb_face_t = undefined;
	var harfbuzzFont: ?*c.hb_font_t = undefined;
	var glyphMapping: main.ListManaged(u31) = undefined;
	var glyphData: main.ListManaged(Glyph) = undefined;
	var glyphTexture: [2]Texture = undefined;
	var textureWidth: i32 = 1024;
	const textureHeight: i32 = 16;
	var textureOffset: i32 = 0;
	var fontUnitsPerPixel: f32 = undefined;

	fn ftError(errorCode: c.FT_Error) !void {
		if (errorCode == 0) return;
		const errorString = c.FT_Error_String(errorCode);
		std.log.err("Got freetype error {s}", .{errorString});
		return error.freetype;
	}

	fn init() !void {
		pipeline = Pipeline.init(
			"assets/cubyz/shaders/graphics/Text.vert",
			"assets/cubyz/shaders/graphics/Text.frag",
			"",
			&uniforms,
			draw.SimpleVertex2D,
			.{
				.bindings = &.{.sampler(0, .{.fragment = true})},
				.rasterState = .{.cullMode = .none},
				.depthStencilState = .{.depthTest = false, .depthWrite = false},
				.blendState = .{.attachments = &.{.alphaBlending}, .formats = &.{.swapChain}},
				.inputAssemblyState = .{.topology = .triangleStrip},
				.pushConstantSize = @sizeOf(CompleteUniforms),
			},
		);
		errdefer pipeline.deinit();
		try ftError(c.FT_Init_FreeType(&freetypeLib));
		try ftError(c.FT_New_Face(freetypeLib, "assets/cubyz/fonts/unscii-16-full.ttf", 0, &freetypeFace));
		try ftError(c.FT_Set_Pixel_Sizes(freetypeFace, 0, textureHeight));
		harfbuzzFace = c.hb_ft_face_create_referenced(freetypeFace);
		harfbuzzFont = c.hb_font_create(harfbuzzFace);
		fontUnitsPerPixel = @as(f32, @floatFromInt(freetypeFace.*.units_per_EM))/@as(f32, @floatFromInt(textureHeight));

		glyphMapping = .init(main.globalAllocator);
		glyphData = .init(main.globalAllocator);
		glyphData.append(undefined); // 0 is a reserved value.
		glyphTexture = .{
			.initFromImage(Image.emptyImage),
			.initFromImage(Image.emptyImage),
		};

		if (main.settings.launch_config.vulkanTestingMode) {
			glyphTexture[0].vulkanImage = vulkan.Image.init(.{textureWidth, textureHeight, 1}, .{
				.format = c.VK_FORMAT_R8_UNORM,
				.usage = c.VK_IMAGE_USAGE_TRANSFER_DST_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT | c.VK_IMAGE_USAGE_TRANSFER_SRC_BIT,
			});
		} else {
			pipeline.bind(null);
			c.glUniform2f(uniforms.fontSize, @floatFromInt(textureWidth), @floatFromInt(textureHeight));
			glyphTexture[0].bind();

			c.glTexImage2D(c.GL_TEXTURE_2D, 0, c.GL_R8, textureWidth, textureHeight, 0, c.GL_RED, c.GL_UNSIGNED_BYTE, null);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MIN_FILTER, c.GL_NEAREST);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MAG_FILTER, c.GL_NEAREST);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_S, c.GL_REPEAT);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_T, c.GL_REPEAT);
			glyphTexture[1].bind();

			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MIN_FILTER, c.GL_NEAREST);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MAG_FILTER, c.GL_NEAREST);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_S, c.GL_REPEAT);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_T, c.GL_REPEAT);
		}
	}

	fn deinit() void {
		pipeline.deinit();
		ftError(c.FT_Done_FreeType(freetypeLib)) catch {};
		glyphMapping.deinit();
		glyphData.deinit();
		glyphTexture[0].deinit();
		glyphTexture[1].deinit();
		c.hb_font_destroy(harfbuzzFont);
	}

	fn resizeTexture(newWidth: i32) void {
		textureWidth = newWidth;
		if (main.settings.launch_config.vulkanTestingMode) {
			const old = glyphTexture[0];
			glyphTexture[0].vulkanImage = vulkan.Image.init(.{textureWidth, textureHeight, 1}, .{
				.format = c.VK_FORMAT_R8_UNORM,
				.usage = c.VK_IMAGE_USAGE_TRANSFER_DST_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT | c.VK_IMAGE_USAGE_TRANSFER_SRC_BIT,
			});
			glyphTexture[0].vulkanImage.uploadImage(old.vulkanImage);
			old.vulkanImage.deferredDeinit();
		} else {
			const swap = glyphTexture[1];
			glyphTexture[1] = glyphTexture[0];
			glyphTexture[0] = swap;
			c.glActiveTexture(c.GL_TEXTURE0);
			c.glBindTexture(c.GL_TEXTURE_2D, glyphTexture[0].textureID);
			c.glTexImage2D(c.GL_TEXTURE_2D, 0, c.GL_R8, newWidth, textureHeight, 0, c.GL_RED, c.GL_UNSIGNED_BYTE, null);
			c.glCopyImageSubData(glyphTexture[1].textureID, c.GL_TEXTURE_2D, 0, 0, 0, 0, glyphTexture[0].textureID, c.GL_TEXTURE_2D, 0, 0, 0, 0, textureOffset, textureHeight, 1);

			pipeline.bind(draw.getScissor());
			c.glUniform2f(uniforms.fontSize, @floatFromInt(textureWidth), @floatFromInt(textureHeight));
		}
	}

	fn uploadData(bitmap: c.FT_Bitmap) void {
		const buffer = bitmap.buffer orelse return;
		const pitch: u32 = @intCast(bitmap.pitch);
		if (textureOffset + @as(i32, @intCast(bitmap.width)) > textureWidth) {
			resizeTexture(textureWidth*2);
		}
		if (main.settings.launch_config.vulkanTestingMode) {
			glyphTexture[0].vulkanImage.uploadData(buffer[0 .. pitch*bitmap.rows], .{
				.imageOffset = .{.x = textureOffset},
				.imageExtent = .{.width = bitmap.width, .height = bitmap.rows, .depth = 1},
			});
		} else {
			c.glPixelStorei(c.GL_UNPACK_ALIGNMENT, 1);
			c.glActiveTexture(c.GL_TEXTURE0);
			c.glBindTexture(c.GL_TEXTURE_2D, glyphTexture[0].textureID);
			c.glTexSubImage2D(c.GL_TEXTURE_2D, 0, textureOffset, 0, @intCast(bitmap.width), @intCast(bitmap.rows), c.GL_RED, c.GL_UNSIGNED_BYTE, buffer);
		}
		textureOffset += @intCast(bitmap.width);
	}

	fn getGlyph(index: u32) !Glyph {
		if (index >= glyphMapping.items.len) {
			glyphMapping.appendNTimes(0, index - glyphMapping.items.len + 1);
		}
		if (glyphMapping.items[index] == 0) { // glyph was not initialized yet.
			try ftError(c.FT_Load_Glyph(freetypeFace, index, c.FT_LOAD_RENDER | c.FT_LOAD_NO_AUTOHINT));
			const glyph = freetypeFace.*.glyph;
			const bitmap = glyph.*.bitmap;
			const width = bitmap.width;
			const height = bitmap.rows;
			glyphMapping.items[index] = @intCast(glyphData.items.len);
			glyphData.addOne().* = Glyph{
				.textureX = textureOffset,
				.size = Vec2i{@intCast(width), @intCast(height)},
				.bearing = Vec2i{glyph.*.bitmap_left, 16 - glyph.*.bitmap_top},
				.advance = @as(f32, @floatFromInt(glyph.*.advance.x))/@as(f32, 1 << 6),
			};
			uploadData(bitmap);
		}
		return glyphData.items[glyphMapping.items[index]];
	}

	fn drawGlyph(currentFrame: *vulkan.Frame, glyph: Glyph, _x: f32, _y: f32, fontEffects: u28) void {
		var x = _x;
		var y = _y;
		x *= draw.scale;
		y *= draw.scale;
		x += draw.translation[0];
		y += draw.translation[1];
		x = @floor(x);
		y = @ceil(y);

		var glypUniforms: GlypUniforms = .{
			.textureRect = .{@floatFromInt(glyph.textureX), 0, @floatFromInt(glyph.size[0]), @floatFromInt(glyph.size[1])},
			.offset = .{@as(f32, @floatFromInt(glyph.bearing[0]))*draw.scale + x, @as(f32, @floatFromInt(glyph.bearing[1]))*draw.scale + y},
			.fontEffects = fontEffects,
			.textureBounds = .{@floatFromInt(glyph.textureX), 0, @floatFromInt(glyph.size[0]), @floatFromInt(glyph.size[1])},
		};
		if (fontEffects & 0x1000000 != 0) { // bold
			glypUniforms.textureRect = .{@floatFromInt(glyph.textureX - 1), -1, @floatFromInt(glyph.size[0] + 2), @floatFromInt(glyph.size[1] + 2)};
			glypUniforms.offset = .{@as(f32, @floatFromInt(glyph.bearing[0]))*draw.scale + x - 1, @as(f32, @floatFromInt(glyph.bearing[1]))*draw.scale + y - 1};
		}

		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.guiCommands.pushConstants(text_rendering.pipeline, &glypUniforms);
			currentFrame.guiCommands.draw(4, 0);
		} else {
			c.glUniform1i(uniforms.fontEffects, glypUniforms.fontEffects);
			c.glUniform4f(uniforms.textureBounds, glypUniforms.textureBounds[0], glypUniforms.textureBounds[1], glypUniforms.textureBounds[2], glypUniforms.textureBounds[3]);
			c.glUniform2f(uniforms.offset, glypUniforms.offset[0], glypUniforms.offset[1]);
			c.glUniform4f(uniforms.textureRect, glypUniforms.textureRect[0], glypUniforms.textureRect[1], glypUniforms.textureRect[2], glypUniforms.textureRect[3]);
			c.glDrawArrays(c.GL_TRIANGLE_STRIP, 0, 4);
		}
	}

	fn renderText(currentFrame: *vulkan.Frame, text: []const u8, x: f32, y: f32, fontSize: f32, initialFontEffect: TextBuffer.FontEffect) void {
		const buf = TextBuffer.init(main.stackAllocator, text, initialFontEffect, false, .left);
		defer buf.deinit();

		buf.render(currentFrame, x, y, fontSize);
	}
};

pub fn init() void { // MARK: init()
	pipelines.init();
	draw.initImage();
	draw.initLine();
	draw.initRect();
	draw.initRectBorder();
	text_rendering.init() catch |err| {
		std.log.err("Error while initializing text_rendering: {s}", .{@errorName(err)});
	};
	block_texture.init();
	frame_uniforms.init();
}

pub fn deinit() void {
	frame_uniforms.deinit();
	draw.deinitImage();
	draw.deinitLine();
	draw.deinitRect();
	draw.deinitRectBorder();
	text_rendering.deinit();
	block_texture.deinit();
	pipelines.deinit();
}

pub const VertexArray = struct { // MARK: VertexArray
	vao: c_uint,
	vbo: c_uint,
	ibo: ?c_uint,
	buffer: vulkan.Buffer,
	indicesOffset: usize,
	hasIndices: bool,

	pub const EmptyVertex = struct {
		_: void,
		pub const attributeDescriptions: []const c.VkVertexInputAttributeDescription = &.{};
	};

	pub fn init(T: type, data: []const T, indices_: ?[]const u32) VertexArray {
		var result: VertexArray = undefined;
		result.hasIndices = indices_ != null;
		result.ibo = null;

		if (!main.settings.launch_config.vulkanTestingMode) {
			c.glGenVertexArrays(1, &result.vao);
			c.glBindVertexArray(result.vao);
			c.glGenBuffers(1, &result.vbo);
			c.glBindBuffer(c.GL_ARRAY_BUFFER, result.vbo);
			c.glBufferData(c.GL_ARRAY_BUFFER, @intCast(data.len*@sizeOf(T)), data.ptr, c.GL_STATIC_DRAW);
			if (indices_) |indices| {
				std.debug.assert(indices.len != 0);
				result.ibo = 0;
				c.glGenBuffers(1, &result.ibo.?);
				c.glBindBuffer(c.GL_ELEMENT_ARRAY_BUFFER, result.ibo.?);
				c.glBufferData(c.GL_ELEMENT_ARRAY_BUFFER, @intCast(indices.len*@sizeOf(u32)), indices.ptr, c.GL_STATIC_DRAW);
			}

			const attributeDescriptions: []const c.VkVertexInputAttributeDescription = T.attributeDescriptions;
			inline for (attributeDescriptions) |desc| {
				std.debug.assert(desc.binding == 0);
				c.glEnableVertexAttribArray(desc.location);
				const glType = comptime switch (desc.format) {
					c.VK_FORMAT_R32_SFLOAT => c.GL_FLOAT,
					c.VK_FORMAT_R32G32_SFLOAT => c.GL_FLOAT,
					c.VK_FORMAT_R32G32B32_SFLOAT => c.GL_FLOAT,
					c.VK_FORMAT_R32G32B32A32_SFLOAT => c.GL_FLOAT,
					c.VK_FORMAT_R32_UINT => c.GL_UNSIGNED_INT,
					else => @compileError("Unrecognized format"),
				};
				const size = comptime switch (desc.format) {
					c.VK_FORMAT_R32_SFLOAT => 1,
					c.VK_FORMAT_R32G32_SFLOAT => 2,
					c.VK_FORMAT_R32G32B32_SFLOAT => 3,
					c.VK_FORMAT_R32G32B32A32_SFLOAT => 4,
					c.VK_FORMAT_R32_UINT => 1,
					else => @compileError("Unrecognized format"),
				};
				switch (glType) {
					c.GL_UNSIGNED_INT => c.glVertexAttribIPointer(desc.location, size, glType, @sizeOf(T), @ptrFromInt(desc.offset)),
					c.GL_FLOAT => c.glVertexAttribPointer(desc.location, size, glType, c.GL_FALSE, @sizeOf(T), @ptrFromInt(desc.offset)),
					else => unreachable,
				}
			}

			c.glBindVertexArray(0);
		}

		if (main.settings.launch_config.vulkanTestingMode) {
			const indices = indices_ orelse &.{};
			result.indicesOffset = std.mem.alignForward(usize, data.len*@sizeOf(T), @alignOf(u32));
			result.buffer = .init(
				result.indicesOffset + indices.len*@sizeOf(u32),
				.{.usage = c.VK_BUFFER_USAGE_TRANSFER_DST_BIT | c.VK_BUFFER_USAGE_VERTEX_BUFFER_BIT | c.VK_BUFFER_USAGE_INDEX_BUFFER_BIT},
			);
			result.buffer.uploadData(0, std.mem.sliceAsBytes(data));
			result.buffer.uploadData(result.indicesOffset, std.mem.sliceAsBytes(indices));
		}
		return result;
	}

	pub fn deinit(self: VertexArray) void {
		if (main.settings.launch_config.vulkanTestingMode) {
			self.buffer.deferredDeinit();
		} else {
			c.glDeleteVertexArrays(1, &self.vao);
			c.glDeleteBuffers(1, &self.vbo);
			if (self.ibo != null) {
				c.glDeleteBuffers(1, &self.ibo.?);
			}
		}
	}

	pub fn bind(self: VertexArray) void {
		c.glBindVertexArray(self.vao);
	}
};

pub const SSBO = struct { // MARK: SSBO
	bufferID: c_uint,
	buffer: ?vulkan.Buffer = null,
	pub fn init() SSBO {
		var self = SSBO{.bufferID = undefined};
		if (!main.settings.launch_config.vulkanTestingMode) {
			c.glGenBuffers(1, &self.bufferID);
		}
		return self;
	}

	pub fn initStatic(comptime T: type, data: []const T) SSBO {
		var self = SSBO{.bufferID = undefined};
		if (main.settings.launch_config.vulkanTestingMode) {
			self.buffer = .init(data.len*@sizeOf(T), .{.usage = c.VK_BUFFER_USAGE_TRANSFER_DST_BIT | c.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT});
			self.buffer.?.uploadData(0, std.mem.sliceAsBytes(data));
		} else {
			c.glGenBuffers(1, &self.bufferID);
			c.glBindBuffer(c.GL_SHADER_STORAGE_BUFFER, self.bufferID);
			c.glBufferStorage(c.GL_SHADER_STORAGE_BUFFER, @intCast(data.len*@sizeOf(T)), data.ptr, 0);
		}
		return self;
	}

	pub fn initStaticSize(comptime T: type, len: usize) SSBO {
		var self = SSBO{.bufferID = undefined};
		if (main.settings.launch_config.vulkanTestingMode) {
			self.buffer = .init(len*@sizeOf(T), .{.usage = c.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT});
		} else {
			c.glGenBuffers(1, &self.bufferID);
			c.glBindBuffer(c.GL_SHADER_STORAGE_BUFFER, self.bufferID);
			c.glBufferStorage(c.GL_SHADER_STORAGE_BUFFER, @intCast(len*@sizeOf(T)), null, 0);
		}
		return self;
	}

	pub fn initDynamicSize(comptime T: type, len: usize) SSBO {
		var self = SSBO{.bufferID = undefined};
		if (main.settings.launch_config.vulkanTestingMode) {
			self.buffer = .init(len*@sizeOf(T), .{.usage = c.VK_BUFFER_USAGE_TRANSFER_DST_BIT | c.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT});
		} else {
			c.glGenBuffers(1, &self.bufferID);
			c.glBindBuffer(c.GL_SHADER_STORAGE_BUFFER, self.bufferID);
			c.glBufferData(c.GL_SHADER_STORAGE_BUFFER, @intCast(len*@sizeOf(T)), null, c.GL_DYNAMIC_DRAW);
			c.glBindBuffer(c.GL_SHADER_STORAGE_BUFFER, 0);
		}
		return self;
	}

	pub fn deinit(self: SSBO) void {
		if (main.settings.launch_config.vulkanTestingMode) {
			if (self.buffer) |buffer| buffer.deferredDeinit();
		} else {
			c.glDeleteBuffers(1, &self.bufferID);
		}
	}

	pub fn bind(self: SSBO, binding: c_uint) void {
		c.glBindBufferBase(c.GL_SHADER_STORAGE_BUFFER, binding, self.bufferID);
	}

	pub fn bufferData(self: SSBO, comptime T: type, data: []const T) void {
		if (self.buffer) |buffer| {
			buffer.uploadData(0, std.mem.sliceAsBytes(data));
		} else {
			c.glBindBuffer(c.GL_SHADER_STORAGE_BUFFER, self.bufferID);
			c.glBufferData(c.GL_SHADER_STORAGE_BUFFER, @intCast(data.len*@sizeOf(T)), data.ptr, c.GL_STATIC_DRAW);
			c.glBindBuffer(c.GL_SHADER_STORAGE_BUFFER, 0);
		}
	}

	pub fn bufferSubData(self: SSBO, comptime T: type, data: []const T) void {
		if (self.buffer) |buffer| {
			buffer.uploadData(0, std.mem.sliceAsBytes(data));
		} else {
			c.glBindBuffer(c.GL_SHADER_STORAGE_BUFFER, self.bufferID);
			c.glBufferSubData(c.GL_SHADER_STORAGE_BUFFER, 0, @intCast(data.len*@sizeOf(T)), data.ptr);
			c.glBindBuffer(c.GL_SHADER_STORAGE_BUFFER, 0);
		}
	}
};

pub const SubAllocation = struct {
	start: u31,
	len: u31,
};

/// A big SSBO that is able to allocate/free smaller regions.
pub fn LargeBuffer(comptime Entry: type) type { // MARK: LargerBuffer
	return struct {
		ssbo: SSBO,
		freeBlocks: main.ListManaged(SubAllocation),
		fences: [3]c.GLsync,
		fencedFreeLists: [3]main.ListManaged(SubAllocation),
		activeFreeList: u8,
		lastFrameFreed: usize,
		capacity: u31,
		used: u31,
		binding: c_uint,
		stagingBuffer: ?vulkan.Buffer.Staging = null,
		options: Options,

		const Self = @This();

		fn createBuffer(self: *Self, size: u31) void {
			self.ssbo = .init();
			const bytes = @as(u63, size)*@sizeOf(Entry);
			self.capacity = size;
			if (main.settings.launch_config.vulkanTestingMode) {
				self.ssbo.buffer = .init(bytes, .{
					.usage = @as(c.VkBufferUsageFlags, c.VK_BUFFER_USAGE_TRANSFER_DST_BIT | c.VK_BUFFER_USAGE_TRANSFER_SRC_BIT | c.VK_BUFFER_USAGE_STORAGE_BUFFER_BIT) | self.options.extraUsageFlags,
				});
			} else {
				c.glBindBuffer(c.GL_SHADER_STORAGE_BUFFER, self.ssbo.bufferID);
				const flags = c.GL_MAP_WRITE_BIT | c.GL_DYNAMIC_STORAGE_BIT;
				c.glBufferStorage(c.GL_SHADER_STORAGE_BUFFER, bytes, null, flags);
				self.ssbo.bind(self.binding);
			}
		}

		const Options = struct {
			extraUsageFlags: c.VkBufferUsageFlags = 0,
		};
		pub fn init(self: *Self, allocator: NeverFailingAllocator, size: u31, binding: c_uint, options: Options) void {
			self.stagingBuffer = null;
			self.used = 0;
			self.binding = binding;
			self.options = options;
			self.createBuffer(size);
			self.activeFreeList = 0;
			if (main.settings.launch_config.vulkanTestingMode) {
				self.lastFrameFreed = vulkan.gpu_garbage_collection.currentFrame;
			} else {
				for (&self.fences) |*fence| {
					fence.* = c.glFenceSync(c.GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
				}
			}
			for (&self.fencedFreeLists) |*list| {
				list.* = .init(allocator);
			}

			self.freeBlocks = .init(allocator);
			self.freeBlocks.append(.{.start = 0, .len = size});
		}

		pub fn deinit(self: *Self) void {
			if (!main.settings.launch_config.vulkanTestingMode) {
				for (self.fences) |fence| {
					c.glDeleteSync(fence);
				}
			}
			for (self.fencedFreeLists) |list| {
				list.deinit();
			}
			self.ssbo.deinit();
			self.freeBlocks.deinit();
		}

		pub fn beginRender(self: *Self) void {
			if (!main.settings.launch_config.vulkanTestingMode) {
				self.activeFreeList += 1;
				if (self.activeFreeList == self.fences.len) self.activeFreeList = 0;
				const endTime = main.timestamp().addDuration(.fromMilliseconds(5));
				while (self.fencedFreeLists[self.activeFreeList].popOrNull()) |allocation| {
					self.finalFree(allocation);
					if (main.timestamp().durationTo(endTime).nanoseconds < 0) break; // TODO: Remove after #1434
				}
				_ = c.glClientWaitSync(self.fences[self.activeFreeList], 0, c.GL_TIMEOUT_IGNORED); // Make sure the render calls that accessed these parts of the buffer have finished.
			}
		}

		pub fn endRender(self: *Self) void {
			if (main.settings.launch_config.vulkanTestingMode) return;

			c.glDeleteSync(self.fences[self.activeFreeList]);
			self.fences[self.activeFreeList] = c.glFenceSync(c.GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
		}

		pub fn processFreeLists(self: *Self) void {
			if (!main.settings.launch_config.vulkanTestingMode) return;
			if (self.activeFreeList == vulkan.gpu_garbage_collection.currentFrame) return;
			const endTime = main.timestamp().addDuration(.fromMilliseconds(5));
			outer: while (self.lastFrameFreed != vulkan.gpu_garbage_collection.currentFrame) {
				self.lastFrameFreed += 1;
				self.activeFreeList += 1;
				if (self.activeFreeList == self.fences.len) self.activeFreeList = 0;
				while (self.fencedFreeLists[self.activeFreeList].popOrNull()) |toFree| {
					self.finalFree(toFree);
					if (main.timestamp().durationTo(endTime).nanoseconds < 0) break :outer; // TODO: Remove after #1434
				}
			}
		}

		pub fn rawAlloc(self: *Self, size: u31) SubAllocation {
			self.processFreeLists();
			var smallestBlock: ?*SubAllocation = null;
			for (self.freeBlocks.items, 0..) |*block, i| {
				if (size == block.len) {
					self.used += size;
					return self.freeBlocks.swapRemove(i);
				}
				if (size < block.len and if (smallestBlock) |_smallestBlock| block.len < _smallestBlock.len else true) {
					smallestBlock = block;
				}
			}
			if (smallestBlock) |block| {
				const result = SubAllocation{.start = block.start, .len = size};
				block.start += size;
				block.len -= size;
				self.used += size;
				return result;
			} else {
				std.log.info("Resizing internal mesh buffer from {} MiB to {} MiB", .{@as(usize, self.capacity)*@sizeOf(Entry) >> 20, (@as(usize, self.capacity)*@sizeOf(Entry) >> 20)*2});
				const oldCapacity = self.capacity;
				var newCapacity = self.capacity*|2;
				if (main.settings.launch_config.vulkanTestingMode) {
					if (@as(usize, newCapacity)*@sizeOf(Entry) >= vulkan.deviceProperties.v10.limits.maxStorageBufferRange) newCapacity -= @sizeOf(Entry);
					if (@as(usize, newCapacity)*@sizeOf(Entry) >= vulkan.deviceProperties.v10.limits.maxStorageBufferRange) @panic("Vulkan buffer size limit reached. Please lower your render distance.");
				} else {
					if (@as(usize, self.capacity)*@sizeOf(Entry)*2 > 1 << 31) @panic("OpenGL 2 GiB buffer size limit reached. Please lower your render distance.");
				}
				const oldBuffer = self.ssbo;
				defer oldBuffer.deinit();
				self.createBuffer(newCapacity);
				self.used += self.capacity - oldCapacity;
				self.finalFree(.{.start = oldCapacity, .len = self.capacity - oldCapacity});

				if (main.settings.launch_config.vulkanTestingMode) {
					vulkan.upload.commandBuffer().pipelineBarrier(.{.bufferMemoryBarriers = &.{.{
						.sType = c.VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER_2,
						.srcStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT | c.VK_PIPELINE_STAGE_2_ALL_GRAPHICS_BIT | c.VK_PIPELINE_STAGE_2_TRANSFER_BIT,
						.srcAccessMask = c.VK_ACCESS_2_MEMORY_WRITE_BIT,
						.dstStageMask = c.VK_PIPELINE_STAGE_2_COPY_BIT,
						.dstAccessMask = c.VK_ACCESS_2_MEMORY_READ_BIT,
						.buffer = oldBuffer.buffer.?.handle,
						.offset = 0,
						.size = c.VK_WHOLE_SIZE,
					}}});
					vulkan.upload.commandBuffer().copyBuffer(self.ssbo.buffer.?, 0, oldBuffer.buffer.?, 0, @as(usize, oldCapacity)*@sizeOf(Entry));
					vulkan.upload.commandBuffer().pipelineBarrier(.{.bufferMemoryBarriers = &.{.{
						.sType = c.VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER_2,
						.srcStageMask = c.VK_PIPELINE_STAGE_2_COPY_BIT,
						.srcAccessMask = c.VK_ACCESS_2_MEMORY_WRITE_BIT,
						.dstStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT | c.VK_PIPELINE_STAGE_2_ALL_GRAPHICS_BIT,
						.dstAccessMask = c.VK_ACCESS_2_MEMORY_READ_BIT,
						.buffer = self.ssbo.buffer.?.handle,
						.offset = 0,
						.size = c.VK_WHOLE_SIZE,
					}}});
				} else {
					c.glBindBuffer(c.GL_COPY_READ_BUFFER, oldBuffer.bufferID);
					c.glBindBuffer(c.GL_COPY_WRITE_BUFFER, self.ssbo.bufferID);
					c.glCopyBufferSubData(c.GL_COPY_READ_BUFFER, c.GL_COPY_WRITE_BUFFER, 0, 0, @as(c.GLsizeiptr, oldCapacity)*@sizeOf(Entry));
				}

				return rawAlloc(self, size);
			}
		}

		fn finalFree(self: *Self, _allocation: SubAllocation) void {
			if (_allocation.len == 0) return;
			self.used -= _allocation.len;
			var allocation = _allocation;
			for (self.freeBlocks.items, 0..) |*block, i| {
				if (allocation.start + allocation.len == block.start) {
					allocation.len += block.len;
					_ = self.freeBlocks.swapRemove(i);
					break;
				}
			}
			for (self.freeBlocks.items) |*block| {
				if (allocation.start == block.start + block.len) {
					block.len += allocation.len;
					return;
				}
			}
			self.freeBlocks.append(allocation);
		}

		pub fn free(self: *Self, allocation: SubAllocation) void {
			if (allocation.len == 0) return;
			self.processFreeLists();
			self.fencedFreeLists[self.activeFreeList].append(allocation);
		}

		/// Must unmap after use!
		pub fn allocateAndMapRange(self: *Self, len: usize, allocation: *SubAllocation) []Entry {
			self.free(allocation.*);
			if (len == 0) {
				allocation.len = 0;
				return &.{};
			}
			allocation.* = self.rawAlloc(@intCast(len));
			if (main.settings.launch_config.vulkanTestingMode) {
				std.debug.assert(self.stagingBuffer == null);
				self.stagingBuffer = vulkan.Buffer.createStagingBuffer(len*@sizeOf(Entry), .{.alignment = @alignOf(Entry)});
				return std.mem.bytesAsSlice(Entry, @as([]align(@alignOf(Entry)) u8, @alignCast(self.stagingBuffer.?.mapping)));
			} else {
				c.glBindBuffer(c.GL_SHADER_STORAGE_BUFFER, self.ssbo.bufferID);
				const ptr: [*]Entry = @ptrCast(@alignCast(c.glMapBufferRange(
					c.GL_SHADER_STORAGE_BUFFER,
					@as(c.GLintptr, allocation.start)*@sizeOf(Entry),
					@as(c.GLsizeiptr, allocation.len)*@sizeOf(Entry),
					c.GL_MAP_WRITE_BIT | c.GL_MAP_INVALIDATE_RANGE_BIT,
				)));
				return ptr[0..len];
			}
		}

		pub fn unmapRange(self: *Self, range: []Entry, allocation: SubAllocation) void {
			if (range.len == 0) return;
			if (main.settings.launch_config.vulkanTestingMode) {
				std.debug.assert(std.meta.eql(self.stagingBuffer.?.mapping, std.mem.sliceAsBytes(range)));
				self.ssbo.buffer.?.uploadAndDestroyStaging(self.stagingBuffer.?, @as(usize, allocation.start)*@sizeOf(Entry));
				self.stagingBuffer = null;
			} else {
				c.glBindBuffer(c.GL_SHADER_STORAGE_BUFFER, self.ssbo.bufferID);
				std.debug.assert(c.glUnmapBuffer(c.GL_SHADER_STORAGE_BUFFER) == c.GL_TRUE);
			}
		}

		pub fn uploadData(self: *Self, data: []const Entry, allocation: *SubAllocation) void {
			self.free(allocation.*);
			if (data.len == 0) {
				allocation.len = 0;
				return;
			}
			allocation.* = self.rawAlloc(@intCast(data.len));
			if (main.settings.launch_config.vulkanTestingMode) {
				self.ssbo.buffer.?.uploadData(@as(usize, allocation.start)*@sizeOf(Entry), std.mem.sliceAsBytes(data));
			} else {
				c.glBindBuffer(c.GL_SHADER_STORAGE_BUFFER, self.ssbo.bufferID);
				const ptr: [*]Entry = @ptrCast(@alignCast(c.glMapBufferRange(
					c.GL_SHADER_STORAGE_BUFFER,
					@as(c.GLintptr, allocation.start)*@sizeOf(Entry),
					@as(c.GLsizeiptr, allocation.len)*@sizeOf(Entry),
					c.GL_MAP_WRITE_BIT | c.GL_MAP_INVALIDATE_RANGE_BIT,
				)));
				@memcpy(ptr, data);
				std.debug.assert(c.glUnmapBuffer(c.GL_SHADER_STORAGE_BUFFER) == c.GL_TRUE);
			}
		}
	};
}

pub const FrameBuffer = struct { // MARK: FrameBuffer
	frameBuffer: c_uint,
	texture: c_uint,
	hasDepthTexture: bool,
	depthTexture: c_uint,
	color: vulkan.Image,
	depth: vulkan.Image,
	depthLayout: c.VkImageLayout = c.VK_IMAGE_LAYOUT_DEPTH_ATTACHMENT_OPTIMAL,

	pub fn init(_width: u31, _height: u31, format: c.VkFormat, hasDepthTexture: bool, textureFilter: vulkan.Image.ImageOptions.Filter, textureWrap: vulkan.Image.ImageOptions.AddressMode) FrameBuffer {
		var self: FrameBuffer = .{
			.frameBuffer = undefined,
			.texture = undefined,
			.depthTexture = undefined,
			.hasDepthTexture = hasDepthTexture,
			.color = undefined,
			.depth = undefined,
		};

		const width = @max(_width, 1);
		const height = @max(_height, 1);
		if (main.settings.launch_config.vulkanTestingMode) {
			self.color = .init(.{width, height, 1}, .{
				.usage = c.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT,
				.format = format,
				.magFilter = textureFilter,
				.minFilter = textureFilter,
				.addressMode = textureWrap,
			});
			if (self.hasDepthTexture) {
				self.depth = .init(.{width, height, 1}, .{
					.usage = c.VK_IMAGE_USAGE_DEPTH_STENCIL_ATTACHMENT_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT,
					.format = c.VK_FORMAT_D32_SFLOAT,
					.magFilter = textureFilter,
					.minFilter = textureFilter,
					.addressMode = textureWrap,
					.aspect = .{.depth = true},
				});
			}
		} else {
			c.glGenFramebuffers(1, &self.frameBuffer);
			c.glBindFramebuffer(c.GL_FRAMEBUFFER, self.frameBuffer);
			const glFilter = switch (textureFilter) {
				.nearest => c.GL_NEAREST,
				.linear => c.GL_LINEAR,
			};
			const glWrap = switch (textureWrap) {
				.repeat => c.GL_REPEAT,
				.mirroredRepeat => c.GL_MIRRORED_REPEAT,
				.clampToEdge => c.GL_CLAMP_TO_EDGE,
				.clampToBorder => c.GL_CLAMP_TO_BORDER,
				.mirrorClampToEdge => c.GL_MIRROR_CLAMP_TO_EDGE,
			};
			if (hasDepthTexture) {
				c.glGenTextures(1, &self.depthTexture);
				c.glBindTexture(c.GL_TEXTURE_2D, self.depthTexture);
				c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MIN_FILTER, glFilter);
				c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MAG_FILTER, glFilter);
				c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_S, glWrap);
				c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_T, glWrap);
				c.glFramebufferTexture2D(c.GL_FRAMEBUFFER, c.GL_DEPTH_ATTACHMENT, c.GL_TEXTURE_2D, self.depthTexture, 0);
			}
			c.glGenTextures(1, &self.texture);
			c.glBindTexture(c.GL_TEXTURE_2D, self.texture);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MIN_FILTER, glFilter);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MAG_FILTER, glFilter);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_S, glWrap);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_T, glWrap);
			c.glFramebufferTexture2D(c.GL_FRAMEBUFFER, c.GL_COLOR_ATTACHMENT0, c.GL_TEXTURE_2D, self.texture, 0);

			if (self.hasDepthTexture) {
				c.glBindTexture(c.GL_TEXTURE_2D, self.depthTexture);
				c.glTexImage2D(c.GL_TEXTURE_2D, 0, c.GL_DEPTH_COMPONENT32F, width, height, 0, c.GL_DEPTH_COMPONENT, c.GL_FLOAT, null);
			}

			const glFormat: c_int = switch (format) {
				c.VK_FORMAT_R16G16B16A16_SFLOAT => c.GL_RGBA16F,
				c.VK_FORMAT_R8G8B8A8_UNORM => c.GL_RGBA8,
				c.VK_FORMAT_B10G11R11_UFLOAT_PACK32 => c.GL_R11F_G11F_B10F,
				c.VK_FORMAT_B8G8R8A8_UNORM => c.GL_RGBA,
				else => @panic("Unrecognized format"),
			};

			c.glBindTexture(c.GL_TEXTURE_2D, self.texture);
			c.glTexImage2D(c.GL_TEXTURE_2D, 0, glFormat, width, height, 0, c.GL_RGBA, c.GL_UNSIGNED_BYTE, null);
		}
		return self;
	}

	pub fn deinit(self: *FrameBuffer) void {
		if (main.settings.launch_config.vulkanTestingMode) {
			self.color.deferredDeinit();
			if (self.hasDepthTexture) {
				self.depth.deferredDeinit();
			}
		} else {
			c.glDeleteFramebuffers(1, &self.frameBuffer);
			if (self.hasDepthTexture) {
				c.glDeleteRenderbuffers(1, &self.depthTexture);
			}
			c.glDeleteTextures(1, &self.texture);
		}
	}

	const BindAndClearOptions = struct {
		clearColor: CommandBuffer.BeginRenderingOptions.LoadOp,
		clearDepth: CommandBuffer.BeginRenderingOptions.LoadOp,
		baseArrayLayer: ?u32 = null,
		transitionImageLayout: bool = true,
	};
	pub fn bindAndClear(self: *FrameBuffer, commandBuffer: CommandBuffer, options: BindAndClearOptions) void {
		if (options.transitionImageLayout) {
			commandBuffer.pipelineBarrier(.{.imageMemoryBarriers = @as([]const c.VkImageMemoryBarrier2, &.{
				.{
					.sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
					.srcStageMask = c.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
					.srcAccessMask = 0,
					.dstStageMask = c.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
					.dstAccessMask = c.VK_ACCESS_COLOR_ATTACHMENT_READ_BIT | c.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
					.oldLayout = c.VK_IMAGE_LAYOUT_UNDEFINED,
					.newLayout = c.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
					.image = self.color.handle,
					.subresourceRange = .{.aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .levelCount = 1, .baseArrayLayer = options.baseArrayLayer orelse 0, .layerCount = 1},
				},
				.{
					.sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
					.srcStageMask = c.VK_PIPELINE_STAGE_2_EARLY_FRAGMENT_TESTS_BIT | c.VK_PIPELINE_STAGE_2_LATE_FRAGMENT_TESTS_BIT,
					.srcAccessMask = 0,
					.dstStageMask = c.VK_PIPELINE_STAGE_2_EARLY_FRAGMENT_TESTS_BIT | c.VK_PIPELINE_STAGE_2_LATE_FRAGMENT_TESTS_BIT,
					.dstAccessMask = c.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_READ_BIT | c.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT,
					.oldLayout = c.VK_IMAGE_LAYOUT_UNDEFINED,
					.newLayout = c.VK_IMAGE_LAYOUT_DEPTH_ATTACHMENT_OPTIMAL,
					.image = self.depth.handle,
					.subresourceRange = .{.aspectMask = c.VK_IMAGE_ASPECT_DEPTH_BIT, .levelCount = 1, .baseArrayLayer = options.baseArrayLayer orelse 0, .layerCount = 1},
				},
			})[0..if (self.hasDepthTexture) 2 else 1]});
			self.depthLayout = c.VK_IMAGE_LAYOUT_DEPTH_ATTACHMENT_OPTIMAL;
		}
		const colorView = if (options.baseArrayLayer) |layer| self.color.createTemporaryImageView(.{.type = c.VK_IMAGE_VIEW_TYPE_2D, .baseArrayLayer = layer}) else self.color.view;
		commandBuffer.beginRendering(.{
			.textures = &.{
				.{
					.imageView = colorView,
					.layout = c.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
					.loadOp = options.clearColor,
					.storeOp = .store,
				},
			},
			.depthTexture = blk: {
				if (!self.hasDepthTexture) break :blk null;
				const depthView = if (options.baseArrayLayer) |layer| self.depth.createTemporaryImageView(.{.type = c.VK_IMAGE_VIEW_TYPE_2D, .baseArrayLayer = layer}) else self.depth.view;
				break :blk .{
					.imageView = depthView,
					.layout = self.depthLayout,
					.loadOp = options.clearDepth,
					.storeOp = .store,
				};
			},
			.renderArea = .{.extent = .{.width = @intCast(self.color.size[0]), .height = @intCast(self.color.size[1])}},
		});
	}

	pub fn makeDepthReadOnly(self: *FrameBuffer, commandBuffer: CommandBuffer) void {
		std.debug.assert(self.hasDepthTexture);
		std.debug.assert(self.depthLayout == c.VK_IMAGE_LAYOUT_DEPTH_ATTACHMENT_OPTIMAL);
		commandBuffer.pipelineBarrier(.{.imageMemoryBarriers = &.{
			.{
				.sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
				.srcStageMask = c.VK_PIPELINE_STAGE_2_EARLY_FRAGMENT_TESTS_BIT | c.VK_PIPELINE_STAGE_2_LATE_FRAGMENT_TESTS_BIT,
				.srcAccessMask = c.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_READ_BIT | c.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT,
				.dstStageMask = c.VK_PIPELINE_STAGE_2_EARLY_FRAGMENT_TESTS_BIT | c.VK_PIPELINE_STAGE_2_LATE_FRAGMENT_TESTS_BIT,
				.dstAccessMask = c.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_READ_BIT,
				.oldLayout = c.VK_IMAGE_LAYOUT_DEPTH_ATTACHMENT_OPTIMAL,
				.newLayout = c.VK_IMAGE_LAYOUT_DEPTH_READ_ONLY_OPTIMAL,
				.image = self.depth.handle,
				.subresourceRange = .{.aspectMask = c.VK_IMAGE_ASPECT_DEPTH_BIT, .levelCount = 1, .layerCount = c.VK_REMAINING_ARRAY_LAYERS},
			},
		}});
		self.depthLayout = c.VK_IMAGE_LAYOUT_DEPTH_READ_ONLY_OPTIMAL;
	}

	pub fn makeDepthWritable(self: *FrameBuffer, commandBuffer: CommandBuffer) void {
		std.debug.assert(self.hasDepthTexture);
		std.debug.assert(self.depthLayout == c.VK_IMAGE_LAYOUT_DEPTH_READ_ONLY_OPTIMAL);
		commandBuffer.pipelineBarrier(.{.imageMemoryBarriers = &.{
			.{
				.sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
				.srcStageMask = c.VK_PIPELINE_STAGE_2_EARLY_FRAGMENT_TESTS_BIT | c.VK_PIPELINE_STAGE_2_LATE_FRAGMENT_TESTS_BIT,
				.srcAccessMask = c.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_READ_BIT,
				.dstStageMask = c.VK_PIPELINE_STAGE_2_EARLY_FRAGMENT_TESTS_BIT | c.VK_PIPELINE_STAGE_2_LATE_FRAGMENT_TESTS_BIT,
				.dstAccessMask = c.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_READ_BIT | c.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT,
				.newLayout = c.VK_IMAGE_LAYOUT_DEPTH_ATTACHMENT_OPTIMAL,
				.oldLayout = c.VK_IMAGE_LAYOUT_DEPTH_READ_ONLY_OPTIMAL,
				.image = self.depth.handle,
				.subresourceRange = .{.aspectMask = c.VK_IMAGE_ASPECT_DEPTH_BIT, .levelCount = 1, .layerCount = c.VK_REMAINING_ARRAY_LAYERS},
			},
		}});
		self.depthLayout = c.VK_IMAGE_LAYOUT_DEPTH_ATTACHMENT_OPTIMAL;
	}

	pub fn clear(_: FrameBuffer, clearColor: Vec4f) void {
		c.glDepthFunc(c.GL_LESS);
		c.glDepthMask(c.GL_TRUE);
		c.glDisable(c.GL_SCISSOR_TEST);
		c.glClearColor(clearColor[0], clearColor[1], clearColor[2], clearColor[3]);
		c.glClear(c.GL_COLOR_BUFFER_BIT | c.GL_DEPTH_BUFFER_BIT);
	}

	pub fn validate(self: *const FrameBuffer) bool {
		c.glBindFramebuffer(c.GL_FRAMEBUFFER, self.frameBuffer);
		defer c.glBindFramebuffer(c.GL_FRAMEBUFFER, 0);
		if (c.glCheckFramebufferStatus(c.GL_FRAMEBUFFER) != c.GL_FRAMEBUFFER_COMPLETE) {
			std.log.err("Frame Buffer Object error: {}", .{c.glCheckFramebufferStatus(c.GL_FRAMEBUFFER)});
			return false;
		}
		return true;
	}

	const TextureBindingOptions = struct {
		targetLayout: c.VkImageLayout = c.VK_IMAGE_LAYOUT_READ_ONLY_OPTIMAL,
	};
	pub fn prepareTexturesForBinding(self: *FrameBuffer, commandBuffer: CommandBuffer, options: TextureBindingOptions) void {
		commandBuffer.pipelineBarrier(.{.imageMemoryBarriers = @as([]const c.VkImageMemoryBarrier2, &.{
			.{
				.sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
				.srcStageMask = c.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
				.srcAccessMask = c.VK_ACCESS_COLOR_ATTACHMENT_READ_BIT | c.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
				.dstStageMask = c.VK_PIPELINE_STAGE_2_ALL_GRAPHICS_BIT,
				.dstAccessMask = c.VK_ACCESS_2_SHADER_READ_BIT,
				.oldLayout = c.VK_IMAGE_LAYOUT_COLOR_ATTACHMENT_OPTIMAL,
				.newLayout = options.targetLayout,
				.image = self.color.handle,
				.subresourceRange = .{.aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .levelCount = 1, .layerCount = c.VK_REMAINING_ARRAY_LAYERS},
			},
			.{
				.sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
				.srcStageMask = c.VK_PIPELINE_STAGE_2_EARLY_FRAGMENT_TESTS_BIT | c.VK_PIPELINE_STAGE_2_LATE_FRAGMENT_TESTS_BIT,
				.srcAccessMask = c.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_READ_BIT | c.VK_ACCESS_2_DEPTH_STENCIL_ATTACHMENT_WRITE_BIT,
				.dstStageMask = c.VK_PIPELINE_STAGE_2_ALL_GRAPHICS_BIT,
				.dstAccessMask = c.VK_ACCESS_2_SHADER_READ_BIT,
				.oldLayout = self.depthLayout,
				.newLayout = options.targetLayout,
				.image = self.depth.handle,
				.subresourceRange = .{.aspectMask = c.VK_IMAGE_ASPECT_DEPTH_BIT, .levelCount = 1, .layerCount = c.VK_REMAINING_ARRAY_LAYERS},
			},
		})[0..if (self.hasDepthTexture) 2 else 1]});
	}

	pub fn bindTexture(self: *const FrameBuffer, target: c_uint) void {
		c.glActiveTexture(target);
		c.glBindTexture(c.GL_TEXTURE_2D, self.texture);
	}

	pub fn bindDepthTexture(self: *const FrameBuffer, target: c_uint) void {
		std.debug.assert(self.hasDepthTexture);
		c.glActiveTexture(target);
		c.glBindTexture(c.GL_TEXTURE_2D, self.depthTexture);
	}

	pub fn bind(self: *const FrameBuffer) void {
		c.glBindFramebuffer(c.GL_FRAMEBUFFER, self.frameBuffer);
	}

	pub fn unbind(_: *const FrameBuffer) void {
		c.glBindFramebuffer(c.GL_FRAMEBUFFER, 0);
	}
};

pub const TextureArray = struct { // MARK: TextureArray
	textureID: c_uint,
	vulkanImage: vulkan.Image,

	const Options = struct {
		mipmapping: bool = true,
		alphaCorrectMipmapping: bool,
		anisotropicFiltering: u8 = 1,
	};
	/// (Re-)Generates the GPU buffer.
	pub fn init(images: []Image, options: Options) TextureArray {
		var self: TextureArray = undefined;
		var maxWidth: u31 = 1;
		var maxHeight: u31 = 1;
		for (images) |image| {
			maxWidth = @max(maxWidth, image.width);
			maxHeight = @max(maxHeight, image.height);
		}
		// Make sure the width and height use a power of 2:
		if (maxWidth - 1 & maxWidth != 0) {
			maxWidth = @as(u31, 2) << std.math.log2_int(u31, maxWidth);
		}
		if (maxHeight - 1 & maxHeight != 0) {
			maxHeight = @as(u31, 2) << std.math.log2_int(u31, maxHeight);
		}

		std.log.debug("Creating Texture Array of size {}×{} with {} layers.", .{maxWidth, maxHeight, images.len});

		const maxLOD = if (options.mipmapping) 1 + std.math.log2_int(u31, @max(maxWidth, maxHeight)) else 1;

		if (main.settings.launch_config.vulkanTestingMode) {
			self.vulkanImage = vulkan.Image.init(.{maxWidth, maxHeight, 1}, .{
				.usage = c.VK_IMAGE_USAGE_TRANSFER_DST_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT,
				.imageViewType = c.VK_IMAGE_VIEW_TYPE_2D_ARRAY,
				.mipLevels = maxLOD,
				.arrayLayers = @intCast(images.len),
				.mipmapFilter = .linear,
				.maxAnisotropy = if (options.anisotropicFiltering <= 1) null else @floatFromInt(options.anisotropicFiltering),
			});
		} else {
			c.glGenTextures(1, &self.textureID);
			self.bind();
			for (0..maxLOD) |i| {
				c.glTexImage3D(c.GL_TEXTURE_2D_ARRAY, @intCast(i), c.GL_RGBA8, @max(1, maxWidth >> @intCast(i)), @max(1, maxHeight >> @intCast(i)), @intCast(images.len), 0, c.GL_RGBA, c.GL_UNSIGNED_BYTE, null);
			}
			c.glTexParameteri(c.GL_TEXTURE_2D_ARRAY, c.GL_TEXTURE_MAX_LOD, maxLOD);
			c.glTexParameteri(c.GL_TEXTURE_2D_ARRAY, c.GL_TEXTURE_MIN_FILTER, c.GL_NEAREST_MIPMAP_LINEAR);
			c.glTexParameteri(c.GL_TEXTURE_2D_ARRAY, c.GL_TEXTURE_MAG_FILTER, c.GL_NEAREST);
			c.glTexParameteri(c.GL_TEXTURE_2D_ARRAY, c.GL_TEXTURE_WRAP_S, c.GL_REPEAT);
			c.glTexParameteri(c.GL_TEXTURE_2D_ARRAY, c.GL_TEXTURE_WRAP_T, c.GL_REPEAT);
			c.glTexParameterf(c.GL_TEXTURE_2D_ARRAY, c.GL_TEXTURE_MAX_ANISOTROPY, @floatFromInt(options.anisotropicFiltering));
		}

		const arena = main.stackAllocator.createArena();
		defer main.stackAllocator.destroyArena(arena);
		const lodBuffer: [][]Color = arena.alloc([]Color, maxLOD);
		for (lodBuffer, 0..) |*buffer, i| {
			buffer.* = arena.alloc(Color, @max(1, maxWidth >> @intCast(i))*@max(1, maxHeight >> @intCast(i)));
		}

		for (images, 0..) |image, i| {
			// Fill the buffer using nearest sampling. Probably not the best solutions for all textures, but that's what happens when someone doesn't use power of 2 textures...
			for (0..maxWidth) |x| {
				for (0..maxHeight) |y| {
					const index = x + y*maxWidth;
					const imageIndex = (x*image.width)/maxWidth + image.width*((y*image.height)/maxHeight);
					lodBuffer[0][index] = image.imageData[imageIndex];
				}
			}

			// Calculate the mipmap levels:
			for (1..lodBuffer.len) |_lod| {
				const lod: u5 = @intCast(_lod);
				const curWidth = @max(1, maxWidth >> lod);
				const curHeight = @max(1, maxHeight >> lod);
				const nextWidth = @max(1, maxWidth >> (lod - 1));
				const nextHeight = @max(1, maxHeight >> (lod - 1));
				for (0..curWidth) |x| {
					for (0..curHeight) |y| {
						const index = x + y*curWidth;
						const colors = [4]Color{
							lodBuffer[lod - 1][@min(2*x, nextWidth - 1) + @min(2*y, nextHeight - 1)*nextWidth],
							lodBuffer[lod - 1][@min(2*x, nextWidth - 1) + @min(2*y + 1, nextHeight - 1)*nextWidth],
							lodBuffer[lod - 1][@min(2*x + 1, nextWidth - 1) + @min(2*y, nextHeight - 1)*nextWidth],
							lodBuffer[lod - 1][@min(2*x + 1, nextWidth - 1) + @min(2*y + 1, nextHeight - 1)*nextWidth],
						};
						lodBuffer[lod][index] = lodColorInterpolation(colors, options.alphaCorrectMipmapping);
					}
				}
			}
			// Give the correct color to alpha 0 pixels, to avoid dark pixels:
			for (1..lodBuffer.len) |_lod| {
				const lod: u5 = @intCast(lodBuffer.len - 1 - _lod);
				const curWidth = @max(1, maxWidth >> lod);
				const curHeight = @max(1, maxHeight >> lod);
				for (0..curWidth) |x| {
					for (0..curHeight) |y| {
						const index = x + y*curWidth;
						const index2 = x/2 + y/2*curWidth/2;
						if (lodBuffer[lod][index].a == 0) {
							lodBuffer[lod][index].r = lodBuffer[lod + 1][index2].r;
							lodBuffer[lod][index].g = lodBuffer[lod + 1][index2].g;
							lodBuffer[lod][index].b = lodBuffer[lod + 1][index2].b;
						}
					}
				}
			}
			// Upload:
			for (0..lodBuffer.len) |_lod| {
				const lod: u5 = @intCast(lodBuffer.len - 1 - _lod);
				const curWidth = @max(1, maxWidth >> lod);
				const curHeight = @max(1, maxHeight >> lod);
				if (main.settings.launch_config.vulkanTestingMode) {
					self.vulkanImage.uploadData(std.mem.sliceAsBytes(lodBuffer[lod]), .{
						.imageExtent = .{.width = curWidth, .height = curHeight, .depth = 1},
						.arrayLayer = @intCast(i),
						.mipLevel = lod,
					});
				} else {
					c.glTexSubImage3D(c.GL_TEXTURE_2D_ARRAY, lod, 0, 0, @intCast(i), curWidth, curHeight, 1, c.GL_RGBA, c.GL_UNSIGNED_BYTE, lodBuffer[lod].ptr);
				}
			}
		}

		return self;
	}

	pub fn deinit(self: TextureArray) void {
		if (main.settings.launch_config.vulkanTestingMode) {
			self.vulkanImage.deferredDeinit();
		} else {
			c.glDeleteTextures(1, &self.textureID);
		}
	}

	pub fn bind(self: TextureArray) void {
		c.glBindTexture(c.GL_TEXTURE_2D_ARRAY, self.textureID);
	}

	fn lodColorInterpolation(colors: [4]Color, alphaCorrection: bool) Color {
		var r: [4]f32 = undefined;
		var g: [4]f32 = undefined;
		var b: [4]f32 = undefined;
		var a: [4]f32 = undefined;
		for (0..4) |i| {
			r[i] = @floatFromInt(colors[i].r);
			g[i] = @floatFromInt(colors[i].g);
			b[i] = @floatFromInt(colors[i].b);
			a[i] = @floatFromInt(colors[i].a);
		}
		// Use gamma corrected average(https://stackoverflow.com/a/832314/13082649):
		var aSum: f32 = 0;
		var rSum: f32 = 0;
		var gSum: f32 = 0;
		var bSum: f32 = 0;
		for (0..4) |i| {
			const w = if (alphaCorrection) a[i]*a[i] else 1;
			aSum += a[i]*a[i];
			rSum += w*r[i]*r[i];
			gSum += w*g[i]*g[i];
			bSum += w*b[i]*b[i];
		}
		aSum = @sqrt(aSum)/2;
		rSum = @sqrt(rSum)/2;
		gSum = @sqrt(gSum)/2;
		bSum = @sqrt(bSum)/2;
		if (alphaCorrection and aSum != 0) {
			rSum /= aSum;
			gSum /= aSum;
			bSum /= aSum;
		}
		return Color{.r = @trunc(rSum), .g = @trunc(gSum), .b = @trunc(bSum), .a = @trunc(aSum)};
	}
};

pub const Texture = struct { // MARK: Texture
	textureID: c_uint,
	vulkanImage: vulkan.Image,

	pub fn initFromImage(image: Image) Texture {
		var self: Texture = undefined;

		if (main.settings.launch_config.vulkanTestingMode) {
			self.vulkanImage = vulkan.Image.init(.{image.width, image.height, 1}, .{
				.usage = c.VK_IMAGE_USAGE_TRANSFER_DST_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT,
			});
			self.vulkanImage.uploadData(std.mem.sliceAsBytes(image.imageData), .{.imageExtent = .{.width = image.width, .height = image.height, .depth = 1}});
		} else {
			c.glGenTextures(1, &self.textureID);
			self.bind();

			c.glTexImage2D(c.GL_TEXTURE_2D, 0, c.GL_RGBA8, image.width, image.height, 0, c.GL_RGBA, c.GL_UNSIGNED_BYTE, image.imageData.ptr);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MIN_FILTER, c.GL_NEAREST);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MAG_FILTER, c.GL_NEAREST);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_S, c.GL_REPEAT);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_T, c.GL_REPEAT);
		}
		return self;
	}

	pub fn initFromFile(path: []const u8) Texture {
		const image = Image.readFromFile(main.stackAllocator, path, .{.orientation = .asIs}) catch |err| blk: {
			std.log.err("Couldn't read image from {s}: {s}", .{path, @errorName(err)});
			break :blk Image.defaultImage;
		};
		defer image.deinit(main.stackAllocator);
		return .initFromImage(image);
	}

	pub fn initFromMipmapFiles(pathPrefix: []const u8, largestSize: u31, lodBias: f32) Texture {
		var self: Texture = undefined;

		const maxLod = std.math.log2_int(u31, largestSize);

		if (main.settings.launch_config.vulkanTestingMode) {
			self.vulkanImage = .init(.{largestSize, largestSize, 1}, .{
				.usage = c.VK_IMAGE_USAGE_TRANSFER_DST_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT,
				.mipLevels = 1 + std.math.log2_int(u31, largestSize),
				.mipmapFilter = .linear,
				.mipLodBias = lodBias,
			});
		} else {
			c.glGenTextures(1, &self.textureID);
			self.bind();
			var curSize: u31 = largestSize;
			while (curSize != 0) : (curSize /= 2) {
				c.glTexImage2D(c.GL_TEXTURE_2D, maxLod - std.math.log2_int(u31, curSize), c.GL_RGBA8, curSize, curSize, 0, c.GL_RGBA, c.GL_UNSIGNED_BYTE, null);
			}
			c.glTexParameteri(c.GL_TEXTURE_2D_ARRAY, c.GL_TEXTURE_MAX_LOD, maxLod);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MIN_FILTER, c.GL_NEAREST_MIPMAP_LINEAR);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MAG_FILTER, c.GL_NEAREST);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_S, c.GL_REPEAT);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_T, c.GL_REPEAT);
			c.glTexParameterf(c.GL_TEXTURE_2D, c.GL_TEXTURE_LOD_BIAS, lodBias);
		}

		var curSize: u31 = largestSize;
		while (curSize != 0) : (curSize /= 2) {
			const path = main.stackAllocator.print("{s}{}.png", .{pathPrefix, curSize});
			defer main.stackAllocator.free(path);
			const image = Image.readFromFile(main.stackAllocator, path, .{.orientation = .openGl}) catch |err| blk: {
				std.log.err("Couldn't read image from {s}: {s}", .{path, @errorName(err)});
				break :blk Image.defaultImage;
			};
			defer image.deinit(main.stackAllocator);
			if (main.settings.launch_config.vulkanTestingMode) {
				self.vulkanImage.uploadData(std.mem.sliceAsBytes(image.imageData), .{.imageExtent = .{.width = image.width, .height = image.height, .depth = 1}, .mipLevel = maxLod - std.math.log2_int(u31, curSize)});
			} else {
				c.glTexSubImage2D(c.GL_TEXTURE_2D, maxLod - std.math.log2_int(u31, curSize), 0, 0, curSize, curSize, c.GL_RGBA, c.GL_UNSIGNED_BYTE, image.imageData.ptr);
			}
		}

		return self;
	}

	pub fn deinit(self: Texture) void {
		if (main.settings.launch_config.vulkanTestingMode) {
			self.vulkanImage.deferredDeinit();
		} else {
			c.glDeleteTextures(1, &self.textureID);
		}
	}

	pub fn bindTo(self: Texture, binding: u5) void {
		c.glActiveTexture(@intCast(c.GL_TEXTURE0 + binding));
		c.glBindTexture(c.GL_TEXTURE_2D, self.textureID);
	}

	pub fn bind(self: Texture) void {
		c.glBindTexture(c.GL_TEXTURE_2D, self.textureID);
	}

	pub fn render(self: Texture, currentFrame: *vulkan.Frame, pos: Vec2f, dim: Vec2f) void {
		draw.image(currentFrame, self, pos, dim);
	}

	pub fn size(self: Texture) Vec2i {
		if (main.settings.launch_config.vulkanTestingMode) {
			return .{self.vulkanImage.size[0], self.vulkanImage.size[1]};
		}
		self.bind();
		var result: [2]i32 = undefined;
		c.glGetTexLevelParameteriv(c.GL_TEXTURE_2D, 0, c.GL_TEXTURE_WIDTH, &result[0]);
		c.glGetTexLevelParameteriv(c.GL_TEXTURE_2D, 0, c.GL_TEXTURE_HEIGHT, &result[1]);
		return result;
	}
};

pub const CubeMapTexture = struct { // MARK: CubeMapTexture
	textureID: c_uint,
	vulkanImage: vulkan.Image,

	pub fn init(width: u31, height: u31) CubeMapTexture {
		var self: CubeMapTexture = undefined;

		if (main.settings.launch_config.vulkanTestingMode) {
			self.vulkanImage = .init(.{width, height, 1}, .{
				.usage = c.VK_IMAGE_USAGE_TRANSFER_DST_BIT | c.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT,
				.imageViewType = c.VK_IMAGE_VIEW_TYPE_CUBE,
				.arrayLayers = 6,
				.magFilter = .linear,
				.minFilter = .linear,
				.addressMode = .clampToEdge,
			});
		} else {
			c.glGenTextures(1, &self.textureID);
			self.bind();

			c.glTexImage2D(c.GL_TEXTURE_CUBE_MAP_POSITIVE_X, 0, c.GL_RGBA8, width, height, 0, c.GL_RGBA, c.GL_UNSIGNED_BYTE, null);
			c.glTexImage2D(c.GL_TEXTURE_CUBE_MAP_NEGATIVE_X, 0, c.GL_RGBA8, width, height, 0, c.GL_RGBA, c.GL_UNSIGNED_BYTE, null);
			c.glTexImage2D(c.GL_TEXTURE_CUBE_MAP_POSITIVE_Y, 0, c.GL_RGBA8, width, height, 0, c.GL_RGBA, c.GL_UNSIGNED_BYTE, null);
			c.glTexImage2D(c.GL_TEXTURE_CUBE_MAP_NEGATIVE_Y, 0, c.GL_RGBA8, width, height, 0, c.GL_RGBA, c.GL_UNSIGNED_BYTE, null);
			c.glTexImage2D(c.GL_TEXTURE_CUBE_MAP_POSITIVE_Z, 0, c.GL_RGBA8, width, height, 0, c.GL_RGBA, c.GL_UNSIGNED_BYTE, null);
			c.glTexImage2D(c.GL_TEXTURE_CUBE_MAP_NEGATIVE_Z, 0, c.GL_RGBA8, width, height, 0, c.GL_RGBA, c.GL_UNSIGNED_BYTE, null);
			c.glTexParameteri(c.GL_TEXTURE_CUBE_MAP, c.GL_TEXTURE_MIN_FILTER, c.GL_LINEAR);
			c.glTexParameteri(c.GL_TEXTURE_CUBE_MAP, c.GL_TEXTURE_MAG_FILTER, c.GL_LINEAR);
			c.glTexParameteri(c.GL_TEXTURE_CUBE_MAP, c.GL_TEXTURE_WRAP_S, c.GL_CLAMP_TO_EDGE);
			c.glTexParameteri(c.GL_TEXTURE_CUBE_MAP, c.GL_TEXTURE_WRAP_T, c.GL_CLAMP_TO_EDGE);
			c.glTexParameteri(c.GL_TEXTURE_CUBE_MAP, c.GL_TEXTURE_WRAP_R, c.GL_CLAMP_TO_EDGE);
			c.glTexParameteri(c.GL_TEXTURE_CUBE_MAP, c.GL_TEXTURE_BASE_LEVEL, 0);
			c.glTexParameteri(c.GL_TEXTURE_CUBE_MAP, c.GL_TEXTURE_MAX_LEVEL, 0);
		}

		return self;
	}

	pub fn deinit(self: CubeMapTexture) void {
		if (main.settings.launch_config.vulkanTestingMode) {
			self.vulkanImage.deferredDeinit();
		} else {
			c.glDeleteTextures(1, &self.textureID);
		}
	}

	pub fn bindTo(self: CubeMapTexture, binding: u5) void {
		c.glActiveTexture(@intCast(c.GL_TEXTURE0 + binding));
		c.glBindTexture(c.GL_TEXTURE_CUBE_MAP, self.textureID);
	}

	pub fn bind(self: CubeMapTexture) void {
		c.glBindTexture(c.GL_TEXTURE_CUBE_MAP, self.textureID);
	}

	pub fn faceNormal(face: usize) Vec3f {
		const normals = [_]Vec3f{
			.{1, 0, 0}, // +x
			.{-1, 0, 0}, // -x
			.{0, 1, 0}, // +y
			.{0, -1, 0}, // -y
			.{0, 0, 1}, // +z
			.{0, 0, -1}, // -z
		};
		return normals[face];
	}

	pub fn faceUp(face: usize) Vec3f {
		const ups = [_]Vec3f{
			.{0, -1, 0}, // +x
			.{0, -1, 0}, // -x
			.{0, 0, 1}, // +y
			.{0, 0, -1}, // -y
			.{0, -1, 0}, // +z
			.{0, -1, 0}, // -z
		};
		return ups[face];
	}

	pub fn faceRight(face: usize) Vec3f {
		comptime var rights: [6]Vec3f = undefined;
		inline for (0..6) |i| {
			rights[i] = comptime vec.cross(faceNormal(i), faceUp(i));
		}
		return rights[face];
	}

	pub fn bindToFramebuffer(self: CubeMapTexture, fb: FrameBuffer, face: c_uint) void {
		fb.bind();
		c.glFramebufferTexture2D(c.GL_FRAMEBUFFER, c.GL_COLOR_ATTACHMENT0, @as(c_uint, c.GL_TEXTURE_CUBE_MAP_POSITIVE_X) + face, self.textureID, 0);
	}
};

pub const Color = packed struct(u32) { // MARK: Color
	r: u8,
	g: u8,
	b: u8,
	a: u8,

	pub fn toArgb(self: Color) u32 {
		return @as(u32, self.a) << 24 | @as(u32, self.r) << 16 | @as(u32, self.g) << 8 | @as(u32, self.b);
	}

	pub fn fromArgb(argb: u32) Color {
		return Color{
			.r = @intCast(argb >> 16 & 0xff),
			.g = @intCast(argb >> 8 & 0xff),
			.b = @intCast(argb >> 0 & 0xff),
			.a = @intCast(argb >> 24 & 0xff),
		};
	}
};

pub const Image = struct { // MARK: Image
	var defaultImageData = [4]Color{
		Color{.r = 0, .g = 0, .b = 0, .a = 255},
		Color{.r = 255, .g = 0, .b = 255, .a = 255},
		Color{.r = 255, .g = 0, .b = 255, .a = 255},
		Color{.r = 0, .g = 0, .b = 0, .a = 255},
	};
	pub const defaultImage = Image{
		.width = 2,
		.height = 2,
		.imageData = &defaultImageData,
	};
	var emptyImageData = [1]Color{
		Color{.r = 0, .g = 0, .b = 0, .a = 0},
	};
	pub const emptyImage = Image{
		.width = 1,
		.height = 1,
		.imageData = &emptyImageData,
	};
	var whiteImageData = [1]Color{
		Color{.r = 255, .g = 255, .b = 255, .a = 255},
	};
	pub const whiteEmptyImage = Image{
		.width = 1,
		.height = 1,
		.imageData = &whiteImageData,
	};
	width: u31,
	height: u31,
	imageData: []Color,
	pub fn init(allocator: NeverFailingAllocator, width: u31, height: u31) Image {
		return Image{
			.width = width,
			.height = height,
			.imageData = allocator.alloc(Color, width*height),
		};
	}
	pub fn deinit(self: Image, allocator: NeverFailingAllocator) void {
		if (self.imageData.ptr == &defaultImageData or self.imageData.ptr == &emptyImageData or self.imageData.ptr == &whiteImageData) return;
		allocator.free(self.imageData);
	}
	pub fn readFromFile(allocator: NeverFailingAllocator, path: []const u8, options: struct { orientation: enum { asIs, openGl } }) !Image {
		var result: Image = undefined;
		var channel: c_int = undefined;
		const nullTerminatedPath = main.stackAllocator.dupeSentinel(u8, path, 0); // TODO: Find a more zig-friendly image loading library.
		errdefer main.stackAllocator.free(nullTerminatedPath);
		switch (options.orientation) {
			.asIs => c.stbi_set_flip_vertically_on_load(0),
			.openGl => c.stbi_set_flip_vertically_on_load(1),
		}
		const data = c.stbi_load(nullTerminatedPath.ptr, @ptrCast(&result.width), @ptrCast(&result.height), &channel, 4) orelse {
			return error.FileNotFound;
		};
		main.stackAllocator.free(nullTerminatedPath);
		result.imageData = allocator.alloc(Color, result.width*result.height);
		@memcpy(result.imageData, @as([*]align(1) Color, @ptrCast(data))[0 .. result.width*result.height]);
		c.stbi_image_free(data);
		return result;
	}
	pub fn exportToFile(self: Image, path: []const u8) !void {
		const nullTerminated = main.stackAllocator.dupeSentinel(u8, path, 0);
		defer main.stackAllocator.free(nullTerminated);
		_ = c.stbi_write_png(nullTerminated.ptr, self.width, self.height, 4, self.imageData.ptr, self.width*4); // TODO: Handle the return type.
	}
	pub fn getRGB(self: Image, x: usize, y: usize) Color {
		std.debug.assert(x < self.width);
		std.debug.assert(y < self.height);
		const index = x + y*self.width;
		return self.imageData[index];
	}
	pub fn setRGB(self: Image, x: usize, y: usize, rgb: Color) void {
		std.debug.assert(x < self.width);
		std.debug.assert(y < self.height);
		const index = x + y*self.width;
		self.imageData[index] = rgb;
	}
};

pub const frame_uniforms = struct { // MARK: frame_uniforms
	const Data = extern struct {
		projectionMatrix: [4][4]f32,
		viewMatrix: [4][4]f32,
		projectionAndViewMatrix: [4][4]f32 = undefined, // Will be computed for you
		playerPositionInteger: [3]i32 align(16),
		playerPositionFraction: [3]f32 align(16),
	};

	var buffers: [3]c_uint = undefined;
	var vulkanBuffers: [3]vulkan.Buffer = undefined;
	var fences: [3]c.GLsync = undefined;
	var currentFrame: usize = 0;
	var currentData: Data = undefined;

	fn init() void {
		if (main.settings.launch_config.vulkanTestingMode) {
			for (&vulkanBuffers) |*buf| {
				buf.* = .init(@sizeOf(Data), .{
					.usage = c.VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT | c.VK_BUFFER_USAGE_TRANSFER_DST_BIT,
				});
			}
		} else {
			c.glGenBuffers(buffers.len, &buffers);
			for (buffers) |buffer| {
				c.glBindBuffer(c.GL_UNIFORM_BUFFER, buffer);
				c.glBufferStorage(c.GL_UNIFORM_BUFFER, @sizeOf(Data), null, c.GL_DYNAMIC_STORAGE_BIT);
			}
			for (&fences) |*fence| {
				fence.* = c.glFenceSync(c.GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
			}
			c.glBindBuffer(c.GL_UNIFORM_BUFFER, 0);
		}
	}

	fn deinit() void {
		if (main.settings.launch_config.vulkanTestingMode) {
			for (vulkanBuffers) |buf| {
				buf.deferredDeinit();
			}
		} else {
			c.glDeleteBuffers(buffers.len, &buffers);
			for (fences) |fence| {
				c.glDeleteSync(fence);
			}
		}
	}

	pub fn frameData() Data {
		return currentData;
	}

	pub fn uploadNewFrame(data: Data) void {
		currentData = data;
		currentData.projectionAndViewMatrix = Mat4f.fromGl(currentData.projectionMatrix).mul(.fromGl(currentData.viewMatrix)).toGl();
		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame = (currentFrame + 1)%buffers.len;
			vulkanBuffers[currentFrame].uploadData(0, std.mem.asBytes(&currentData));
		} else {
			c.glDeleteSync(fences[currentFrame]);
			fences[currentFrame] = c.glFenceSync(c.GL_SYNC_GPU_COMMANDS_COMPLETE, 0);
			currentFrame = (currentFrame + 1)%buffers.len;
			_ = c.glClientWaitSync(fences[currentFrame], 0, c.GL_TIMEOUT_IGNORED); // Make sure the render calls that accessed these parts of the buffer have finished.
			c.glBindBuffer(c.GL_UNIFORM_BUFFER, buffers[currentFrame]);
			c.glBufferSubData(c.GL_UNIFORM_BUFFER, 0, @sizeOf(Data), &currentData);
			c.glBindBuffer(c.GL_UNIFORM_BUFFER, 0);
			c.glBindBufferBase(c.GL_UNIFORM_BUFFER, 0, buffers[currentFrame]);
		}
	}

	const binding = 31; // maxPushDescriptors is at least 32 for all devices that support it

	pub fn bindToPipeline(buf: CommandBuffer, pipeline: anytype) void {
		buf.bindDescriptors(pipeline, &.{
			.{.ubo = .{.binding = binding, .buffer = vulkanBuffers[currentFrame]}},
		});
	}

	pub const descriptorSetLayoutBinding: pipelines.DescriptorSetLayoutBinding = .{
		.binding = binding,
		.count = 1,
		.stageFlags = .{.fragment = true, .vertex = true, .compute = true},
		.type = .uniformBuffer,
	};

	pub const StaticUbo = struct {
		id: c_uint,
		vulkanBuffer: vulkan.Buffer,

		pub fn init(data: Data) StaticUbo {
			var self: StaticUbo = undefined;
			if (main.settings.launch_config.vulkanTestingMode) {
				self.vulkanBuffer = .init(@sizeOf(Data), .{
					.usage = c.VK_BUFFER_USAGE_UNIFORM_BUFFER_BIT | c.VK_BUFFER_USAGE_TRANSFER_DST_BIT,
				});
				self.vulkanBuffer.uploadData(0, std.mem.asBytes(&data));
			} else {
				c.glGenBuffers(1, &self.id);
				c.glBindBuffer(c.GL_UNIFORM_BUFFER, self.id);
				c.glBufferData(c.GL_UNIFORM_BUFFER, @sizeOf(Data), &data, c.GL_STATIC_DRAW);
				c.glBindBuffer(c.GL_UNIFORM_BUFFER, 0);
			}
			return self;
		}

		pub fn deinit(self: StaticUbo) void {
			if (main.settings.launch_config.vulkanTestingMode) {
				self.vulkanBuffer.deferredDeinit();
			} else {
				c.glDeleteBuffers(1, &self.id);
			}
		}

		pub fn bind(self: StaticUbo) void {
			c.glBindBufferBase(c.GL_UNIFORM_BUFFER, 0, self.id);
		}

		pub fn bindToPipeline(self: StaticUbo, buf: CommandBuffer, pipeline: Pipeline) void {
			buf.bindDescriptors(pipeline, &.{
				.{.ubo = .{.binding = binding, .buffer = self.vulkanBuffer}},
			});
		}

		pub fn unbind(_: StaticUbo) void {
			c.glBindBufferBase(c.GL_UNIFORM_BUFFER, 0, buffers[currentFrame]); // Bind the current frame default instead
		}
	};
};

pub const Fog = struct { // MARK: Fog
	fogColor: Vec3f,
	skyColor: Vec3f,
	density: f32,
	fogLower: f32,
	fogHigher: f32,

	pub const GlslData = extern struct {
		fogColor: [3]f32 align(16),
		density: f32,
		fogLower: f32,
		fogHigher: f32,
	};

	pub fn toGlsl(self: Fog) GlslData {
		return .{
			.fogColor = self.fogColor,
			.density = self.density,
			.fogLower = self.fogLower,
			.fogHigher = self.fogHigher,
		};
	}
};

const block_texture = struct { // MARK: block_texture
	var ubo: frame_uniforms.StaticUbo = undefined;
	var uniforms: struct {
		transparent: c_int,
	} = undefined;
	const Uniforms = extern struct {
		transparent: c_int,
	};
	var pipeline: Pipeline = undefined;
	var depthTexture: Texture = undefined;
	const textureSize = 128;

	fn init() void {
		pipeline = Pipeline.init(
			"assets/cubyz/shaders/item_texture_post.vert",
			"assets/cubyz/shaders/item_texture_post.frag",
			"",
			&uniforms,
			draw.SimpleVertex2D,
			.{
				.bindings = &.{
					.sampler(3, .{.fragment = true}),
				},
				.rasterState = .{.cullMode = .none},
				.depthStencilState = .{.depthTest = false, .depthWrite = false},
				.blendState = .{.attachments = &.{.noBlending}, .formats = &.{.{.custom = c.VK_FORMAT_R8G8B8A8_UNORM}}},
				.inputAssemblyState = .{.topology = .triangleStrip},
				.pushConstantSize = @sizeOf(Uniforms),
			},
		);
		depthTexture = undefined;
		var data: [128*128]f32 = undefined;

		const zMax: f32 = 134;
		const near = main.renderer.zNear;
		const far = main.renderer.zFar;
		const depth = ((far + near)/(near - far)*(-zMax) + 2*near*far/(near - far))/zMax*0.5 + 0.5;

		@memset(&data, depth);

		if (main.settings.launch_config.vulkanTestingMode) {
			depthTexture.vulkanImage = vulkan.Image.init(.{textureSize, textureSize, 1}, .{
				.usage = c.VK_IMAGE_USAGE_TRANSFER_DST_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT,
				.format = c.VK_FORMAT_D32_SFLOAT,
				.aspect = .{.depth = true},
			});
			depthTexture.vulkanImage.uploadData(std.mem.sliceAsBytes(&data), .{.imageExtent = .{.width = textureSize, .height = textureSize, .depth = 1}, .aspect = .{.depth = true}});
		} else {
			c.glGenTextures(1, &depthTexture.textureID);
			depthTexture.bind();
			c.glTexImage2D(c.GL_TEXTURE_2D, 0, c.GL_R32F, textureSize, textureSize, 0, c.GL_RED, c.GL_FLOAT, &data);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MIN_FILTER, c.GL_NEAREST);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MAG_FILTER, c.GL_NEAREST);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_S, c.GL_REPEAT);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_T, c.GL_REPEAT);
		}

		ubo = .init(.{
			.projectionMatrix = Mat4f.perspective(0.013, 1, 64, 256).toGl(),
			.viewMatrix = Mat4f.identity().mul(Mat4f.rotationX(std.math.pi/4.0)).mul(Mat4f.rotationZ(1.0*std.math.pi/4.0)).toGl(),
			.playerPositionInteger = @splat(0),
			.playerPositionFraction = blk: {
				const i = 4; // Easily switch between the 8 diagonal coordinates.
				var x: f32 = -65.5 + 1.5;
				var y: f32 = -65.5 + 1.5;
				var z: f32 = -92.631 + 1.5;
				if (i & 1 != 0) x = -x + 3;
				if (i & 2 != 0) y = -y + 3;
				if (i & 4 != 0) z = -z + 3;
				break :blk .{x, y, z};
			},
		});
	}
	fn deinit() void {
		pipeline.deinit();
		depthTexture.deinit();
		ubo.deinit();
	}
};

pub const ItemTexture = struct {
	black: Texture,
	white: ?Texture,

	pub fn deinit(self: ItemTexture) void {
		self.black.deinit();
		if (self.white) |white| {
			white.deinit();
		}
	}
};

pub fn generateBlockTexture(block: main.blocks.Block) ItemTexture {
	const textureSize = block_texture.textureSize;
	if (!main.settings.launch_config.vulkanTestingMode) {
		c.glViewport(0, 0, textureSize, textureSize);
	}

	var fakeFrame: vulkan.Frame = undefined;
	fakeFrame.extent = .{.width = textureSize, .height = textureSize};
	fakeFrame.minDepth = 0;
	fakeFrame.maxDepth = 1;

	var faceData: main.ListManaged(main.renderer.chunk_meshing.FaceData) = .init(main.stackAllocator);
	defer faceData.deinit();
	const model = main.blocks.meshes.model(block).model();
	const pos: main.chunk.BlockPos = .fromCoords(1, 1, 1);
	if (block.hasBackFace()) {
		model.appendInternalQuadsToList(&faceData, block, pos, true);
		for (main.chunk.Neighbor.iterable) |neighbor| {
			model.appendNeighborFacingQuadsToList(&faceData, block, neighbor, pos, true);
		}
	}
	model.appendInternalQuadsToList(&faceData, block, pos, false);
	for (main.chunk.Neighbor.iterable) |neighbor| {
		model.appendNeighborFacingQuadsToList(&faceData, block, neighbor, pos.neighbor(neighbor)[0], false);
	}

	for (faceData.items) |*face| {
		face.position.lightIndex = 0;
	}
	var allocation: SubAllocation = .{.start = 0, .len = 0};
	main.renderer.chunk_meshing.faceBuffers[0].uploadData(faceData.items, &allocation);
	defer main.renderer.chunk_meshing.faceBuffers[0].free(allocation);
	var lightAllocation: SubAllocation = .{.start = 0, .len = 0};
	main.renderer.chunk_meshing.lightBuffers[0].uploadData(&.{0xffffffff, 0xffffffff, 0xffffffff, 0xffffffff}, &lightAllocation);
	defer main.renderer.chunk_meshing.lightBuffers[0].free(lightAllocation);

	var chunkAllocation: SubAllocation = .{.start = 0, .len = 0};
	main.renderer.chunk_meshing.chunkBuffer.uploadData(&.{.{
		.position = .{0, 0, 0},
		.min = undefined,
		.max = undefined,
		.voxelSize = 1,
		.lightStart = lightAllocation.start,
		.vertexStartOpaque = undefined,
		.faceCountsByNormalOpaque = undefined,
		.vertexStartTransparent = undefined,
		.vertexCountTransparent = undefined,
		.visibilityState = 0,
		.oldVisibilityState = 0,
	}}, &chunkAllocation);
	defer main.renderer.chunk_meshing.chunkBuffer.free(chunkAllocation);

	var frameBufferBlack: FrameBuffer = .init(textureSize, textureSize, c.VK_FORMAT_R16G16B16A16_SFLOAT, false, .nearest, .repeat);
	defer frameBufferBlack.deinit();
	const clearColor: [4]f32 = if (block.transparent()) .{0, 0, 0, 1} else @splat(0);
	if (main.settings.launch_config.vulkanTestingMode) {
		frameBufferBlack.bindAndClear(vulkan.upload.commandBuffer(), .{.clearColor = .{.clearColor = .{.float32 = clearColor}}, .clearDepth = .dontCare});
	} else {
		frameBufferBlack.bind();
		frameBufferBlack.clear(clearColor);
	}

	{
		if (block.transparent()) {
			main.renderer.chunk_meshing.bindTransparentShaderAndUniforms(vulkan.upload.commandBuffer(), &fakeFrame, block_texture.ubo, block_texture.depthTexture.vulkanImage, .{1, 1, 1}, 0.25, 0);
		} else {
			main.renderer.chunk_meshing.bindShaderAndUniforms(vulkan.upload.commandBuffer(), &fakeFrame, block_texture.ubo, .{1, 1, 1}, 0.25, 0);
		}

		if (main.settings.launch_config.vulkanTestingMode) {
			vulkan.upload.commandBuffer().drawIndexed(@intCast(6*faceData.items.len), .{.firstVertex = allocation.start*4, .firstInstance = chunkAllocation.start});
		} else {
			block_texture.ubo.bind();
			defer block_texture.ubo.unbind();

			c.glActiveTexture(c.GL_TEXTURE0);
			main.blocks.meshes.blockTextureArray.?.bind();
			c.glActiveTexture(c.GL_TEXTURE1);
			main.blocks.meshes.emissionTextureArray.?.bind();
			c.glActiveTexture(c.GL_TEXTURE2);
			main.blocks.meshes.reflectivityAndAbsorptionTextureArray.?.bind();
			block_texture.depthTexture.bindTo(5);
			c.glDrawElementsInstancedBaseVertexBaseInstance(c.GL_TRIANGLES, @intCast(6*faceData.items.len), c.GL_UNSIGNED_INT, null, 1, allocation.start*4, chunkAllocation.start);
		}
	}

	var finalFrameBuffer: FrameBuffer = .init(textureSize, textureSize, c.VK_FORMAT_R8G8B8A8_UNORM, false, .nearest, .repeat);
	defer if (!main.settings.launch_config.vulkanTestingMode) c.glDeleteFramebuffers(1, &finalFrameBuffer.frameBuffer);
	var texture = Texture{.textureID = finalFrameBuffer.texture, .vulkanImage = undefined};

	if (main.settings.launch_config.vulkanTestingMode) {
		vulkan.upload.commandBuffer().endRendering();
		frameBufferBlack.prepareTexturesForBinding(vulkan.upload.commandBuffer(), .{});
		finalFrameBuffer.bindAndClear(vulkan.upload.commandBuffer(), .{.clearColor = .dontCare, .clearDepth = .dontCare});

		vulkan.upload.commandBuffer().bindPipeline(&fakeFrame, block_texture.pipeline, null);
		const uniforms: block_texture.Uniforms = .{
			.transparent = if (block.transparent()) c.VK_TRUE else c.VK_FALSE,
		};
		vulkan.upload.commandBuffer().pushConstants(block_texture.pipeline, &uniforms);
		vulkan.upload.commandBuffer().bindDescriptors(block_texture.pipeline, &.{
			.{.image = .{.binding = 3, .image = frameBufferBlack.color}},
		});
		vulkan.upload.commandBuffer().bindVertexArray(draw.rectVao);
		vulkan.upload.commandBuffer().draw(4, 0);

		vulkan.upload.commandBuffer().endRendering();
		finalFrameBuffer.prepareTexturesForBinding(vulkan.upload.commandBuffer(), .{});
		texture.vulkanImage = finalFrameBuffer.color;
	} else {
		c.glDisable(c.GL_CULL_FACE);
		finalFrameBuffer.bind();
		block_texture.pipeline.bind(null);
		c.glUniform1i(block_texture.uniforms.transparent, if (block.transparent()) c.GL_TRUE else c.GL_FALSE);
		frameBufferBlack.bindTexture(c.GL_TEXTURE3);

		draw.rectVao.bind();
		c.glDrawArrays(c.GL_TRIANGLE_STRIP, 0, 4);

		c.glBindFramebuffer(c.GL_FRAMEBUFFER, 0);

		c.glViewport(0, 0, main.Window.width, main.Window.height);
	}

	if (block.transparent()) {
		var frameBufferWhite: FrameBuffer = .init(textureSize, textureSize, c.VK_FORMAT_R16G16B16A16_SFLOAT, false, .nearest, .repeat);
		defer frameBufferWhite.deinit();

		if (main.settings.launch_config.vulkanTestingMode) {
			frameBufferWhite.bindAndClear(vulkan.upload.commandBuffer(), .{.clearColor = .{.clearColor = .{.float32 = @splat(1.0)}}, .clearDepth = .dontCare});
		} else {
			frameBufferWhite.bind();
			frameBufferWhite.clear(@splat(1.0));
		}

		{
			if (block.transparent()) {
				main.renderer.chunk_meshing.bindTransparentShaderAndUniforms(vulkan.upload.commandBuffer(), &fakeFrame, block_texture.ubo, block_texture.depthTexture.vulkanImage, .{1, 1, 1}, 0.25, 0);
			} else {
				main.renderer.chunk_meshing.bindShaderAndUniforms(vulkan.upload.commandBuffer(), &fakeFrame, block_texture.ubo, .{1, 1, 1}, 0.25, 0);
			}

			if (main.settings.launch_config.vulkanTestingMode) {
				vulkan.upload.commandBuffer().drawIndexed(@intCast(6*faceData.items.len), .{.firstVertex = allocation.start*4, .firstInstance = chunkAllocation.start});
			} else {
				block_texture.ubo.bind();
				defer block_texture.ubo.unbind();

				c.glActiveTexture(c.GL_TEXTURE0);
				main.blocks.meshes.blockTextureArray.?.bind();
				c.glActiveTexture(c.GL_TEXTURE1);
				main.blocks.meshes.emissionTextureArray.?.bind();
				c.glActiveTexture(c.GL_TEXTURE2);
				main.blocks.meshes.reflectivityAndAbsorptionTextureArray.?.bind();
				block_texture.depthTexture.bindTo(5);
				c.glDrawElementsInstancedBaseVertexBaseInstance(c.GL_TRIANGLES, @intCast(6*faceData.items.len), c.GL_UNSIGNED_INT, null, 1, allocation.start*4, chunkAllocation.start);
			}
		}

		var finalFrameBufferWhite: FrameBuffer = .init(textureSize, textureSize, c.VK_FORMAT_R8G8B8A8_UNORM, false, .nearest, .repeat);
		defer if (!main.settings.launch_config.vulkanTestingMode) c.glDeleteFramebuffers(1, &finalFrameBufferWhite.frameBuffer);
		var textureWhite = Texture{.textureID = finalFrameBufferWhite.texture, .vulkanImage = undefined};

		if (main.settings.launch_config.vulkanTestingMode) {
			vulkan.upload.commandBuffer().endRendering();
			frameBufferWhite.prepareTexturesForBinding(vulkan.upload.commandBuffer(), .{});
			finalFrameBufferWhite.bindAndClear(vulkan.upload.commandBuffer(), .{.clearColor = .dontCare, .clearDepth = .dontCare});

			vulkan.upload.commandBuffer().bindPipeline(&fakeFrame, block_texture.pipeline, null);
			const uniforms: block_texture.Uniforms = .{
				.transparent = if (block.transparent()) c.VK_TRUE else c.VK_FALSE,
			};
			vulkan.upload.commandBuffer().pushConstants(block_texture.pipeline, &uniforms);
			vulkan.upload.commandBuffer().bindDescriptors(block_texture.pipeline, &.{
				.{.image = .{.binding = 3, .image = frameBufferWhite.color}},
			});
			vulkan.upload.commandBuffer().bindVertexArray(draw.rectVao);
			vulkan.upload.commandBuffer().draw(4, 0);

			vulkan.upload.commandBuffer().endRendering();
			finalFrameBufferWhite.prepareTexturesForBinding(vulkan.upload.commandBuffer(), .{});
			textureWhite.vulkanImage = finalFrameBufferWhite.color;
		} else {
			c.glDisable(c.GL_CULL_FACE);
			finalFrameBufferWhite.bind();
			block_texture.pipeline.bind(null);
			c.glUniform1i(block_texture.uniforms.transparent, if (block.transparent()) c.GL_TRUE else c.GL_FALSE);
			frameBufferWhite.bindTexture(c.GL_TEXTURE3);

			draw.rectVao.bind();
			c.glDrawArrays(c.GL_TRIANGLE_STRIP, 0, 4);

			c.glBindFramebuffer(c.GL_FRAMEBUFFER, 0);

			c.glViewport(0, 0, main.Window.width, main.Window.height);
		}

		return .{.black = texture, .white = textureWhite};
	}

	return .{.black = texture, .white = null};
}
