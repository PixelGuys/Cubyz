const std = @import("std");
const builtin = @import("builtin");

pub const gui = @import("gui/gui.zig");
pub const server = @import("server/server.zig");

pub const audio = @import("audio.zig");
pub const argparse = @import("argparse.zig");
pub const assets = @import("assets.zig");
pub const block_entity = @import("block_entity.zig");
pub const blocks = @import("blocks.zig");
pub const blueprint = @import("blueprint.zig");
const c = @import("c");
pub const callbacks = @import("callbacks/callbacks.zig");
pub const chunk = @import("chunk.zig");
pub const client = @import("client.zig");
pub const entity = @import("entity.zig");
pub const entity_model = @import("entity_model.zig");
pub const files = @import("files.zig");
pub const fmt = @import("fmt.zig");
pub const game = @import("game.zig");
pub const graphics = @import("graphics.zig");
pub const itemdrop = @import("itemdrop.zig");
pub const items = @import("items.zig");
pub const log = @import("log.zig");
pub const meta = @import("meta.zig");
pub const migrations = @import("migrations.zig");
pub const models = @import("models.zig");
pub const network = @import("network.zig");
pub const particles = @import("particles.zig");
pub const physics = @import("physics.zig");
pub const random = @import("random.zig");
pub const renderer = @import("renderer.zig");
pub const rotation = @import("rotation.zig");
pub const settings = @import("settings.zig");
pub const sync = @import("sync.zig");
pub const systems = @import("systems.zig");
const tag = @import("tag.zig");
pub const Tag = tag.Tag;
pub const utils = @import("utils.zig");
pub const vec = @import("vec.zig");
const zon = @import("zon.zig");
pub const ZonElement = zon.ZonElement;

const file_monitor = utils.file_monitor;

const Vec2f = vec.Vec2f;
const Vec3d = vec.Vec3d;

pub const window = @import("graphics/window.zig");

pub const heap = @import("utils/heap.zig");

pub const ListManaged = utils.list.ListManaged;
pub const List = utils.list.List;
pub const MultiArray = utils.list.MultiArray;

pub threadlocal var stackAllocator: heap.NeverFailingAllocator = if (builtin.is_test) heap.testingAllocator else undefined;
pub threadlocal var seed: u64 = undefined;
threadlocal var stackAllocatorBase: heap.StackAllocator = undefined;
pub const globalAllocator: heap.NeverFailingAllocator = if (builtin.is_test) heap.testingAllocator else heap.allocators.handledGpa.allocator();
pub const globalArena = heap.allocators.globalArenaAllocator.allocator();
pub const worldArena = heap.allocators.worldArenaAllocator.allocator();
pub var threadPool: *utils.ThreadPool = undefined;
var threadedIo: std.Io.Threaded = undefined;
pub var io: std.Io = if (builtin.is_test) std.testing.io else threadedIo.io();

pub fn initThreadLocals() void {
	seed = @bitCast(@as(i64, @truncate(timestamp().nanoseconds)));
	stackAllocatorBase = heap.StackAllocator.init(globalAllocator, 1 << 23);
	stackAllocator = stackAllocatorBase.allocator();
	heap.garbage_collection.addThread();
}

pub fn deinitThreadLocals() void {
	stackAllocatorBase.deinit();
	heap.garbage_collection.removeThread();
}

pub fn timestamp() std.Io.Timestamp {
	return std.Io.Clock.Timestamp.now(io, .awake).raw;
}

// overwrite the log function:
pub const std_options: std.Options = .{ // MARK: std_options
	.log_level = .debug,
	.logFn = log.logFn,
};

// MARK: Callbacks
fn escape(mods: window.Key.Modifiers) void {
	if (game.isLoading()) return gui.windowlist.loading.cancel();
	if (gui.isWindowOpen("connecting")) return gui.windowlist.connecting.cancel();
	if (gui.selectedTextInput != null) gui.setSelectedTextInput(null);
	inventory(mods);
}
fn inventory(_: window.Key.Modifiers) void {
	if (game.world == null) return;
	gui.openWindow("inventory");
	gui.openWindow("hotbar");
	gui.toggleGameMenu();
}
fn ungrabMouse(_: window.Key.Modifiers) void {
	if (window.grabbed) {
		gui.toggleGameMenu();
	}
}
fn openCreativeInventory(mods: window.Key.Modifiers) void {
	if (game.world == null) return;
	if (game.player.getGamemode() != .creative) return;
	ungrabMouse(mods);
	gui.openWindow("creative_inventory");
}
fn openChat(mods: window.Key.Modifiers) void {
	if (!gui.isWindowOpen("chat")) return;
	ungrabMouse(mods);
	gui.openWindow("chat");
	gui.windowlist.chat.input.select();
}
fn openCommand(mods: window.Key.Modifiers) void {
	if (!gui.isWindowOpen("chat")) return;
	openChat(mods);
	gui.windowlist.chat.input.clear();
	gui.windowlist.chat.input.inputCharacter('/');
}
fn takeBackgroundImageFn(_: window.Key.Modifiers) void {
	if (game.world == null) return;

	const oldHideGui = gui.hideGui;
	gui.hideGui = true;
	const oldShowItem = itemdrop.item_display_manager.showItem;
	itemdrop.item_display_manager.showItem = false;

	renderer.menu_background.takeBackgroundImage();

	gui.hideGui = oldHideGui;
	itemdrop.item_display_manager.showItem = oldShowItem;
}
fn toggleHideGui(_: window.Key.Modifiers) void {
	gui.hideGui = !gui.hideGui;
}
fn toggleHideDisplayItem(_: window.Key.Modifiers) void {
	itemdrop.item_display_manager.showItem = !itemdrop.item_display_manager.showItem;
}
fn toggleDebugOverlay(_: window.Key.Modifiers) void {
	gui.toggleWindow("debug");
}
fn togglePerformanceOverlay(_: window.Key.Modifiers) void {
	gui.toggleWindow("performance_graph");
}
fn toggleGPUPerformanceOverlay(_: window.Key.Modifiers) void {
	gui.toggleWindow("gpu_performance_measuring");
}
fn toggleNetworkDebugOverlay(_: window.Key.Modifiers) void {
	gui.toggleWindow("debug_network");
}
fn toggleAdvancedNetworkDebugOverlay(_: window.Key.Modifiers) void {
	gui.toggleWindow("debug_network_advanced");
}
fn toggleVulkanDebugOverlay(_: window.Key.Modifiers) void {
	gui.toggleWindow("debug_vulkan_info");
}
fn cycleHotbarSlot(i: comptime_int) *const fn (window.Key.Modifiers) void {
	return &struct {
		fn set(_: window.Key.Modifiers) void {
			game.player.selectedSlot = @intCast(@mod(@as(i33, game.player.selectedSlot) + i, 12));
		}
	}.set;
}
fn setHotbarSlot(i: comptime_int) *const fn (window.Key.Modifiers) void {
	return &struct {
		fn set(_: window.Key.Modifiers) void {
			if (gui.hoveredItemSlot) |hovered| {
				if (hovered.inventory.type == .crafting or hovered.inventory.type == .workbenchResult) return;
				hovered.inventory.swap(hovered.itemSlot, game.player.inventory, i - 1);
				return;
			}
			game.player.selectedSlot = i - 1;
		}
	}.set;
}

pub const keyboard = struct { // MARK: keyboard
	pub var keys = [_]window.Key{
		// Gameplay:
		.{.name = "forward", .key = c.GLFW_KEY_W, .gamepadAxis = .{.axis = c.GLFW_GAMEPAD_AXIS_LEFT_Y, .positive = false}},
		.{.name = "left", .key = c.GLFW_KEY_A, .gamepadAxis = .{.axis = c.GLFW_GAMEPAD_AXIS_LEFT_X, .positive = false}},
		.{.name = "backward", .key = c.GLFW_KEY_S, .gamepadAxis = .{.axis = c.GLFW_GAMEPAD_AXIS_LEFT_Y, .positive = true}},
		.{.name = "right", .key = c.GLFW_KEY_D, .gamepadAxis = .{.axis = c.GLFW_GAMEPAD_AXIS_LEFT_X, .positive = true}},
		.{.name = "sprint", .key = c.GLFW_KEY_LEFT_CONTROL, .gamepadButton = c.GLFW_GAMEPAD_BUTTON_LEFT_THUMB, .isToggling = .no},
		.{.name = "jump", .key = c.GLFW_KEY_SPACE, .gamepadButton = c.GLFW_GAMEPAD_BUTTON_A},
		.{.name = "crouch", .key = c.GLFW_KEY_LEFT_SHIFT, .gamepadButton = c.GLFW_GAMEPAD_BUTTON_RIGHT_THUMB},
		.{.name = "fly", .key = c.GLFW_KEY_F, .gamepadButton = c.GLFW_GAMEPAD_BUTTON_DPAD_DOWN, .pressAction = &game.flyToggle},
		.{.name = "ghost", .key = c.GLFW_KEY_G, .pressAction = &game.ghostToggle},
		.{.name = "hyperSpeed", .key = c.GLFW_KEY_H, .pressAction = &game.hyperSpeedToggle},
		.{.name = "fall", .key = c.GLFW_KEY_LEFT_SHIFT, .gamepadButton = c.GLFW_GAMEPAD_BUTTON_RIGHT_THUMB},
		.{.name = "placeBlock", .mouseButton = c.GLFW_MOUSE_BUTTON_RIGHT, .gamepadAxis = .{.axis = c.GLFW_GAMEPAD_AXIS_LEFT_TRIGGER}, .pressAction = &game.pressPlace, .releaseAction = &game.releasePlace, .notifyRequirement = .inGame},
		.{.name = "breakBlock", .mouseButton = c.GLFW_MOUSE_BUTTON_LEFT, .gamepadAxis = .{.axis = c.GLFW_GAMEPAD_AXIS_RIGHT_TRIGGER}, .pressAction = &game.pressBreak, .releaseAction = &game.releaseBreak, .notifyRequirement = .inGame},
		.{.name = "acquireSelectedBlock", .mouseButton = c.GLFW_MOUSE_BUTTON_MIDDLE, .gamepadButton = c.GLFW_GAMEPAD_BUTTON_DPAD_LEFT, .pressAction = &game.pressAcquireSelectedBlock, .notifyRequirement = .inGame},
		.{.name = "drop", .key = c.GLFW_KEY_Q, .repeatAction = &game.player.dropFromHand, .notifyRequirement = .inGame},

		.{.name = "takeBackgroundImage", .key = c.GLFW_KEY_PRINT_SCREEN, .pressAction = &takeBackgroundImageFn},
		.{.name = "fullscreen", .key = c.GLFW_KEY_F11, .pressAction = &window.toggleFullscreen},

		// Gui:
		.{.name = "escape", .key = c.GLFW_KEY_ESCAPE, .pressAction = &escape, .gamepadButton = c.GLFW_GAMEPAD_BUTTON_B},
		.{.name = "openInventory", .key = c.GLFW_KEY_E, .pressAction = &escape, .gamepadButton = c.GLFW_GAMEPAD_BUTTON_X},
		.{.name = "openCreativeInventory(aka cheat inventory)", .key = c.GLFW_KEY_C, .pressAction = &openCreativeInventory, .gamepadButton = c.GLFW_GAMEPAD_BUTTON_Y},
		.{.name = "openChat", .key = c.GLFW_KEY_T, .releaseAction = &openChat},
		.{.name = "openCommand", .key = c.GLFW_KEY_SLASH, .releaseAction = &openCommand},
		.{.name = "mainGuiButton", .mouseButton = c.GLFW_MOUSE_BUTTON_LEFT, .pressAction = &gui.mainButtonPressed, .releaseAction = &gui.mainButtonReleased, .gamepadButton = c.GLFW_GAMEPAD_BUTTON_A, .notifyRequirement = .inMenu},
		.{.name = "secondaryGuiButton", .mouseButton = c.GLFW_MOUSE_BUTTON_RIGHT, .pressAction = &gui.secondaryButtonPressed, .releaseAction = &gui.secondaryButtonReleased, .gamepadButton = c.GLFW_GAMEPAD_BUTTON_Y, .notifyRequirement = .inMenu},
		// gamepad gui.
		.{.name = "scrollUp", .gamepadAxis = .{.axis = c.GLFW_GAMEPAD_AXIS_RIGHT_Y, .positive = false}},
		.{.name = "scrollDown", .gamepadAxis = .{.axis = c.GLFW_GAMEPAD_AXIS_RIGHT_Y, .positive = true}},
		.{.name = "uiUp", .gamepadAxis = .{.axis = c.GLFW_GAMEPAD_AXIS_LEFT_Y, .positive = false}},
		.{.name = "uiLeft", .gamepadAxis = .{.axis = c.GLFW_GAMEPAD_AXIS_LEFT_X, .positive = false}},
		.{.name = "uiDown", .gamepadAxis = .{.axis = c.GLFW_GAMEPAD_AXIS_LEFT_Y, .positive = true}},
		.{.name = "uiRight", .gamepadAxis = .{.axis = c.GLFW_GAMEPAD_AXIS_LEFT_X, .positive = true}},
		// text:
		.{.name = "textCursorLeft", .key = c.GLFW_KEY_LEFT, .repeatAction = &gui.text_callbacks.left},
		.{.name = "textCursorRight", .key = c.GLFW_KEY_RIGHT, .repeatAction = &gui.text_callbacks.right},
		.{.name = "textCursorDown", .key = c.GLFW_KEY_DOWN, .repeatAction = &gui.text_callbacks.down},
		.{.name = "textCursorUp", .key = c.GLFW_KEY_UP, .repeatAction = &gui.text_callbacks.up},
		.{.name = "textGotoStart", .key = c.GLFW_KEY_HOME, .repeatAction = &gui.text_callbacks.gotoStart},
		.{.name = "textGotoEnd", .key = c.GLFW_KEY_END, .repeatAction = &gui.text_callbacks.gotoEnd},
		.{.name = "textDeleteLeft", .key = c.GLFW_KEY_BACKSPACE, .repeatAction = &gui.text_callbacks.deleteLeft},
		.{.name = "textDeleteRight", .key = c.GLFW_KEY_DELETE, .repeatAction = &gui.text_callbacks.deleteRight},
		.{.name = "textSelectAll", .key = c.GLFW_KEY_A, .repeatAction = &gui.text_callbacks.selectAll, .requiredModifiers = .{.control = true}},
		.{.name = "textCopy", .key = c.GLFW_KEY_C, .repeatAction = &gui.text_callbacks.copy, .requiredModifiers = .{.control = true}},
		.{.name = "textPaste", .key = c.GLFW_KEY_V, .repeatAction = &gui.text_callbacks.paste, .requiredModifiers = .{.control = true}},
		.{.name = "textCut", .key = c.GLFW_KEY_X, .repeatAction = &gui.text_callbacks.cut, .requiredModifiers = .{.control = true}},
		.{.name = "textNewline", .key = c.GLFW_KEY_ENTER, .repeatAction = &gui.text_callbacks.newline},

		// Hotbar shortcuts:
		.{.name = "Hotbar 1", .key = c.GLFW_KEY_1, .pressAction = setHotbarSlot(1)},
		.{.name = "Hotbar 2", .key = c.GLFW_KEY_2, .pressAction = setHotbarSlot(2)},
		.{.name = "Hotbar 3", .key = c.GLFW_KEY_3, .pressAction = setHotbarSlot(3)},
		.{.name = "Hotbar 4", .key = c.GLFW_KEY_4, .pressAction = setHotbarSlot(4)},
		.{.name = "Hotbar 5", .key = c.GLFW_KEY_5, .pressAction = setHotbarSlot(5)},
		.{.name = "Hotbar 6", .key = c.GLFW_KEY_6, .pressAction = setHotbarSlot(6)},
		.{.name = "Hotbar 7", .key = c.GLFW_KEY_7, .pressAction = setHotbarSlot(7)},
		.{.name = "Hotbar 8", .key = c.GLFW_KEY_8, .pressAction = setHotbarSlot(8)},
		.{.name = "Hotbar 9", .key = c.GLFW_KEY_9, .pressAction = setHotbarSlot(9)},
		.{.name = "Hotbar 10", .key = c.GLFW_KEY_0, .pressAction = setHotbarSlot(10)},
		.{.name = "Hotbar 11", .key = c.GLFW_KEY_MINUS, .pressAction = setHotbarSlot(11)},
		.{.name = "Hotbar 12", .key = c.GLFW_KEY_EQUAL, .pressAction = setHotbarSlot(12)},
		.{.name = "Hotbar left", .gamepadButton = c.GLFW_GAMEPAD_BUTTON_LEFT_BUMPER, .pressAction = cycleHotbarSlot(-1)},
		.{.name = "Hotbar right", .gamepadButton = c.GLFW_GAMEPAD_BUTTON_RIGHT_BUMPER, .pressAction = cycleHotbarSlot(1)},
		.{.name = "cameraLeft", .gamepadAxis = .{.axis = c.GLFW_GAMEPAD_AXIS_RIGHT_X, .positive = false}},
		.{.name = "cameraRight", .gamepadAxis = .{.axis = c.GLFW_GAMEPAD_AXIS_RIGHT_X, .positive = true}},
		.{.name = "cameraUp", .gamepadAxis = .{.axis = c.GLFW_GAMEPAD_AXIS_RIGHT_Y, .positive = false}},
		.{.name = "cameraDown", .gamepadAxis = .{.axis = c.GLFW_GAMEPAD_AXIS_RIGHT_Y, .positive = true}},
		// debug:
		.{.name = "hideMenu", .key = c.GLFW_KEY_F1, .pressAction = &toggleHideGui},
		.{.name = "hideDisplayItem", .key = c.GLFW_KEY_F2, .pressAction = &toggleHideDisplayItem},
		.{.name = "debugOverlay", .key = c.GLFW_KEY_F3, .pressAction = &toggleDebugOverlay},
		.{.name = "performanceOverlay", .key = c.GLFW_KEY_F4, .pressAction = &togglePerformanceOverlay},
		.{.name = "gpuPerformanceOverlay", .key = c.GLFW_KEY_F5, .pressAction = &toggleGPUPerformanceOverlay},
		.{.name = "networkDebugOverlay", .key = c.GLFW_KEY_F6, .pressAction = &toggleNetworkDebugOverlay},
		.{.name = "advancedNetworkDebugOverlay", .key = c.GLFW_KEY_F7, .pressAction = &toggleAdvancedNetworkDebugOverlay},
		.{.name = "vulkanDebugOverlay", .key = c.GLFW_KEY_F8, .pressAction = &toggleVulkanDebugOverlay},
	};

	fn findKey(name: []const u8) ?*window.Key { // TODO: Maybe I should use a hashmap here?
		for (&keys) |*_key| {
			if (std.mem.eql(u8, name, _key.name)) {
				return _key;
			}
		}
		return null;
	}
	pub fn key(name: []const u8) *const window.Key {
		return findKey(name) orelse {
			std.log.err("Couldn't find keyboard key with name {s}", .{name});
			return &.{.name = ""};
		};
	}
	pub fn setIsToggling(name: []const u8, value: bool) void {
		if (findKey(name)) |theKey| {
			if (theKey.isToggling == .never) {
				std.log.err("Tried setting toggling on non-toggling key with name {s}", .{name});
				return;
			}
			theKey.isToggling = if (value) .yes else .no;
			if (!value) {
				theKey.pressed = false;
			}
		} else {
			std.log.err("Couldn't find keyboard key to toggle with name {s}", .{name});
		}
	}
};

/// Records gpu time per frame.
pub var lastFrameTime = std.atomic.Value(f64).init(0);
/// Measures time between different frames' beginnings.
pub var lastDeltaTime = std.atomic.Value(f64).init(0);

var shouldExitToMenu = std.atomic.Value(bool).init(false);

pub fn exitToMenu() void {
	shouldExitToMenu.store(true, .monotonic);
}

pub fn main(args: std.process.Init.Minimal) void { // MARK: main()
	defer _ = utils.leak.checkForLeaks();
	defer heap.allocators.deinit();
	defer heap.garbage_collection.assertAllThreadsStopped();
	initThreadLocals();
	defer deinitThreadLocals();
	threadedIo = .init(globalAllocator.allocator, .{});
	defer threadedIo.deinit();

	log.init();
	defer log.deinit();

	argCheck: {
		var argIterator = args.args.iterateAllocator(stackAllocator.allocator) catch |err| {
			std.log.err("Failed to read command line arguments: {s}", .{@errorName(err)});
			break :argCheck;
		};
		defer argIterator.deinit();
		_ = argIterator.skip();
		if (argIterator.next() != null) {
			std.log.info(
				\\Cubyz does not accept any command line arguments.
				\\All launch-time configuration is done through the "launchConfig.zon" file in the game's working directory. See that file for the available options.
			, .{});
			std.process.exit(0);
		}
	}

	std.log.info("Starting game with version {s}", .{settings.version.version});

	if (builtin.target.os.tag == .windows) {
		std.log.warn("Cubyz detected it's running on Windows. For optimal performance and reduced power usage please install Linux.", .{});
	}

	settings.environment.init(args.environ);
	settings.launch_config.init();

	const headless = settings.launch_config.headlessServer;

	if (!headless) gui.initWindowList();
	defer if (!headless) gui.deinitWindowList();

	{
		const homePath = args.environ.getAlloc(stackAllocator.allocator, if (builtin.target.os.tag == .windows) "USERPROFILE" else "HOME") catch |err| {
			std.log.err("Failed to get environment variable for home path: {s}", .{@errorName(err)});
			@panic("Failed to get environment variable for home path");
		};
		defer stackAllocator.free(homePath);
		files.init(homePath);
	}
	defer files.deinit();

	settings.init();
	defer settings.deinit();

	threadPool = utils.ThreadPool.init(globalAllocator, @max(1, settings.launch_config.threadPoolThreads orelse (std.Thread.getCpuCount() catch 4) -| 1));
	defer threadPool.deinit();

	file_monitor.init();
	defer file_monitor.deinit();

	if (!headless) window.init();
	defer if (!headless) window.deinit();

	if (!headless) graphics.init();
	defer if (!headless) graphics.deinit();

	if (!headless) audio.init() catch std.log.err("Failed to initialize audio. Continuing the game without sounds.", .{});
	defer if (!headless) audio.deinit();

	utils.initDynamicIntArrayStorage();
	defer utils.deinitDynamicIntArrayStorage();

	rotation.init();
	defer rotation.deinit();

	callbacks.init();

	block_entity.init();
	defer block_entity.deinit();

	models.init();
	defer models.deinit();

	items.globalInit(headless);
	defer items.globalDeinit(headless);

	if (!headless) sync.client.init();
	defer if (!headless) sync.client.deinit();

	if (!headless) itemdrop.item_drop_renderer.init();
	defer if (!headless) itemdrop.item_drop_renderer.deinit();

	assets.init();

	if (!headless) blocks.meshes.init();
	defer if (!headless) blocks.meshes.deinit();

	if (!headless) renderer.init();
	defer if (!headless) renderer.deinit();

	network.init() catch @panic("Failed to initialize network");
	defer network.deinit();

	if (!headless) systems.client.init();
	defer if (!headless) systems.client.deinit();

	if (!headless) entity.client.init();
	defer if (!headless) entity.client.deinit();

	if (!headless) gui.init();
	defer if (!headless) gui.deinit();

	if (!headless) particles.particle_manager.init();
	defer if (!headless) particles.particle_manager.deinit();

	server.terrain.globalInit();

	if (headless) {
		server.startFromExistingThread(settings.launch_config.autoEnterWorld, null, .multiplayer);
		heap.garbage_collection.waitForFreeCompletion();
	} else {
		clientMain();
	}
}

pub fn clientMain() void { // MARK: clientMain()
	window.startEvents();
	if (c.glfwWindowShouldClose(window.window) != 0) return;
	if (settings.playerName.len == 0) {
		gui.openWindow("change_name");
	} else if (settings.launch_config.autoEnterWorld.len == 0) {
		gui.openWindow("main");
	} else {
		gui.windowlist.save_selection.mode = .singleplayer;
		gui.windowlist.save_selection.openWorld(settings.launch_config.autoEnterWorld) catch |err| {
			std.log.err("Failed to open world: {s}", .{@errorName(err)});
			gui.openWindow("main");
		};
	}

	var lastBeginRendering = timestamp();

	audio.setMusic("cubyz:totaldemented/cubyz_remastered");

	var leavingWorld = false;
	while (true) {
		heap.garbage_collection.syncPoint();
		const endRendering = timestamp();
		const frameTime = @as(f64, @floatFromInt(endRendering.nanoseconds -% lastBeginRendering.nanoseconds))/1.0e9;
		lastFrameTime.store(frameTime, .monotonic);

		if (settings.fpsCap) |fpsCap| {
			const minFrameTime = @divFloor(1000*1000*1000, fpsCap);
			const sleep = @min(minFrameTime, @max(0, minFrameTime - (endRendering.nanoseconds -% lastBeginRendering.nanoseconds)));
			if (builtin.target.os.tag == .windows and minFrameTime < 20_000_000) { // Windows can oversleep a lot, so we waste power instead
				const targetTime = timestamp().addDuration(.fromNanoseconds(sleep));
				while (timestamp().durationTo(targetTime).nanoseconds > 0) {}
			} else {
				io.sleep(.fromNanoseconds(sleep), .awake) catch {};
			}
		}
		const begin = timestamp();
		const deltaTime = @as(f64, @floatFromInt(begin.nanoseconds -% lastBeginRendering.nanoseconds))/1.0e9;
		lastDeltaTime.store(deltaTime, .monotonic);
		lastBeginRendering = begin;

		window.handleEvents(deltaTime);
		const quitting = c.glfwWindowShouldClose(window.window) != 0;
		// A cancelled handshake can have reached the server's final reply.
		if (game.world == null) shouldExitToMenu.store(false, .monotonic);
		if (quitting and gui.windowlist.connecting.isPending()) gui.windowlist.connecting.cancel();
		gui.windowlist.connecting.poll();
		if (quitting and game.world == null and !gui.windowlist.connecting.isPending()) break;

		if ((quitting or shouldExitToMenu.load(.monotonic)) and game.world != null and !leavingWorld) {
			std.log.info("Closing world", .{});
			leavingWorld = true;
			window.setMouseGrabbed(false);
			gui.closeAll();
			game.world.?.loading = true;
			gui.windowlist.loading.show(.saving);
			server.requestStop();
		}
		if (leavingWorld) {
			if (server.isStopped()) {
				game.world.?.deinit();
				game.world = null;
				leavingWorld = false;
				// Closing the connection can request the same transition.
				shouldExitToMenu.store(false, .monotonic);
				if (quitting) break;
				gui.openWindow("main");
				audio.setMusic("cubyz:totaldemented/cubyz_remastered");
			}
		} else {
			file_monitor.handleEvents();
			if (game.world != null) game.update(deltaTime);
		}

		// A resize callback can change the drawable size while polling events.
		// Acquire after processing it, and keep updating even when no frame is available.
		const isHidden = window.width == 0 or window.height == 0 or c.glfwGetWindowAttrib(window.window, c.GLFW_ICONIFIED) == c.GLFW_TRUE;
		const pendingFrame = if (isHidden) null else graphics.vulkan.beginRender();
		if (pendingFrame) |currentFrame| {
			if (leavingWorld or gui.windowlist.connecting.isOpeningWorld()) {
				gui.GuiWindow.drawBackground(currentFrame, window.getWindowSize());
			} else if (game.world) |world| {
				const eye = game.player.getEyePosBlocking();
				if (world.loading) {
					gui.windowlist.loading.progress = renderer.prepareSpawn(world, eye);
					if (gui.windowlist.loading.progress == 1) {
						world.loading = false;
						gui.openHud();
						window.setMouseGrabbed(true);
						std.log.info("Spawn terrain and lighting ready", .{});
					}
				}
				if (world.loading) {
					gui.GuiWindow.drawBackground(currentFrame, window.getWindowSize());
				} else {
					renderer.updateFov(settings.fov);
					renderer.render(currentFrame, eye, deltaTime);
				}
			} else {
				renderer.updateFov(70.0);
				renderer.menu_background.render(currentFrame, deltaTime);
			}
			// Render the GUI
			gui.windowlist.gpu_performance_measuring.startQuery(.gui, currentFrame.guiCommands);
			gui.updateAndRenderGui(currentFrame);
			gui.windowlist.gpu_performance_measuring.stopQuery(currentFrame.guiCommands);

			graphics.vulkan.endRender();
		} else {
			io.sleep(.fromMilliseconds(16), .awake) catch {};
		}
	}

	graphics.vulkan.waitForDeviceToFinish();
}

/// std.testing.refAllDeclsRecursive, but ignores C imports (by name)
pub fn refAllDeclsRecursiveExceptCImports(comptime T: type) void {
	if (!builtin.is_test) return;
	inline for (comptime std.meta.declarations(T)) |decl| blk: {
		if (comptime std.mem.eql(u8, decl, "c")) continue;
		if (comptime std.mem.eql(u8, decl, "hbft")) break :blk;
		if (comptime std.mem.eql(u8, decl, "stb_image")) break :blk;
		// TODO: Remove this after Zig removes Managed hashmap PixelGuys/Cubyz#308
		if (comptime std.mem.eql(u8, decl, "Managed")) continue;
		if (@TypeOf(@field(T, decl)) == type) {
			switch (@typeInfo(@field(T, decl))) {
				.@"struct", .@"enum", .@"union", .@"opaque" => refAllDeclsRecursiveExceptCImports(@field(T, decl)),
				else => {},
			}
		}
		_ = &@field(T, decl);
	}
}

test "abc" {
	@setEvalBranchQuota(1000000);
	refAllDeclsRecursiveExceptCImports(@This());
	_ = @import("zon.zig");
}

test "allocators are usable in tests" {
	const allocation1 = stackAllocator.create(u64);
	stackAllocator.destroy(allocation1);

	const allocation2 = globalAllocator.create(u64);
	globalAllocator.destroy(allocation2);
}
