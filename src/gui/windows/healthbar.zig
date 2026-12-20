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
		.{.attachedToWindow = .{.reference = &hotbar.window, .selfAttachmentPoint = .upper, .otherAttachmentPoint = .upper}},
		.{.attachedToWindow = .{.reference = &hotbar.window, .selfAttachmentPoint = .upper, .otherAttachmentPoint = .lower}},
	},
	.contentSize = Vec2f{160, 20},
	.isHud = true,
	.showTitleBar = false,
	.hasBackground = false,
	.hideIfMouseIsGrabbed = false,
	.closeable = false,
};

var heartTexture: Texture = undefined;
var halfHeartTexture: Texture = undefined;
var deadHeartTexture: Texture = undefined;

pub fn init() void {
	heartTexture = Texture.initFromFile("assets/cubyz/ui/hud/heart.png");
	halfHeartTexture = Texture.initFromFile("assets/cubyz/ui/hud/half_heart.png");
	deadHeartTexture = Texture.initFromFile("assets/cubyz/ui/hud/dead_heart.png");
}

pub fn deinit() void {
	heartTexture.deinit();
	halfHeartTexture.deinit();
	deadHeartTexture.deinit();
}

pub fn render(currentFrame: *graphics.vulkan.Frame) void {
	if (main.game.player.getGamemode() == .creative) return;

	const displayHealth = @max(0, main.game.player.super.health);
	const halfHeartUnits: usize = @ceil(displayHealth*2);
	const wholeHearts = halfHeartUnits/2;
	const halfHeart = halfHeartUnits%2;
	const totalHearts: usize = @ceil(main.game.player.super.maxHealth);

	var x: f32 = 0;
	var y: f32 = 0;
	for (0..totalHearts) |i| {
		if (x >= window.contentSize[0]) {
			x = 0;
			y += 20;
		}

		const texture = blk: {
			if (i < wholeHearts) {
				break :blk heartTexture;
			} else if (i < wholeHearts + halfHeart) {
				break :blk halfHeartTexture;
			} else {
				break :blk deadHeartTexture;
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
