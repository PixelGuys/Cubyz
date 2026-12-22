const std = @import("std");

const main = @import("main");
const random = main.random;
const ZonElement = main.ZonElement;
const terrain = main.server.terrain;
const cave_biome_mapFragment = terrain.cave_biome_map.cave_biome_mapFragment;
const Biome = terrain.biomes.Biome;
const Vec3i = main.vec.Vec3i;

// Generates the climate map using a fluidynamics simulation, with a circular heat distribution.

pub const id = "cubyz:random_biome";

pub const priority = 1024;

pub const generatorSeed = 765893678349;

pub const defaultState = .enabled;

pub fn init(parameters: ZonElement) void {
	_ = parameters;
}

pub fn generate(map: *cave_biome_mapFragment, worldSeed: u64) void {
	const marginDiv = 1024;
	const marginMulPositive: comptime_int = comptime cave_biome_mapFragment.rotateInverse(.{marginDiv, 0, marginDiv})[2];
	const marginMulNegative: comptime_int = comptime cave_biome_mapFragment.rotateInverse(.{0, marginDiv, 0})[2];

	var seed = random.initSeed3D(worldSeed, .{map.pos.wx, map.pos.wy, map.pos.wz});
	var z: u31 = 0;
	while (z < cave_biome_mapFragment.caveBiomeMapSize) : (z += cave_biome_mapFragment.caveBiomeSize) {
		var x: u31 = 0;
		while (x < cave_biome_mapFragment.caveBiomeMapSize) : (x += cave_biome_mapFragment.caveBiomeSize) {
			var y: u31 = 0;
			while (y < cave_biome_mapFragment.caveBiomeMapSize) : (y += cave_biome_mapFragment.caveBiomeSize) {
				const pos: main.vec.Vec3i = .{map.pos.wx + x, map.pos.wy + y, map.pos.wz + z};
				for (0..2) |_map| {
					const offset: Vec3i = @splat(if (_map == 0) 0 else cave_biome_mapFragment.caveBiomeSize/2);
					const biomeWorldPos = cave_biome_mapFragment.rotateInverse(pos + offset);
					const caveLayer = terrain.cave_layers.getLayer(biomeWorldPos[2]);
					while (true) {
						const biome = caveLayer.biomes.sample(&seed).*;
						if (biome.minHeight < biomeWorldPos[2] + cave_biome_mapFragment.caveBiomeSize*marginMulPositive/marginDiv and biome.maxHeight > biomeWorldPos[2] + cave_biome_mapFragment.caveBiomeSize*marginMulNegative/marginDiv) {
							const index = cave_biome_mapFragment.getIndex(x, y, z);
							map.biomeMap[index][_map] = biome;
							break;
						}
					}
				}
			}
		}
	}
}
