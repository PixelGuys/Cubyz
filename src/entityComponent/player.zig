const std = @import("std");

const main = @import("main");
const chunk = main.chunk;
const Entity = main.entity.Entity;
const game = main.game;
const graphics = main.graphics;
const c = graphics.c;
const ZonElement = main.ZonElement;
const renderer = main.renderer;
const settings = main.settings;
const utils = main.utils;
const vec = main.vec;
const Mat4f = vec.Mat4f;
const Vec3d = vec.Vec3d;
const Vec3f = vec.Vec3f;
const Vec4f = vec.Vec4f;
const NeverFailingAllocator = main.heap.NeverFailingAllocator;

const BinaryReader = main.utils.BinaryReader;

pub var entityComponentID: main.entity.EntityComponentId = undefined;
pub const entityComponentVersion = 0;

const Component = struct {
	playerIndex: u32,

	pub fn init(reader: *main.utils.BinaryReader, version: u32) !Component {
		if (version != entityComponentVersion) return error.InvalidComponentVersion;

		return .{
			.playerIndex = reader.readVarInt(u32) catch return error.UnreadableComponentData,
		};
	}

	pub fn initEmpty() Component {
		return undefined;
	}

	pub fn deinit(_: Component) void {}

	pub fn save(self: Component, writer: *utils.BinaryWriter, audience: main.entity.AudienceInfo) main.entity.ComponentSaveBehaviour {
		if (audience == .disk) return .discard;
		writer.writeVarInt(u32, self.playerIndex);
		return .save;
	}
};

pub const client = main.entity.ClientComponent(@This(), main.utils.SparseSet(Component, Entity));
pub const server = main.entity.ServerComponent(@This(), main.utils.SparseSet(Component, Entity));
