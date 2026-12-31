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

const Component = struct {
	currentSwingProgress: f32 = 0,
	currentSwingTime: f32 = 0,

	pub fn init(reader: *main.utils.BinaryReader, version: u32) !Component {
		if (version != entityComponentVersion) return error.InvalidComponentVersion;

		return .{
			.currentSwingProgress = reader.readFloat(f32) catch return error.UnreadableComponentData,
			.currentSwingTime = reader.readFloat(f32) catch return error.UnreadableComponentData,
		};
	}

	pub fn initEmpty() Component {
		return .{};
	}

	pub fn deinit(_: Component) void {}

	pub fn save(self: Component, writer: *utils.BinaryWriter, audience: main.entity.AudienceInfo) main.entity.ComponentSaveBehaviour {
		if (audience == .disk) return .discard;
		writer.writeFloat(f32, self.currentSwingProgress);
		writer.writeFloat(f32, self.currentSwingTime);
		return .save;
	}
};

pub const client = main.entity.ClientComponent(@This(), main.utils.SparseSet(Component, Entity));
pub const server = main.entity.ServerComponent(@This(), main.utils.SparseSet(Component, Entity));
