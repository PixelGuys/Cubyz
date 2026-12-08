const std = @import("std");

const main = @import("main");
const random = main.random;
const ZonElement = main.ZonElement;
const terrain = main.server.terrain;
const CaveBiomeMapView = terrain.CaveBiomeMap.CaveBiomeMapView;
const CaveMapView = terrain.CaveMap.CaveMapView;
const GenerationMode = terrain.structures.SimpleStructureModel.GenerationMode;
const Block = main.blocks.Block;
pub const id = "cubyz:crystal";
pub const generationMode = .underground;

const Crystal = @This();
const surfaceDist: i32 = 2;
const ThicknessType = enum { taper, constant };
const MultiblockType = enum { useSpecifiedAmount, exponentialDecay };

blocks: []Block,
minLength: f32,
maxLength: f32,
minSpikes: f32,
maxSpikes: f32,
baseThickness: f32,
thicknessType: ThicknessType,
multiblockType: MultiblockType,
multiblockAmount: u32,

pub fn loadModel(parameters: ZonElement) ?*Crystal {
	const self = main.worldArena.create(Crystal);
	self.* = .{
		.blocks = blk: {
			const blockZons = parameters.getChild("blocks").toSlice();
			if (blockZons.len == 0) {
				std.log.err("'blocks' field of crystal cannot be empty.", .{});
				return null;
			}
			const output = main.worldArena.alloc(Block, blockZons.len);
			for (blockZons, output) |zon, *block| {
				block.* = main.blocks.parseBlock(zon.as([]const u8) orelse {
					std.log.err("Got unknown entry in crystal block list: found {s}, expected string", .{@tagName(zon)});
					return null;
				});
			}
			break :blk output;
		},
		.multiblockType = parameters.get(MultiblockType, "multiblock_type") orelse MultiblockType.exponentialDecay,
		.multiblockAmount = parameters.get(u32, "multiblock_amount") orelse @as(u32, @intCast(self.blocks.len + 1)),
		.minLength = parameters.get(f32, "min_length") orelse 8,
		.maxLength = parameters.get(f32, "max_length") orelse 32,
		.minSpikes = parameters.get(f32, "min_spikes") orelse 4,
		.maxSpikes = parameters.get(f32, "max_spikes") orelse 8,
		.baseThickness = parameters.get(f32, "base_thickness") orelse 12,
		.thicknessType = parameters.get(ThicknessType, "thickness_type") orelse ThicknessType.taper,
	};
	if (self.multiblockAmount <= 0) std.log.err("multiblock_amount must be > 0", .{});
	if (self.minLength <= 0) std.log.err("min_length must be > 0", .{});
	if (self.maxLength <= 0) std.log.err("max_length must be > 0", .{});
	if (self.maxLength < self.minLength) std.log.err("max_length must be >= min_length", .{});

	if (self.minSpikes <= 0) std.log.err("min_spikes must be > 0", .{});
	if (self.maxSpikes <= 0) std.log.err("max_spikes must be > 0", .{});
	if (self.maxSpikes < self.minSpikes) std.log.err("max_spikes must be >= min_spikes", .{});

	if (self.multiblockAmount <= 0) std.log.err("multiblock_amount must be > 0", .{});
	if (self.multiblockAmount > self.blocks.len + 1) {
		std.log.warn("multiblock_amount was lowered to block count. On crystal structure.", .{});
		self.multiblockAmount = @as(u32, @intCast(self.blocks.len + 1));
	}

	std.log.info("Loaded Crystal", .{});

	return self;
}

pub fn generate(self: *Crystal, _: GenerationMode, x: i32, y: i32, z: i32, chunk: *main.chunk.ServerChunk, caveMap: CaveMapView, biomeMap: CaveBiomeMapView, seed: *u64, _: bool) void {
	const relX: f32 = @floatFromInt(chunk.startIndex(x));
	const relY: f32 = @floatFromInt(chunk.startIndex(y));
	const relZ: f32 = @floatFromInt(chunk.startIndex(z));
	const nearAir = (@as(i32, (@intFromFloat(relX))) >= surfaceDist and !caveMap.isSolid(@as(i32, (@intFromFloat(relX))) - surfaceDist, @as(i32, (@intFromFloat(relY))), @as(i32, (@intFromFloat(relZ))))) or
		(@as(i32, (@intFromFloat(relX))) < main.chunk.chunkSize - surfaceDist and !caveMap.isSolid(@as(i32, (@intFromFloat(relX))) + surfaceDist, @as(i32, (@intFromFloat(relY))), @as(i32, (@intFromFloat(relZ))))) or
		(@as(i32, (@intFromFloat(relY))) >= surfaceDist and !caveMap.isSolid(@as(i32, (@intFromFloat(relX))), @as(i32, (@intFromFloat(relY))) - surfaceDist, @as(i32, (@intFromFloat(relZ))))) or
		(@as(i32, (@intFromFloat(relY))) < main.chunk.chunkSize - surfaceDist and !caveMap.isSolid(@as(i32, (@intFromFloat(relX))), @as(i32, (@intFromFloat(relY))) + surfaceDist, @as(i32, (@intFromFloat(relZ))))) or
		(@as(i32, (@intFromFloat(relZ))) >= surfaceDist and !caveMap.isSolid(@as(i32, (@intFromFloat(relX))), @as(i32, (@intFromFloat(relY))), @as(i32, (@intFromFloat(relZ))) - surfaceDist)) or
		(@as(i32, (@intFromFloat(relZ))) < main.chunk.chunkSize - surfaceDist and !caveMap.isSolid(@as(i32, (@intFromFloat(relX))), @as(i32, (@intFromFloat(relY))), @as(i32, (@intFromFloat(relZ))) + surfaceDist));
	if (!nearAir) return;

	const oldSeed = seed.*;
	_ = biomeMap.getBiomeAndSeed(main.chunk.chunkSize/2, main.chunk.chunkSize/2, main.chunk.chunkSize/2, true, seed);
	random.scrambleSeed(seed);
	var differendColors: u32 = 1;
	if (self.multiblockType == .exponentialDecay) {
		if (random.nextInt(u1, seed) != 0) {
			// ¹⁄₄ Chance that a cave has multiple crystals.
			while (random.nextInt(u1, seed) != 0 and differendColors < self.multiblockAmount - 1) {
				differendColors += 1; // Exponentially diminishing chance to have more differend crystals per cavern.
			}
		}
	} else if (self.multiblockType == .useSpecifiedAmount) {
		differendColors = self.multiblockAmount - 1;
	}
	var blocks: main.List(Block) = .empty;
	for (0..differendColors) |_| {
		blocks.append(main.stackAllocator, self.blocks[random.nextIntBounded(u16, seed, @as(u16, @intCast(self.blocks.len)))]);
	}
	seed.* = oldSeed;
	const block = blocks.items[random.nextIntBounded(u16, seed, @as(u16, @intCast(blocks.items.len)))];
	// Make some crystal spikes in random directions:
	var spikes: f32 = self.minSpikes;
	spikes += random.nextFloat(seed)*(self.maxSpikes - self.minSpikes);
	var _spike: f32 = 0;
	while (_spike < spikes) : (_spike += 1) {
		const length = self.minLength + random.nextFloat(seed)*(self.maxLength - self.minLength);
		// Choose a random direction:
		const theta = 2*std.math.pi*random.nextFloat(seed);
		const phi = std.math.acos(1 - 2*random.nextFloat(seed));
		const delX = @sin(phi)*@cos(theta);
		const delY = @sin(phi)*@sin(theta);
		const delZ = @cos(phi);
		var j: f32 = 0;
		while (j < length) {
			const x2 = relX + delX*j;
			const y2 = relY + delY*j;
			const z2 = relZ + delZ*j;
			var size: f32 = 0;
			if (self.thicknessType == ThicknessType.constant) {
				size = self.baseThickness;
			} else if (self.thicknessType == ThicknessType.taper) {
				size = self.baseThickness*(length - j)/length/spikes;
			}
			const xMin: i32 = @trunc(x2 - size);
			const xMax: i32 = @trunc(x2 + size);
			const yMin: i32 = @trunc(y2 - size);
			const yMax: i32 = @trunc(y2 + size);
			const zMin: i32 = @trunc(z2 - size);
			const zMax: i32 = @trunc(z2 + size);
			var x3: i32 = xMin;
			while (x3 <= xMax) : (x3 += 1) {
				var y3: i32 = yMin;
				while (y3 <= yMax) : (y3 += 1) {
					var z3: i32 = zMin;
					while (z3 <= zMax) : (z3 += 1) {
						const dist = distSqr(@as(f32, @floatFromInt(x3)) - x2, @as(f32, @floatFromInt(y3)) - y2, @as(f32, @floatFromInt(z3)) - z2);
						if (dist < size*size) {
							if (x3 >= 0 and x3 < chunk.super.width and y3 >= 0 and y3 < chunk.super.width and z3 >= 0 and z3 < chunk.super.width) {
								const oldBlock: Block = chunk.getBlock(x3, y3, z3);
								if (oldBlock.typ == 0 or oldBlock.degradable()) {
									chunk.updateBlockInGeneration(x3, y3, z3, block);
								}
							}
						}
					}
				}
			}
			if (size > 2) size = 2;
			j += size/2; // Make sure there are no crystal bits floating in the air.
			if (size < 0.5) break; // Also preventing floating crystal bits.
		}
	}
}

fn distSqr(x: f32, y: f32, z: f32) f32 {
	return x*x + y*y + z*z;
}
