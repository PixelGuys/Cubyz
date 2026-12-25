const std = @import("std");

const main = @import("main");
const random = main.random;
const ZonElement = main.ZonElement;
const terrain = main.server.terrain;
const CaveBiomeMapView = terrain.CaveBiomeMap.CaveBiomeMapView;
const CaveMapView = terrain.CaveMap.CaveMapView;
const SimpleStructureModel = terrain.structures.SimpleStructureModel;
const GenerationMode = SimpleStructureModel.GenerationMode;
const vec = main.vec;
const Vec3d = vec.Vec3d;
const Vec3f = vec.Vec3f;
const Vec3i = vec.Vec3i;
const NeverFailingAllocator = main.heap.NeverFailingAllocator;

pub const id = "cubyz:random_combination";

pub const generationMode = .floor;

const RandomCombination = struct {
	children: []const SimpleStructureModel,
	minVariants: u32,
	seed: u32,
	multiChance: f32,
	diminishingChance: f32,
};

pub fn loadModel(parameters: ZonElement) ?*RandomCombination {
	const childrenZon = parameters.getChild("children").toSlice();
	if (childrenZon.len == 0) {
		std.log.err("random_combination generator requires a non-empty \"children\" array.", .{});
		return null;
	}
	var children: main.ListManaged(SimpleStructureModel) = .init(main.stackAllocator);
	defer children.deinit();
	for (childrenZon) |childZon| {
		SimpleStructureModel.initModels(childZon, &children) orelse return null;
	}

	const minVariants = parameters.get(u32, "minVariants") orelse 1;
	if (minVariants == 0 or minVariants > children.items.len) {
		std.log.err("Invalid parameter for \"minVariants\" (={}), must be at most \"children\".len (={})", .{minVariants, children.items.len});
		return null;
	}
	const seed = parameters.get(u32, "seed") orelse {
		std.log.err("random_combination generator requires a \"seed\" field.", .{});
		return null;
	};
	const self = main.worldArena.create(RandomCombination);
	self.* = .{
		.children = main.worldArena.dupe(SimpleStructureModel, children.items),
		.minVariants = minVariants,
		.seed = seed,
		.multiChance = parameters.get(f32, "multiChance") orelse 0.5,
		.diminishingChance = parameters.get(f32, "diminishingChance") orelse 0.5,
	};
	return self;
}

pub fn generate(self: *RandomCombination, _: GenerationMode, x: i32, y: i32, z: i32, chunk: *main.chunk.ServerChunk, caveMap: CaveMapView, caveBiomeMap: CaveBiomeMapView, parentSeed: *u64, isCeiling: bool) void {
	var variantSeed: u64 = undefined;
	_ = caveBiomeMap.getBiomeAndSeed(x, y, z, true, &variantSeed);
	variantSeed ^= self.seed;

	var numberOfVariants: u32 = self.minVariants;
	var remainingChance: f32 = self.multiChance;
	if (random.nextFloat(&variantSeed) < remainingChance and numberOfVariants <= self.children.len) {
		remainingChance *= self.diminishingChance;
		numberOfVariants += 1;
	}
	if (numberOfVariants == 0) return;
	if (numberOfVariants == 1) {
		const chosenStructure = self.children[random.nextIntBounded(u32, &variantSeed, @intCast(self.children.len))];
		chosenStructure.generate(x, y, z, chunk, caveMap, caveBiomeMap, parentSeed, isCeiling);
		return;
	}

	const chosenStructureIndex = random.nextIntBounded(u32, parentSeed, numberOfVariants);
	var structureIndices: []u32 = main.stackAllocator.alloc(u32, chosenStructureIndex);
	defer main.stackAllocator.free(structureIndices);
	for (0..chosenStructureIndex) |i| {
		structureIndices[i] = random.nextIntBounded(u32, &variantSeed, @intCast(self.children.len - i));
	}
	var chosenStructure = random.nextIntBounded(u32, &variantSeed, @intCast(self.children.len - chosenStructureIndex));
	for (0..chosenStructureIndex) |i| {
		if (chosenStructure >= structureIndices[chosenStructureIndex - 1 - i]) {
			chosenStructure += 1;
		}
	}

	self.children[chosenStructure].generate(x, y, z, chunk, caveMap, caveBiomeMap, parentSeed, isCeiling);
}
