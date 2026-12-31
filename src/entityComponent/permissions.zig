const std = @import("std");

const main = @import("main");
const Entity = main.entity.Entity;
const utils = main.utils;
const BinaryReader = utils.BinaryReader;
const BinaryWriter = utils.BinaryWriter;
const NeverFailingAllocator = main.heap.NeverFailingAllocator;

pub var entityComponentID: main.entity.EntityComponentId = undefined;
pub const entityComponentVersion = 0;

pub const client = struct {
	pub fn load(entity: Entity, reader: *BinaryReader, version: u32) main.entity.EntityComponentLoadError!void {
		_ = entity;
		_ = reader;
		_ = version;
	}
	pub fn unload(entity: Entity) void {
		_ = entity;
	}
	pub fn init() void {}
	pub fn deinit() void {}
	pub fn clear() void {}
};

const ServerComponent = struct {
	permissions: main.server.permission.Permissions,
	permissionGroups: std.AutoHashMapUnmanaged(main.server.permission.Group, void),

	pub fn init(reader: *main.utils.BinaryReader, version: u32) !ServerComponent {
		if (version != entityComponentVersion) return error.InvalidComponentVersion;
		var component: ServerComponent = .initEmpty();
		component.permissions.fromBytes(reader) catch return error.UnreadableComponentData;
		const len = reader.readVarInt(usize) catch return error.UnreadableComponentData;
		for (0..len) |_| {
			const group = main.server.permission.Group.fromBytes(reader) catch |err| {
				if (err == error.GroupNotFound) continue; // if the group is not found we just skip it.
				return error.UnreadableComponentData;
			};
			component.addToGroup(group);
		}
		return component;
	}

	pub fn initEmpty() ServerComponent {
		return .{
			.permissions = .init(main.globalAllocator),
			.permissionGroups = .empty,
		};
	}

	pub fn deinit(self: ServerComponent) void {
		self.permissions.deinit();
		var whyDoHashmapsNeedMutablePointerForDeinit = self.permissionGroups;
		whyDoHashmapsNeedMutablePointerForDeinit.deinit(main.globalAllocator.allocator);
	}

	pub fn save(self: ServerComponent, writer: *BinaryWriter, audience: main.entity.AudienceInfo) main.entity.ComponentSaveBehaviour {
		if (audience != .disk) return .discard;
		self.permissions.toBytes(writer);

		writer.writeVarInt(usize, self.permissionGroups.count());
		var it = self.permissionGroups.keyIterator();
		while (it.next()) |group| {
			group.toBytes(writer);
		}
		return .save;
	}

	pub fn hasPermission(self: *ServerComponent, permissionPath: []const u8) bool {
		switch (self.permissions.hasPermission(permissionPath)) {
			.yes => return true,
			.no => return false,
			.neutral => {},
		}
		var groupIt = self.permissionGroups.keyIterator();
		while (groupIt.next()) |group| {
			const result = group.hasPermission(permissionPath) catch blk: {
				std.debug.assert(self.removeFromGroup(group.*) == true);
				break :blk .no;
			};
			if (result == .yes) return true;
		}
		return false;
	}

	pub fn addPermission(self: *ServerComponent, listType: main.server.permission.Permissions.ListType, permissionPath: []const u8) void {
		self.permissions.addPermission(listType, permissionPath);
	}

	pub fn removePermission(self: *ServerComponent, listType: main.server.permission.Permissions.ListType, permissionPath: []const u8) bool {
		return self.permissions.removePermission(listType, permissionPath);
	}

	pub fn addToGroup(self: *ServerComponent, group: main.server.permission.Group) void {
		self.permissionGroups.put(main.globalAllocator.allocator, group, {}) catch unreachable;
	}

	pub fn removeFromGroup(self: *ServerComponent, group: main.server.permission.Group) bool {
		return self.permissionGroups.remove(group);
	}
};

pub const server = main.entity.ServerComponent(@This(), main.utils.SparseSet(ServerComponent, Entity));
