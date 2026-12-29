const std = @import("std");

const main = @import("main");
const chunk = main.chunk;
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
const Vec4f = vec.Vec4f;
const CoordinateSystem = vec.CoordinateSystem;
const Quat = vec.Quat;
const NeverFailingAllocator = main.heap.NeverFailingAllocator;

const c = @import("c");

pub const EntityModel = struct { // MARK: EntityModel
	height: f32,
	texturePath: []const u8,
	modelId: ?[]const u8,
	entityModelId: []const u8,

	nodeIndexMap: std.StringHashMap(u16) = undefined,
	nodes: []Node = undefined,
	nodeParents: []?u16 = undefined,
	nodePivots: []Mat4f = undefined,
	nodeCount: u16,

	fallbackModel: ?EntityModelIndex,
	vertexArray: ?graphics.VertexArray = null,
	indexCount: c_int,
	defaultTexture: ?main.graphics.Texture,
	coordinateSystem: CoordinateSystem,

	pub const Node = struct {
		pos: Vec3f = @splat(0),
		rot: vec.Quat = vec.Quat{},
		scale: Vec3f = @splat(1),

		pub fn recalc(self: Node, pivotMat: Mat4f) Mat4f {
			var newMat = pivotMat.mul(Mat4f.translation(self.pos));
			newMat = newMat.mul(Mat4f.rotationQuat(self.rot));
			newMat = newMat.mul(Mat4f.scale(self.scale));

			return newMat;
		}
	};

	pub const Vertex = extern struct {
		pos: [3]f32,
		normal: [3]f32,
		uv: [2]f32,
		nodeId: c_uint,

		pub const attributeDescriptions: []const c.VkVertexInputAttributeDescription = &.{
			.{
				.location = 0,
				.format = c.VK_FORMAT_R32G32B32_SFLOAT,
				.offset = @offsetOf(@This(), "pos"),
			},
			.{
				.location = 1,
				.format = c.VK_FORMAT_R32G32B32_SFLOAT,
				.offset = @offsetOf(@This(), "normal"),
			},
			.{
				.location = 2,
				.format = c.VK_FORMAT_R32G32_SFLOAT,
				.offset = @offsetOf(@This(), "uv"),
			},
			.{
				.location = 3,
				.format = c.VK_FORMAT_R32_UINT,
				.offset = @offsetOf(@This(), "nodeId"),
			},
		};
	};

	pub fn init(assetFolder: []const u8, entityModelId: []const u8, index: EntityModelIndex, zon: ZonElement) EntityModel {
		var self: EntityModel = undefined;
		if (zon.get([]const u8, "model")) |modelId| {
			self.modelId = if (validAssetId(modelId)) main.worldArena.dupe(u8, modelId) else null;
		} else {
			self.modelId = null;
		}
		self.entityModelId = main.worldArena.dupe(u8, entityModelId);
		self.height = zon.get(f32, "height") orelse 1;
		self.defaultTexture = null;
		self.vertexArray = null;
		self.fallbackModel = null;
		self.indexCount = 0;
		self.coordinateSystem = zon.get(CoordinateSystem, "coordinateSystem") orelse .right_handed_z_up;

		self.nodeIndexMap = .init(main.worldArena.allocator);
		self.nodes = &.{};
		self.nodeParents = &.{};
		self.nodePivots = &.{};
		self.nodeCount = 0;

		var isPlayerModel = false;
		const tags = main.Tag.loadTagsFromZon(main.worldArena, zon.getChild("tags"));
		for (tags) |tag| {
			if (tag == .playerModel) {
				isPlayerModel = true;
			}
		}

		if (isPlayerModel) {
			playerEntityModels.append(main.worldArena, index);
		}

		// get TexturePath
		{
			self.texturePath = &.{};
			const fileEnding = ".png";
			if (zon.get([]const u8, "defaultTexture")) |texture| {
				if (!validAssetId(texture)) return self;
				var split = std.mem.splitScalar(u8, texture, ':');
				const mod = split.first();
				const textureName = split.next().?;
				self.texturePath = main.worldArena.print("{s}/{s}/entity_models/textures/{s}{s}", .{assetFolder, mod, textureName, fileEnding});
				main.files.cubyzDir().dir.access(main.io, self.texturePath, .{}) catch {
					main.worldArena.free(self.texturePath);
					self.texturePath = main.worldArena.print("assets/{s}/entity_models/textures/{s}{s}", .{mod, textureName, fileEnding});
				};
			}
		}
		return self;
	}

	pub fn deinit(self: *EntityModel) void {
		if (self.defaultTexture) |defaultTexture| {
			defaultTexture.deinit();
		}
		if (self.vertexArray) |vertexArray| {
			vertexArray.deinit();
		}
	}

	fn validAssetId(id: []const u8) bool {
		const colon = std.mem.indexOfScalar(u8, id, ':') orelse return false;
		return colon != 0 and colon + 1 < id.len and std.mem.indexOfScalar(u8, id[colon + 1 ..], ':') == null;
	}

	fn loadModelAndTexture(self: *EntityModel) !void {
		if (self.modelId == null) return error.NoModelSpecified;

		const file = try main.assets.readAsset(main.stackAllocator, "entity_models/models", self.modelId.?, ".glb");
		defer main.stackAllocator.free(file);

		var options: c.cgltf_options = .{};
		var data: *c.cgltf_data = undefined;

		var result = c.cgltf_parse(&options, @ptrCast(file.ptr), @intCast(file.len), @ptrCast(&data));
		if (result != c.cgltf_result_success) {
			std.log.err("GLTF Parse error: {s}", .{@errorName(getGltfError(result))});
			return getGltfError(result);
		}

		defer c.cgltf_free(@ptrCast(data));

		result = c.cgltf_load_buffers(&options, @ptrCast(data), "data:application/octet-stream");
		if (result != c.cgltf_result_success) {
			std.log.err("GLTF Load buffers error: {s}", .{@errorName(getGltfError(result))});
			return getGltfError(result);
		}

		result = c.cgltf_validate(@ptrCast(data));
		if (result != c.cgltf_result_success) {
			std.log.err("GLTF Validation error: {s}", .{@errorName(getGltfError(result))});
			return getGltfError(result);
		}

		var vertices: main.List(Vertex) = .empty;
		defer vertices.deinit(main.stackAllocator);
		var indices: main.List(u32) = .empty;
		defer indices.deinit(main.stackAllocator);
		if (data.nodes_count == 0) return error.NoTriangles;
		if (data.nodes_count > std.math.maxInt(u16)) return error.TooManyNodes;
		const remap = main.stackAllocator.alloc(?u16, data.nodes_count);
		defer main.stackAllocator.free(remap);
		@memset(remap, null);

		const NodeRemap = struct {
			depth: u16,
			gltfNodeIndex: u16,

			pub fn compareDepth(_: void, lhs: @This(), rhs: @This()) bool {
				return lhs.depth < rhs.depth;
			}
		};
		var nodeDepthRemap: main.List(NodeRemap) = .empty;
		defer nodeDepthRemap.deinit(main.stackAllocator);

		var nodeIdx: u16 = 0;
		for (data.nodes, 0..data.nodes_count) |node, gltfNodeIdx| {
			if (node.has_matrix != 0) return error.UnsupportedNodeMatrix;
			if (node.children_count == 0 and (node.mesh == null or node.parent != null)) continue;
			nodeDepthRemap.append(main.stackAllocator, .{
				.depth = getHierarchyDepth(node),
				.gltfNodeIndex = @intCast(gltfNodeIdx),
			});

			nodeIdx += 1;
		}
		const nodeCount = nodeIdx;

		std.mem.sort(NodeRemap, nodeDepthRemap.items, {}, NodeRemap.compareDepth);

		self.nodes = main.worldArena.alloc(Node, nodeCount);
		self.nodeParents = main.worldArena.alloc(?u16, nodeCount);
		@memset(self.nodeParents, null);
		self.nodePivots = main.worldArena.alloc(Mat4f, nodeCount);

		for (nodeDepthRemap.items, 0..) |nodeRemap, i| {
			const node = data.nodes[nodeRemap.gltfNodeIndex];

			remap[nodeRemap.gltfNodeIndex] = @intCast(i);
			// Names are optional animation labels. Parent links use glTF node identity.
			if (node.name != null) {
				const name = std.mem.span(node.name);
				if (name.len != 0 and !self.nodeIndexMap.contains(name)) {
					try self.nodeIndexMap.put(main.worldArena.dupe(u8, name), @intCast(i));
				}
			}

			var pivotMat = Mat4f.translation(self.coordinateSystem.convertVec(node.translation, @splat(0)));
			pivotMat = pivotMat.mul(Mat4f.rotationQuat(self.coordinateSystem.convertQuat(node.rotation)));
			pivotMat = pivotMat.mul(Mat4f.scale(self.coordinateSystem.convertScale(node.scale)));

			self.nodes[i] = Node{};
			self.nodePivots[i] = pivotMat;
		}

		for (nodeDepthRemap.items, 0..) |nodeRemap, i| {
			const node = data.nodes[nodeRemap.gltfNodeIndex];
			if (node.parent == null) continue;

			const parent = remap[c.cgltf_node_index(data, node.parent)] orelse return error.InvalidNodeParent;
			if (parent >= i) return error.InvalidNodeParent;
			self.nodeParents[i] = parent;
		}

		for (data.nodes[0..data.nodes_count], 0..) |node, i| {
			if (node.mesh == null or node.mesh.*.primitives_count == 0) continue;
			// A root mesh or a mesh with children already has its transform in nodePivots.
			var finalMat = Mat4f.identity();
			const parentNodeID = remap[i] orelse blk: {
				if (node.parent == null) return error.InvalidNodeParent;
				finalMat = Mat4f.translation(self.coordinateSystem.convertVec(node.translation, @splat(0)));
				finalMat = finalMat.mul(Mat4f.rotationQuat(self.coordinateSystem.convertQuat(node.rotation)));
				finalMat = finalMat.mul(Mat4f.scale(self.coordinateSystem.convertScale(node.scale)));
				break :blk remap[c.cgltf_node_index(data, node.parent)] orelse return error.InvalidNodeParent;
			};
			for (node.mesh.*.primitives[0..node.mesh.*.primitives_count]) |*primitive| {
				if (primitive.type != c.cgltf_primitive_type_triangles) continue;
				try appendTriangles(main.stackAllocator, primitive, self.coordinateSystem, finalMat, parentNodeID, &vertices, &indices);
			}
		}

		if (vertices.items.len == 0 or indices.items.len == 0) return error.NoTriangles;
		self.vertexArray = .init(Vertex, vertices.items, indices.items);
		self.indexCount = @intCast(indices.items.len);
		self.nodeCount = nodeIdx;
		self.defaultTexture = if (self.texturePath.len != 0) graphics.Texture.initFromFile(self.texturePath) else graphics.Texture.initFromImage(graphics.Image.defaultImage);
	}

	fn getHierarchyDepth(node: c.cgltf_node) u16 {
		var depth: u16 = 0;
		var parent = node.parent;
		while (parent != null) : (parent = parent.*.parent) depth += 1;
		return depth;
	}

	fn appendTriangles(allocator: NeverFailingAllocator, primitive: *const c.cgltf_primitive, system: CoordinateSystem, transform: Mat4f, nodeId: u16, vertices: *main.List(Vertex), indices: *main.List(u32)) !void {
		const positions = c.cgltf_find_accessor(primitive, c.cgltf_attribute_type_position, 0);
		const normals = c.cgltf_find_accessor(primitive, c.cgltf_attribute_type_normal, 0);
		const uvs = c.cgltf_find_accessor(primitive, c.cgltf_attribute_type_texcoord, 0);
		if (positions == null or positions.*.type != c.cgltf_type_vec3) return error.InvalidPositions;
		const count = positions.*.count;
		if (count == 0) return error.InvalidPositions;
		if (normals != null and (normals.*.type != c.cgltf_type_vec3 or normals.*.count != count)) return error.InvalidNormals;
		if (uvs != null and (uvs.*.type != c.cgltf_type_vec2 or uvs.*.count != count)) return error.InvalidTextureCoordinates;
		const source = primitive.indices;
		if (source != null and (source.*.is_sparse != 0 or source.*.buffer_view == null)) return error.UnsupportedIndices;
		const indexCount = if (source == null) count else source.*.count;
		if (indexCount == 0 or indexCount%3 != 0) return error.InvalidTriangleCount;
		// Without normals each triangle needs its own vertices to preserve flat shading.
		const vertexCount = if (normals == null) indexCount else count;
		const base = vertices.items.len;
		if (vertexCount > std.math.maxInt(u32) - base or indexCount > std.math.maxInt(c_int) - indices.items.len) return error.ModelTooLarge;
		const outputIndices = indices.addMany(allocator, indexCount);
		for (outputIndices, 0..) |*out, i| {
			const index = if (source == null) i else c.cgltf_accessor_read_index(source, i);
			if (index >= count) return error.InvalidVertexIndex;
			out.* = @intCast(if (normals == null) index else base + index);
		}
		const output = vertices.addMany(allocator, vertexCount);
		for (output, 0..) |*vertex, i| {
			const v = if (normals == null) outputIndices[i] else i;
			var p: [3]f32 = undefined;
			if (c.cgltf_accessor_read_float(positions, v, &p, 3) == 0) return error.InvalidPositions;
			const converted = system.convertVec(p, @splat(0));
			vertex.pos = vec.xyz(transform.mulVec(.{converted[0], converted[1], converted[2], 1}));
			vertex.nodeId = nodeId;
			vertex.uv = .{0, 0};
			if (uvs != null and c.cgltf_accessor_read_float(uvs, v, &vertex.uv, 2) == 0) return error.InvalidTextureCoordinates;
			if (normals != null) {
				var n: [3]f32 = undefined;
				if (c.cgltf_accessor_read_float(normals, v, &n, 3) == 0) return error.InvalidNormals;
				vertex.normal = system.convertVec(n, @splat(0));
			} else {
				outputIndices[i] = @intCast(base + i);
				if (i%3 == 2) {
					const a: Vec3f = output[i - 2].pos;
					const b: Vec3f = output[i - 1].pos;
					const d: Vec3f = output[i].pos;
					const cross = vec.cross(b - a, d - a);
					const normal = if (vec.lengthSquare(cross) > 0) vec.normalize(cross) else Vec3f{0, 0, 1};
					for (output[i - 2 .. i + 1]) |*corner| corner.normal = normal;
				}
			}
		}
	}

	fn getGltfError(result: c.cgltf_result) error{ DataTooShort, UnknownFormat, InvalidJson, InvalidGltf, InvalidOptions, FileNotFound, IoError, OutOfMemory, LegacyGltf } {
		return switch (result) {
			c.cgltf_result_data_too_short => error.DataTooShort,
			c.cgltf_result_unknown_format => error.UnknownFormat,
			c.cgltf_result_invalid_json => error.InvalidJson,
			c.cgltf_result_invalid_gltf => error.InvalidGltf,
			c.cgltf_result_invalid_options => error.InvalidOptions,
			c.cgltf_result_file_not_found => error.FileNotFound,
			c.cgltf_result_io_error => error.IoError,
			c.cgltf_result_out_of_memory => error.OutOfMemory,
			c.cgltf_result_legacy_gltf => error.LegacyGltf,
			else => error.InvalidGltf,
		};
	}
};

pub const EntityModelIndex = struct {
	index: u32,
	pub fn get(self: EntityModelIndex) *EntityModel {
		std.debug.assert(entityModels.items.len > self.index);
		return &entityModels.items[self.index];
	}
};

pub var playerEntityModels: main.List(EntityModelIndex) = .empty;

pub var reverseIndices: std.StringHashMapUnmanaged(EntityModelIndex) = .{};
pub var entityModels: main.List(EntityModel) = .empty;

pub fn register(assetFolder: []const u8, entityModelId: []const u8, zon: ZonElement) EntityModelIndex {
	const index = EntityModelIndex{.index = @intCast(entityModels.items.len)};
	entityModels.append(main.worldArena, EntityModel.init(assetFolder, entityModelId, index, zon));
	reverseIndices.put(main.worldArena.allocator, entityModelId, index) catch unreachable;
	return index;
}
pub fn reset() void {
	for (entityModels.items) |*model| {
		model.deinit();
	}
	entityModels = .empty;
	reverseIndices = .{};
	playerEntityModels = .empty;
}

pub fn getById(id: []const u8) ?EntityModelIndex {
	if (reverseIndices.get(id)) |result| {
		return result;
	}
	return null;
}
pub fn default() EntityModelIndex {
	if (reverseIndices.get("cubyz:missing")) |result| {
		return result;
	}
	@panic("Not even cubyz:missing is available to fallback to!");
}
pub fn loadModelsAndTexture() void {
	const fallback = getById("cubyz:missing");
	for (entityModels.items) |*value| {
		var loaded = value.*;
		loaded.loadModelAndTexture() catch |err| {
			std.log.warn("Could not load entity model {s}: {s}", .{value.entityModelId, @errorName(err)});
			continue;
		};
		value.* = loaded;
	}
	// Share the fallback metadata without duplicating GPU ownership. If that asset also failed, skip drawing the model.
	const missing = (fallback orelse return).get();
	if (missing.vertexArray == null) return;
	for (entityModels.items) |*value| {
		if (value.vertexArray != null) continue;
		value.nodes = missing.nodes;
		value.nodeParents = missing.nodeParents;
		value.nodePivots = missing.nodePivots;
		value.nodeIndexMap = missing.nodeIndexMap;
		value.nodeCount = missing.nodeCount;
		value.height = missing.height;
		value.fallbackModel = fallback;
	}
}

test "non-indexed entity triangles supply flat normals and default UVs" {
	var points = [_][3]f32{.{0, 0, 0}, .{1, 0, 0}, .{0, 1, 0}};
	var view = c.cgltf_buffer_view{.data = &points, .size = @sizeOf(@TypeOf(points))};
	var positions = c.cgltf_accessor{
		.type = c.cgltf_type_vec3,
		.component_type = c.cgltf_component_type_r_32f,
		.buffer_view = &view,
		.stride = @sizeOf([3]f32),
		.count = points.len,
	};
	var attribute = c.cgltf_attribute{.type = c.cgltf_attribute_type_position, .data = &positions};
	const triangle = c.cgltf_primitive{.type = c.cgltf_primitive_type_triangles, .attributes = &attribute, .attributes_count = 1};
	var vertices: main.List(EntityModel.Vertex) = .empty;
	defer vertices.deinit(main.globalAllocator);
	var indices: main.List(u32) = .empty;
	defer indices.deinit(main.globalAllocator);
	for (0..2) |_| {
		try EntityModel.appendTriangles(main.globalAllocator, &triangle, .right_handed_z_up, Mat4f.identity(), 7, &vertices, &indices);
	}
	try std.testing.expectEqualSlices(u32, &.{0, 1, 2, 3, 4, 5}, indices.items);
	for (vertices.items) |vertex| {
		try std.testing.expectEqualSlices(f32, &.{0, 0, 1}, &vertex.normal);
		try std.testing.expectEqualSlices(f32, &.{0, 0}, &vertex.uv);
		try std.testing.expectEqual(@as(u32, 7), vertex.nodeId);
	}

	positions.count = 2;
	try std.testing.expectError(error.InvalidTriangleCount, EntityModel.appendTriangles(main.globalAllocator, &triangle, .right_handed_z_up, Mat4f.identity(), 0, &vertices, &indices));
	attribute.type = c.cgltf_attribute_type_normal;
	try std.testing.expectError(error.InvalidPositions, EntityModel.appendTriangles(main.globalAllocator, &triangle, .right_handed_z_up, Mat4f.identity(), 0, &vertices, &indices));
}
