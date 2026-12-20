const std = @import("std");

const main = @import("main");
const graphics = main.graphics;
const draw = graphics.draw;
const Texture = graphics.Texture;
const Vec2f = main.vec.Vec2f;

const gui = @import("../gui.zig");
const GuiWindow = gui.GuiWindow;
const GuiComponent = gui.GuiComponent;

const hotbar = @import("hotbar.zig");

pub var window = GuiWindow{
	.scale = 0.5,
	.relativePosition = .{
		.{.attachedToWindow = .{.reference = &hotbar.window, .selfAttachmentPoint = .lower, .otherAttachmentPoint = .lower}},
		.{.attachedToWindow = .{.reference = &hotbar.window, .selfAttachmentPoint = .upper, .otherAttachmentPoint = .lower}},
	},
	.contentSize = Vec2f{160, 20},
	.isHud = true,
	.showTitleBar = false,
	.hasBackground = false,
	.hideIfMouseIsGrabbed = false,
	.closeable = false,
};

var energyTexture: Texture = undefined;
var halfEnergyTexture: Texture = undefined;
var noEnergyTexture: Texture = undefined;

pub fn init() void {
	energyTexture = Texture.initFromFile("assets/cubyz/ui/hud/energy.png");
	halfEnergyTexture = Texture.initFromFile("assets/cubyz/ui/hud/half_energy.png");
	noEnergyTexture = Texture.initFromFile("assets/cubyz/ui/hud/no_energy.png");
}

pub fn deinit() void {
	energyTexture.deinit();
	halfEnergyTexture.deinit();
	noEnergyTexture.deinit();
}

pub fn render(currentFrame: *graphics.vulkan.Frame) void {
	if (main.game.player.getGamemode() == .creative) return;

	var y: f32 = 0;
	var x: f32 = 0;
	var energy: f32 = 0;
	while (energy < main.game.player.super.maxEnergy) : (energy += 1) {
		if (x >= window.contentSize[0]) {
			x = 0;
			y += 20;
		}
		const texture = blk: {
			if (energy + 1 <= main.game.player.super.energy) {
				break :blk energyTexture;
			} else if (energy + 0.5 <= main.game.player.super.energy) {
				break :blk halfEnergyTexture;
			} else {
				break :blk noEnergyTexture;
			}
		};
		draw.image(currentFrame, texture, Vec2f{x, window.contentSize[1] - y - 20}, .{20, 20});
		x += 20;
	}
	y += 20;
	if (y != window.contentSize[1]) {
		window.contentSize[1] = y;
		gui.updateWindowPositions();
	}
}
