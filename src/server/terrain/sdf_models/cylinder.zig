const std = @import("std");

const main = @import("main");
const Array3D = main.utils.Array3D;
const NeverFailingAllocator = main.heap.NeverFailingAllocator;
const sdf = main.server.terrain.sdf;
const SdfInstance = sdf.SdfInstance;
const vec = main.vec;
const Vec2f = vec.Vec2f;
const Vec2i = vec.Vec2i;
const Vec3f = vec.Vec3f;
const Vec3i = vec.Vec3i;
const ZonElement = main.ZonElement;

pub const id = "cubyz:cylinder";

pub const Data = struct {
	minRadius: f32,
	maxRadius: f32,
	minHalfHeight: f32,
	maxHalfHeight: f32,
};

const Instance = struct {
	radius: f32,
	halfHeight: f32,
};

pub fn initAndGetExtend(zon: ZonElement) sdf.SdfModel.InitResult {
	const data = main.worldArena.create(Data);
	data.minRadius = zon.get(f32, "minRadius") orelse 16;
	data.maxRadius = zon.get(f32, "maxRadius") orelse data.minRadius;
	data.minHalfHeight = (zon.get(f32, "minHeight") orelse 32)/2;
	data.maxHalfHeight = (zon.get(f32, "maxfHeight") orelse data.minHalfHeight*2)/2;

	return .{.model = data, .maxExtend = .{
		.min = .{@floor(-data.maxRadius), @floor(-data.maxRadius), @floor(-data.maxHalfHeight)},
		.max = .{@ceil(data.maxRadius), @ceil(data.maxRadius), @ceil(data.maxHalfHeight)},
	}};
}

pub fn instantiate(data: *Data, arena: NeverFailingAllocator, seed: *u64) SdfInstance {
	const instance = arena.create(Instance);
	instance.* = .{
		.radius = data.minRadius + (data.maxRadius - data.minRadius)*main.random.nextFloat(seed),
		.halfHeight = data.minHalfHeight + (data.maxHalfHeight - data.minHalfHeight)*main.random.nextFloat(seed),
	};
	const bounds: Vec3f = .{instance.radius, instance.radius, instance.halfHeight};
	return .{
		.data = instance,
		.generateFn = main.meta.castFunctionSelfToAnyopaque(generate),
		.minBounds = @floor(-bounds),
		.maxBounds = @ceil(bounds),
		.centerPosOffset = @ceil(bounds),
	};
}

pub fn generate(data: *Instance, samplePos: Vec3f) f32 {
	const circleSdf: f32 = vec.length(vec.xy(samplePos)) - data.radius;
	const heightSdf: f32 = @abs(samplePos[2]) - data.halfHeight;
	return vec.length(@max(Vec2f{heightSdf, circleSdf}, Vec2f{0, 0})) + @min(0, @max(circleSdf, heightSdf));
}
