const std = @import("std");

const main = @import("main");
const random = main.random;
const ZonElement = main.ZonElement;
const terrain = main.server.terrain;
const CaveBiomeMapView = terrain.cave_biome_map.CaveBiomeMapView;
const CaveMapView = terrain.cave_map.CaveMapView;
const SimpleStructureModel = terrain.structures.SimpleStructureModel;
const GenerationMode = SimpleStructureModel.GenerationMode;
const vec = main.vec;
const Vec3d = vec.Vec3d;
const Vec3f = vec.Vec3f;
const Vec3i = vec.Vec3i;
const NeverFailingAllocator = main.heap.NeverFailingAllocator;

pub const id = "cubyz:template_generator";

pub const generationMode = .floor;

pub fn loadModels(parameters: ZonElement, result: *main.ListManaged(SimpleStructureModel)) ?void {
	const arena = main.stackAllocator.createArena();
	defer main.stackAllocator.destroyArena(arena);

	const template = parameters.getChild("template").clone(arena);

	if (template != .object) {
		std.log.err("template_generator requires \"template\" field of struct type", .{});
		return null;
	}

	const keyZons = parameters.getChild("keys").toSlice();
	if (keyZons.len == 0) {
		std.log.err("template_generator requires \"keys\" array of at least one key to modify in the template struct", .{});
		return null;
	}
	const keys: [][]const u8 = arena.alloc([]const u8, keyZons.len);
	for (keyZons, 0..) |key, i| {
		keys[i] = key.as([]const u8) orelse {
			std.log.err("All entries in \"keys\" array must be strings, found {s} at index {}", .{@tagName(key), i});
			return null;
		};
	}

	const valueZons = parameters.getChild("values").toSlice();
	if (valueZons.len == 0) {
		std.log.err("template_generator requires \"values\" array containing at least one value per specified key.", .{});
		return null;
	}
	const values: [][]const ZonElement = arena.alloc([]const ZonElement, valueZons.len);
	for (0..valueZons.len) |i| {
		const valueTuple = valueZons[i].toSlice();
		if (valueTuple.len != keys.len) {
			std.log.err("All tuples in the \"values\" array must have the same length as the specified \"keys\" ({}). Value tuple at index {} has length {}.", .{keys.len, i, valueTuple.len});
			return null;
		}
		values[i] = valueTuple;
	}

	for (0..values.len) |i| {
		for (0..keys.len) |j| {
			template.put(keys[j], values[i][j].clone(arena));
		}
		SimpleStructureModel.initModels(template, result) orelse return null;
	}
}

pub fn generate(_: *anyopaque, _: GenerationMode, _: i32, _: i32, _: i32, _: *main.chunk.ServerChunk, _: CaveMapView, _: CaveBiomeMapView, _: *u64, _: bool) void {
	unreachable;
}
