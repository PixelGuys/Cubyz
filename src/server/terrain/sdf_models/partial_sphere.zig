const std = @import("std");

const main = @import("main");
const Array3D = main.utils.Array3D;
const NeverFailingAllocator = main.heap.NeverFailingAllocator;
const sdf = main.server.terrain.sdf;
const SdfInstance = sdf.SdfInstance;
const vec = main.vec;
const Vec3f = vec.Vec3f;
const Vec3i = vec.Vec3i;
const ZonElement = main.ZonElement;

pub const id = "cubyz:partial_sphere";

pub const Data = struct {
	minRadius: f32,
	maxRadius: f32,
	cutPercentage: f32,
	cutDirection: Vec3f,
	cutDirectionRandomness: f32,
};

const Instance = struct {
	radius: f32,
	cutPercentage: f32,
	cutDirection: Vec3f,
};

pub fn initAndGetExtend(zon: ZonElement) sdf.SdfModel.InitResult {
	const data = main.worldArena.create(Data);
	data.minRadius = zon.get(f32, "minRadius") orelse 16;
	data.maxRadius = zon.get(f32, "maxRadius") orelse data.minRadius;
	data.cutPercentage = zon.get(f32, "cutPercentage") orelse 0.5;
	data.cutDirection = vec.normalize(zon.get(Vec3f, "cutDirection") orelse .{0, 0, -1});
	data.cutDirectionRandomness = zon.get(f32, "cutDirectionRandomness") orelse 0;

	return .{.model = data, .maxExtend = .{
		.min = @splat(@floor(-data.maxRadius)),
		.max = @splat(@ceil(data.maxRadius)),
	}};
}

pub fn instantiate(data: *Data, arena: NeverFailingAllocator, seed: *u64) SdfInstance {
	const instance = arena.create(Instance);
	instance.* = .{
		.radius = data.minRadius + (data.maxRadius - data.minRadius)*main.random.nextFloat(seed),
		.cutDirection = vec.normalize(data.cutDirection + main.random.nextFloatVectorSigned(3, seed)*@as(Vec3f, @splat(data.cutDirectionRandomness))),
		.cutPercentage = data.cutPercentage,
	};
	const bounds: Vec3f = @splat(instance.radius);
	const offset: Vec3f = instance.cutDirection*@as(Vec3f, @splat(data.cutPercentage/2*instance.radius));
	return .{
		.data = instance,
		.generateFn = main.meta.castFunctionSelfToAnyopaque(generate),
		.minBounds = @floor(-bounds + offset),
		.maxBounds = @ceil(bounds + offset),
		.centerPosOffset = @ceil(bounds),
	};
}

pub fn generate(data: *Instance, samplePos: Vec3f) f32 {
	const sphereSdf = vec.length(samplePos) - data.radius;
	const planeSdf = vec.dot(data.cutDirection, samplePos) - data.radius + data.cutPercentage*data.radius*2;
	return sdf.intersection(sphereSdf, planeSdf);
}
