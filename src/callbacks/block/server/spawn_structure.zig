const std = @import("std");

const main = @import("main");
const server = main.server;
const Vec3i = main.vec.Vec3i;
const SbbGen = main.server.terrain.structures.simple_structures.SbbGen;
const SimpleStructureModel = main.server.terrain.biomes.SimpleStructureModel;

pub const Data = struct {
	sbb: *SbbGen,
	spawnChancePerBlockTick: f32,
};

pub fn init(zon: main.ZonElement, _: main.callbacks.Creator) ?*Data {
	const result = main.worldArena.create(Data);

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

	const tickedBlocksInChunkPerSecond: f32 = server.world_zig.defaultTickSpeed*server.updatesPerSec;
	const averageSecondsPerBlockTick = main.chunk.chunkVolume/tickedBlocksInChunkPerSecond;

	result.spawnChancePerBlockTick = averageSecondsPerBlockTick/averageSpawnSeconds;
	if (result.spawnChancePerBlockTick > 1) {
		std.log.err("Spawn time is limited by default tickspeed for spawn_structure event. Increase averageSpawnSeconds to the minimum of {}", .{averageSecondsPerBlockTick});
	}

	return result;
}

pub fn run(data: *Data, params: main.callbacks.ServerBlockCallback.Params) main.callbacks.Result {

	// copied from simple_structure_gen.generate.
	const randomValue = main.random.nextFloat(&main.seed);
	if (randomValue < data.spawnChancePerBlockTick) {
		var worldPos = Vec3i{0, 0, 0};
		worldPos[0] = params.chunk.super.pos.wx + params.blockPos.x;
		worldPos[1] = params.chunk.super.pos.wy + params.blockPos.y;
		worldPos[2] = params.chunk.super.pos.wz + params.blockPos.z;

		data.sbb.paste(worldPos, &main.seed);
	}

	return .handled;
}
