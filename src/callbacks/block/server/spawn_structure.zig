const std = @import("std");

const main = @import("main");
const server = main.server;
const Vec3i = main.vec.Vec3i;
const SbbGen = main.server.terrain.structures.simple_structures.SbbGen;
const SimpleStructureModel = main.server.terrain.biomes.SimpleStructureModel;

sbb: *SbbGen,
spawnChancePerBlockTick: f32,

pub fn init(zon: main.ZonElement, _: main.callbacks.Creator) ?*@This() {
	const result = main.worldArena.create(@This());

	const sbbZon = zon.getChild("sbb");

	const vtableModel = SbbGen.loadModel(sbbZon) orelse {
		std.log.err("Error occurred while loading structure for spawn_structure event", .{});
		return null;
	};
	result.sbb = vtableModel;
	const averageSpawnSeconds = sbbZon.get(f32, "averageSpawnSeconds") orelse {
		std.log.err("Missing field \"averageSpawnSeconds\" for spawn_structure event", .{});
		return null;
	};

	const tickedBlocksInChunkPerSecond = server.world_zig.defaultTickSpeed*server.updatesPerSec;
	const blocksInChunk: f32 = 32*32*32;

	const averageSecondsPerBlockTick = blocksInChunk/tickedBlocksInChunkPerSecond;

	result.spawnChancePerBlockTick = averageSecondsPerBlockTick/averageSpawnSeconds;
	if (result.spawnChancePerBlockTick > 1) {
		std.log.err("spawnChancePerBlockTick is over 100% for spawn_structure event. Increase averageSpawnSeconds to be at least {}", .{averageSecondsPerBlockTick});
	}

	return result;
}

pub fn run(self: *@This(), params: main.callbacks.ServerBlockCallback.Params) main.callbacks.Result {

	// copied from SimpleStructureGen.generate.
	const randomValue = main.random.nextFloat(&main.seed);
	if (randomValue < self.spawnChancePerBlockTick) {
		const placementPosition = Vec3i{params.blockPos.x, params.blockPos.y, params.blockPos.z};
		const worldPos = Vec3i{params.chunk.super.pos.wx, params.chunk.super.pos.wy, params.chunk.super.pos.wz};

		self.sbb.placeSbb(placementPosition, null, self.sbb.rotation.getInitialRotation(&main.seed), worldPos, &main.seed);
	}

	return .handled;
}
