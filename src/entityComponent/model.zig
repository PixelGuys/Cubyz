const std = @import("std");

const main = @import("main");
const chunk = main.chunk;
const Entity = main.entity.Entity;
const game = main.game;
const graphics = main.graphics;
const ZonElement = main.ZonElement;
const renderer = main.renderer;
const settings = main.settings;
const utils = main.utils;
const BinaryReader = utils.BinaryReader;
const vec = main.vec;
const Mat4f = vec.Mat4f;
const Vec3d = vec.Vec3d;
const Vec3f = vec.Vec3f;
const NeverFailingAllocator = main.heap.NeverFailingAllocator;
const EntityModel = main.entity_model.EntityModel;

const c = @import("c");
const Self = @This();

pub var entityComponentID: main.entity.EntityComponentId = undefined;
pub const entityComponentVersion = 0;

const ClientComponent = struct {
	entityModel: main.entity_model.EntityModelIndex,

	bufferAllocation: graphics.SubAllocation = .{.len = 0, .start = 0},
	matrices: []Mat4f = undefined,
	nodes: []EntityModel.Node = undefined,

	pub fn init(reader: *main.utils.BinaryReader, version: u32) !ClientComponent {
		if (version != entityComponentVersion) return error.InvalidComponentVersion;

		const entityModel: main.entity_model.EntityModelIndex = .{.index = reader.readVarInt(u32) catch return error.UnreadableComponentData};
		const model = entityModel.get();

		return .{
			.entityModel = entityModel,
			.matrices = main.globalAllocator.alloc(Mat4f, model.nodeCount),
			.nodes = main.globalAllocator.dupe(EntityModel.Node, model.nodes),
		};
	}

	pub fn initEmpty() ClientComponent {
		return .{.entityModel = undefined};
	}

	pub fn deinit(self: ClientComponent) void {
		main.globalAllocator.free(self.matrices);
		main.globalAllocator.free(self.nodes);

		main.systems.systems.model_renderer.client.nodeBuffer.free(self.bufferAllocation);
	}
};

const ServerComponent = struct {
	entityModel: main.entity_model.EntityModelIndex,

	pub fn init(reader: *main.utils.BinaryReader, version: u32) !ServerComponent {
		if (version != entityComponentVersion) return error.InvalidComponentVersion;
		return .{
			.entityModel = .{.index = reader.readVarInt(u32) catch return error.UnreadableComponentData},
		};
	}

	pub fn initEmpty() ServerComponent {
		return .{.entityModel = undefined};
	}

	pub fn deinit(_: ServerComponent) void {}

	pub fn save(self: ServerComponent, writer: *utils.BinaryWriter, audience: main.entity.AudienceInfo) main.entity.ComponentSaveBehaviour {
		_ = audience;
		writer.writeVarInt(u32, self.entityModel.index);
		return .save;
	}
};

pub const client = main.entity.ClientComponent(@This(), main.utils.SparseSet(ClientComponent, Entity));
pub const server = main.entity.ServerComponent(@This(), main.utils.SparseSet(ServerComponent, Entity));
