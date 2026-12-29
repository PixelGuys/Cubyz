const std = @import("std");

const main = @import("main");
const graphics = main.graphics;
const draw = graphics.draw;
const Texture = graphics.Texture;
const Vec2f = main.vec.Vec2f;

const c = @import("c");

const gui = @import("../gui.zig");
const GuiWindow = gui.GuiWindow;
const GuiComponent = gui.GuiComponent;

pub const Samples = enum(u8) {
	screenbuffer_clear,
	clear,
	skybox,
	animation,
	chunk_rendering_preparation,
	chunk_rendering,
	entity_rendering,
	block_entity_rendering,
	particle_rendering,
	transparent_rendering_preparation,
	transparent_rendering,
	bloom_extract_downsample,
	bloom_first_pass,
	bloom_second_pass,
	final_copy,
	gui,
};

const names = [_][]const u8{
	"Screenbuffer clear",
	"Clear",
	"Skybox",
	"Pre-processing Block Animations",
	"Chunk Rendering Preparation",
	"Chunk Rendering",
	"Entity Rendering",
	"Block Entity Rendering",
	"Particle Rendering",
	"Transparent Rendering Preparation",
	"Transparent Rendering",
	"Bloom - Extract color and downsample",
	"Bloom - First Pass",
	"Bloom - Second Pass",
	"Copy to screen",
	"GUI Rendering",
};
var writtenValues: [buffers][names.len]bool = @splat(@splat(false));

const buffers = 4;
var curBuffer: u2 = 0;
var queryPools: [buffers]graphics.vulkan.QueryPool = undefined;

var activeSample: ?Samples = null;
var activeSampleBuffer: u32 = undefined;
var supported: bool = false;

pub fn init() void {
	// Recreated pools contain no timestamps from the previous world.
	writtenValues = @splat(@splat(false));
	curBuffer = 0;
	activeSample = null;
	supported = graphics.vulkan.deviceProperties.v10.limits.timestampComputeAndGraphics == c.VK_TRUE;
	if (!supported) return;
	for (&queryPools) |*pool| {
		pool.* = .init(2*@typeInfo(Samples).@"enum".field_names.len, .timestamp);
	}
	queryPools[curBuffer].reset();
}

pub fn deinit() void {
	if (!supported) return;
	for (queryPools) |pool| {
		pool.deinit();
	}
}

pub fn startQuery(sample: Samples, commandBuffer: graphics.CommandBuffer) void {
	if (!supported) return;
	if (writtenValues[curBuffer][@backingInt(sample)]) return;
	std.debug.assert(activeSample == null); // There can be at most one active measurement at a time.
	activeSample = sample;
	activeSampleBuffer = curBuffer;
	writtenValues[curBuffer][@backingInt(sample)] = true;
	queryPools[curBuffer].writeTimestamp(commandBuffer, 2*@backingInt(sample));
}

pub fn stopQuery(commandBuffer: graphics.CommandBuffer) void {
	if (!supported) return;
	if (activeSample == null) return;
	queryPools[activeSampleBuffer].writeTimestamp(commandBuffer, 2*@backingInt(activeSample.?) + 1);
	activeSample = null;
}

pub var window = GuiWindow{
	.relativePosition = .{
		.{.attachedToFrame = .{.selfAttachmentPoint = .upper, .otherAttachmentPoint = .upper}},
		.{.attachedToFrame = .{.selfAttachmentPoint = .lower, .otherAttachmentPoint = .lower}},
	},
	.contentSize = Vec2f{256, 16},
	.isHud = false,
	.showTitleBar = false,
	.hasBackground = false,
	.hideIfMouseIsGrabbed = false,
};

pub fn render(currentFrame: *graphics.vulkan.Frame) void {
	if (!supported) {
		draw.print(currentFrame, "Feature not supported", .{}, 0, 0, 8);
		return;
	}
	curBuffer +%= 1;
	var sum: f64 = 0;
	var y: f32 = 8;
	for (0..names.len) |i| {
		if (!writtenValues[curBuffer][i]) continue;
		var data: [2]u32 = undefined;
		queryPools[curBuffer].getResults(&data, @intCast(2*i));
		const deltaTime: f64 = @as(f64, data[1] -% data[0])*graphics.vulkan.deviceProperties.v10.limits.timestampPeriod; // TODO: scaling
		draw.print(currentFrame, "{s}: {d:.0} µs", .{names[i], deltaTime/1000}, 0, y, 8);
		sum += deltaTime;
		y += 8;
	}
	queryPools[curBuffer].reset();
	writtenValues[curBuffer] = @splat(false);
	draw.print(currentFrame, "Total: {d:.0} µs", .{sum/1000}, 0, 0, 8);
}
