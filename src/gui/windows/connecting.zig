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

const State = enum(u8) { startingServer, connecting, connected, failed, cancelled };

var connectionManager: ?*ConnectionManager = null;
var source: enum { multiplayer, local, restart } = .multiplayer;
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
	const result = switch (source) {
		.restart => main.game.testWorld.waitForHandshake(),
		.local, .multiplayer => main.game.testWorld.init(ip, connectionManager.?),
	};
	handshakeZon = result catch |err| {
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

pub fn isPending() bool {
	return connectionManager != null;
}

pub fn isOpeningWorld() bool {
	return source != .multiplayer and isPending();
}

pub fn startLocal(manager: *ConnectionManager) void {
	source = .local;
	connectionManager = manager;
	state = .init(.startingServer);
	for (gui.openWindows.items) |openWindow| gui.closeWindowFromRef(openWindow);
	gui.windowlist.loading.show(.opening);
}

pub fn restart(manager: *ConnectionManager) void {
	source = .restart;
	connectionManager = manager;
	gui.windowlist.loading.show(.opening);
	startHandshake("");
}

pub fn start(_ip: []const u8, manager: *ConnectionManager) void {
	source = .multiplayer;
	connectionManager = manager;
	gui.openModalWindowFromRef(&window);
	startHandshake(_ip);
}

fn startHandshake(address: []const u8) void {
	ip = main.globalAllocator.dupe(u8, address);
	state = .init(.connecting);
	connectFuture = main.io.concurrent(connectFromNewThread, .{}) catch |err| blk: {
		if (source == .restart) main.game.testWorld.conn.deinit();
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
	if (source != .multiplayer) main.server.requestStop();
}

pub fn deinit() void {
	// The GUI may shut down before the queued modal has even opened.
	if (connectionManager) |manager| {
		cancel();
		if (source != .multiplayer) main.server.stop(.stopAndWait);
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

/// Run before acquiring a frame, including when the window is minimized.
pub fn poll() void {
	if (connectionManager == null) return;
	stateSwitch: switch (state.load(.acquire)) {
		.startingServer => {
			const ready = main.server.pollStartup() catch |err| {
				errorMessage = @errorName(err);
				state.store(.failed, .release);
				continue :stateSwitch .failed;
			};
			if (!ready) return;
			const address = main.stackAllocator.print("127.0.0.1:{}", .{main.server.connectionManager.localPort});
			defer main.stackAllocator.free(address);
			startHandshake(address);
		},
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
			if (source == .multiplayer) {
				main.globalAllocator.free(settings.lastUsedIPAddress);
				settings.lastUsedIPAddress = main.globalAllocator.dupe(u8, ip);
				settings.save();
			}
			main.globalAllocator.free(ip);
			ip = "";
			for (gui.openWindows.items) |openWindow| gui.closeWindowFromRef(openWindow);
			// A queued dialog may not have reached its first frame yet.
			gui.closeWindowFromRef(if (source == .multiplayer) &window else &gui.windowlist.loading.window);
			gui.beginWorld();
		},
		.failed, .cancelled => |result| {
			if (connectFuture) |*future| {
				_ = future.await(main.io);
				connectFuture = null;
			}
			if (source != .multiplayer) {
				main.server.requestStop();
				if (!main.server.isStopped()) return;
				main.server.stop(.stopAndWait);
				connectionManager.?.deinit();
				gui.closeWindowFromRef(&gui.windowlist.loading.window);
				gui.openWindow("main");
				if (source == .restart) main.audio.setMusic("cubyz:totaldemented/cubyz_remastered");
			} else {
				gui.closeWindowFromRef(&window);
				gui.windowlist.multiplayer_join.restoreConnection(connectionManager.?);
			}
			connectionManager = null;
			main.globalAllocator.free(ip);
			ip = "";
			if (result == .failed) {
				std.log.err("Failed to open world: {s}", .{errorMessage});
				gui.windowlist.notification.raiseNotification("Encountered error while opening world: {s}", .{errorMessage});
				errorMessage = "";
			} else std.log.info("Loading cancelled", .{});
		},
	}
}
