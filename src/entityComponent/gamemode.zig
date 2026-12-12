const std = @import("std");

const main = @import("main");
const chunk = main.chunk;
const Entity = main.entity.Entity;
const ServerChunk = chunk.ServerChunk;
const game = main.game;
const graphics = main.graphics;
const ZonElement = main.ZonElement;
const renderer = main.renderer;
const settings = main.settings;
const utils = main.utils;
const BinaryReader = utils.BinaryReader;
const BinaryWriter = utils.BinaryWriter;
const vec = main.vec;
const Mat4f = vec.Mat4f;
const Vec3d = vec.Vec3d;
const Vec3f = vec.Vec3f;
const Vec4f = vec.Vec4f;
const Vec3i = vec.Vec3i;
const NeverFailingAllocator = main.heap.NeverFailingAllocator;
const blocks = main.blocks;
const World = game.World;
const ServerWorld = main.server.ServerWorld;
const items = main.items;
const ItemStack = items.ItemStack;
const random = main.random;

const c = @import("c");

pub var entityComponentID: main.entity.EntityComponentId = undefined;
pub const entityComponentVersion = 0;

const Self = @This();

pub const Gamemode = enum(u8) {
	survival = 0,
	creative = 1,

	pub fn save(self: Gamemode, writer: *utils.BinaryWriter, audience: main.entity.AudienceInfo) main.entity.ComponentSaveBehaviour {
		switch (audience) {
			.playerHimself, .disk => {
				writer.writeEnum(Gamemode, self);
				return .save;
			},
			.playerNearby, .playerFaraway => {
				return .discard;
			},
		}
	}
};

// ############################# Client only stuff ################################
pub const client = struct {
	pub var components: main.utils.SparseSet(Gamemode, Entity) = .{};

	pub fn init() void {}
	pub fn deinit() void {
		components.deinit(main.globalAllocator);
	}
	pub fn clear() void {
		components.clear();
	}
	pub fn load(entity: Entity, reader: *utils.BinaryReader, version: u32) main.entity.EntityComponentLoadError!void {
		if (version != 0) return error.InvalidComponentVersion;
		const ptr = components.get(entity) orelse components.add(main.globalAllocator, entity);
		ptr.* = reader.readEnum(Gamemode) catch return error.UnreadableComponentData;
		if (entity == main.game.player.id) {
			main.game.player.updateGamemode(ptr.*);
		}
	}
	pub fn unload(entity: Entity) void {
		components.remove(entity) catch {};
	}
	pub fn get(entity: Entity) ?Gamemode {
		return (components.get(entity) orelse return null).*;
	}
};
// ############################# Server only stuff ################################
pub const server = struct {
	pub var components: main.utils.SparseSet(Gamemode, Entity) = .{};

	pub fn init() void {
		components = .{};
	}
	pub fn deinit() void {
		components.deinit(main.globalAllocator);
	}
	pub fn loadFromData(entity: Entity, reader: *utils.BinaryReader, version: u32) main.entity.EntityComponentLoadError!void {
		if (version != 0) return error.InvalidComponentVersion;
		const ptr = components.get(entity) orelse components.add(main.globalAllocator, entity);
		ptr.* = reader.readEnum(Gamemode) catch return error.UnreadableComponentData;
	}
	pub fn unload(entity: Entity) void {
		components.remove(entity) catch {};
	}
	pub fn get(entity: Entity) ?Gamemode {
		return (components.get(entity) orelse return null).*;
	}
	pub fn put(entity: Entity, gamemode: Gamemode) void {
		const ptr = components.get(entity) orelse components.add(main.globalAllocator, entity);
		ptr.* = gamemode;
		main.entity.server.transmitChange(Self, entity);
	}
};
