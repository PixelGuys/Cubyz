const main = @import("main");
const Player = main.game.Player;
const ItemStack = main.items.ItemStack;
const Vec2f = main.vec.Vec2f;
const Texture = main.graphics.Texture;

const gui = @import("../gui.zig");
const GuiComponent = gui.GuiComponent;
const GuiWindow = gui.GuiWindow;
const Button = GuiComponent.Button;
const HorizontalList = GuiComponent.HorizontalList;
const VerticalList = GuiComponent.VerticalList;
const ItemSlot = GuiComponent.ItemSlot;

const inventory = @import("inventory.zig");

pub var window = GuiWindow{
	.relativePosition = .{
		.{.attachedToWindow = .{.reference = &inventory.window, .selfAttachmentPoint = .middle, .otherAttachmentPoint = .middle}},
		.{.attachedToWindow = .{.reference = &inventory.window, .selfAttachmentPoint = .upper, .otherAttachmentPoint = .lower}},
	},
	.contentSize = Vec2f{64*10, 64*3},
	.scale = 0.75,
	.closeIfMouseIsGrabbed = true,
};

const padding: f32 = 8;
var itemSlots: main.List(*ItemSlot) = .empty;

var sortIcon: Texture = undefined;

pub fn init() void {
	sortIcon = Texture.initFromFile("assets/cubyz/ui/inventory/sort_icon.png");
}

pub fn deinit() void {
	sortIcon.deinit();
	itemSlots.clearAndFree(main.globalAllocator);
}

var openInventory: main.items.Inventory.ClientInventory = undefined;
var pendingInventory: ?main.items.Inventory.ClientInventory = null;

pub fn discardPendingInventory() void {
	if (pendingInventory) |pending| pending.deinit(main.globalAllocator);
	pendingInventory = null;
}

pub fn setInventory(selectedInventory: main.items.Inventory.ClientInventory) void {
	if (pendingInventory == null and window.rootComponent != null) gui.closeWindowFromRef(&window);
	discardPendingInventory();
	pendingInventory = selectedInventory;
}

fn sortItems() void {
	const target = openInventory;
	target.sortItems(.{.ignoredSlotCount = 0});
}

pub fn onOpen() void {
	openInventory = pendingInventory orelse {
		gui.closeWindowFromRef(&window);
		return;
	};
	pendingInventory = null;
	window.titleBar = HorizontalList.init();
	window.titleBar.?.add(Button.initIcon(.{0, 0}, .{16, 16}, sortIcon, .{.onAction = .init(sortItems), .hideBackground = true, .border = 0}));

	const list = VerticalList.init(.{padding, padding + 16}, 300, 0);

	for (0..2) |y| {
		const row = HorizontalList.init();
		for (0..10) |x| {
			const index: usize = y*10 + x;
			const slot = ItemSlot.init(.{0, 0}, openInventory, @intCast(index), .default, .normal);
			itemSlots.append(main.globalAllocator, slot);
			row.add(slot);
		}
		list.add(row);
	}
	list.finish(.center);
	window.shiftClickableInventory = openInventory;
	window.rootComponent = list.toComponent();
	window.contentSize = window.rootComponent.?.pos() + window.rootComponent.?.size() + @as(Vec2f, @splat(padding));
	gui.updateWindowPositions();
}

pub fn onClose() void {
	if (window.rootComponent == null) return;
	window.shiftClickableInventory = null;
	openInventory.deinit(main.globalAllocator);

	itemSlots.clearRetainingCapacity();
	if (window.rootComponent) |*comp| {
		comp.deinit();
		window.rootComponent = null;
	}
	window.titleBar.?.deinit();
	window.titleBar = null;
}
