const std = @import("std");

const main = @import("main");
const graphics = main.graphics;
const draw = graphics.draw;
const ZonElement = main.ZonElement;
const settings = main.settings;
const vec = main.vec;
const Vec2f = vec.Vec2f;
const ListManaged = main.ListManaged;
const NeverFailingAllocator = main.heap.NeverFailingAllocator;

const Button = @import("components/Button.zig");
const CheckBox = @import("components/CheckBox.zig");
const ItemSlot = @import("components/ItemSlot.zig");
const ScrollBar = @import("components/ScrollBar.zig");
const ContinuousSlider = @import("components/ContinuousSlider.zig");
const DiscreteSlider = @import("components/DiscreteSlider.zig");
const TextInput = @import("components/TextInput.zig");
const gui_component = @import("gui_component.zig");
pub const GuiComponent = gui_component.GuiComponent;
pub const GuiWindow = @import("GuiWindow.zig");

pub const tooltip = @import("tooltip.zig");
pub const windowlist = @import("windows/_list.zig");
const gamepad_cursor = @import("gamepad_cursor.zig");

var windowList: ListManaged(*GuiWindow) = undefined;
var hudWindows: ListManaged(*GuiWindow) = undefined;
pub var openWindows: ListManaged(*GuiWindow) = undefined;
var selectedWindow: ?*GuiWindow = null;
var modalWindow: ?*GuiWindow = null;
pub var selectedTextInput: ?*TextInput = null;
var hoveredAWindow: bool = false;
pub var reorderWindows: bool = false;
pub var hideGui: bool = false;

pub var scale: f32 = undefined;

pub var hoveredItemSlot: ?*ItemSlot = null;

const gui_command_queue = struct { // MARK: gui_command_queue
	const Action = enum {
		open,
		openModal,
		close,
	};
	const Command = struct {
		window: *GuiWindow,
		action: Action,
	};

	var commands: main.utils.ConcurrentQueue(Command) = undefined;

	fn init() void {
		commands = .init(main.globalAllocator, 16);
	}

	fn deinit() void {
		commands.deinit();
	}

	fn scheduleCommand(command: Command) void {
		commands.pushBack(command);
	}

	fn executeCommands() void {
		while (commands.popFront()) |command| {
			switch (command.action) {
				.open => {
					executeOpenWindowCommand(command.window);
				},
				.openModal => {
					executeOpenModalWindowCommand(command.window);
				},
				.close => {
					executeCloseWindowCommand(command.window);
				},
			}
		}
	}

	fn executeOpenWindowCommand(window: *GuiWindow) void {
		defer updateWindowPositions();
		for (openWindows.items, 0..) |_openWindow, i| {
			if (_openWindow == window) {
				_ = openWindows.orderedRemove(i);
				openWindows.appendAssumeCapacity(window);
				selectedWindow = null;
				return;
			}
		}
		openWindows.append(window);
		window.onOpenFn();
		selectedWindow = null;
	}

	fn executeOpenModalWindowCommand(window: *GuiWindow) void {
		const alreadyOpen = std.mem.containsAtLeastScalar(*GuiWindow, openWindows.items, window, 1);
		if (!alreadyOpen) setSelectedTextInput(null);
		modalWindow = window;
		executeOpenWindowCommand(window);
	}

	fn executeCloseWindowCommand(window: *GuiWindow) void {
		defer updateWindowPositions();
		if (selectedWindow == window) {
			selectedWindow = null;
		}
		if (modalWindow == window) {
			modalWindow = null;
		}
		for (openWindows.items, 0..) |_openWindow, i| {
			if (_openWindow == window) {
				_ = openWindows.orderedRemove(i);
				window.onCloseFn();
				break;
			}
		}
	}
};

pub fn initWindowList() void {
	gui_command_queue.init();
	windowList = .init(main.globalAllocator);
	hudWindows = .init(main.globalAllocator);
	openWindows = .init(main.globalAllocator);
	inline for (@typeInfo(windowlist).@"struct".decl_names) |decl| {
		const windowStruct = @field(windowlist, decl);
		windowStruct.window.id = decl;
		addWindow(&windowStruct.window);
		const functionNames = [_][]const u8{"render", "update", "updateSelected", "updateHovered", "onOpen", "onClose"};
		inline for (functionNames) |function| {
			if (@hasDecl(windowStruct, function)) {
				@field(windowStruct.window, function ++ "Fn") = &@field(windowStruct, function);
			}
		}
	}
}

pub fn deinitWindowList() void {
	windowList.clearAndFree();
	hudWindows.deinit();
	openWindows.deinit();
	gui_command_queue.deinit();
}

pub fn init() void { // MARK: init()
	hideGui = false;
	reorderWindows = false;
	inline for (@typeInfo(windowlist).@"struct".decl_names) |decl| {
		const windowStruct = @field(windowlist, decl);
		if (@hasDecl(windowStruct, "init")) {
			windowStruct.init();
		}
	}
	GuiWindow.globalInit();
	GuiComponent.BagSlot.globalInit();
	Button.globalInit();
	CheckBox.globalInit();
	ItemSlot.globalInit();
	ScrollBar.globalInit();
	ContinuousSlider.globalInit();
	DiscreteSlider.globalInit();
	TextInput.globalInit();
	tooltip.globalInit();
	load();
	gamepad_cursor.init();
}

/// Close windows while their inventories and the local server are still available.
pub fn closeAll() void {
	selectedWindow = null;
	modalWindow = null;
	setSelectedTextInput(null);
	hoveredItemSlot = null;
	hoveredAWindow = false;
	hideGui = false;
	reorderWindows = false;
	GuiWindow.cancelDrag();
	for (openWindows.items) |window| {
		window.onCloseFn();
		window.rootComponent = null;
		window.titleBar = null;
		window.shiftClickableInventory = null;
	}
	openWindows.clearRetainingCapacity();

	// Commands can be pending before the first frame or queued by close callbacks.
	windowlist.chest.discardPendingInventory();
	windowlist.connecting.deinit();
	while (gui_command_queue.commands.popFront() != null) {}
}

/// Reload may skip the early close. Keep process-wide textures and pipelines alive.
pub fn resetWorld() void {
	closeAll();
	inventory.deinit();
	windowlist.chat.reset();
	windowlist.notification.deinit();
	windowlist.sign_editor.deinit();
}

pub fn deinit() void {
	save();
	closeAll();
	gamepad_cursor.deinit();
	GuiWindow.globalDeinit();
	GuiComponent.BagSlot.globalDeinit();
	Button.globalDeinit();
	CheckBox.globalDeinit();
	ItemSlot.globalDeinit();
	ScrollBar.globalDeinit();
	ContinuousSlider.globalDeinit();
	DiscreteSlider.globalDeinit();
	TextInput.globalDeinit();
	tooltip.globalDeinit();
	inline for (@typeInfo(windowlist).@"struct".decl_names) |decl| {
		const WindowStruct = @field(windowlist, decl);
		if (@hasDecl(WindowStruct, "deinit")) {
			WindowStruct.deinit();
		}
	}
}

pub fn save() void { // MARK: save()
	var guiZon = ZonElement.initObject(main.stackAllocator);
	defer guiZon.deinit(main.stackAllocator);
	for (windowList.items) |window| {
		const windowZon = ZonElement.initObject(main.stackAllocator);
		for (window.relativePosition, 0..) |relPos, i| {
			const relPosZon = ZonElement.initObject(main.stackAllocator);
			switch (relPos) {
				.ratio => |ratio| {
					relPosZon.put("type", "ratio");
					relPosZon.put("ratio", ratio);
				},
				.attachedToFrame => |attachedToFrame| {
					relPosZon.put("type", "attachedToFrame");
					relPosZon.put("selfAttachmentPoint", @backingInt(attachedToFrame.selfAttachmentPoint));
					relPosZon.put("otherAttachmentPoint", @backingInt(attachedToFrame.otherAttachmentPoint));
				},
				.relativeToWindow => |relativeToWindow| {
					relPosZon.put("type", "relativeToWindow");
					relPosZon.put("reference", relativeToWindow.reference.id);
					relPosZon.put("ratio", relativeToWindow.ratio);
				},
				.attachedToWindow => |attachedToWindow| {
					relPosZon.put("type", "attachedToWindow");
					relPosZon.put("reference", attachedToWindow.reference.id);
					relPosZon.put("selfAttachmentPoint", @backingInt(attachedToWindow.selfAttachmentPoint));
					relPosZon.put("otherAttachmentPoint", @backingInt(attachedToWindow.otherAttachmentPoint));
				},
			}
			windowZon.put(([_][]const u8{"relPos0", "relPos1"})[i], relPosZon);
		}
		windowZon.put("scale", window.scale);
		guiZon.put(window.id, windowZon);
	}

	// Merge with the old settings file to preserve unknown settings.
	var oldZon: ZonElement = main.files.cubyzDir().readToZon(main.stackAllocator, "gui_layout.zig.zon") catch |err| blk: {
		if (err != error.FileNotFound) {
			std.log.err("Could not read gui_layout.zig.zon: {s}", .{@errorName(err)});
		}
		break :blk .null;
	};
	defer oldZon.deinit(main.stackAllocator);

	if (oldZon == .object) {
		guiZon.join(.preferLeft, oldZon);
	}

	main.files.cubyzDir().writeZon("gui_layout.zig.zon", guiZon) catch |err| {
		std.log.err("Could not write gui_layout.zig.zon: {s}", .{@errorName(err)});
	};
}

fn load() void {
	const zon: ZonElement = main.files.cubyzDir().readToZon(main.stackAllocator, "gui_layout.zig.zon") catch |err| blk: {
		if (err != error.FileNotFound) {
			std.log.err("Could not read gui_layout.zig.zon: {s}", .{@errorName(err)});
		}
		break :blk .null;
	};
	defer zon.deinit(main.stackAllocator);

	for (windowList.items) |window| {
		const windowZon = zon.getChild(window.id);
		if (windowZon == .null) continue;
		for (&window.relativePosition, 0..) |*relPos, i| {
			const relPosZon = windowZon.getChild(([_][]const u8{"relPos0", "relPos1"})[i]);
			const typ = relPosZon.get([]const u8, "type") orelse "ratio";
			if (std.mem.eql(u8, typ, "ratio")) {
				relPos.* = .{.ratio = relPosZon.get(f32, "ratio") orelse 0.5};
			} else if (std.mem.eql(u8, typ, "attachedToFrame")) {
				relPos.* = .{.attachedToFrame = .{
					.selfAttachmentPoint = @fromBackingInt(relPosZon.get(u8, "selfAttachmentPoint") orelse 0),
					.otherAttachmentPoint = @fromBackingInt(relPosZon.get(u8, "otherAttachmentPoint") orelse 0),
				}};
			} else if (std.mem.eql(u8, typ, "relativeToWindow")) {
				const reference = getWindowById(relPosZon.get([]const u8, "reference") orelse "") orelse continue;
				relPos.* = .{.relativeToWindow = .{
					.reference = reference,
					.ratio = relPosZon.get(f32, "ratio") orelse 0.5,
				}};
			} else if (std.mem.eql(u8, typ, "attachedToWindow")) {
				const reference = getWindowById(relPosZon.get([]const u8, "reference") orelse "") orelse continue;
				relPos.* = .{.attachedToWindow = .{
					.reference = reference,
					.selfAttachmentPoint = @fromBackingInt(relPosZon.get(u8, "selfAttachmentPoint") orelse 0),
					.otherAttachmentPoint = @fromBackingInt(relPosZon.get(u8, "otherAttachmentPoint") orelse 0),
				}};
			} else {
				std.log.err("Unknown window attachment type: {s}", .{typ});
			}
		}
		window.scale = windowZon.get(f32, "scale") orelse 1;
	}
}

fn getWindowById(id: []const u8) ?*GuiWindow {
	for (windowList.items) |window| {
		if (std.mem.eql(u8, id, window.id)) {
			return window;
		}
	}
	std.log.err("Could not find window with id: {s}", .{id});
	return null;
}

pub fn updateGuiScale() void {
	if (settings.guiScale) |guiScale| {
		scale = guiScale;
	} else {
		const windowSize = main.window.getWindowSize();
		const screenWidth = @min(windowSize[0], windowSize[1]*16/9);
		scale = @floor(screenWidth/640.0 + 0.2);
		if (scale < 1) {
			scale = 0.5;
		}
	}
}

fn addWindow(window: *GuiWindow) void {
	for (windowList.items) |other| {
		if (std.mem.eql(u8, window.id, other.id)) {
			std.log.err("Duplicate window id: {s}", .{window.id});
			return;
		}
	}
	if (window.isHud) {
		hudWindows.append(window);
	}
	windowList.append(window);
}

pub fn openWindow(id: []const u8) void {
	defer updateWindowPositions();

	for (windowList.items) |window| {
		if (std.mem.eql(u8, window.id, id)) {
			openWindowFromRef(window);
			return;
		}
	}

	std.log.err("Could not find window with id {s}.", .{id});
}

pub fn openWindowFromRef(window: *GuiWindow) void {
	gui_command_queue.scheduleCommand(.{.action = .open, .window = window});
}

pub fn openModalWindowFromRef(window: *GuiWindow) void {
	gui_command_queue.scheduleCommand(.{.action = .openModal, .window = window});
}

pub fn toggleWindow(id: []const u8) void {
	defer updateWindowPositions();
	for (windowList.items) |window| {
		if (std.mem.eql(u8, window.id, id)) {
			for (openWindows.items, 0..) |_openWindow, i| {
				if (_openWindow == window) {
					_ = openWindows.swapRemove(i);
					window.onCloseFn();
					selectedWindow = null;
					return;
				}
			}
			openWindows.append(window);
			window.onOpenFn();
			selectedWindow = null;
			return;
		}
	}
	std.log.err("Could not find window with id {s}.", .{id});
}

pub fn beginWorld() void {
	inventory.init();
	hideGui = false;
	reorderWindows = false;
	windowlist.loading.progress = 0;
	openModalWindowFromRef(&windowlist.loading.window);
}

pub fn openHud() void {
	// Capturing the mouse releases menu buttons. Discard a held Cancel.
	selectedWindow = null;
	closeWindowFromRef(&windowlist.loading.window);
	for (windowList.items) |window| {
		if (window.isHud) {
			openWindowFromRef(window);
		}
	}
}

pub fn openWindowCallback(comptime id: []const u8) main.callbacks.SimpleCallback {
	return .initWithPtr(openWindowFromRef, &@field(windowlist, id).window);
}

pub fn closeWindowFromRef(window: *GuiWindow) void {
	gui_command_queue.scheduleCommand(.{.action = .close, .window = window});
}

pub fn closeWindow(id: []const u8) void {
	for (windowList.items) |window| {
		if (std.mem.eql(u8, window.id, id)) {
			closeWindowFromRef(window);
			return;
		}
	}
	std.log.err("Could not find window with id {s}.", .{id});
}

pub fn isWindowOpen(id: []const u8) bool {
	for (openWindows.items) |window| {
		if (std.mem.eql(u8, window.id, id)) return true;
	}
	return false;
}

pub fn setSelectedTextInput(newSelectedTextInput: ?*TextInput) void {
	if (selectedTextInput) |current| {
		if (current != newSelectedTextInput) {
			current.deselect();
		}
	}
	selectedTextInput = newSelectedTextInput;
}

pub const text_callbacks = struct {
	pub fn char(codepoint: u21) void {
		if (selectedTextInput) |current| {
			current.inputCharacter(codepoint);
		}
	}
	pub fn left(mods: main.window.Key.Modifiers) void {
		if (selectedTextInput) |current| {
			current.left(mods);
		}
	}
	pub fn right(mods: main.window.Key.Modifiers) void {
		if (selectedTextInput) |current| {
			current.right(mods);
		}
	}
	pub fn down(mods: main.window.Key.Modifiers) void {
		if (selectedTextInput) |current| {
			current.down(mods);
		}
	}
	pub fn up(mods: main.window.Key.Modifiers) void {
		if (selectedTextInput) |current| {
			current.up(mods);
		}
	}
	pub fn gotoStart(mods: main.window.Key.Modifiers) void {
		if (selectedTextInput) |current| {
			current.gotoStart(mods);
		}
	}
	pub fn gotoEnd(mods: main.window.Key.Modifiers) void {
		if (selectedTextInput) |current| {
			current.gotoEnd(mods);
		}
	}
	pub fn deleteLeft(mods: main.window.Key.Modifiers) void {
		if (selectedTextInput) |current| {
			current.deleteLeft(mods);
		}
	}
	pub fn deleteRight(mods: main.window.Key.Modifiers) void {
		if (selectedTextInput) |current| {
			current.deleteRight(mods);
		}
	}
	pub fn selectAll(mods: main.window.Key.Modifiers) void {
		if (selectedTextInput) |current| {
			current.selectAll(mods);
		}
	}
	pub fn copy(mods: main.window.Key.Modifiers) void {
		if (selectedTextInput) |current| {
			current.copy(mods);
		}
	}
	pub fn paste(mods: main.window.Key.Modifiers) void {
		if (selectedTextInput) |current| {
			current.paste(mods);
		}
	}
	pub fn cut(mods: main.window.Key.Modifiers) void {
		if (selectedTextInput) |current| {
			current.cut(mods);
		}
	}
	pub fn newline(mods: main.window.Key.Modifiers) void {
		if (selectedTextInput) |current| {
			current.newline(mods);
		}
	}
};

pub fn mainButtonPressed(_: main.window.Key.Modifiers) void {
	if (main.game.isLoading() and modalWindow != &windowlist.loading.window) return;
	inventory.update();
	selectedWindow = null;
	setSelectedTextInput(null);
	const mousePosition = main.window.getMousePosition()/@as(Vec2f, @splat(scale));

	if (modalWindow) |modal| {
		if (@reduce(.And, mousePosition >= modal.pos) and @reduce(.And, mousePosition < modal.pos + modal.size)) {
			if (modal.mainButtonPressed(mousePosition) == .handled) {
				selectedWindow = modal;
			}
		}
		return;
	}

	// reverse order of rendering, the last-rendered element is the first one that we should try to interact with
	var i: usize = openWindows.items.len;
	while (i > 0) {
		i -= 1;
		const window = openWindows.items[i];
		if (@reduce(.And, mousePosition >= window.pos) and @reduce(.And, mousePosition < window.pos + window.size)) {
			if (window.mainButtonPressed(mousePosition) == .handled) {
				_ = openWindows.orderedRemove(i);
				openWindows.appendAssumeCapacity(window);
				selectedWindow = window;
				return;
			}
		}
	}
	if (main.game.world != null and inventory.carried.getItem(0) == .null) {
		toggleGameMenu();
	}
}

pub fn mainButtonReleased(_: main.window.Key.Modifiers) void {
	if (main.game.isLoading() and modalWindow != &windowlist.loading.window) return;
	inventory.applyChanges(true);
	const oldWindow = selectedWindow;
	selectedWindow = null;
	for (openWindows.items) |window| {
		if (modalWindow) |modal| {
			if (window != modal) continue;
		}
		var mousePosition = main.window.getMousePosition()/@as(Vec2f, @splat(scale));
		mousePosition -= window.pos;
		if (@reduce(.And, mousePosition >= Vec2f{0, 0}) and @reduce(.And, mousePosition < window.size)) {
			selectedWindow = window;
		}
	}
	if (selectedWindow != oldWindow) { // Unselect the window if the mouse left it.
		selectedWindow = null;
	}
	if (oldWindow) |_oldWindow| {
		const mousePosition = main.window.getMousePosition()/@as(Vec2f, @splat(scale));
		_oldWindow.mainButtonReleased(mousePosition);
	}
}

pub fn secondaryButtonPressed(_: main.window.Key.Modifiers) void {
	inventory.update();
}

pub fn secondaryButtonReleased(_: main.window.Key.Modifiers) void {
	inventory.applyChanges(false);
}

pub fn updateWindowPositions() void {
	var wasChanged: bool = true;
	while (wasChanged) {
		wasChanged = false;
		for (windowList.items) |window| {
			const oldPos = window.pos;
			window.updateWindowPosition();
			const newPos = window.pos;
			if (vec.lengthSquare(oldPos - newPos) >= 1e-3) {
				wasChanged = true;
			}
		}
	}
}

pub fn updateAndRenderGui(currentFrame: *graphics.vulkan.Frame) void {
	const mousePos = main.window.getMousePosition()/@as(Vec2f, @splat(scale));
	hoveredAWindow = false;
	gui_command_queue.executeCommands();
	if (!main.window.grabbed) {
		if (selectedWindow) |selected| {
			selected.updateSelected(mousePos);
		}
		hoveredItemSlot = null;
		// reverse order of rendering, the last-rendered element is the first one that we should try to interact with
		var i: usize = openWindows.items.len;
		while (i != 0) {
			i -= 1;
			const window: *GuiWindow = openWindows.items[i];
			if (modalWindow) |modal| {
				if (window != modal) continue;
			}
			if (GuiComponent.contains(window.pos, window.size, mousePos)) {
				if (window.updateHovered(mousePos) == .handled) {
					hoveredAWindow = true;
					break;
				}
			}
		}
		inventory.update();
	}
	for (openWindows.items) |window| {
		window.update();
	}
	if (!hideGui) {
		if (!main.window.grabbed) {
			const oldColor = draw.setColor(0x80000000);
			defer draw.restoreColor(oldColor);
			currentFrame.guiCommands.bindPipeline(currentFrame, GuiWindow.borderPipeline, graphics.draw.getScissor());
			var uniforms: GuiWindow.BorderUniforms = undefined;
			uniforms.effectLength = .{main.window.getWindowSize()[0]/6, main.window.getWindowSize()[1]/6};
			draw.customShadedRect(currentFrame, uniforms, GuiWindow.borderPipeline, .{0, 0}, main.window.getWindowSize());
		}
		const oldScale = draw.setScale(scale);
		defer draw.restoreScale(oldScale);
		for (openWindows.items) |window| {
			if (modalWindow == window) {
				const modalOldColor = draw.setColor(0x80000000);
				defer draw.restoreColor(modalOldColor);
				draw.rect(currentFrame, .{0, 0}, main.window.getWindowSize());
			}
			window.render(currentFrame, mousePos);
		}
		if (!main.game.isLoading()) inventory.render(currentFrame, mousePos);
	}
	const oldScale = draw.setScale(scale);
	defer draw.restoreScale(oldScale);
	gamepad_cursor.render(currentFrame);
}

pub fn toggleGameMenu() void {
	main.window.setMouseGrabbed(!main.window.grabbed);
	if (!main.window.grabbed) {
		hideGui = false;
	} else { // Take of the currently held item stack and close some windows
		inventory.carried.depositOrDrop(&.{main.game.player.inventory});
		hoveredItemSlot = null;
		var i: usize = 0;
		while (i < openWindows.items.len) {
			const window = openWindows.items[i];
			if (window.closeIfMouseIsGrabbed) {
				_ = openWindows.swapRemove(i);
				window.onCloseFn();
			} else {
				i += 1;
			}
		}
		reorderWindows = false;
		selectedWindow = null;
	}
}

pub const inventory = struct { // MARK: inventory
	const ItemStack = main.items.ItemStack;
	const ClientInventory = main.items.Inventory.ClientInventory;
	pub var carried: ClientInventory = undefined;
	var carriedItemSlot: *ItemSlot = undefined;
	var leftClickSlots: ListManaged(*ItemSlot) = .init(main.globalAllocator);
	var rightClickSlots: ListManaged(*ItemSlot) = .init(main.globalAllocator);
	var recipeItem: main.items.Item = .null;
	var initialized: bool = false;
	const minCraftingCooldown: std.Io.Duration = .fromMilliseconds(20);
	const maxCraftingCooldown: std.Io.Duration = .fromMilliseconds(400);
	var nextCraftingAction: std.Io.Timestamp = undefined;
	var craftingCooldown: std.Io.Duration = undefined;
	var isCrafting: bool = false;

	pub fn init() void {
		carried = ClientInventory.init(main.globalAllocator, 1, .serverShared, .{.hand = main.game.player.id}, .{});
		carriedItemSlot = ItemSlot.init(.{0, 0}, carried, 0, .default, .normal);
		carriedItemSlot.renderFrame = false;
		initialized = true;
		isCrafting = false;
	}

	pub fn deinit() void {
		if (!initialized) return;
		initialized = false;
		recipeItem.deinit();
		recipeItem = .null;
		isCrafting = false;
		carried.deinit(main.globalAllocator);
		carriedItemSlot.deinit();
		leftClickSlots.clearAndFree();
		rightClickSlots.clearAndFree();
	}

	pub fn deleteItemSlotReferences(slot: *const ItemSlot) void {
		if (slot == hoveredItemSlot) {
			hoveredItemSlot = null;
		}
		var i: usize = 0;
		while (i < leftClickSlots.items.len) {
			if (leftClickSlots.items[i] == slot) {
				_ = leftClickSlots.swapRemove(i);
				continue;
			}
			i += 1;
		}
		i = 0;
		while (i < rightClickSlots.items.len) {
			if (rightClickSlots.items[i] == slot) {
				_ = rightClickSlots.swapRemove(i);
				continue;
			}
			i += 1;
		}
	}

	fn update() void {
		if (!initialized) return;
		const itemSlot = hoveredItemSlot orelse {
			isCrafting = false;
			return;
		};
		if (itemSlot.mode == .immutable) return;
		const mainGuiButton = main.keyboard.key("mainGuiButton");
		const secondaryGuiButton = main.keyboard.key("secondaryGuiButton");
		if ((itemSlot.inventory.type == .crafting or itemSlot.inventory.type == .workbenchResult) and itemSlot.mode == .takeOnly and mainGuiButton.pressed and (recipeItem != .null or itemSlot.pressed)) {
			const time = main.timestamp();
			if (!isCrafting) {
				isCrafting = true;
				craftingCooldown = maxCraftingCooldown;
				nextCraftingAction = time;
			}
			while (time.durationTo(nextCraftingAction).nanoseconds <= 0) {
				nextCraftingAction = nextCraftingAction.addDuration(craftingCooldown);
				craftingCooldown.nanoseconds -= @divTrunc((craftingCooldown.nanoseconds -% minCraftingCooldown.nanoseconds)*craftingCooldown.nanoseconds, std.time.ns_per_s);

				if (itemSlot.inventory.type == .crafting) {
					const item = itemSlot.inventory.getItem(itemSlot.itemSlot);
					if (recipeItem == .null and item != .null) recipeItem = item.clone();
					if (!std.meta.eql(item, recipeItem)) return;
					if (mainGuiButton.modsOnPress.shift) {
						main.game.player.inventory.craftFrom(&.{main.game.player.inventory}, itemSlot.inventory);
					} else {
						main.game.player.inventory.craftFrom(&.{carried}, itemSlot.inventory);
					}
				} else if (itemSlot.inventory.type == .workbenchResult) {
					if (mainGuiButton.modsOnPress.shift) {
						itemSlot.inventory.craftProceduralItem(&.{main.game.player.inventory});
					} else {
						itemSlot.inventory.craftProceduralItem(&.{carried});
					}
				}
			}
			return;
		}

		isCrafting = false;

		if (recipeItem != .null) return;
		if (itemSlot.mode != .normal) return;

		if (mainGuiButton.pressed and mainGuiButton.modsOnPress.shift) {
			if (itemSlot.inventory.super.id == main.game.player.inventory.super.id) blk: {
				var iterator = std.mem.reverseIterator(openWindows.items);
				while (iterator.next()) |window| {
					if (window.shiftClickableInventory) |inv| {
						itemSlot.inventory.depositToAny(itemSlot.itemSlot, &.{inv}, itemSlot.inventory.getAmount(itemSlot.itemSlot));
						break :blk;
					}
				}
				itemSlot.inventory.depositToBag(itemSlot.itemSlot, itemSlot.inventory.getAmount(itemSlot.itemSlot));
			} else {
				itemSlot.inventory.depositToAny(itemSlot.itemSlot, &.{main.game.player.inventory}, itemSlot.inventory.getAmount(itemSlot.itemSlot));
			}
			return;
		}

		if (carried.getAmount(0) == 0) return;
		if (mainGuiButton.pressed) {
			for (leftClickSlots.items) |deliveredSlot| {
				if (itemSlot == deliveredSlot) return;
			}
			const item = itemSlot.inventory.getItem(itemSlot.itemSlot);
			if (item == .null or (std.meta.eql(item, carried.getItem(0))) and itemSlot.inventory.getAmount(itemSlot.itemSlot) != item.stackSize()) {
				leftClickSlots.append(itemSlot);
			}
		} else if (secondaryGuiButton.pressed) {
			for (rightClickSlots.items) |deliveredSlot| {
				if (itemSlot == deliveredSlot) return;
			}
			itemSlot.inventory.deposit(itemSlot.itemSlot, carried, 0, 1);
			rightClickSlots.append(itemSlot);
		}
	}

	fn applyChanges(leftClick: bool) void {
		if (!initialized) return;
		if (main.game.world == null) return;
		if (leftClick) {
			recipeItem.deinit();
			recipeItem = .null;
			isCrafting = false;
			if (leftClickSlots.items.len != 0) {
				const targetInventories = main.stackAllocator.alloc(ClientInventory, leftClickSlots.items.len);
				defer main.stackAllocator.free(targetInventories);
				const targetSlots = main.stackAllocator.alloc(u32, leftClickSlots.items.len);
				defer main.stackAllocator.free(targetSlots);
				for (0..leftClickSlots.items.len) |i| {
					targetInventories[i] = leftClickSlots.items[i].inventory;
					targetSlots[i] = leftClickSlots.items[i].itemSlot;
				}
				carried.distribute(targetInventories, targetSlots);
				leftClickSlots.clearRetainingCapacity();
			} else if (hoveredItemSlot) |hovered| {
				if (hovered.inventory.type == .crafting or hovered.inventory.type == .workbenchResult) return;
				if (main.keyboard.key("mainGuiButton").modsOnPress.shift) {
					if (hovered.inventory.type == .creative) {
						const item = hovered.inventory.getItem(hovered.itemSlot);
						ClientInventory.fillAnyFromCreative(&.{main.game.player.inventory}, item, item.stackSize());
					}
					return;
				}
				if (!hovered.pressed) return;
				hovered.inventory.depositOrSwap(hovered.itemSlot, carried);
			} else if (!hoveredAWindow and selectedWindow == null) {
				carried.dropStack(0);
			}
		} else {
			if (rightClickSlots.items.len != 0) {
				rightClickSlots.clearRetainingCapacity();
			} else if (hoveredItemSlot) |hovered| {
				if (hovered.inventory.type == .crafting or hovered.inventory.type == .workbenchResult) return;
				if (hovered.inventory.type == .creative) {
					carried.deposit(0, hovered.inventory, hovered.itemSlot, 1);
				} else {
					hovered.inventory.takeHalf(hovered.itemSlot, carried);
				}
			} else if (!hoveredAWindow and selectedWindow == null) {
				carried.dropOne(0);
			}
		}
	}

	fn render(currentFrame: *graphics.vulkan.Frame, mousePos: Vec2f) void {
		if (!initialized) return;
		carriedItemSlot.pos = mousePos - Vec2f{12, 12};
		carriedItemSlot.render(currentFrame, .{0, 0});
		// Draw tooltip:
		const hovered = hoveredItemSlot orelse return;
		if (carried.getAmount(0) == 0) {
			if (hovered.inventory.getItem(hovered.itemSlot).getTooltip()) |tooltipContent| {
				tooltip.renderFromText(currentFrame, tooltipContent, mousePos);
			}
		}
	}
};
