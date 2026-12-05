const std = @import("std");

const main = @import("main");
const random = main.random;
const ZonElement = main.ZonElement;
const terrain = main.server.terrain;
const CaveBiomeMapView = terrain.CaveBiomeMap.CaveBiomeMapView;
const CaveMapView = terrain.CaveMap.CaveMapView;
const GenerationMode = terrain.structures.SimpleStructureModel.GenerationMode;

pub const id = "cubyz:crystal";
pub const generationMode = .underground;

const Crystal = @This();
const surfaceDist = 2;
const ThicknessType = enum { taper, constant };

block: main.blocks.Block,
minLength: f32,
maxLength: f32,
minSpikes: f32,
maxSpikes: f32,
baseThickness: f32,
thicknessType: ThicknessType,

pub fn loadModel(parameters: ZonElement) ?*Crystal {
	const self = main.worldArena.create(Crystal);
	self.* = .{
		.block = main.blocks.parseBlock(parameters.get([]const u8, "block") orelse "cubyz:glow_crystal/white"),
		.minLength = parameters.get(f32, "min_length") orelse 8,
		.maxLength = parameters.get(f32, "max_length") orelse 32,
		.minSpikes = parameters.get(f32, "min_spikes") orelse 4,
		.maxSpikes = parameters.get(f32, "max_spikes") orelse 8,
		.baseThickness = parameters.get(f32, "base_thickness") orelse 12,
		.thicknessType = parameters.get(ThicknessType, "thickness_type") orelse ThicknessType.taper,
	};
	std.log.info("Loaded Crystal", .{});
	return self;
}

pub fn generate(self: *Crystal, _: GenerationMode, _: i32, _: i32, _: i32, chunk: *main.chunk.ServerChunk, caveMap: CaveMapView, biomeMap: CaveBiomeMapView, seed: *u64, _: bool) void {
	if (chunk.super.pos.voxelSize > 2) return;
	const size = chunk.super.width;
	// Generate caves from all nearby chunks:
	var x = chunk.super.pos.wx -% main.chunk.chunkSize;
	while (x != chunk.super.pos.wx +% size +% main.chunk.chunkSize) : (x +%= main.chunk.chunkSize) {
		var y = chunk.super.pos.wy -% main.chunk.chunkSize;
		while (y != chunk.super.pos.wy +% size +% main.chunk.chunkSize) : (y +%= main.chunk.chunkSize) {
			var z = chunk.super.pos.wz -% main.chunk.chunkSize;
			while (z != chunk.super.pos.wz +% size +% main.chunk.chunkSize) : (z +%= main.chunk.chunkSize) {
				var seed_ = random.initSeed3D(seed.*, .{x, y, z});
				considerCoordinates(self, x, y, z, chunk, caveMap, biomeMap, &seed_);
			}
		}
	}
}

fn distSqr(x: f32, y: f32, z: f32) f32 {
	return x*x + y*y + z*z;
}

fn considerCrystal(self: *Crystal, x: i32, y: i32, z: i32, chunk: *main.chunk.ServerChunk, seed: *u64) void {
	const relX: f32 = @floatFromInt(x -% chunk.super.pos.wx);
	const relY: f32 = @floatFromInt(y -% chunk.super.pos.wy);
	const relZ: f32 = @floatFromInt(z -% chunk.super.pos.wz);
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
								const oldBlock: main.blocks.Block = chunk.getBlock(x3, y3, z3);
								if (oldBlock.typ == 0 or oldBlock.degradable()) {
									chunk.updateBlockInGeneration(x3, y3, z3, self.block);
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

fn considerCoordinates(self: *Crystal, x: i32, y: i32, z: i32, chunk: *main.chunk.ServerChunk, caveMap: CaveMapView, _: CaveBiomeMapView, seed: *u64) void {
	const oldSeed = seed.*;
	random.scrambleSeed(seed);
	var differendColors: u32 = 1;
	if (random.nextInt(u1, seed) != 0) {
		// ¹⁄₄ Chance that a cave has multiple crystals.
		while (random.nextInt(u1, seed) != 0 and differendColors < 32) {
			differendColors += 1; // Exponentially diminishing chance to have more differend crystals per cavern.
		}
	}
	// Spawn the crystals using the old position specific seed:
	seed.* = oldSeed;
	// Choose some in world coordinates to start generating:
	const worldX = x + random.nextIntBounded(u31, seed, main.chunk.chunkSize);
	const worldY = y + random.nextIntBounded(u31, seed, main.chunk.chunkSize);
	const worldZ = z + random.nextIntBounded(u31, seed, main.chunk.chunkSize);
	const relX = worldX -% chunk.super.pos.wx;
	const relY = worldY -% chunk.super.pos.wy;
	const relZ = worldZ -% chunk.super.pos.wz;
	if (caveMap.isSolid(relX, relY, relZ)) { // Only start crystal in solid blocks
		// Only start crystal when they are close to the surface (±SURFACE_DIST blocks)
		if ((worldX - x >= surfaceDist and !caveMap.isSolid(relX - surfaceDist, relY, relZ)) or (worldX - x < main.chunk.chunkSize - surfaceDist and !caveMap.isSolid(relX + surfaceDist, relY, relZ)) or (worldY - y >= surfaceDist and !caveMap.isSolid(relX, relY - surfaceDist, relZ)) or (worldY - y < main.chunk.chunkSize - surfaceDist and !caveMap.isSolid(relX, relY + surfaceDist, relZ)) or (worldZ - z >= surfaceDist and !caveMap.isSolid(relX, relY, relZ - surfaceDist)) or (worldZ - z < main.chunk.chunkSize - surfaceDist and !caveMap.isSolid(relX, relY, relZ + surfaceDist))) {
			// Generate the crystal:
			considerCrystal(self, worldX, worldY, worldZ, chunk, seed);
		}
	}
}
