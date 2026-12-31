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

	pub fn init(reader: *main.utils.BinaryReader, version: u32) !Gamemode {
		if (version != entityComponentVersion) return error.InvalidComponentVersion;
		return reader.readEnum(Gamemode) catch return error.UnreadableComponentData;
	}

	pub fn initEmpty() Gamemode {
		return .creative;
	}

	pub fn deinit(_: Gamemode) void {}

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

pub const client = main.entity.ClientComponent(@This(), main.utils.SparseSet(Gamemode, Entity));
pub const server = main.entity.ServerComponent(@This(), main.utils.SparseSet(Gamemode, Entity));
