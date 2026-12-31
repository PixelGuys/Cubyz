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

const playerBagSizeLimit = 120;

const Component = struct {
	bag: items.Inventory.BagInventory,

	pub fn init(reader: *main.utils.BinaryReader, version: u32) !Component {
		if (version != entityComponentVersion) return error.InvalidComponentVersion;
		var bag: items.Inventory.BagInventory = .init(main.globalAllocator, playerBagSizeLimit);
		bag.fromBytes(reader) catch return error.UnreadableComponentData;
		return .{.bag = bag};
	}

	pub fn initEmpty() Component {
		return .{.bag = .init(main.globalAllocator, playerBagSizeLimit)};
	}

	pub fn deinit(self: Component) void {
		self.bag.deinit();
	}

	pub fn save(self: Component, writer: *utils.BinaryWriter, audience: main.entity.AudienceInfo) main.entity.ComponentSaveBehaviour {
		if (audience != .disk and audience != .playerHimself) return .discard;
		self.bag.toBytes(writer);
		return .save;
	}
};

pub const client = main.entity.ClientComponent(@This(), main.utils.SparseSet(Component, Entity));
pub const server = main.entity.ServerComponent(@This(), main.utils.SparseSet(Component, Entity));
