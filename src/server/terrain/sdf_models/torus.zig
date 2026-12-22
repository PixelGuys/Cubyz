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

pub const id = "cubyz:torus";

pub const Data = struct {
	minRadius: f32,
	maxRadius: f32,
	minThickness: f32,
	maxThickness: f32,
};

const Instance = struct {
	radius: f32,
	thickness: f32,
};

pub fn initAndGetExtend(zon: ZonElement) sdf.SdfModel.InitResult {
	const data = main.worldArena.create(Data);
	data.minRadius = zon.get(f32, "minRadius") orelse 16;
	data.maxRadius = zon.get(f32, "maxRadius") orelse data.minRadius;
	data.minThickness = zon.get(f32, "minThickness") orelse data.minRadius/2;
	data.maxThickness = zon.get(f32, "maxThickness") orelse data.minThickness;

	return .{.model = data, .maxExtend = .{
		.min = .{@floor(-data.maxRadius - data.maxThickness), @floor(-data.maxRadius - data.maxThickness), @floor(-data.maxThickness)},
		.max = .{@ceil(-data.maxRadius - data.maxThickness), @ceil(-data.maxRadius - data.maxThickness), @ceil(-data.maxThickness)},
	}};
}

pub fn instantiate(data: *Data, arena: NeverFailingAllocator, seed: *u64) SdfInstance {
	const instance = arena.create(Instance);
	instance.* = .{
		.radius = data.minRadius + (data.maxRadius - data.minRadius)*main.random.nextFloat(seed),
		.thickness = data.minThickness + (data.maxThickness - data.minThickness)*main.random.nextFloat(seed),
	};
	const bounds: Vec3f = .{instance.radius + instance.thickness, instance.radius + instance.thickness, instance.thickness};
	return .{
		.data = instance,
		.generateFn = main.meta.castFunctionSelfToAnyopaque(generate),
		.minBounds = @floor(-bounds),
		.maxBounds = @ceil(bounds),
		.centerPosOffset = @ceil(bounds),
	};
}

pub fn generate(data: *Instance, samplePos: Vec3f) f32 {
	const radialDistance: f32 = @sqrt(samplePos[0]*samplePos[0] + samplePos[1]*samplePos[1]);
	const adjustedDistance: f32 = radialDistance - data.radius;
	return @sqrt(adjustedDistance*adjustedDistance + samplePos[2]*samplePos[2]) - data.thickness;
}
