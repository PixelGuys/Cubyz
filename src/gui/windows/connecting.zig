const std = @import("std");

const main = @import("main");
const ConnectionManager = main.network.ConnectionManager;
const settings = main.settings;
const Vec2f = main.vec.Vec2f;

const gui = @import("../gui.zig");
const GuiWindow = gui.GuiWindow;
const Button = @import("../components/Button.zig");
const Label = @import("../components/Label.zig");
const VerticalList = @import("../components/VerticalList.zig");

pub var window = GuiWindow{
	.contentSize = Vec2f{128, 64},
	.hasBackground = true,
	.closeable = false,
};

const padding: f32 = 8;
const width: f32 = 280;

const State = enum(u8) { connecting, connected, failed, cancelled };

var connectionManager: ?*ConnectionManager = null;
var ip: []const u8 = "";
var connectFuture: ?std.Io.Future(void) = null;
var handshakeZon: main.ZonElement = undefined;
var state: std.atomic.Value(State) = .init(.connecting);
var errorMessage: []const u8 = "";

fn connectFromNewThread() void {
	main.initThreadLocals();
	defer main.deinitThreadLocals();
	connect();
}

fn connect() void {
	handshakeZon = main.game.testWorld.init(ip, connectionManager.?) catch |err| {
		if (err == error.Canceled) {
			state.store(.cancelled, .release);
		} else {
			errorMessage = @errorName(err);
			state.store(.failed, .release);
		}
		return;
	};
	state.store(.connected, .release);
}

pub fn start(_ip: []const u8, manager: *ConnectionManager) void {
	ip = main.globalAllocator.dupe(u8, _ip);
	connectionManager = manager;
	state = .init(.connecting);
	gui.openModalWindowFromRef(&window);
	connectFuture = main.io.concurrent(connectFromNewThread, .{}) catch |err| blk: {
		errorMessage = @errorName(err);
		state.store(.failed, .release);
		break :blk null;
	};
}

pub fn cancel() void {
	if (connectionManager == null) return;
	if (connectFuture) |*future| {
		_ = future.cancel(main.io);
		connectFuture = null;
	}
	// The worker may have published the handshake just before cancellation.
	if (state.load(.acquire) == .connected) main.game.testWorld.abortHandshake();
	state.store(.cancelled, .release);
}

pub fn deinit() void {
	// The GUI may shut down before the queued modal has even opened.
	if (connectionManager) |manager| {
		cancel();
		manager.deinit();
		connectionManager = null;
	}
	main.globalAllocator.free(ip);
	ip = "";
}

pub fn onOpen() void {
	const list = VerticalList.init(.{padding, 16 + padding}, width, 16);
	list.add(Label.init(.{0, 0}, width, "Connecting...", .center));
	list.add(Button.initText(.{0, 0}, 100, "Cancel", .{.onAction = .init(cancel)}));
	list.finish(.center);
	window.rootComponent = list.toComponent();
	window.contentSize = window.rootComponent.?.pos() + window.rootComponent.?.size() + @as(Vec2f, @splat(padding));
	gui.updateWindowPositions();
}

pub fn onClose() void {
	deinit();
	if (window.rootComponent) |*comp| {
		comp.deinit();
		window.rootComponent = null;
	}
}

pub fn update() void {
	if (connectionManager == null) return;
	stateSwitch: switch (state.load(.acquire)) {
		.connecting => {},
		.connected => {
			if (connectFuture) |*future| {
				_ = future.await(main.io);
				connectFuture = null;
			}
			main.game.testWorld.finishHandshake(handshakeZon) catch |err| {
				errorMessage = @errorName(err);
				state.store(.failed, .release);
				continue :stateSwitch .failed;
			};
			connectionManager = null; // The world now owns it.
			main.globalAllocator.free(settings.lastUsedIPAddress);
			settings.lastUsedIPAddress = main.globalAllocator.dupe(u8, ip);
			settings.save();
			for (gui.openWindows.items) |openWindow| {
				gui.closeWindowFromRef(openWindow);
			}
			gui.beginWorld();
		},
		.failed => {
			if (connectFuture) |*future| {
				_ = future.await(main.io);
				connectFuture = null;
			}
			gui.closeWindowFromRef(&window);
			gui.windowlist.multiplayer_join.restoreConnection(connectionManager.?);
			connectionManager = null;
			main.gui.windowlist.notification.raiseNotification("Encountered error while opening world: {s}", .{errorMessage});
			errorMessage = "";
		},
		.cancelled => {
			gui.closeWindowFromRef(&window);
			gui.windowlist.multiplayer_join.restoreConnection(connectionManager.?);
			connectionManager = null;
		},
	}
}
