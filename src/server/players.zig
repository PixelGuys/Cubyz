const builtin = @import("builtin");
const std = @import("std");

const main = @import("main");
const ZonElement = main.ZonElement;
const sync = main.sync;

const PlayerRecord = struct { playerIndex: usize, blocked: bool };

var playerDatabase: std.StringHashMapUnmanaged(PlayerRecord) = undefined;
var localPlayerIndex: usize = undefined;
var nextPlayerIndex: std.atomic.Value(usize) = undefined;
var worldPath: []const u8 = undefined;

var mutex: main.utils.Mutex = .{};

fn init(path: []const u8, loadedLocalPlayerIndex: usize) void {
	sync.threadContext.assertCorrectContext(.server);
	worldPath = main.worldArena.dupe(u8, path);
	localPlayerIndex = loadedLocalPlayerIndex;
	playerDatabase = .{};
	nextPlayerIndex = .init(0);
}

pub fn readPlayerRecord(dir: main.files.Dir, path: []const u8) !ZonElement {
	const zon = try dir.readToZonChecked(main.stackAllocator, path);
	errdefer zon.deinit(main.stackAllocator);
	if (zon != .object) return error.InvalidPlayerRecord;
	// Legacy saves may omit inventories. Pre-authorized players may only have a key.
	for ([_][]const u8{"name", "publicKey", "hand", "playerInventory"}) |field| {
		if (zon.getChildOrNull(field)) |value| {
			if (value.as([]const u8) == null) return error.InvalidPlayerRecord;
		}
	}
	if (zon.getChildOrNull("blocked")) |value| {
		if (value.as(bool) == null) return error.InvalidPlayerRecord;
	}
	if (zon.getChildOrNull("entity")) |entity| {
		if (entity != .object) return error.InvalidPlayerRecord;
		if (entity.getChildOrNull("components")) |components| {
			if (components.as([]const u8) == null) return error.InvalidPlayerRecord;
		}
	}
	return zon;
}

fn playerFileStem(name: []const u8) ?[]const u8 {
	if (name.len <= ".zon".len or !std.mem.endsWith(u8, name, ".zon")) return null;
	return name[0 .. name.len - ".zon".len];
}

pub fn loadPlayerLoginInfo(dir: main.files.Dir, path: []const u8, loadedLocalPlayerIndex: usize) !void {
	init(path, loadedLocalPlayerIndex);

	var playerDir = try dir.openIterableDir("players");
	defer playerDir.close();
	var iterator = playerDir.iterate();
	while (try iterator.next(main.io)) |file| {
		if (file.kind == .file) {
			const fileNameBase = playerFileStem(file.name) orelse continue;
			if (fileNameBase[0] == '0' and fileNameBase.len != 1) {
				std.log.err("Player file {s} contains leading zeroes. Skipping.", .{file.name});
				continue;
			}
			const index = std.fmt.parseInt(usize, fileNameBase, 10) catch |err| {
				std.log.err("Couldn't parse player file {s}: {s} Skipping.", .{file.name, @errorName(err)});
				continue;
			};
			const zon = try readPlayerRecord(playerDir, file.name);
			defer zon.deinit(main.stackAllocator);
			_ = nextPlayerIndex.fetchMax(try std.math.add(usize, index, 1), .monotonic);
			const blocked = zon.get(bool, "blocked") orelse false;
			if (zon.get([]const u8, "publicKey")) |key| {
				const keyType = key[0 .. std.mem.findScalar(u8, key, ':') orelse {
					std.log.err("Player file {s} has invalid key entry {s}: Type is missing. Skipping.", .{file.name, key});
					continue;
				}];
				_ = std.meta.stringToEnum(main.network.authentication.KeyTypeEnum, keyType) orelse {
					std.log.err("Player file {s} has invalid key type {s}. Skipping.", .{file.name, keyType});
					continue;
				};
				playerDatabase.put(main.worldArena.allocator, main.worldArena.dupe(u8, key), .{.playerIndex = index, .blocked = blocked}) catch unreachable;
			} else if (index != localPlayerIndex) {
				const name = zon.get([]const u8, "name") orelse {
					std.log.err("Couldn't read player file {s}. Skipping.", .{file.name});
					continue;
				};
				const fullEntry = main.worldArena.print("name:{s}", .{name});
				playerDatabase.put(main.worldArena.allocator, fullEntry, .{.playerIndex = index, .blocked = blocked}) catch unreachable;
			}
		}
	}
}

pub fn getLocalPlayerIndex() usize {
	return localPlayerIndex;
}

pub fn lookupIndex(key: []const u8) ?PlayerRecord {
	mutex.lock();
	defer mutex.unlock();
	return playerDatabase.get(key);
}

pub fn isEmpty() bool {
	mutex.lock();
	defer mutex.unlock();
	return playerDatabase.size == 0;
}

pub fn allocateNewIndex() usize {
	return nextPlayerIndex.fetchAdd(1, .monotonic);
}

pub fn rebindKey(oldPublicKeyFromFile: ?[]const u8, oldNameFromFile: ?[]const u8, newKey: []const u8, index: usize) !void {
	sync.threadContext.assertCorrectContext(.server);
	mutex.lock();
	defer mutex.unlock();
	var blocked = false;
	if (oldPublicKeyFromFile) |publicKey| {
		const old = playerDatabase.fetchRemove(publicKey) orelse return error.InvalidPlayerRecord;
		blocked = old.value.blocked;
	} else {
		removeOld: {
			const nameEntry = main.stackAllocator.print("name:{s}", .{oldNameFromFile orelse break :removeOld});
			defer main.stackAllocator.free(nameEntry);
			if (playerDatabase.fetchRemove(nameEntry)) |kv| blocked = kv.value.blocked;
		}
	}
	playerDatabase.put(main.worldArena.allocator, main.worldArena.dupe(u8, newKey), .{.playerIndex = index, .blocked = blocked}) catch unreachable;
}

fn saveNewPlayer(key: []const u8, index: usize) void {
	const playersDir = main.stackAllocator.print("saves/{s}/players", .{worldPath});
	defer main.stackAllocator.free(playersDir);
	main.files.cubyzDir().makePath(playersDir) catch |err| {
		std.log.err("Couldn't create players directory: {t}", .{err});
	};

	const path = main.stackAllocator.print("saves/{s}/players/{}.zon", .{worldPath, index});
	defer main.stackAllocator.free(path);

	const zon: ZonElement = .initObject(main.stackAllocator);
	defer zon.deinit(main.stackAllocator);
	zon.put("publicKey", key);

	main.files.cubyzDir().writeZon(path, zon) catch |err| {
		std.log.err("Couldn't create player file for pre-authorized key {s}: {t}", .{key, err});
	};
}

const EnsureResult = struct { entry: *PlayerRecord, wasNew: bool };

fn ensurePlayerRecord(key: []const u8) EnsureResult {
	sync.threadContext.assertCorrectContext(.server);
	mutex.assertLocked();

	const result = playerDatabase.getOrPut(main.worldArena.allocator, key) catch unreachable;
	if (result.found_existing) return .{.entry = result.value_ptr, .wasNew = false};

	result.key_ptr.* = main.worldArena.dupe(u8, key);
	result.value_ptr.* = .{.playerIndex = nextPlayerIndex.fetchAdd(1, .monotonic), .blocked = false};

	if (!builtin.is_test) {
		saveNewPlayer(key, result.value_ptr.playerIndex);
	}

	return .{.entry = result.value_ptr, .wasNew = true};
}

fn saveBlocked(index: usize, value: bool) void {
	if (builtin.is_test) return;
	sync.threadContext.assertCorrectContext(.server);

	const path = main.stackAllocator.print("saves/{s}/players/{}.zon", .{worldPath, index});
	defer main.stackAllocator.free(path);

	const zon = readPlayerRecord(main.files.cubyzDir(), path) catch |err| {
		std.log.err("Could not read player {} to update blocked state: {t}", .{index, err});
		return;
	};
	defer zon.deinit(main.stackAllocator);
	zon.put("blocked", value);

	main.files.cubyzDir().writeZon(path, zon) catch |err| {
		std.log.err("Couldn't update blocked state for player {}: {t}", .{index, err});
	};
}

const AddResult = enum { added, alreadyAllowed };

pub fn add(key: []const u8) AddResult {
	sync.threadContext.assertCorrectContext(.server);
	mutex.lock();
	defer mutex.unlock();
	const result = ensurePlayerRecord(key);
	const wasBlocked = result.entry.blocked;
	result.entry.blocked = false;
	if (wasBlocked) saveBlocked(result.entry.playerIndex, false);
	return if (result.wasNew or wasBlocked) .added else .alreadyAllowed;
}

const BlockResult = enum { blocked, alreadyBlocked };

pub fn block(key: []const u8) BlockResult {
	sync.threadContext.assertCorrectContext(.server);
	mutex.lock();
	defer mutex.unlock();
	const result = ensurePlayerRecord(key);
	const wasBlocked = result.entry.blocked;
	result.entry.blocked = true;
	if (!wasBlocked) saveBlocked(result.entry.playerIndex, true);
	return if (result.wasNew or !wasBlocked) .blocked else .alreadyBlocked;
}

test "addContainsRemove" {
	main.heap.allocators.createWorldArena();
	defer main.heap.allocators.destroyWorldArena();

	init("test", 0);

	try std.testing.expectEqual(null, lookupIndex("ed25519:abc"));
	try std.testing.expectEqual(.added, add("ed25519:abc"));
	try std.testing.expectEqual(.alreadyAllowed, add("ed25519:abc"));
	try std.testing.expectEqual(false, lookupIndex("ed25519:abc").?.blocked);
	try std.testing.expectEqual(.blocked, block("ed25519:abc"));
	try std.testing.expectEqual(.alreadyBlocked, block("ed25519:abc"));
	try std.testing.expectEqual(true, lookupIndex("ed25519:abc").?.blocked);
}

test "addUnblocks" {
	main.heap.allocators.createWorldArena();
	defer main.heap.allocators.destroyWorldArena();

	init("test", 0);

	try std.testing.expectEqual(.blocked, block("ed25519:xyz"));
	try std.testing.expectEqual(true, lookupIndex("ed25519:xyz").?.blocked);
	try std.testing.expectEqual(.added, add("ed25519:xyz"));
	try std.testing.expectEqual(false, lookupIndex("ed25519:xyz").?.blocked);
}

test "lookupIndexDistinguishesKnownAndUnknownKeys" {
	main.heap.allocators.createWorldArena();
	defer main.heap.allocators.destroyWorldArena();

	init("test", 0);

	playerDatabase.put(main.worldArena.allocator, main.worldArena.dupe(u8, "ed25519:known"), .{.playerIndex = 0, .blocked = false}) catch unreachable;

	try std.testing.expectEqual(false, lookupIndex("ed25519:known").?.blocked);
	try std.testing.expectEqual(null, lookupIndex("ed25519:unknown"));

	try std.testing.expectEqual(.blocked, block("ed25519:known"));
	try std.testing.expectEqual(true, lookupIndex("ed25519:known").?.blocked);

	try std.testing.expectEqual(.added, add("ed25519:known"));
	try std.testing.expectEqual(false, lookupIndex("ed25519:known").?.blocked);
}

test "player file names require a nonempty stem" {
	try std.testing.expect(playerFileStem(".zon") == null);
	try std.testing.expect(playerFileStem("0.zon.tmp0") == null);
	try std.testing.expectEqualStrings("0", playerFileStem("0.zon").?);
}

test "player records preserve legacy names and reject invalid existing records" {
	var tmp = std.testing.tmpDir(.{});
	defer tmp.cleanup();
	const dir = main.files.Dir.init(tmp.dir);
	const path = "0.zon";
	try std.testing.expectError(error.FileNotFound, readPlayerRecord(dir, path));
	try dir.write(path, ".{.name = .legacy}");
	const legacy = try readPlayerRecord(dir, path);
	defer legacy.deinit(main.stackAllocator);
	try std.testing.expectEqualStrings("legacy", legacy.get([]const u8, "name").?);
	try dir.write(path, ".{.publicKey = \"example:abc\"}");
	const authorized = try readPlayerRecord(dir, path);
	defer authorized.deinit(main.stackAllocator);
	try dir.write(path, "null");
	try std.testing.expectError(error.InvalidPlayerRecord, readPlayerRecord(dir, path));
	try dir.write(path, ".{.hand = 123}");
	try std.testing.expectError(error.InvalidPlayerRecord, readPlayerRecord(dir, path));
	try dir.write(path, ".{.entity = false}");
	try std.testing.expectError(error.InvalidPlayerRecord, readPlayerRecord(dir, path));
}
