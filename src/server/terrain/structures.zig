const std = @import("std");

const main = @import("main");
const ZonElement = main.ZonElement;
const NeverFailingAllocator = main.heap.NeverFailingAllocator;
const ServerChunk = main.chunk.ServerChunk;
const terrain = main.server.terrain;
const Assets = main.assets.Assets;
const biomes = main.server.terrain.biomes;
const Tag = main.Tag;

pub const simple_structures = @import("simple_structures/_list.zig");

pub const SimpleStructureModel = struct { // MARK: SimpleStructureModel
	pub const GenerationMode = enum {
		floor,
		ceiling,
		floor_and_ceiling,
		air,
		underground,
		water_surface,
	};
	const VTable = struct {
		loadModel: ?*const fn (parameters: ZonElement) ?*anyopaque,
		loadModels: ?*const fn (parameters: ZonElement, result: *main.ListManaged(SimpleStructureModel)) ?void,
		selectModel: ?*const fn (self: *anyopaque, biomeSeed: u64, instanceSeed: *u64) *const SimpleStructureModel,
		generate: *const fn (self: *anyopaque, generationMode: GenerationMode, x: i32, y: i32, z: i32, chunk: *ServerChunk, caveMap: terrain.cave_map.CaveMapView, biomeMap: terrain.cave_biome_map.CaveBiomeMapView, seed: *u64, isCeiling: bool) void,
		hashFunction: *const fn (self: *anyopaque) u64,
		generationMode: GenerationMode,
	};

	vtable: VTable,
	data: *anyopaque,
	chance: f32,
	priority: f32,
	generationMode: GenerationMode,

	pub fn initModels(parameters: ZonElement, result: *main.ListManaged(SimpleStructureModel)) ?void {
		const id = parameters.get([]const u8, "id") orelse "";
		const vtable = modelRegistry.get(id) orelse {
			std.log.err("Couldn't find structure model with id {s}", .{id});
			return null;
		};
		if (vtable.loadModel) |loadModel| {
			const vtableModel = loadModel(parameters) orelse {
				std.log.err("Error occurred while loading structure with id '{s}'. Dropping model from biome.", .{id});
				return null;
			};
			result.append(SimpleStructureModel{
				.vtable = vtable,
				.data = vtableModel,
				.chance = parameters.get(f32, "chance") orelse 0.1,
				.priority = parameters.get(f32, "priority") orelse 1,
				.generationMode = std.meta.stringToEnum(GenerationMode, parameters.get([]const u8, "generationMode") orelse "") orelse vtable.generationMode,
			});
		}
		if (vtable.loadModels) |loadModels| {
			loadModels(parameters, result) orelse {
				std.log.err("Error occurred while loading structures with id '{s}'. Dropping models from biome.", .{id});
				return null;
			};
		}
	}

	pub fn selectModel(self: *const SimpleStructureModel, biomeSeed: u64, instanceSeed: *u64) *const SimpleStructureModel {
		if (self.vtable.selectModel) |selectModelFn| {
			return selectModelFn(self.data, biomeSeed, instanceSeed);
		}
		return self;
	}

	pub fn generate(self: SimpleStructureModel, x: i32, y: i32, z: i32, chunk: *ServerChunk, caveMap: terrain.cave_map.CaveMapView, biomeMap: terrain.cave_biome_map.CaveBiomeMapView, seed: *u64, isCeiling: bool) void {
		self.vtable.generate(self.data, self.generationMode, x, y, z, chunk, caveMap, biomeMap, seed, isCeiling);
	}

	const modelRegistry: std.StaticStringMap(VTable) = .initComptime(blk: {
		const decls = @typeInfo(simple_structures).@"struct".decl_names;
		var generators: [decls.len]struct { []const u8, VTable } = undefined;
		for (0..decls.len) |i| {
			const Generator = @field(simple_structures, decls[i]);
			generators[i] = .{Generator.id, .{
				.loadModel = if (@hasDecl(Generator, "loadModel")) main.meta.castFunctionReturnToOptionalAnyopaque(Generator.loadModel) else null,
				.loadModels = if (@hasDecl(Generator, "loadModels")) Generator.loadModels else null,
				.selectModel = if (@hasDecl(Generator, "selectModel")) main.meta.castFunctionSelfToAnyopaque(Generator.selectModel) else null,
				.generate = main.meta.castFunctionSelfToAnyopaque(Generator.generate),
				.hashFunction = main.meta.castFunctionSelfToAnyopaque(struct {
					fn hash(ptr: *Generator) u64 {
						return biomes.hashGeneric(ptr.*);
					}
				}.hash),
				.generationMode = Generator.generationMode,
			}};
		}
		break :blk generators;
	});
};

pub const StructureTable = struct {
	id: []const u8,
	tags: []const Tag,
	structures: []const SimpleStructureModel = &.{},
	pub fn init(id: []const u8, zon: ZonElement) StructureTable {
		var structureTable: StructureTable = .{
			.id = main.worldArena.dupe(u8, id),
			.tags = Tag.loadTagsFromZon(main.worldArena, zon.getChild("tags")),
		};
		const tableChance: ?f32 = zon.get(f32, "chance");
		var structureList: main.ListManaged(SimpleStructureModel) = .init(main.stackAllocator);
		defer structureList.deinit();

		const structures = zon.getChild("structures");

		var totalChance: f32 = 0.0;
		for (structures.toSlice()) |elem| {
			SimpleStructureModel.initModels(elem, &structureList) orelse {};
		}
		for (structureList.items) |structure| {
			totalChance += structure.chance;
		}
		if (totalChance == 0) {
			std.log.err("Invalid structure chance in table {s}. Adding table without its structures.", .{structureTable.id});
			return structureTable;
		}

		if (tableChance) |chance| {
			for (structureList.items) |*structure| {
				structure.chance /= totalChance;
				structure.chance *= chance;
			}
		}

		structureTable.structures = main.worldArena.dupe(SimpleStructureModel, structureList.items);
		return structureTable;
	}
};

var finishedLoading: bool = false;
var structureTables: main.List(StructureTable) = .empty;
var structureTablesById: std.StringHashMapUnmanaged(*StructureTable) = .{};

fn register(id: []const u8, zon: ZonElement) void {
	const structureTable = StructureTable.init(id, zon);
	structureTables.append(main.worldArena, structureTable);
	std.log.debug("Registered structure table: '{s}'", .{id});
}

pub fn registerStructureTables(structures: *Assets.ZonHashMap) void {
	var iterator = structures.iterator();
	while (iterator.next()) |entry| {
		register(entry.key_ptr.*, entry.value_ptr.*);
	}
	finishLoading();
}
fn compareStructureTables(_: void, lhs: StructureTable, rhs: StructureTable) bool {
	return std.ascii.orderIgnoreCase(lhs.id, rhs.id) == .gt;
}

pub fn finishLoading() void {
	std.debug.assert(!finishedLoading);
	finishedLoading = true;

	std.mem.sort(StructureTable, structureTables.items, {}, compareStructureTables);
	structureTablesById.ensureTotalCapacity(main.worldArena.allocator, @intCast(structureTables.items.len)) catch unreachable;
	for (structureTables.items) |*structureTable| {
		structureTablesById.putAssumeCapacity(structureTable.id, structureTable);
	}
}

pub fn getById(id: []const u8) ?*StructureTable {
	std.debug.assert(finishedLoading);
	return structureTablesById.get(id);
}

pub fn getSlice() []StructureTable {
	return structureTables.items;
}

pub fn reset() void {
	finishedLoading = false;
	structureTables = .empty;
	structureTablesById = .{};
}
