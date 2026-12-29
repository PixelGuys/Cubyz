const std = @import("std");
const Atomic = std.atomic.Value;

const main = @import("main");
const chunk = main.chunk;
const network = main.network;
const Connection = network.Connection;
const ConnectionManager = network.ConnectionManager;
const InventoryId = main.items.Inventory.InventoryId;
const utils = main.utils;
const vec = main.vec;
const Vec3d = vec.Vec3d;
const Vec3f = vec.Vec3f;
const Vec3i = vec.Vec3i;
const BinaryReader = main.utils.BinaryReader;
const BinaryWriter = main.utils.BinaryWriter;
const Blueprint = main.blueprint.Blueprint;
const Mask = main.blueprint.Mask;
const NeverFailingAllocator = main.heap.NeverFailingAllocator;
const CircularBufferQueue = main.utils.CircularBufferQueue;
const sync = main.sync;

pub const BlockUpdateSystem = @import("BlockUpdateSystem.zig");
pub const world_zig = @import("world.zig");
pub const ServerWorld = world_zig.ServerWorld;
pub const terrain = @import("terrain/terrain.zig");
pub const Entity = @import("Entity.zig");
pub const SimulationChunk = @import("SimulationChunk.zig");
pub const stdin_handler = @import("stdin_handler.zig");
pub const storage = @import("storage.zig");
pub const permission = @import("permission.zig");
pub const players = @import("players.zig");
pub const BlockDrop = @import("BlockDrop.zig");

pub const command = @import("command.zig");

pub const WorldEditData = struct {
	const maxWorldEditHistoryCapacity: u32 = 1024;

	selectionPosition1: ?Vec3i = null,
	selectionPosition2: ?Vec3i = null,
	clipboard: ?Blueprint = null,
	undoHistory: History,
	redoHistory: History,
	mask: ?Mask = null,

	const History = struct {
		changes: CircularBufferQueue(Value),

		const Value = struct {
			blueprint: Blueprint,
			position: Vec3i,
			message: []const u8,

			pub fn init(blueprint: Blueprint, position: Vec3i, message: []const u8) Value {
				return .{.blueprint = blueprint, .position = position, .message = main.globalAllocator.dupe(u8, message)};
			}
			pub fn deinit(self: Value) void {
				main.globalAllocator.free(self.message);
				self.blueprint.deinit(main.globalAllocator);
			}
			pub fn selection(self: Value) Blueprint.Selection {
				return .initFromExtent(self.position, self.blueprint.extent());
			}
		};
		pub fn init() History {
			return .{.changes = .init(main.globalAllocator, maxWorldEditHistoryCapacity)};
		}
		pub fn deinit(self: *History) void {
			self.clear();
			self.changes.deinit();
		}
		pub fn clear(self: *History) void {
			while (self.changes.popFront()) |item| item.deinit();
		}
		pub fn push(self: *History, value: Value) void {
			if (self.changes.reachedCapacity()) {
				if (self.changes.popFront()) |oldValue| oldValue.deinit();
			}

			self.changes.pushBack(value);
		}
		pub fn pop(self: *History) ?Value {
			return self.changes.popBack();
		}
	};
	pub fn init() WorldEditData {
		return .{.undoHistory = History.init(), .redoHistory = History.init()};
	}
	pub fn deinit(self: *WorldEditData) void {
		if (self.clipboard != null) {
			self.clipboard.?.deinit(main.globalAllocator);
		}
		self.undoHistory.deinit();
		self.redoHistory.deinit();
		if (self.mask) |mask| {
			mask.deinit(main.globalAllocator);
		}
	}
};

pub const PlayerIndex = usize;

pub const User = struct { // MARK: User
	const maxSimulationDistance = 8;
	const simulationSize = 2*maxSimulationDistance;
	const simulationMask = simulationSize - 1;
	conn: *Connection = undefined,
	innerPlayer: Entity = .{},
	timeDifference: utils.TimeDifference = .{},
	interpolation: utils.GenericInterpolation(3) = undefined,
	lastTime: ?i16 = null,
	lastSaveTime: std.Io.Timestamp = .fromNanoseconds(0),
	name: []const u8 = "",
	renderDistance: u16 = undefined,
	clientUpdatePos: Vec3i = .{0, 0, 0},
	receivedFirstEntityData: bool = false,
	isLocal: bool = false,
	id: main.entity.Entity = .noValue,
	// TODO: ipPort: []const u8,
	loadedChunks: [simulationSize][simulationSize][simulationSize]*SimulationChunk = undefined,
	lastRenderDistance: u16 = 0,
	lastPos: Vec3i = @splat(0),
	spawnPos: ?Vec3d = null,
	worldEditData: WorldEditData = undefined,

	playerIndex: PlayerIndex = undefined,

	jobQueue: main.utils.ConcurrentMaxHeap(main.utils.ThreadPool.Task) = undefined,
	jobQueueScheduled: bool = false,
	jobQueueLastUpdate: struct { position: Vec3i, time: std.Io.Timestamp, alreadyInUpdate: bool = false } = .{.position = @splat(0), .time = .{.nanoseconds = 0}},

	lastSentBiomeId: u32 = 0xffffffff,

	newKeyString: ?[]const u8 = null,
	key: network.authentication.PublicKey = undefined,
	legacyKey: ?network.authentication.PublicKey = null,

	inventoryClientToServerIdMap: std.AutoHashMap(InventoryId, InventoryId) = undefined,
	inventory: ?InventoryId = null,
	handInventory: ?InventoryId = null,

	connected: Atomic(bool) = .init(true),
	state: State = .awaitingKeyVerification,

	mutex: main.utils.Mutex = .{},

	inventoryCommands: main.List([]const u8) = .empty,

	pub const State = enum { awaitingKeyVerification, connectedVerified, awaitingReloadVerified };

	pub fn player(self: *User) *Entity {
		return &self.innerPlayer;
	}

	pub fn init(manager: *ConnectionManager, ipPort: []const u8) !*User {
		const self = main.globalAllocator.create(User);
		errdefer main.globalAllocator.destroy(self);
		self.* = .{};
		self.conn = try Connection.init(manager, ipPort, self);
		self.@"continue"();
		network.protocols.handshake.serverSide(self.conn);
		return self;
	}
	pub fn @"continue"(self: *User) void {
		// reset
		self.* = .{
			.conn = self.conn,
			.isLocal = self.isLocal,
			.name = self.name,
			.newKeyString = self.newKeyString,
			.playerIndex = self.playerIndex,
			.state = self.state,

			.inventoryClientToServerIdMap = .init(main.globalAllocator.allocator),
			.worldEditData = .init(),
			.jobQueue = .init(main.globalAllocator),
		};
	}
	fn privateDeinit(self: *User) void {
		self.conn.deinit();
		main.globalAllocator.free(self.name);
		if (self.newKeyString) |str| main.globalAllocator.free(str);
		main.globalAllocator.destroy(self);
	}
	fn saveBeforeLeaving(self: *User) void {
		if (self.inventory == null) return;
		world.?.savePlayer(self) catch |err| {
			std.log.err("Failed to save player {s}: {s}", .{self.name, @errorName(err)});
		};
	}

	fn deferredPauseAndDeinit(self: *User) void {
		self.conn.disconnect();
		// A reconnect can load this record before the next GC cycle.
		self.saveBeforeLeaving();
		retiredUsers.append(main.globalAllocator, self);
		main.heap.garbage_collection.deferredFree(.{.ptr = self, .freeFunction = main.meta.castFunctionSelfToAnyopaque(finishDisconnect)});
	}

	fn finishDisconnect(self: *User) void {
		// GC callbacks run on the thread that queued them. Shutdown may have
		// already released this user's world resources while workers were paused.
		for (retiredUsers.items, 0..) |user, i| {
			if (user != self) continue;
			_ = retiredUsers.swapRemove(i);
			self.releaseWorldResources();
			break;
		}
		self.privateDeinit();
	}

	pub fn pause(self: *User) void {
		self.saveBeforeLeaving();
		self.releaseWorldResources();
	}

	fn releaseWorldResources(self: *User) void {
		self.state = switch (self.state) {
			.awaitingKeyVerification => .awaitingKeyVerification,
			.connectedVerified => .awaitingReloadVerified,
			.awaitingReloadVerified => .awaitingReloadVerified,
		};

		self.clearJobQueue();

		main.items.Inventory.server.disconnectUser(self);
		std.debug.assert(self.inventoryClientToServerIdMap.count() == 0); // leak
		self.inventoryClientToServerIdMap.deinit();

		if (self.inventory != null) {
			main.items.Inventory.server.destroyExternallyManagedInventory(self.inventory.?);
			main.items.Inventory.server.destroyExternallyManagedInventory(self.handInventory.?);
		}

		self.worldEditData.deinit();

		if (self.player().id != .noValue) {
			self.player().deinit(.server);
		}

		self.unloadOldChunk(.{0, 0, 0}, 0);
		for (self.inventoryCommands.items) |commandData| {
			main.globalAllocator.free(commandData);
		}
		self.inventoryCommands.deinit(main.globalAllocator);

		self.jobQueue.deinit();
	}

	pub fn identifyFromKeysAndName(self: *User, name: []const u8, keys: main.ZonElement, whitelistEnabled: bool) !void {
		std.debug.assert(self.name.len == 0);
		self.name = main.globalAllocator.dupe(u8, name);
		var allowedToJoin = !whitelistEnabled;
		{
			const keyBase64 = keys.get([]const u8, @tagName(main.settings.launch_config.preferredAuthenticationAlgorithm)) orelse return error.PublicKeyNotPresent;
			self.key = try .initFromBase64(keyBase64, main.settings.launch_config.preferredAuthenticationAlgorithm);
			self.newKeyString = main.globalAllocator.print("{s}:{s}", .{@tagName(main.settings.launch_config.preferredAuthenticationAlgorithm), keyBase64});
		}
		var foundKey: bool = false;
		for (@typeInfo(main.network.authentication.KeyTypeEnum).@"enum".field_names) |keyTypeName| {
			const keyBase64 = keys.get([]const u8, keyTypeName) orelse continue;
			const keyWithType = main.stackAllocator.print("{s}:{s}", .{keyTypeName, keyBase64});
			defer main.stackAllocator.free(keyWithType);
			const lookup = main.server.players.lookupIndex(keyWithType) orelse continue;
			self.playerIndex = lookup.playerIndex;
			allowedToJoin = !lookup.blocked;
			foundKey = true;
			const keyType = std.meta.stringToEnum(main.network.authentication.KeyTypeEnum, keyTypeName).?;
			if (keyType == self.key) break;
			self.legacyKey = try .initFromBase64(keyBase64, keyType);
			break;
		}
		if (!foundKey) {
			if (main.server.players.isEmpty()) { // Claim the local player
				std.log.info("Here", .{});
				self.playerIndex = main.server.players.getLocalPlayerIndex();
				allowedToJoin = true;
			} else {
				const nameEntry = main.stackAllocator.print("name:{s}", .{name});
				defer main.stackAllocator.free(nameEntry);
				if (main.server.players.lookupIndex(nameEntry)) |lookup| {
					self.playerIndex = lookup.playerIndex;
					allowedToJoin = !lookup.blocked;
				} else {
					self.playerIndex = main.server.players.allocateNewIndex();
				}
			}
		}
		if (!allowedToJoin) {
			std.log.info("Rejected connection from '{s}' ({s})", .{name, self.newKeyString.?});
			return error.NotWhitelisted;
		}
	}

	pub fn identifyAsLocal(self: *User, name: []const u8) !void {
		std.debug.assert(self.name.len == 0);
		self.name = main.globalAllocator.dupe(u8, name);
		self.playerIndex = main.server.players.getLocalPlayerIndex();
	}

	pub fn verifySignatures(self: *User, reader: *BinaryReader) !void {
		try self.key.verifySignature(reader, self.conn.secureChannel.verificationDataForClientSignature.items);
		if (self.legacyKey) |key| {
			try key.verifySignature(reader, self.conn.secureChannel.verificationDataForClientSignature.items);
		}
	}

	var freeId: u32 = 0; // TODO: Use id provided by the ECS.
	pub fn initPlayer(self: *User) !void {
		self.id = @fromBackingInt(freeId);
		freeId += 1;

		try world.?.loadPlayer(self);
		if (main.entity.components.@"cubyz:model".server.get(self.id) == null) {
			if (main.entity_model.playerEntityModels.items.len != 0) {
				const defaultModel = main.entity_model.playerEntityModels.items[main.random.nextIntBounded(u32, &main.seed, @intCast(main.entity_model.playerEntityModels.items.len))];
				main.entity.components.@"cubyz:model".server.put(self.id, .{.entityModel = defaultModel});
			}
		}
		if (main.entity.components.@"cubyz:bag".server.get(self.id) == null) {
			main.entity.components.@"cubyz:bag".server.loadEmpty(self.id);
		}
		if (main.entity.components.@"cubyz:gamemode".server.get(self.id) == null) {
			main.entity.components.@"cubyz:gamemode".server.put(self.id, world.?.settings.defaultGamemode);
		}
		if (main.entity.components.@"cubyz:permissions".server.get(self.id) == null) {
			main.entity.components.@"cubyz:permissions".server.loadEmpty(self.id);
		}
		main.entity.components.@"cubyz:permissions".server.addToGroup(self.id, permission.Group.default);

		if (self.isLocal) {
			main.entity.components.@"cubyz:permissions".server.addToGroup(self.id, permission.Group.moderator);
			if (world.?.settings.allowCheats) {
				main.entity.components.@"cubyz:permissions".server.addPermission(self.id, .white, "/");
			}
		}

		self.interpolation.init(@ptrCast(&self.player().pos), @ptrCast(&self.player().vel));
		self.loadUnloadChunks();

		main.entity.components.@"cubyz:player".server.load(self.id, @truncate(self.playerIndex));
	}

	fn simArrIndex(x: i32) usize {
		return @intCast(x >> chunk.chunkShift & simulationMask);
	}

	fn unloadOldChunk(self: *User, newPos: Vec3i, newRenderDistance: u16) void {
		const lastBoxStart = (self.lastPos -% @as(Vec3i, @splat(self.lastRenderDistance*chunk.chunkSize))) & ~@as(Vec3i, @splat(chunk.chunkMask));
		const lastBoxEnd = (self.lastPos +% @as(Vec3i, @splat(self.lastRenderDistance*chunk.chunkSize))) +% @as(Vec3i, @splat(chunk.chunkSize - 1)) & ~@as(Vec3i, @splat(chunk.chunkMask));
		const newBoxStart = (newPos -% @as(Vec3i, @splat(newRenderDistance*chunk.chunkSize))) & ~@as(Vec3i, @splat(chunk.chunkMask));
		const newBoxEnd = (newPos +% @as(Vec3i, @splat(newRenderDistance*chunk.chunkSize))) +% @as(Vec3i, @splat(chunk.chunkSize - 1)) & ~@as(Vec3i, @splat(chunk.chunkMask));
		// Clear all chunks not inside the new box:
		var x: i32 = lastBoxStart[0];
		while (x != lastBoxEnd[0]) : (x +%= chunk.chunkSize) {
			const inXDistance = x -% newBoxStart[0] >= 0 and x -% newBoxEnd[0] < 0;
			var y: i32 = lastBoxStart[1];
			while (y != lastBoxEnd[1]) : (y +%= chunk.chunkSize) {
				const inYDistance = y -% newBoxStart[1] >= 0 and y -% newBoxEnd[1] < 0;
				var z: i32 = lastBoxStart[2];
				while (z != lastBoxEnd[2]) : (z +%= chunk.chunkSize) {
					const inZDistance = z -% newBoxStart[2] >= 0 and z -% newBoxEnd[2] < 0;
					if (!inXDistance or !inYDistance or !inZDistance) {
						self.loadedChunks[simArrIndex(x)][simArrIndex(y)][simArrIndex(z)].decreaseRefCount();
						self.loadedChunks[simArrIndex(x)][simArrIndex(y)][simArrIndex(z)] = undefined;
					}
				}
			}
		}
	}

	fn loadNewChunk(self: *User, newPos: Vec3i, newRenderDistance: u16) void {
		const lastBoxStart = (self.lastPos -% @as(Vec3i, @splat(self.lastRenderDistance*chunk.chunkSize))) & ~@as(Vec3i, @splat(chunk.chunkMask));
		const lastBoxEnd = (self.lastPos +% @as(Vec3i, @splat(self.lastRenderDistance*chunk.chunkSize))) +% @as(Vec3i, @splat(chunk.chunkSize - 1)) & ~@as(Vec3i, @splat(chunk.chunkMask));
		const newBoxStart = (newPos -% @as(Vec3i, @splat(newRenderDistance*chunk.chunkSize))) & ~@as(Vec3i, @splat(chunk.chunkMask));
		const newBoxEnd = (newPos +% @as(Vec3i, @splat(newRenderDistance*chunk.chunkSize))) +% @as(Vec3i, @splat(chunk.chunkSize - 1)) & ~@as(Vec3i, @splat(chunk.chunkMask));
		// Clear all chunks not inside the new box:
		var x: i32 = newBoxStart[0];
		while (x != newBoxEnd[0]) : (x +%= chunk.chunkSize) {
			const inXDistance = x -% lastBoxStart[0] >= 0 and x -% lastBoxEnd[0] < 0;
			var y: i32 = newBoxStart[1];
			while (y != newBoxEnd[1]) : (y +%= chunk.chunkSize) {
				const inYDistance = y -% lastBoxStart[1] >= 0 and y -% lastBoxEnd[1] < 0;
				var z: i32 = newBoxStart[2];
				while (z != newBoxEnd[2]) : (z +%= chunk.chunkSize) {
					const inZDistance = z -% lastBoxStart[2] >= 0 and z -% lastBoxEnd[2] < 0;
					if (!inXDistance or !inYDistance or !inZDistance) {
						self.loadedChunks[simArrIndex(x)][simArrIndex(y)][simArrIndex(z)] = world_zig.ChunkManager.getOrGenerateSimulationChunkAndIncreaseRefCount(.{.wx = x, .wy = y, .wz = z, .voxelSize = 1});
					}
				}
			}
		}
	}

	fn loadUnloadChunks(self: *User) void {
		const newPos: Vec3i = @as(Vec3i, @trunc(self.player().pos)) +% @as(Vec3i, @splat(chunk.chunkSize/2)) & ~@as(Vec3i, @splat(chunk.chunkMask));
		const newRenderDistance = main.settings.simulationDistance;
		if (@reduce(.Or, newPos != self.lastPos) or newRenderDistance != self.lastRenderDistance) {
			self.unloadOldChunk(newPos, newRenderDistance);
			self.loadNewChunk(newPos, newRenderDistance);
			self.lastRenderDistance = newRenderDistance;
			self.lastPos = newPos;
		}
	}

	pub fn getTaskFromJobQueue(self: *User) ?struct { main.utils.ThreadPool.Task, enum { hasMoreTasks, empty } } {
		self.mutex.lock();
		defer self.mutex.unlock();
		if (vec.lengthSquare(@as(@Vector(3, i64), self.jobQueueLastUpdate.position -% self.lastPos)) > 32*32) {
			const startTime = main.timestamp();
			if (self.jobQueueLastUpdate.time.durationTo(startTime).toMilliseconds() > 100 and !self.jobQueueLastUpdate.alreadyInUpdate) {
				const resort_task_task = struct { // MARK: resort_task_task
					const vtable = utils.ThreadPool.VTable{
						.getPriority = &getPriority,
						.isStillNeeded = &isStillNeeded,
						.run = main.meta.castFunctionSelfToAnyopaque(run),
						.clean = main.meta.castFunctionSelfToAnyopaque(clean),
						.taskType = .taskPriorityUpdate,
					};

					pub fn getPriority(_: *anyopaque) f32 {
						unreachable;
					}

					pub fn isStillNeeded(_: *anyopaque) bool {
						return true;
					}

					pub fn run(user: *User) void {
						var newTasks: main.List(main.utils.ThreadPool.Task) = .initCapacity(main.stackAllocator, user.jobQueue.size);
						defer newTasks.deinit(main.stackAllocator);
						while (user.jobQueue.extractAny()) |_task| {
							var task = _task;
							if (!task.vtable.isStillNeeded(task.self)) {
								task.vtable.clean(task.self);
								continue;
							}
							task.cachedPriority = task.vtable.getPriority(task.self);
							newTasks.append(main.stackAllocator, task);
						}
						user.jobQueue.addMany(newTasks.items);
						user.mutex.lock();
						defer user.mutex.unlock();
						user.jobQueueLastUpdate = .{
							.position = user.lastPos,
							.time = main.timestamp(),
						};
					}

					pub fn clean(_: *anyopaque) void {
						unreachable;
					}
				};
				// Create a task to resort tasks:
				self.jobQueueLastUpdate.alreadyInUpdate = true;
				return .{
					.{
						.cachedPriority = undefined,
						.vtable = &resort_task_task.vtable,
						.self = self,
					},
					.hasMoreTasks,
				};
			}
		}
		if (self.isNetworkQueueFull()) {
			self.jobQueueScheduled = false;
			return null;
		}
		const task = self.jobQueue.extractMax() orelse {
			self.jobQueueScheduled = false;
			return null;
		};
		if (self.jobQueue.size == 0) {
			self.jobQueueScheduled = false;
			return .{task, .empty};
		} else {
			return .{task, .hasMoreTasks};
		}
	}

	pub fn addTask(self: *User, task: *anyopaque, vtable: *const main.utils.ThreadPool.VTable) void {
		self.mutex.lock();
		defer self.mutex.unlock();
		self.jobQueue.add(.{
			.cachedPriority = vtable.getPriority(task),
			.vtable = vtable,
			.self = task,
		});
	}

	pub fn clearJobQueue(self: *User) void {
		while (self.jobQueue.extractAny()) |task| {
			task.vtable.clean(task.self);
		}
	}

	fn isNetworkQueueFull(self: *User) bool {
		return self.conn.secureChannel.super.sendBuffer.buffer.len > 900000;
	}

	fn scheduleJobQueue(self: *User) void {
		self.mutex.assertLocked();
		if (self.jobQueueScheduled) return;
		if (self.jobQueue.size == 0) return;
		if (self.isNetworkQueueFull()) return;
		self.jobQueueScheduled = true;
		main.threadPool.addPlayer(self);
	}

	pub fn update(self: *User) void {
		self.mutex.lock();
		self.scheduleJobQueue();
		const commands = self.inventoryCommands;
		defer commands.deinit(main.globalAllocator);
		self.inventoryCommands = .empty;
		self.mutex.unlock();

		for (commands.items) |commandData| {
			defer main.globalAllocator.free(commandData);
			var reader: BinaryReader = .init(commandData);
			main.sync.server.executeUserCommand(self, &reader) catch |err| {
				if (err == error.InventoryNotFound) {
					main.network.protocols.inventory.sendFailure(self.conn);
				} else {
					std.log.err("Got error while executing user command: {s}. Disconnecting.", .{@errorName(err)});
					std.log.debug("Command data: {any}", .{commandData});
					self.conn.disconnect();
				}
			};
		}

		self.mutex.lock();
		defer self.mutex.unlock();
		var time = @as(i16, @truncate(main.timestamp().toMilliseconds())) -% main.settings.entityLookback;
		time -%= self.timeDifference.difference.load(.monotonic);
		self.interpolation.update(time, self.lastTime orelse time);
		self.lastTime = time;

		const saveTime = main.timestamp();
		if (self.lastSaveTime.durationTo(saveTime).toSeconds() > 5) {
			world.?.savePlayer(self) catch |err| {
				std.log.err("Failed to save player {s}: {s}", .{self.name, @errorName(err)});
			};
			self.lastSaveTime = saveTime;
		}

		self.loadUnloadChunks();
	}

	pub fn receiveCommand(self: *User, commandData: []const u8) void {
		self.mutex.lock();
		defer self.mutex.unlock();
		self.inventoryCommands.append(main.globalAllocator, main.globalAllocator.dupe(u8, commandData));
	}

	pub fn receiveData(self: *User, reader: *BinaryReader) !void {
		self.mutex.lock();
		defer self.mutex.unlock();
		const position: [3]f64 = try reader.readVec(Vec3d);
		const velocity: [3]f64 = try reader.readVec(Vec3d);
		const rotation: [3]f32 = try reader.readVec(Vec3f);
		self.player().rot = rotation;
		const time = try reader.readInt(i16);
		if (self.timeDifference.addDataPoint(time)) self.lastTime = null;
		self.interpolation.updatePosition(&position, &velocity, time);
	}

	pub fn sendMessage(self: *User, comptime fmt: []const u8, args: anytype) void {
		const msg = main.stackAllocator.print(fmt, args);
		defer main.stackAllocator.free(msg);
		self.sendRawMessage(msg);
	}
	pub fn sendRawMessage(self: *User, msg: []const u8) void {
		main.network.protocols.chat.send(self.conn, msg);
	}

	pub fn getSpawnPos(user: *User) Vec3d {
		return user.spawnPos orelse @floatFromInt(main.server.world.?.spawn);
	}

	pub fn format(user: User, writer: *std.Io.Writer) std.Io.Writer.Error!void {
		try writer.print("{s}@{d}", .{user.name, user.playerIndex});
	}
};

pub const updatesPerSec: u32 = 20;
const updateTime: std.Io.Duration = .fromNanoseconds(1000000000/20);

pub var world: ?*ServerWorld = null;
var userMutex: main.utils.Mutex = .{};
var users: main.ListManaged(*User) = undefined;
// Server thread only. The owning GC callback frees the User itself.
var retiredUsers: main.List(*User) = .empty;
var userDeinitList: main.utils.ConcurrentQueue(*User) = undefined;
var userConnectList: main.utils.ConcurrentQueue(*User) = undefined;

pub var connectionManager: *ConnectionManager = undefined;

pub var running: std.atomic.Value(bool) = .init(false);
var restart: bool = false;
var joining: std.atomic.Value(bool) = .init(false);
var startupDone: std.atomic.Value(bool) = .init(false);
var startupError: ?anyerror = null;
var threadExited: std.atomic.Value(bool) = .init(true);

var lastTime: std.Io.Timestamp = undefined;

var thread: ?std.Thread = null;

fn init() void {
	main.heap.allocators.createWorldArena();
	std.debug.assert(world == null); // There can only be one world.
	command.init();
	users = .init(main.globalAllocator);

	main.systems.server.init();
	main.entity.server.init();
	main.items.Inventory.server.init();
	main.sync.server.init();
}

fn deinit(managerReady: bool, save: bool) void {
	main.threadPool.pause();
	defer main.threadPool.@"continue"();

	if (managerReady and connectionManager.running.load(.monotonic)) connectionManager.pause();

	main.threadPool.unschedulePlayers();

	users.clearAndFree();
	// The network thread has stopped. Handshakes from this world must not
	// reach the next one, and deferred disconnects still need its inventories.
	while (userConnectList.popFront()) |_| {}
	for (retiredUsers.items) |user| user.releaseWorldResources();
	retiredUsers.clearAndFree(main.globalAllocator);

	while (userDeinitList.popFront()) |user| {
		user.pause();
		user.privateDeinit();
	}

	if (world) |_world| {
		_world.deinit(save);
	}
	world = null;

	main.sync.server.deinit();
	main.items.Inventory.server.deinit();
	main.entity.server.deinit();
	main.systems.server.deinit();

	command.deinit();

	main.heap.allocators.destroyWorldArena();
}

pub fn getUserList(allocator: main.heap.NeverFailingAllocator) []*User {
	userMutex.lock();
	defer userMutex.unlock();
	return allocator.dupe(*User, users.items);
}

fn getInitialEntityList(allocator: main.heap.NeverFailingAllocator) []const u8 {
	// Send the entity updates:
	var initialList: []const u8 = undefined;
	const list = main.ZonElement.initArray(main.stackAllocator);
	defer list.deinit(main.stackAllocator);
	list.array.append(.null);
	const itemDropList = world.?.itemDropManager.getInitialList(main.stackAllocator);
	list.array.appendSlice(itemDropList.array.items);
	itemDropList.array.items.len = 0;
	itemDropList.deinit(main.stackAllocator);
	initialList = list.toStringEfficient(allocator, &.{});
	return initialList;
}

fn update() void { // MARK: update()
	world.?.update();
	main.systems.server.update();
	stdin_handler.update();

	while (userDeinitList.popFront()) |user| {
		user.deferredPauseAndDeinit();
	}
	while (userConnectList.popFront()) |user| {
		if (user.connected.load(.acquire)) connectInternal(user);
	}

	const userList = getUserList(main.stackAllocator);
	defer main.stackAllocator.free(userList);
	for (userList) |user| {
		user.update();
	}

	// Send the entity data:
	const itemData = world.?.itemDropManager.getPositionAndVelocityData(main.stackAllocator);
	defer main.stackAllocator.free(itemData);

	var entityData: main.ListManaged(main.entity.EntityNetworkData) = .init(main.stackAllocator);
	defer entityData.deinit();

	for (userList) |user| {
		const id = user.id; // TODO
		entityData.append(.{
			.id = id,
			.pos = user.player().pos,
			.vel = user.player().vel,
			.rot = user.player().rot,
		});
	}
	for (userList) |user| {
		main.network.protocols.entity_position.send(user.conn, user.player().pos, entityData.items, itemData);
	}

	for (userList) |user| {
		const pos = @as(Vec3i, @trunc(user.player().pos));
		const biomeId = world.?.getBiome(pos[0], pos[1], pos[2]).paletteId;
		if (biomeId != user.lastSentBiomeId) {
			user.lastSentBiomeId = biomeId;
			main.network.protocols.generic_update.sendBiome(user.conn, biomeId);
		}
	}
}

pub fn startAndCreateThread(name: []const u8, port: u16, mode: ServerWorld.Mode) !void {
	// A failed in-game restart may have already cleared world.
	if (thread != null) {
		if (!isStopped()) return error.ServerAlreadyRunning;
		stop(.stopAndWait);
	}
	// The save selection window can release its name as soon as we return.
	const worldName = main.globalAllocator.dupe(u8, name);
	errdefer main.globalAllocator.free(worldName);
	joining.store(false, .seq_cst);
	startupDone.store(false, .monotonic);
	startupError = null;
	threadExited.store(false, .release);
	errdefer threadExited.store(true, .release);
	thread = try std.Thread.spawn(.{}, startFromNewThread, .{worldName, port, mode});
	thread.?.setName(main.io, "Server") catch |err| {
		std.log.warn("Failed to rename Server thread: {s}", .{@errorName(err)});
	};
}

pub fn pollStartup() !bool {
	if (thread == null) return error.ServerNotRunning;
	if (!startupDone.load(.acquire)) return false;
	if (startupError) |err| return err;
	if (joining.load(.seq_cst) or isStopped()) return error.Canceled;
	return true;
}

pub fn requestStop() void {
	joining.store(true, .seq_cst);
	running.store(false, .release);
}

pub fn isStopped() bool {
	return threadExited.load(.acquire);
}

fn startFromNewThread(name: []const u8, port: u16, mode: ServerWorld.Mode) void {
	defer {
		// A stop can arrive before the first iteration of the restart loop.
		if (!startupDone.load(.monotonic)) {
			if (startupError == null) startupError = error.Canceled;
			startupDone.store(true, .release);
		}
		threadExited.store(true, .release);
	}
	defer main.globalAllocator.free(name);
	main.initThreadLocals();
	defer main.deinitThreadLocals();
	runServer(name, port, mode) catch |err| {
		if (!startupDone.load(.monotonic)) {
			startupError = err;
		} else {
			std.log.err("Server restart failed: {s}", .{@errorName(err)});
		}
	};
}

pub fn startFromExistingThread(name: []const u8, port: ?u16, mode: ServerWorld.Mode) void {
	const worldName = main.globalAllocator.dupe(u8, name);
	defer main.globalAllocator.free(worldName);
	runServer(worldName, port, mode) catch |err| {
		std.log.err("Server startup failed: {s}", .{@errorName(err)});
	};
}

fn runServer(worldName: []const u8, port: ?u16, mode: ServerWorld.Mode) !void {
	std.debug.assert(!running.load(.monotonic)); // There can only be one server.

	var managerReady = false;
	userDeinitList = .init(main.globalAllocator, 16);
	userConnectList = .init(main.globalAllocator, 16);

	defer {
		if (managerReady) connectionManager.deinit();
		connectionManager = undefined;

		while (userDeinitList.popFront()) |user| {
			user.privateDeinit();
		}

		userDeinitList.deinit();
		userConnectList.deinit();
	}

	restart = true;
	while (restart and !joining.load(.seq_cst)) {
		restart = false;

		init();
		var ready = false;
		defer deinit(managerReady, ready);

		world = try ServerWorld.init(worldName, mode);
		if (joining.load(.seq_cst)) return;
		try world.?.generate();
		if (joining.load(.seq_cst)) return;

		// The manager accepts clients as soon as it starts. Only expose a
		// fully loaded world, and reuse the existing connections on restart.
		if (managerReady) {
			try connectionManager.@"continue"();
		} else {
			connectionManager = try ConnectionManager.init(main.settings.defaultPort, .{.allowNewConnections = mode == .multiplayer});
			managerReady = true;
			if (port) |localPort| {
				const ipString = main.stackAllocator.print("127.0.0.1:{}", .{localPort});
				defer main.stackAllocator.free(ipString);
				const user = try User.init(connectionManager, ipString);
				user.isLocal = true;
			}
		}

		lastTime = main.timestamp();
		world.?.lastUpdateTime = lastTime;
		world.?.milliTime = lastTime;
		world.?.lastUnimportantDataSent = lastTime;
		world.?.lastItemDropSaveTime = lastTime;
		running.store(true, .seq_cst);
		defer running.store(false, .release);
		if (joining.load(.seq_cst)) return;
		ready = true;
		startupDone.store(true, .release);
		while (running.load(.monotonic) and !joining.load(.seq_cst)) {
			main.heap.garbage_collection.syncPoint();
			const newTime = main.timestamp();
			if (lastTime.durationTo(newTime).nanoseconds < updateTime.nanoseconds) {
				main.io.sleep(newTime.durationTo(lastTime.addDuration(updateTime)), .awake) catch {};
				lastTime = lastTime.addDuration(updateTime);
			} else {
				std.log.warn("The server is lagging behind by {d:.1} ms", .{@as(f32, @floatFromInt(newTime.nanoseconds -% lastTime.nanoseconds -% updateTime.nanoseconds))/1000000.0});
				lastTime = newTime;
			}
			update();
		}
	}
}

pub const StopType = enum { stop, stopAndWait, restart };
pub fn stop(typ: StopType) void {
	if (typ == .stopAndWait) {
		requestStop();
		if (thread) |t| {
			t.join();
			thread = null;
		}
		return;
	}
	if (typ == .restart) restart = true;
	running.store(false, .release);
}

pub fn disconnect(user: *User) void { // MARK: disconnect()
	if (!user.connected.swap(false, .acq_rel)) return;
	removePlayer(user);
	userDeinitList.pushBack(user);
}

fn removePlayer(user: *User) void { // MARK: removePlayer()
	const foundUser = blk: {
		userMutex.lock();
		defer userMutex.unlock();
		for (users.items, 0..) |other, i| {
			if (other == user) {
				_ = users.swapRemove(i);
				break :blk true;
			}
		}
		break :blk false;
	};
	if (!foundUser) return;

	sendMessage("{s}§#ffff00 left", .{user.name});
	// Let the other clients know about that this new one left.
	const zonArray = main.ZonElement.initArray(main.stackAllocator);
	defer zonArray.deinit(main.stackAllocator);
	zonArray.array.append(.{.int = @backingInt(user.id)});
	const data = zonArray.toStringEfficient(main.stackAllocator, &.{});
	defer main.stackAllocator.free(data);
	const userList = getUserList(main.stackAllocator);
	defer main.stackAllocator.free(userList);
	for (userList) |other| {
		main.network.protocols.entity.send(other.conn, data);
	}
}

pub fn connect(user: *User) void {
	userConnectList.pushBack(user);
}

pub fn connectInternal(user: *User) void {
	const userList = getUserList(main.stackAllocator);
	defer main.stackAllocator.free(userList);
	// Check if a user with that account is already present
	if (!world.?.settings.testingMode) {
		for (userList) |other| {
			if (other.playerIndex == user.playerIndex) {
				user.conn.disconnect();
				return;
			}
		}
	}
	// A duplicate must never acquire inventories or save over the active player.
	user.initPlayer() catch |err| {
		std.log.err("Could not load player {s}: {s}. Disconnecting without saving.", .{user.name, @errorName(err)});
		user.conn.disconnect();
		return;
	};
	main.network.protocols.handshake.sendServerPlayerData(user.conn);
	// Publish the player before accepting chunk requests. Sending can disconnect
	// the user, so do not hold userMutex while enqueueing the handshake.
	{
		userMutex.lock();
		defer userMutex.unlock();
		if (!user.connected.load(.acquire)) return;
		users.append(user);
		user.conn.handShakeState.store(.complete, .release);
	}
	// Let the other clients know about this new one.
	{
		const zonArray = main.ZonElement.initArray(main.stackAllocator);
		defer zonArray.deinit(main.stackAllocator);

		const entityZon = user.player().save(main.stackAllocator, .playerNearby);
		zonArray.array.append(entityZon);
		const data = zonArray.toStringEfficient(main.stackAllocator, &.{});
		defer main.stackAllocator.free(data);
		for (userList) |other| {
			main.network.protocols.entity.send(other.conn, data);
		}
	}
	{ // Let this client know about the others:
		const zonArray = main.ZonElement.initArray(main.stackAllocator);
		defer zonArray.deinit(main.stackAllocator);
		for (userList) |other| {
			const entityZon = other.player().save(main.stackAllocator, .playerNearby);
			zonArray.array.append(entityZon);
		}
		const data = zonArray.toStringEfficient(main.stackAllocator, &.{});
		defer main.stackAllocator.free(data);
		if (user.connected.load(.monotonic)) main.network.protocols.entity.send(user.conn, data);
	}
	const initialList = getInitialEntityList(main.stackAllocator);
	main.network.protocols.entity.send(user.conn, initialList);
	main.stackAllocator.free(initialList);
	sendMessage("{s}§#ffff00 joined", .{user.name});
}

pub fn messageFrom(msg: []const u8, source: *User) void { // MARK: message
	sendMessage("[{s}§#ffffff] {s}", .{source.name, msg});
}

fn sendRawMessage(msg: []const u8) void {
	chatMutex.lock();
	defer chatMutex.unlock();
	main.log.chat("{s}", .{msg});
	const userList = getUserList(main.stackAllocator);
	defer main.stackAllocator.free(userList);
	for (userList) |user| {
		user.sendRawMessage(msg);
	}
}

var chatMutex: main.utils.Mutex = .{};
pub fn sendMessage(comptime fmt: []const u8, args: anytype) void {
	const msg = main.stackAllocator.print(fmt, args);
	defer main.stackAllocator.free(msg);
	sendRawMessage(msg);
}

pub fn getUserByIndex(index: PlayerIndex) ?*User {
	const userList = getUserList(main.stackAllocator);
	defer main.stackAllocator.free(userList);
	for (userList) |user| {
		if (user.playerIndex == index) {
			return user;
		}
	}
	return null;
}
