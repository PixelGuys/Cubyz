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

pub const id = "cubyz:sphere";

pub const Data = struct {
	minRadius: f32,
	maxRadius: f32,
};

const Instance = struct {
	radius: f32,
};

pub fn initAndGetExtend(zon: ZonElement) sdf.SdfModel.InitResult {
	const data = main.worldArena.create(Data);
	data.minRadius = zon.get(f32, "minRadius") orelse 16;
	data.maxRadius = zon.get(f32, "maxRadius") orelse data.minRadius;

	return .{.model = data, .maxExtend = .{
		.min = @splat(@floor(-data.maxRadius)),
		.max = @splat(@ceil(data.maxRadius)),
	}};
}

pub fn instantiate(data: *Data, arena: NeverFailingAllocator, seed: *u64) SdfInstance {
	const instance = arena.create(Instance);
	instance.* = .{
		.radius = data.minRadius + (data.maxRadius - data.minRadius)*main.random.nextFloat(seed),
	};
	return .{
		.data = instance,
		.generateFn = main.meta.castFunctionSelfToAnyopaque(generate),
		.minBounds = @splat(@floor(-instance.radius)),
		.maxBounds = @splat(@ceil(instance.radius)),
		.centerPosOffset = @splat(@ceil(instance.radius)),
	};
}

pub fn generate(data: *Instance, samplePos: Vec3f) f32 {
	return vec.length(samplePos) - data.radius;
}
