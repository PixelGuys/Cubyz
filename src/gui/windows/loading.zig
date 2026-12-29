const main = @import("main");
const graphics = main.graphics;
const draw = graphics.draw;
const Vec2f = main.vec.Vec2f;
const Texture = graphics.Texture;

const gui = @import("../gui.zig");
const GuiWindow = gui.GuiWindow;
const Button = @import("../components/Button.zig");
const Icon = @import("../components/Icon.zig");
const Label = @import("../components/Label.zig");
const VerticalList = @import("../components/VerticalList.zig");

pub var window = GuiWindow{
	.contentSize = Vec2f{192, 128},
	.showTitleBar = false,
	.closeable = false,
};

const padding: f32 = 16;
const width: f32 = 208;
const barHeight: f32 = 10;
const spacing: f32 = 12;
var logo: Texture = undefined;
var wood: Texture = undefined;
var label: *Label = undefined;
var lastPercent: u8 = 0;
pub var progress: f32 = 0;
const Phase = enum { opening, terrain, saving };
var phase: Phase = .terrain;

pub fn show(next: Phase) void {
	gui.hideGui = false;
	gui.reorderWindows = false;
	phase = next;
	progress = 0;
	gui.openModalWindowFromRef(&window);
}

pub fn cancel() void {
	switch (phase) {
		.opening => gui.windowlist.connecting.cancel(),
		.terrain => main.exitToMenu(),
		.saving => {},
	}
}

pub fn init() void {
	logo = Texture.initFromFile("assets/cubyz/logo.png");
	wood = Texture.initFromFile("assets/cubyz/ui/oak_log_side.png");
}

pub fn deinit() void {
	logo.deinit();
	wood.deinit();
}

pub fn onOpen() void {
	lastPercent = 0;
	const list = VerticalList.init(.{padding, padding}, width, spacing);
	list.add(Icon.init(.{0, 0}, .{48, 48}, logo));
	label = Label.init(.{0, 0}, width, switch (phase) {
		.opening => "Opening world...",
		.terrain => "Loading world...",
		.saving => "Saving world...",
	}, .center);
	list.add(label);
	if (phase != .saving) {
		list.add(Button.initText(.{0, barHeight + spacing}, 112, "Cancel", .{.onAction = .init(cancel)}));
	}
	list.finish(.center);
	window.rootComponent = list.toComponent();
	window.contentSize = window.rootComponent.?.pos() + window.rootComponent.?.size() + @as(Vec2f, @splat(padding));
	gui.updateWindowPositions();
}

pub fn update() void {
	if (phase != .terrain) return;
	const percent: u8 = @trunc(progress*100);
	if (percent == lastPercent) return;
	lastPercent = percent;
	const text = main.stackAllocator.print("Loading world... {}%", .{percent});
	defer main.stackAllocator.free(text);
	label.updateText(text);
}

pub fn render(currentFrame: *graphics.vulkan.Frame) void {
	if (phase == .saving) return;
	const pos = Vec2f{padding, padding + label.pos[1] + label.size[1] + spacing};
	const size = Vec2f{width, barHeight};
	{
		const oldColor = draw.setColor(0xff2d2d2d);
		defer draw.restoreColor(oldColor);
		draw.rect(currentFrame, pos - Vec2f{2, 2}, size + Vec2f{4, 4});
	}
	var start = pos;
	var fill = Vec2f{@max(1, @floor(width*progress)), barHeight};
	if (progress == 0) {
		// Show activity until the first upload gives us measurable progress.
		const t: f32 = @floatFromInt(@abs(@mod(main.timestamp().toMilliseconds(), 2400) - 1200));
		fill[0] = width/4;
		start[0] += @floor((width - fill[0])*t/1200);
	}
	draw.subImage(currentFrame, wood, start, fill, .{0, 0}, fill/Vec2f{32, 32});
	const highlight = draw.setColor(0x50ffffff);
	defer draw.restoreColor(highlight);
	draw.rect(currentFrame, start, .{fill[0], 2});
}

pub fn onClose() void {
	if (window.rootComponent) |*component| component.deinit();
	window.rootComponent = null;
}
