const std = @import("std");
const builtin = @import("builtin");

const main = @import("main");
const ZonElement = main.ZonElement;
const Window = @import("graphics/Window.zig");

pub const version = @import("utils/version.zig");

pub const defaultPort: u16 = 47649;
pub const connectionTimeout = 60_000_000;

pub const entityLookback: i16 = 100;

pub const highestSupportedLod: u3 = 5;

pub var lastVersionString: []const u8 = "";

pub var simulationDistance: u16 = 4;

pub var anisotropicFiltering: u8 = 4.0;

pub var fpsCap: ?u32 = null;

pub var fov: f32 = 70;

pub var mouseSensitivity: f32 = 1;
pub var controllerSensitivity: f32 = 1;

pub var invertMouseY: bool = false;

pub var renderDistance: u16 = 12;

pub var highestLod: u3 = highestSupportedLod;

pub var resolutionScale: f32 = 1;

pub var bloom: bool = true;

pub var vsync: bool = true;

pub var playerName: []const u8 = "";

pub var showPlayerIndexWithName: bool = false;

pub var streamerMode: bool = false;

pub var lastUsedIPAddress: []const u8 = "";

pub var storedAccount: main.network.authentication.PasswordEncodedAccountCode = .empty;

pub var guiScale: ?f32 = null;

pub var musicVolume: f32 = 1;

pub var leavesQuality: u16 = 2;

pub var @"lod0.5Distance": f32 = 200;

pub var blockContrast: f32 = 0;

pub var nightBrightness: f32 = 0.5;

pub var storageTime: std.Io.Duration = .fromSeconds(5);

pub var updateRepeatSpeed: std.Io.Duration = .fromMilliseconds(200);

pub var updateRepeatDelay: std.Io.Duration = .fromMilliseconds(500);

pub var controllerAxisDeadzone: f32 = 0.2;

pub var bobbing: bool = true;

const settingsFile = if (builtin.mode == .debug) "debug_settings.zig.zon" else "settings.zig.zon";

pub fn init() void {
	const zon: ZonElement = main.files.cubyzDir().readToZon(main.stackAllocator, settingsFile) catch |err| blk: {
		if (err != error.FileNotFound) {
			std.log.err("Could not read settings file: {s}", .{@errorName(err)});
		}
		break :blk .null;
	};
	defer zon.deinit(main.stackAllocator);

	inline for (@typeInfo(@This()).@"struct".decl_names) |decl| runtimeContinueInsideOfComptimeBlock: {
		const is_const = @typeInfo(@TypeOf(&@field(@This(), decl))).pointer.attrs.@"const"; // Sadly there is no direct way to check if a declaration is const.
		if (!is_const) {
			comptime var DeclType = @TypeOf(@field(@This(), decl));
			if (@typeInfo(DeclType) == .optional) {
				DeclType = @typeInfo(DeclType).optional.child;
			}
			if (@typeInfo(DeclType) == .@"struct") {
				if (DeclType == std.Io.Duration) {
					const defaultMilli = @as(f64, @floatFromInt(@field(@This(), decl).toNanoseconds()))/1.0e6;
					@field(@This(), decl) = .fromNanoseconds(@trunc((zon.get(f64, decl) orelse defaultMilli)*1.0e6));
					continue;
				}
				@field(@This(), decl) = DeclType.fromZon(main.globalAllocator, zon.getChild(decl)) catch |err| {
					std.log.err("Got error while loading setting {s}: {s}", .{decl, @errorName(err)});
					break :runtimeContinueInsideOfComptimeBlock;
				};
				continue;
			}
			@field(@This(), decl) = zon.get(DeclType, decl) orelse @field(@This(), decl);
			if (@typeInfo(DeclType) == .pointer) {
				if (@typeInfo(DeclType).pointer.size == .slice) {
					@field(@This(), decl) = main.globalAllocator.dupe(@typeInfo(DeclType).pointer.child, @field(@This(), decl));
				} else {
					@compileError("Not implemented yet.");
				}
			}
		}
	}

	if (resolutionScale != 1 and resolutionScale != 0.5 and resolutionScale != 0.25) resolutionScale = 1;

	// keyboard settings:
	const keyboard = zon.getChild("keyboard");
	for (&main.keyboard.keys) |*key| {
		const keyZon = keyboard.getChild(key.name);
		key.key = keyZon.get(c_int, "key") orelse key.key;
		key.mouseButton = keyZon.get(c_int, "mouseButton") orelse key.mouseButton;
		key.scancode = keyZon.get(c_int, "scancode") orelse key.scancode;
		if (key.isToggling != .never) {
			key.isToggling = std.meta.stringToEnum(Window.Key.IsToggling, keyZon.get([]const u8, "isToggling") orelse "") orelse key.isToggling;
		}
	}
}

pub fn deinit() void {
	save();
	inline for (@typeInfo(@This()).@"struct".decl_names) |decl| {
		const is_const = @typeInfo(@TypeOf(&@field(@This(), decl))).pointer.attrs.@"const"; // Sadly there is no direct way to check if a declaration is const.
		if (!is_const) {
			const DeclType = @TypeOf(@field(@This(), decl));
			if (@typeInfo(DeclType) == .@"struct") {
				if (DeclType == std.Io.Duration) continue;
				@field(@This(), decl).deinit(main.globalAllocator);
				continue;
			}
			if (@typeInfo(DeclType) == .pointer) {
				if (@typeInfo(DeclType).pointer.size == .slice) {
					main.globalAllocator.free(@field(@This(), decl));
				} else {
					@compileError("Not implemented yet.");
				}
			}
		}
	}
}

pub fn save() void {
	var zonObject = ZonElement.initObject(main.stackAllocator);
	defer zonObject.deinit(main.stackAllocator);

	inline for (@typeInfo(@This()).@"struct".decl_names) |decl| {
		if (comptime std.mem.eql(u8, decl, "lastVersionString")) {
			zonObject.put(decl, version.version);
			continue;
		}
		const is_const = @typeInfo(@TypeOf(&@field(@This(), decl))).pointer.attrs.@"const"; // Sadly there is no direct way to check if a declaration is const.
		if (!is_const) {
			const DeclType = @TypeOf(@field(@This(), decl));
			if (@typeInfo(DeclType) == .@"struct") {
				if (DeclType == std.Io.Duration) {
					zonObject.put(decl, @as(f64, @floatFromInt(@field(@This(), decl).toNanoseconds()))/1.0e6);
					continue;
				}
				zonObject.put(decl, @field(@This(), decl).toZon(main.stackAllocator));
				continue;
			}
			if (DeclType == []const u8) {
				zonObject.putOwnedString(decl, @field(@This(), decl));
			} else {
				zonObject.put(decl, @field(@This(), decl));
			}
		}
	}

	// keyboard settings:
	const keyboard = ZonElement.initObject(main.stackAllocator);
	for (&main.keyboard.keys) |key| {
		const keyZon = ZonElement.initObject(main.stackAllocator);
		keyZon.put("key", key.key);
		keyZon.put("mouseButton", key.mouseButton);
		keyZon.put("scancode", key.scancode);
		if (key.isToggling != .never) {
			keyZon.put("isToggling", @tagName(key.isToggling));
		}
		keyboard.put(key.name, keyZon);
	}
	zonObject.put("keyboard", keyboard);

	// Merge with the old settings file to preserve unknown settings.
	var oldZonObject: ZonElement = main.files.cubyzDir().readToZon(main.stackAllocator, settingsFile) catch |err| blk: {
		if (err != error.FileNotFound) {
			std.log.err("Could not read settings file: {s}", .{@errorName(err)});
		}
		break :blk .null;
	};
	defer oldZonObject.deinit(main.stackAllocator);

	if (oldZonObject == .object) {
		zonObject.join(.preferLeft, oldZonObject);
	}

	main.files.cubyzDir().writeZon(settingsFile, zonObject) catch |err| {
		std.log.err("Couldn't write settings to file: {s}", .{@errorName(err)});
	};
}

pub const launch_config = struct {
	pub var cubyzDir: []const u8 = "";
	pub var autoEnterWorld: []const u8 = "";
	pub var headlessServer: bool = false;
	pub var preferredAuthenticationAlgorithm: main.network.authentication.KeyTypeEnum = .ed25519;
	pub var threadPoolThreads: ?u64 = null;
	pub var gpuOverride: []const u8 = "";

	pub var vulkanTestingMode: bool = false;
	var legacyOpenGLMode: bool = false;

	pub fn init() void {
		const zon: ZonElement = main.files.cwd().readToZon(main.stackAllocator, "launchConfig.zon") catch |err| blk: {
			std.log.err("Could not read launchConfig.zon: {s}", .{@errorName(err)});
			break :blk .null;
		};
		defer zon.deinit(main.stackAllocator);

		cubyzDir = main.globalArena.dupe(u8, zon.get([]const u8, "cubyzDir") orelse cubyzDir);
		headlessServer = zon.get(bool, "headlessServer") orelse headlessServer;
		autoEnterWorld = main.globalArena.dupe(u8, zon.get([]const u8, "autoEnterWorld") orelse autoEnterWorld);
		preferredAuthenticationAlgorithm = zon.get(main.network.authentication.KeyTypeEnum, "preferredAuthenticationAlgorithm") orelse preferredAuthenticationAlgorithm;
		threadPoolThreads = zon.get(u64, "threadPoolThreads");
		gpuOverride = main.globalArena.dupe(u8, zon.get([]const u8, "gpuOverride") orelse gpuOverride);
		legacyOpenGLMode = zon.get(bool, "legacyOpenGLMode") orelse false;
		vulkanTestingMode = !legacyOpenGLMode;
	}
};

pub const environment = struct {
	pub var SDL_GAMECONTROLLERCONFIG: ?[]const u8 = null;

	pub var env: std.process.Environ = undefined;

	pub fn init(_env: std.process.Environ) void {
		env = _env;
		SDL_GAMECONTROLLERCONFIG = env.getAlloc(main.globalArena.allocator, "SDL_GAMECONTROLLERCONFIG") catch null;
	}
};
