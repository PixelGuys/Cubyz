const std = @import("std");

const build_options = @import("build_options");

const main = @import("main");
const Array2D = main.utils.Array2D;
const random = main.random;
const ZonElement = main.ZonElement;
const terrain = main.server.terrain;
const ClimateMapFragment = terrain.climate_map.ClimateMapFragment;
const BiomeSample = terrain.climate_map.BiomeSample;
const Biome = terrain.biomes.Biome;
const TreeNode = terrain.biomes.TreeNode;
const vec = main.vec;
const Vec2i = vec.Vec2i;
const Vec2f = vec.Vec2f;

const NeverFailingAllocator = main.heap.NeverFailingAllocator;

// Generates the climate map using a fluidynamics simulation, with a circular heat distribution.

pub const id = "cubyz:noise_based_voronoi";

pub fn init(parameters: ZonElement) void {
	_ = parameters;
}

pub fn generateMapFragment(map: *ClimateMapFragment, worldSeed: u64) void {
	var seed: u64 = worldSeed;

	const generator = GenerationStructure.init(main.stackAllocator, map.pos.wx, map.pos.wy, ClimateMapFragment.mapSize, ClimateMapFragment.mapSize, terrain.biomes.byTypeBiomes, seed);
	defer generator.deinit(main.stackAllocator);

	generator.toMap(map, worldSeed);

	// TODO: Remove debug image:
	if (!build_options.isTaggedRelease) {
		const image = main.graphics.Image.init(main.stackAllocator, @intCast(map.map.len), @intCast(map.map[0].len));
		defer image.deinit(main.stackAllocator);
		var x: u31 = 0;
		while (x < map.map.len) : (x += 1) {
			var y: u31 = 0;
			while (y < map.map[0].len) : (y += 1) {
				const bp = map.map[x][y];
				seed = std.hash.Adler32.hash(bp.biome.id) ^ 4371741;
				image.setRGB(x, y, @bitCast(0xff000000 | main.random.nextInt(u32, &seed)));
			}
		}
		image.exportToFile("test.png") catch {};
	}
}

const BiomePoint = struct {
	biome: *const Biome,
	height: f32,
	pos: Vec2i = .{0, 0},
	weight: f32 = 1,
	radius: f32,

	fn voronoiDistanceFunction(self: @This(), pos: Vec2i) f32 {
		const len: f32 = @sqrt(vec.lengthSquare(@as(Vec2f, @floatFromInt(self.pos -% pos))));
		const result = len*self.weight;
		return result;
	}

	pub fn lessThan(lhs: @This(), rhs: @This()) bool {
		return lhs.pos[0] < rhs.pos[0];
	}
};

const maxBiomeRadius = 2048;

const chunkSize = maxBiomeRadius;
const Chunk = struct {
	wx: i32,
	wy: i32,
	biomesSortedByX: []BiomePoint,
	maxBiomeRadius: i32,

	fn getStartCoordinate(minX: i32, biomesSortedByX: []BiomePoint) usize {
		// TODO: Should this be vectorized by storing the x-coordinate in a seperate []u8?
		var start: usize = 0;
		var end: usize = biomesSortedByX.len;
		while (end - start > 16) {
			const mid = (start + end)/2 - 1;
			if (biomesSortedByX[mid].pos[0] -% minX < 0) {
				start = mid + 1;
			} else {
				end = mid + 1;
			}
		}
		return start;
	}

	fn checkIfBiomeIsValid(x: i32, y: i32, biomeRadius: f32, biomesSortedByX: []BiomePoint, chunkLocalMaxBiomeRadius: i32) bool {
		const ceiledBiomeRadius: i32 = @ceil(biomeRadius);
		const minX = x -% ceiledBiomeRadius -% chunkLocalMaxBiomeRadius;
		const maxX = x +% ceiledBiomeRadius +% chunkLocalMaxBiomeRadius;
		const i: usize = getStartCoordinate(minX, biomesSortedByX);
		for (biomesSortedByX[i..]) |other| {
			if (other.pos[0] -% maxX >= 0) break;
			const minDistance = (biomeRadius + other.radius)*0.85;

			if (@as(f32, @floatFromInt(vec.lengthSquare(other.pos -% Vec2i{x, y}))) < minDistance*minDistance) {
				return false;
			}
		}
		return true;
	}

	pub fn init(allocator: NeverFailingAllocator, tree: *TreeNode, worldSeed: u64, wx: i32, wy: i32, neighbors: []const *const Chunk) *Chunk {
		var chunkLocalMaxBiomeRadius: i32 = 0;
		var seed = random.initSeed2D(worldSeed, .{wx, wy});
		var selectedBiomes: main.utils.SortedList(BiomePoint) = .{};
		var rejections: usize = 0;
		outer: while (rejections < 100) {
			const x = random.nextIntBounded(u31, &seed, chunkSize) + wx;
			const y = random.nextIntBounded(u31, &seed, chunkSize) + wy;
			var biomeSeed: u64 = worldSeed;
			const drawnBiome = tree.getBiome(&biomeSeed, x, y, 0);
			const radius = drawnBiome.radius + drawnBiome.radiusVariation*random.nextFloatSigned(&seed);
			if (!checkIfBiomeIsValid(x, y, radius, selectedBiomes.items(), chunkLocalMaxBiomeRadius)) {
				rejections += 1;
				continue :outer;
			}
			for (neighbors) |otherChunk| {
				if (!checkIfBiomeIsValid(x, y, radius, otherChunk.biomesSortedByX, otherChunk.maxBiomeRadius)) {
					rejections += 1;
					continue :outer;
				}
			}
			rejections = 0;
			chunkLocalMaxBiomeRadius = @max(chunkLocalMaxBiomeRadius, @as(i32, @ceil(radius)));
			selectedBiomes.insertSorted(allocator, .{
				.biome = drawnBiome,
				.pos = .{x, y},
				.height = random.nextFloat(&seed)*@as(f32, @floatFromInt(drawnBiome.maxHeight - drawnBiome.minHeight)) + @as(f32, @floatFromInt(drawnBiome.minHeight)),
				.weight = 1.0/@sqrt(std.math.pi*radius*radius),
				.radius = radius,
			});
		}

		const self = allocator.create(Chunk);
		self.* = .{
			.wx = wx,
			.wy = wy,
			.biomesSortedByX = selectedBiomes.toOwnedSlice(allocator),
			.maxBiomeRadius = chunkLocalMaxBiomeRadius,
		};
		return self;
	}

	pub fn deinit(self: *Chunk, allocator: NeverFailingAllocator) void {
		allocator.free(self.biomesSortedByX);
		allocator.destroy(self);
	}
};

const GenerationStructure = struct { // MARK: GenerationStructure
	chunks: Array2D(*Chunk) = undefined, // Implemented as slices into the original array!

	pub fn init(allocator: NeverFailingAllocator, wx: i32, wy: i32, width: u31, height: u31, tree: *TreeNode, worldSeed: u64) GenerationStructure {
		const self: GenerationStructure = .{
			.chunks = Array2D(*Chunk).init(allocator, 8 + @divExact(width, chunkSize), 8 + @divExact(height, chunkSize)),
		};
		// Generate chunks in an interleaved pattern:
		const offset: [4][2]u31 = .{
			.{0, 0},
			.{0, 1},
			.{1, 0},
			.{1, 1},
		};
		const neighborOffsets: [4][]const [2]i32 = .{
			&.{},
			&.{.{0, -1}, .{0, 1}},
			&.{.{-1, 0}, .{1, 0}, .{-1, -1}, .{1, -1}, .{-1, 1}, .{1, 1}},
			&.{.{0, -1}, .{0, 1}, .{-1, 0}, .{1, 0}, .{-1, -1}, .{1, -1}, .{-1, 1}, .{1, 1}},
		};
		for (0..4) |i| {
			var x: u31 = offset[i][0];
			while (x < self.chunks.width) : (x += 2) {
				var y: u31 = offset[i][1];
				while (y < self.chunks.height) : (y += 2) {
					var neighbors: [8]*const Chunk = undefined;
					var j: usize = 0;
					for (neighborOffsets[i]) |neighborOffset| {
						const nx = x + neighborOffset[0];
						if (nx < 0 or @as(usize, @intCast(nx)) >= self.chunks.width) continue;
						const ny = y + neighborOffset[1];
						if (ny < 0 or @as(usize, @intCast(ny)) >= self.chunks.height) continue;
						neighbors[j] = self.chunks.get(@intCast(nx), @intCast(ny));
						j += 1;
					}
					self.chunks.ptr(x, y).* = Chunk.init(allocator, tree, worldSeed, wx +% x*chunkSize -% 4*chunkSize, wy +% y*chunkSize -% 4*chunkSize, neighbors[0..j]);
				}
			}
		}
		return self;
	}

	pub fn deinit(self: GenerationStructure, allocator: NeverFailingAllocator) void {
		for (self.chunks.mem) |chunk| {
			chunk.deinit(allocator);
		}
		self.chunks.deinit(allocator);
	}

	fn smoothInterpolation(x: f32) f32 {
		return x*x*(3 - 2*x);
	}

	fn interpolationValueBetween(biome1: *const BiomePoint, biome2: *const BiomePoint, pos: Vec2i) f32 {
		const dist = biome1.voronoiDistanceFunction(pos);
		const dist2 = biome2.voronoiDistanceFunction(pos);
		const totalDist = dist + dist2;
		const interpolationStrength = 0.5;
		const centerPos = totalDist*0.5;
		const interpolationStart = centerPos - interpolationStrength*0.5;
		const interpolationEnd = centerPos + interpolationStrength*0.5;
		if (dist < interpolationStart) return 0;
		if (dist > interpolationEnd) return 1;
		return smoothInterpolation((dist - interpolationStart)/(interpolationEnd - interpolationStart));
	}

	fn findClosestBiomeTo(prefilteredCandidates: []const *const BiomePoint, wx: i32, wy: i32, relX: i32, relY: i32, worldSeed: u64) BiomeSample {
		const x = wx +% relX*terrain.surface_map.MapFragment.biomeSize;
		var y = wy +% relY*terrain.surface_map.MapFragment.biomeSize;
		if (@mod(relX, 2) == 1) y += terrain.surface_map.MapFragment.biomeSize/2;
		var closestDist = std.math.floatMax(f32);
		var secondClosestDist = std.math.floatMax(f32);
		var closestBiomePoint: BiomePoint = undefined;
		var height: f32 = 0;
		var roughness: f32 = 0;
		var hills: f32 = 0;
		var mountains: f32 = 0;
		var totalWeight: f32 = 0;

		var candidateList: main.List(struct { point: *const BiomePoint, weight: f32 }) = .initCapacity(main.stackAllocator, prefilteredCandidates.len);
		defer candidateList.deinit(main.stackAllocator);
		for (prefilteredCandidates) |candidate| {
			candidateList.appendAssumeCapacity(.{.point = candidate, .weight = 1});
		}
		// Interpolate between all pairs of biomes.
		var i: usize = 0;
		outer: while (i < candidateList.items.len) {
			var j = i + 1;
			while (j < candidateList.items.len) {
				const interp = interpolationValueBetween(candidateList.items[i].point, candidateList.items[j].point, .{x, y});
				if (interp == 0) {
					_ = candidateList.swapRemove(j);
					continue;
				}
				if (interp == 1) {
					_ = candidateList.swapRemove(i);
					continue :outer;
				}
				candidateList.items[i].weight *= 1 - interp;
				candidateList.items[j].weight *= interp;
				j += 1;
			}
			i += 1;
		}
		for (candidateList.items) |candidate| {
			const weight = candidate.weight;
			height += candidate.point.height*weight;
			totalWeight += weight;
		}
		for (candidateList.items) |candidate| {
			const weight = blk: {
				if (!candidate.point.biome.smoothBeaches) break :blk candidate.weight;
				const maxHeight = @abs(height);
				const noiseHeightInfluence = candidate.point.biome.roughness + candidate.point.biome.hills + candidate.point.biome.mountains;
				break :blk candidate.weight*@min(maxHeight, noiseHeightInfluence)/noiseHeightInfluence;
			};
			roughness += candidate.point.biome.roughness*weight;
			hills += candidate.point.biome.hills*weight;
			mountains += candidate.point.biome.mountains*weight;
		}
		for (candidateList.items) |candidate| {
			var dist = candidate.point.voronoiDistanceFunction(.{x, y});
			if (@as(f32, @floatFromInt(candidate.point.biome.maxHeightLimit)) < height/totalWeight) {
				dist += 10.0;
			}
			if (@as(f32, @floatFromInt(candidate.point.biome.minHeightLimit)) > height/totalWeight) {
				dist += 10.0;
			}
			if (dist < closestDist) {
				secondClosestDist = closestDist;
				closestDist = dist;
				closestBiomePoint = candidate.point.*;
			}
		}
		std.debug.assert(totalWeight > 0);
		std.debug.assert(closestDist != std.math.floatMax(f32));
		return .{
			.biome = closestBiomePoint.biome,
			.height = height/totalWeight,
			.roughness = roughness/totalWeight,
			.hills = hills/totalWeight,
			.mountains = mountains/totalWeight,
			.seed = random.initSeed2D(worldSeed, closestBiomePoint.pos),
		};
	}

	fn drawCircleOnTheMap(preMap: *[preMapSize][preMapSize]BiomeSample, biome: *const Biome, biomeRadius: f32, wx: i32, wy: i32, width: u31, height: u31, pos: Vec2i, comptime skipMismatched: bool, parentBiome: *const Biome) !void {
		const relPos = @as(Vec2f, @floatFromInt(pos -% Vec2i{wx, wy}))/@as(Vec2f, @splat(terrain.surface_map.MapFragment.biomeSize));
		const relRadius = biomeRadius/terrain.surface_map.MapFragment.biomeSize;
		const min = @floor(@max(Vec2f{0, 0}, relPos - @as(Vec2f, @splat(relRadius))));
		const max = @ceil(@min(@as(Vec2f, @floatFromInt(Vec2i{width, height}))/@as(Vec2f, @splat(terrain.surface_map.MapFragment.biomeSize)), relPos + @as(Vec2f, @splat(relRadius))));
		if (skipMismatched) {
			var x: f32 = min[0];
			while (x < max[0]) : (x += 1) {
				const yOffset: f32 = @mod(x, 2)*0.5;
				var y: f32 = min[1] + yOffset;
				while (y < max[1]) : (y += 1) {
					const distSquare = vec.lengthSquare(Vec2f{x, y} - relPos);
					if (distSquare < relRadius*relRadius) {
						if (preMap[@trunc(x)][@trunc(y)].biome != parentBiome) {
							return error.biomeMismatch;
						}
					}
				}
			}
		}
		var x: f32 = min[0];
		while (x < max[0]) : (x += 1) {
			const yOffset: f32 = @mod(x, 2)*0.5;
			var y: f32 = min[1] + yOffset;
			while (y < max[1]) : (y += 1) {
				const distSquare = vec.lengthSquare(Vec2f{x, y} - relPos);
				if (distSquare < relRadius*relRadius) {
					const entry = &preMap[@trunc(x)][@trunc(y)];
					var seed = entry.seed;
					const newHeight = @as(f32, @floatFromInt(biome.minHeight)) + @as(f32, @floatFromInt(biome.maxHeight - biome.minHeight))*random.nextFloat(&seed);
					entry.* = .{
						.biome = biome,
						.roughness = std.math.lerp(biome.roughness, entry.roughness, biome.keepOriginalTerrain),
						.hills = std.math.lerp(biome.hills, entry.hills, biome.keepOriginalTerrain),
						.mountains = std.math.lerp(biome.mountains, entry.mountains, biome.keepOriginalTerrain),
						.height = std.math.lerp(newHeight, entry.height, biome.keepOriginalTerrain),
						.seed = entry.seed,
					};
				}
			}
		}
	}

	fn addSubBiomesOf(biome: BiomePoint, preMap: *[preMapSize][preMapSize]BiomeSample, extraBiomes: *main.ListManaged(BiomePoint), wx: i32, wy: i32, width: u31, height: u31, worldSeed: u64, comptime radius: enum { known, unknown }) void {
		const maxSubbiomeMargin: i32 = @ceil(biome.radius + if (radius == .unknown) biome.radius/2 else 0);
		if (biome.pos[0] +% maxSubbiomeMargin -% wx < 0) return;
		if (biome.pos[1] +% maxSubbiomeMargin -% wy < 0) return;
		if (biome.pos[0] +% maxSubbiomeMargin -% wx >= width) return;
		if (biome.pos[1] +% maxSubbiomeMargin -% wy >= height) return;

		var seed = random.initSeed2D(worldSeed, @bitCast(biome.pos));
		var biomeCount: f32 = undefined;
		if (biome.biome.subBiomeTotalChance > biome.biome.maxSubBiomeCount) {
			biomeCount = biome.biome.maxSubBiomeCount;
		} else if (biome.biome.subBiomeTotalChance > biome.biome.maxSubBiomeCount/2) {
			biomeCount = biome.biome.maxSubBiomeCount - (biome.biome.maxSubBiomeCount - biome.biome.subBiomeTotalChance*2)*random.nextFloat(&seed);
		} else {
			biomeCount = biome.biome.subBiomeTotalChance*2*random.nextFloat(&seed);
		}
		biomeCount = @min(biomeCount, biome.biome.maxSubBiomeCount);
		var i: f32 = 0;
		var fails: usize = 0;
		while (i < biomeCount) : (i += 1) {
			if (biomeCount - i < random.nextFloat(&seed)) break;
			const subBiomeData = biome.biome.subBiomes.sample(&seed).*;
			const subBiome = subBiomeData.biome;
			const subRadius = subBiome.radius + subBiome.radiusVariation*random.nextFloatSigned(&seed);
			var maxCenterOffset: f32 = biome.radius - subRadius;
			if (radius == .unknown) {
				maxCenterOffset += biome.radius/2;
			} else {
				maxCenterOffset -= subBiomeData.parentEdgeDistance;
			}
			if (maxCenterOffset < 0) {
				maxCenterOffset = 0;
			}
			const point = biome.pos +% @as(Vec2i, @trunc(random.nextPointInUnitCircle(&seed)*@as(Vec2f, @splat(maxCenterOffset))));
			drawCircleOnTheMap(preMap, subBiome, subRadius, wx, wy, width, height, point, radius == .unknown, biome.biome) catch if (radius == .unknown) {
				fails += 1;
				if (fails < @as(usize, @trunc(biomeCount))) {
					i -= 1;
				}
				continue;
			};
			extraBiomes.append(.{
				.biome = subBiome,
				.pos = point,
				.height = random.nextFloat(&seed)*@as(f32, @floatFromInt(subBiome.maxHeight - subBiome.minHeight)) + @as(f32, @floatFromInt(subBiome.minHeight)),
				.weight = 1.0/(std.math.pi*subRadius*subRadius),
				.radius = subRadius,
			});
		}
	}

	fn addTransitionBiomes(map: *[preMapSize][preMapSize]BiomeSample) void {
		const neighborData = main.stackAllocator.create([16][preMapSize][preMapSize]u15);
		defer main.stackAllocator.destroy(neighborData);
		for (0..preMapSize) |x| {
			for (0..preMapSize) |y| {
				neighborData[0][x][y] = @bitCast(map[x][y].biome.climate);
			}
		}
		for (1..neighborData.len) |i| {
			for (1..preMapSize - 1) |x| {
				for (1..preMapSize - 1) |y| {
					const y1 = y;
					const y2 = if (x%2 == 1) y + 1 else y - 1;
					const xNeighbors = neighborData[i - 1][x - 1][y1] | neighborData[i - 1][x - 1][y2] | neighborData[i - 1][x + 1][y1] | neighborData[i - 1][x + 1][y2];
					neighborData[i][x][y] = neighborData[i - 1][x][y] | neighborData[i - 1][x][y - 1] | neighborData[i - 1][x][y + 1] | xNeighbors;
				}
			}
		}
		for (margin..preMapSize - margin) |x| {
			for (margin..preMapSize - margin) |y| {
				const point = map[x][y];
				if (point.biome.transitionBiomes.len == 0) {
					std.debug.assert(!std.mem.eql(u8, "cubyz:ocean", point.biome.id));
					continue;
				}
				var seed = point.seed;
				for (point.biome.transitionBiomes) |transitionBiome| {
					const biomeMask: u15 = @bitCast(transitionBiome.climateMask);
					const neighborMask = neighborData[@min(neighborData.len - 1, transitionBiome.width)][x][y];
					// Check if all triplets have a matching entry:
					var result = biomeMask & neighborMask;
					result = (result | result >> 1 | result >> 2);
					if (result & Biome.ClimateProperties.mask == Biome.ClimateProperties.mask) {
						if (random.nextFloat(&seed) < transitionBiome.chance) {
							const newHeight = @as(f32, @floatFromInt(transitionBiome.biome.minHeight)) + @as(f32, @floatFromInt(transitionBiome.biome.maxHeight - transitionBiome.biome.minHeight))*random.nextFloat(&seed);
							map[x][y] = .{
								.biome = transitionBiome.biome,
								.roughness = std.math.lerp(transitionBiome.biome.roughness, map[x][y].roughness, transitionBiome.biome.keepOriginalTerrain),
								.hills = std.math.lerp(transitionBiome.biome.hills, map[x][y].hills, transitionBiome.biome.keepOriginalTerrain),
								.mountains = std.math.lerp(transitionBiome.biome.mountains, map[x][y].mountains, transitionBiome.biome.keepOriginalTerrain),
								.height = std.math.lerp(newHeight, map[x][y].height, transitionBiome.biome.keepOriginalTerrain),
								.seed = map[x][y].seed,
							};
							break;
						}
					}
				}
			}
		}
	}

	fn pruneInterpolationCandidates(allocator: NeverFailingAllocator, wx: i32, wy: i32, wxMax: i32, wyMax: i32, candidates: []const *const BiomePoint) []const *const BiomePoint {
		var result: main.List(*const BiomePoint) = .empty;

		// Check interpolation between all pairs of biomes.
		outer: for (candidates) |candidate| {
			if (candidate.pos[0] >= wx and candidate.pos[0] < wxMax and candidate.pos[1] >= wy and candidate.pos[1] < wyMax) {
				result.append(allocator, candidate);
				continue;
			}
			const canditateClosestPoint: Vec2i = .{
				if (candidate.pos[0] < wx) wx else if (candidate.pos[0] >= wxMax) wxMax else candidate.pos[0],
				if (candidate.pos[1] < wy) wy else if (candidate.pos[1] >= wyMax) wyMax else candidate.pos[1],
			};
			var i: usize = 0;
			while (i < result.items.len) {
				const interpCandidate = interpolationValueBetween(candidate, result.items[i], canditateClosestPoint);
				if (interpCandidate == 1) continue :outer;

				const otherClosestPoint: Vec2i = .{
					if (result.items[i].pos[0] < wx) wx else if (result.items[i].pos[0] >= wxMax) wxMax else result.items[i].pos[0],
					if (result.items[i].pos[1] < wy) wy else if (result.items[i].pos[1] >= wyMax) wyMax else result.items[i].pos[1],
				};
				const interpOther = interpolationValueBetween(candidate, result.items[i], otherClosestPoint);
				if (interpOther == 0) {
					_ = result.swapRemove(i);
					continue;
				}
				i += 1;
			}
			result.append(allocator, candidate);
		}

		return result.toOwnedSlice(allocator);
	}

	const margin = chunkSize >> terrain.surface_map.MapFragment.biomeShift;
	const preMapSize = ClimateMapFragment.mapEntrysSize + 2*margin;
	pub fn fillRecursively(wx: i32, wy: i32, preMap: *[preMapSize][preMapSize]BiomeSample, biomeCandidates: []const *const BiomePoint, worldSeed: u64, relX: i32, relY: i32, width: u31, height: u31) void {
		if (width < 8 or height < 8) {
			for (0..width) |dx| {
				const indexX = @as(usize, @intCast(relX + margin)) + dx;
				for (0..height) |dy| {
					const indexY = @as(usize, @intCast(relY + margin)) + dy;
					preMap[indexX][indexY] = findClosestBiomeTo(biomeCandidates, wx, wy, relX + @as(u31, @intCast(dx)), relY + @as(u31, @intCast(dy)), worldSeed);
				}
			}
			return;
		}
		// Subdivide
		const halfWidth = width/2;
		const halfHeight = height/2;
		for (0..2) |dx| {
			for (0..2) |dy| {
				const newRelX = relX + if (dx == 0) 0 else halfWidth;
				const newWidth = if (dx == 0) halfWidth else width - halfWidth;
				const newRelY = relY + if (dy == 0) 0 else halfHeight;
				const newHeight = if (dy == 0) halfHeight else height - halfHeight;

				const wxMin = wx +% newRelX*terrain.surface_map.MapFragment.biomeSize;
				const wxMax = wxMin +% newWidth*terrain.surface_map.MapFragment.biomeSize;
				const wyMin = wy +% newRelY*terrain.surface_map.MapFragment.biomeSize;
				const wyMax = wyMin +% newHeight*terrain.surface_map.MapFragment.biomeSize +% terrain.surface_map.MapFragment.biomeSize;

				const pruned = pruneInterpolationCandidates(main.stackAllocator, wxMin, wyMin, wxMax, wyMax, biomeCandidates);
				defer main.stackAllocator.free(pruned);
				fillRecursively(wx, wy, preMap, pruned, worldSeed, newRelX, newRelY, newWidth, newHeight);
			}
		}
	}

	pub fn toMap(self: GenerationStructure, map: *ClimateMapFragment, worldSeed: u64) void {
		var preMap: [preMapSize][preMapSize]BiomeSample = undefined;
		var allCandidates: main.List(*BiomePoint) = .initCapacity(main.stackAllocator, 1024);
		defer allCandidates.deinit(main.stackAllocator);
		for (self.chunks.mem) |chunk| {
			for (chunk.biomesSortedByX) |*candidate| {
				allCandidates.append(main.stackAllocator, candidate);
			}
		}
		fillRecursively(map.pos.wx, map.pos.wy, &preMap, allCandidates.items, worldSeed, -margin, -margin, preMapSize, preMapSize);
		addTransitionBiomes(&preMap);

		// Add some sub-biomes:
		var extraBiomes: main.ListManaged(BiomePoint) = .init(main.stackAllocator);
		defer extraBiomes.deinit();
		for (self.chunks.mem) |chunk| {
			for (chunk.biomesSortedByX) |biome| {
				addSubBiomesOf(biome, &preMap, &extraBiomes, map.pos.wx -% margin*terrain.surface_map.MapFragment.biomeSize, map.pos.wy -% margin*terrain.surface_map.MapFragment.biomeSize, preMapSize*terrain.surface_map.MapFragment.biomeSize, preMapSize*terrain.surface_map.MapFragment.biomeSize, worldSeed, .unknown);
			}
		}
		// Add some sub-sub(-sub)*-biomes
		while (extraBiomes.popOrNull()) |biomePoint| {
			addSubBiomesOf(biomePoint, &preMap, &extraBiomes, map.pos.wx -% margin*terrain.surface_map.MapFragment.biomeSize, map.pos.wy -% margin*terrain.surface_map.MapFragment.biomeSize, preMapSize*terrain.surface_map.MapFragment.biomeSize, preMapSize*terrain.surface_map.MapFragment.biomeSize, worldSeed, .known);
		}
		for (0..ClimateMapFragment.mapEntrysSize) |_x| {
			@memcpy(&map.map[_x], preMap[_x + margin][margin..][0..ClimateMapFragment.mapEntrysSize]);
		}
	}
};
