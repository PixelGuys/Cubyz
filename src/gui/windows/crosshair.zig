const std = @import("std");

const main = @import("main");
const graphics = main.graphics;
const Texture = graphics.Texture;
const Vec2f = main.vec.Vec2f;

const c = @import("c");

const gui = @import("../gui.zig");
const GuiWindow = gui.GuiWindow;
const GuiComponent = gui.GuiComponent;

const size: f32 = 64;
pub var window = GuiWindow{
	.contentSize = Vec2f{size, size},
	.showTitleBar = false,
	.hasBackground = false,
	.isHud = true,
	.hideIfMouseIsGrabbed = false,
	.closeable = false,
};

var texture: Texture = undefined;
var pipeline: graphics.Pipeline = undefined;
const Uniforms = extern struct {
	start: [2]f32 align(8),
	size: [2]f32 align(8),
	screen: [2]f32 align(8),
	color: i32,
	uvOffset: [2]f32 align(8),
	uvDim: [2]f32 align(8),
};

pub fn init() void {
	pipeline = graphics.Pipeline.init(
		"assets/cubyz/shaders/graphics/Image.vert",
		"assets/cubyz/shaders/graphics/Image.frag",
		"",
		graphics.draw.SimpleVertex2D,
		.{
			.bindings = &.{.sampler(0, .{.fragment = true})},
			.rasterState = .{.cullMode = .none},
			.depthStencilState = .{.depthTest = false, .depthWrite = false},
			.blendState = .{.attachments = &.{.{
				.srcColorBlendFactor = .one,
				.dstColorBlendFactor = .one,
				.colorBlendOp = .subtract,
				.srcAlphaBlendFactor = .one,
				.dstAlphaBlendFactor = .one,
				.alphaBlendOp = .subtract,
			}}, .formats = &.{.swapChain}},
			.inputAssemblyState = .{.topology = .triangleStrip},
			.pushConstantSize = @sizeOf(Uniforms),
		},
	);
	texture = Texture.initFromFile("assets/cubyz/ui/hud/crosshair.png");
}

pub fn deinit() void {
	pipeline.deinit();
	texture.deinit();
}

pub fn render(currentFrame: *graphics.vulkan.Frame) void {
	currentFrame.guiCommands.bindPipeline(currentFrame, pipeline, graphics.draw.getScissor());
	currentFrame.guiCommands.bindDescriptors(pipeline, &.{
		.{.image = .{.binding = 0, .image = texture.vulkanImage}},
	});
	graphics.draw.customShadedImage(currentFrame, @as(Uniforms, undefined), pipeline, .{0, 0}, .{size, size});
}
