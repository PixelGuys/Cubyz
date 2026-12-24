const std = @import("std");

const main = @import("main");
const physics = @import("physics.zig");
const chunk_meshing = @import("renderer/chunk_meshing.zig");
const graphics = @import("graphics.zig");
const SSBO = graphics.SSBO;
const TextureArray = graphics.TextureArray;
const Image = graphics.Image;
const game = @import("game.zig");
const ZonElement = main.ZonElement;
const random = @import("random.zig");
const RandomRange = random.RandomRange;
const vec = @import("vec.zig");
const Mat4f = vec.Mat4f;
const Vec3d = vec.Vec3d;
const Vec4d = vec.Vec4d;
const Vec3f = vec.Vec3f;
const Vec4f = vec.Vec4f;
const Vec3i = vec.Vec3i;
const Vec2f = vec.Vec2f;

const c = @import("c");

pub const particle_manager = struct { // MARK: particle_manager
	var particleTypesSSBO: SSBO = undefined;
	var types: main.List(ParticleType) = .empty;
	var typesLocal: main.List(ParticleTypeLocal) = .empty;
	var textures: main.List(Image) = .empty;
	var emissionTextures: main.List(Image) = .empty;

	var textureArray: ?TextureArray = undefined;
	var emissionTextureArray: ?TextureArray = undefined;

	const ParticleIndex = u16;
	var particleTypeHashmap: std.StringHashMapUnmanaged(ParticleIndex) = .{};

	pub fn init() void {
		textureArray = null;
		emissionTextureArray = null;
		particleTypesSSBO = SSBO.init();
		particle_system.init();
	}

	pub fn deinit() void {
		if (textureArray) |tex| tex.deinit();
		if (emissionTextureArray) |tex| tex.deinit();
		particle_system.deinit();
		particleTypesSSBO.deinit();
	}

	pub fn reset() void {
		types = .empty;
		typesLocal = .empty;
		textures = .empty;
		emissionTextures = .empty;
		particleTypeHashmap = .{};
		particle_system.reset();
	}

	pub fn register(assetsFolder: []const u8, id: []const u8, zon: ZonElement) void {
		const textureId = zon.get([]const u8, "texture") orelse {
			std.log.err("Particle texture id was not specified for {s} ({s})", .{id, assetsFolder});
			return;
		};

		const particleType = readTextureDataAndParticleType(assetsFolder, textureId);
		var rotVel: RandomRange(f32) = RandomRange(f32).fromZon(zon.getChild("rotationVelocity")) orelse .init(20, 60);
		rotVel.min = std.math.degreesToRadians(rotVel.min);
		rotVel.max = std.math.degreesToRadians(rotVel.max);
		const particleTypeLocal = ParticleTypeLocal{
			.density = RandomRange(f32).fromZon(zon.getChild("density")) orelse .init(2, 3),
			.rotVel = rotVel,
			.dragCoefficient = RandomRange(f32).fromZon(zon.getChild("dragCoefficient")) orelse .init(0.5, 0.6),
			.loopTime = RandomRange(f32).fromZon(zon.getChild("loopTime")),
			.onCollide = .noop,
		};

		particleTypeHashmap.put(main.worldArena.allocator, id, @intCast(types.items.len)) catch unreachable;
		types.append(main.worldArena, particleType);
		typesLocal.append(main.worldArena, particleTypeLocal);

		std.log.debug("Registered particle type: {s}", .{id});
	}

	pub fn finishParticles(id: []const u8, zon: ZonElement) void {
		var i: u16 = 0;
		while (i < types.items.len) : (i += 1) {
			registerCallbacks(zon, @intCast(particleTypeHashmap.get(id) orelse continue), id);
		}
	}

	fn registerCallbacks(zon: ZonElement, typ: u32, id: []const u8) void {
		typesLocal.items[typ].onCollide = blk: {
			break :blk main.callbacks.ParticleCollideCallback.init(
				zon.getChildOrNull("onCollide") orelse break :blk .noop,
				.{
					.particle = .{
						.typ = typ,
						.pos = undefined,
					},
				},
			) orelse {
				std.log.err("Failed to load onCollide event for particle {s}", .{id});
				break :blk .noop;
			};
		};
	}

	fn readTextureDataAndParticleType(assetsFolder: []const u8, textureId: []const u8) ParticleType {
		var typ: ParticleType = undefined;

		const base = readTexture(assetsFolder, textureId, ".png", Image.defaultImage, .isMandatory);
		const emission = readTexture(assetsFolder, textureId, "_emission.png", Image.emptyImage, .isOptional);
		const hasEmission = (emission.imageData.ptr != Image.emptyImage.imageData.ptr);
		const baseAnimationFrameCount = base.height/base.width;
		const emissionAnimationFrameCount = emission.height/emission.width;

		typ.frameCount = @floatFromInt(baseAnimationFrameCount);
		typ.startFrame = @floatFromInt(textures.items.len);
		typ.size = @as(f32, @floatFromInt(base.width))/16;

		var isBaseBroken = false;
		var isEmissionBroken = false;

		if (base.height%base.width != 0) {
			std.log.err("Particle base texture has incorrect dimensions ({}x{}) expected height to be multiple of width for {s} ({s})", .{base.width, base.height, textureId, assetsFolder});
			isBaseBroken = true;
		}
		if (hasEmission and emission.height%emission.width != 0) {
			std.log.err("Particle emission texture has incorrect dimensions ({}x{}) expected height to be multiple of width for {s} ({s})", .{base.width, base.height, textureId, assetsFolder});
			isEmissionBroken = true;
		}
		if (hasEmission and baseAnimationFrameCount != emissionAnimationFrameCount) {
			std.log.err("Particle base texture and emission texture frame count mismatch ({} vs {}) for {s} ({s})", .{baseAnimationFrameCount, emissionAnimationFrameCount, textureId, assetsFolder});
			isEmissionBroken = true;
		}

		createAnimationFrames(&textures, baseAnimationFrameCount, base, isBaseBroken);
		createAnimationFrames(&emissionTextures, baseAnimationFrameCount, emission, isBaseBroken or isEmissionBroken or !hasEmission);

		return typ;
	}

	fn readTexture(assetsFolder: []const u8, textureId: []const u8, suffix: []const u8, default: graphics.Image, status: enum { isOptional, isMandatory }) graphics.Image {
		var splitter = std.mem.splitScalar(u8, textureId, ':');
		const mod = splitter.first();
		const id = splitter.rest();

		const gameAssetsPath = main.stackAllocator.print("assets/{s}/particles/textures/{s}{s}", .{mod, id, suffix});
		defer main.stackAllocator.free(gameAssetsPath);

		const worldAssetsPath = main.stackAllocator.print("{s}/{s}/particles/textures/{s}{s}", .{assetsFolder, mod, id, suffix});
		defer main.stackAllocator.free(worldAssetsPath);

		return graphics.Image.readFromFile(main.worldArena, worldAssetsPath, .{.orientation = .openGl}) catch graphics.Image.readFromFile(main.worldArena, gameAssetsPath, .{.orientation = .openGl}) catch {
			if (status == .isMandatory) std.log.err("Particle texture not found in {s} and {s}.", .{worldAssetsPath, gameAssetsPath});
			return default;
		};
	}

	fn createAnimationFrames(container: *main.List(Image), frameCount: usize, image: Image, isBroken: bool) void {
		for (0..frameCount) |i| {
			container.append(main.worldArena, if (isBroken) image else extractAnimationSlice(image, i));
		}
	}

	fn extractAnimationSlice(image: Image, frameIndex: usize) Image {
		const frameCount = image.height/image.width;
		const frameHeight = image.height/frameCount;
		const startHeight = frameHeight*frameIndex;
		const endHeight = frameHeight*(frameIndex + 1);
		var result = image;
		result.height = @intCast(frameHeight);
		result.imageData = result.imageData[startHeight*image.width .. endHeight*image.width];
		return result;
	}

	pub fn generateTextureArray() void {
		if (textureArray) |tex| tex.deinit();
		if (emissionTextureArray) |tex| tex.deinit();
		textureArray = .init(textures.items, .{.alphaCorrectMipmapping = true});
		emissionTextureArray = .init(emissionTextures.items, .{.alphaCorrectMipmapping = false});

		particleTypesSSBO.deinit();
		particleTypesSSBO = .initStatic(ParticleType, particle_manager.types.items);
		if (!main.settings.launch_config.vulkanTestingMode) {
			particleTypesSSBO.bind(14);
		}
	}
};

pub const particle_system = struct { // MARK: particle_system
	pub const maxCapacity: u32 = 524288;
	var particleCount: u32 = 0;
	var particles: [maxCapacity]Particle = undefined;
	var particlesLocal: [maxCapacity]ParticleLocal = undefined;
	var previousPlayerPos: Vec3i = undefined;

	var mutex: main.utils.Mutex = .{};
	var networkCreationQueue: main.List(struct { emitter: Emitter, pos: Vec3d, count: u32 }) = .empty;

	var particlesSSBO: SSBO = undefined;

	var pipeline: graphics.Pipeline = undefined;
	const UniformStruct = struct {
		billboardMatrix: c_int,
		positionOffset: c_int,
		ambientLight: c_int,
	};
	var uniforms: UniformStruct = undefined;
	const Uniforms = extern struct {
		billboardMatrix: [4][4]f32 align(16),
		positionOffset: [3]f32 align(16),
		ambientLight: [3]f32 align(16),
	};

	fn init() void {
		pipeline = graphics.Pipeline.init(
			"assets/cubyz/shaders/particles/particles.vert",
			"assets/cubyz/shaders/particles/particles.frag",
			"",
			&uniforms,
			graphics.VertexArray.EmptyVertex,
			.{
				.bindings = &.{
					.sampler(0, .{.fragment = true}),
					.sampler(1, .{.fragment = true}),
					.ssbo(13, .{.vertex = true}),
					.ssbo(14, .{.vertex = true}),
				},
				.rasterState = .{},
				.depthStencilState = .{.depthTest = true, .depthWrite = true},
				.blendState = .{.attachments = &.{.noBlending}, .formats = &.{.world}},
				.inputAssemblyState = .{.topology = .triangleList},
				.pushConstantSize = @sizeOf(Uniforms),
			},
		);

		particlesSSBO = SSBO.initDynamicSize(Particle, maxCapacity);
		if (!main.settings.launch_config.vulkanTestingMode) {
			particlesSSBO.bind(13);
		}
	}

	fn deinit() void {
		pipeline.deinit();
		particlesSSBO.deinit();
	}

	fn reset() void {
		networkCreationQueue = .empty;
	}

	pub fn update(deltaTime: f32) void {
		mutex.lock();
		if (networkCreationQueue.items.len != 0) {
			for (networkCreationQueue.items) |creation| {
				creation.emitter.spawnParticles(creation.pos, creation.count);
			}
			networkCreationQueue.clearRetainingCapacity();
		}
		mutex.unlock();

		const vecDeltaTime: Vec4f = @as(Vec4f, @splat(deltaTime));
		const playerPosInt: Vec3i = @intFromFloat(game.player.getEyePosBlocking());
		const playerPos: Vec3d = @floatFromInt(playerPosInt);
		const prevPlayerPosDifference: Vec3f = @floatFromInt(previousPlayerPos -% playerPosInt);

		var i: u32 = 0;
		while (i < particleCount) {
			const particle = &particles[i];
			const particleLocal = &particlesLocal[i];

			if (particle.currentFrame < 0) {
				removeParticle(i);
				continue;
			}

			var pos: Vec3f = particle.pos;
			var rot = particle.rot;
			const rotVel = particleLocal.velAndRotationVel[3];
			rot += rotVel*deltaTime;

			const airDensity: f32 = physics.airDensity;
			const frictionCoefficient = physics.baseGravity/physics.playerAirTerminalVelocity*particleLocal.dragCoefficient;
			particleLocal.velAndRotationVel[3] = 0;
			const effectiveGravity: f32 = @floatCast(physics.baseGravity*(particleLocal.density - airDensity)/particleLocal.density);
			particleLocal.velAndRotationVel[2] -= effectiveGravity*deltaTime;
			particleLocal.velAndRotationVel *= @splat(@exp(-frictionCoefficient*deltaTime));

			if (particleLocal.collides) {
				var v3Pos = playerPos + (pos + prevPlayerPosDifference);
				const size = particle_manager.types.items[particle.typ].size;
				const hitBox: physics.collision.Box = .{.min = @splat(size*-0.5), .max = @splat(size*0.5)};

				const posDelta = particleLocal.velAndRotationVel*vecDeltaTime;

				var hasCollided = false;
				var colisionDelta: Vec3f = .{0, 0, 0};
				hasCollided = hasCollided or collideOnAxis(&v3Pos, posDelta, hitBox, 0, &colisionDelta);
				hasCollided = hasCollided or collideOnAxis(&v3Pos, posDelta, hitBox, 1, &colisionDelta);
				hasCollided = hasCollided or collideOnAxis(&v3Pos, posDelta, hitBox, 2, &colisionDelta);
				pos = @as(Vec3f, @floatCast(v3Pos - playerPos));
				_ = if (hasCollided) particle_manager.typesLocal.items[particle.typ].onCollide.run(.{.source = particle, .pos = pos, .particleIndex = i, .colisionDelta = colisionDelta});
			} else {
				const posDelta = particleLocal.velAndRotationVel*vecDeltaTime;

				pos += Vec3f{posDelta[0], posDelta[1], posDelta[2]} + prevPlayerPosDifference;
			}

			particle.pos = pos;
			particle.rot = rot;
			particleLocal.velAndRotationVel[3] = rotVel;

			particle.currentFrame -= particleLocal.frameRate*deltaTime;

			const positionf64 = @as(Vec3d, @floatCast(pos)) + playerPos;
			const intPos: vec.Vec3i = @floor(positionf64);
			const light: [6]u8 = main.renderer.mesh_storage.getLight(intPos[0], intPos[1], intPos[2]) orelse @splat(0);
			const compressedLight =
				@as(u32, light[0] >> 3) << 25 |
				@as(u32, light[1] >> 3) << 20 |
				@as(u32, light[2] >> 3) << 15 |
				@as(u32, light[3] >> 3) << 10 |
				@as(u32, light[4] >> 3) << 5 |
				@as(u32, light[5] >> 3);
			particle.light = compressedLight;

			i += 1;
		}
		previousPlayerPos = playerPosInt;
	}

	fn collideOnAxis(v3Pos: *Vec3d, posDelta: Vec4f, hitBox: physics.collision.Box, comptime dir: u2, colisionDelta: *Vec3f) bool {
		v3Pos.*[dir] += posDelta[dir];
		if (physics.collision.collides(.client, @fromBackingInt(dir), -posDelta[dir], v3Pos.*, hitBox)) |box| {
			if (posDelta[dir] < 0) {
				colisionDelta[dir] = 1;
				v3Pos.*[dir] = box.max[dir] - hitBox.min[dir] + physics.epsilon;
			} else {
				colisionDelta[dir] = -1;
				v3Pos.*[dir] = box.min[dir] - hitBox.max[dir] - physics.epsilon;
			}
			return true;
		}
		return false;
	}

	pub fn removeParticle(i: u32) void {
		particleCount -= 1;
		particles[i] = particles[particleCount];
		particlesLocal[i] = particlesLocal[particleCount];
	}

	fn addParticle(typ: u32, particleTypeLocal: ParticleTypeLocal, particleType: ParticleType, pos: Vec3d, vel: Vec3f, collides: bool, properties: EmitterProperties) void {
		const lifeTime = properties.lifeTime.get(&main.seed);
		if (lifeTime == 0) return;
		const density = particleTypeLocal.density.get(&main.seed);
		const rot = if (properties.randomizeRotation) random.nextFloat(&main.seed)*std.math.pi*2 else 0;
		const rotVel = particleTypeLocal.rotVel.get(&main.seed);
		const dragCoeff = particleTypeLocal.dragCoefficient.get(&main.seed);

		const loopTime = lifeTime/if (particleTypeLocal.loopTime) |l| l.get(&main.seed) else lifeTime;
		particles[particleCount] = Particle{
			.pos = @as(Vec3f, @floatCast(pos - @as(Vec3d, @floatFromInt(previousPlayerPos)))),
			.rot = rot,
			.typ = typ,
			.currentFrame = loopTime*particleType.frameCount,
		};
		particlesLocal[particleCount] = ParticleLocal{
			.velAndRotationVel = vec.combine(vel, rotVel),
			.frameRate = 1/lifeTime*loopTime*particleType.frameCount,
			.density = density,
			.dragCoefficient = dragCoeff,
			.collides = collides,
		};
		particleCount += 1;
	}

	pub fn render(currentFrame: *graphics.vulkan.Frame, ambientLight: Vec3f) void {
		const positionOffset: Vec3f = @floatCast(game.player.getEyePosBlocking() - @as(Vec3d, @floatFromInt(previousPlayerPos)));
		const billboardMatrix = Mat4f.rotationZ(-game.camera.rotation[2] + std.math.pi*0.5).mul(Mat4f.rotationY(game.camera.rotation[0] - std.math.pi*0.5));

		if (main.settings.launch_config.vulkanTestingMode) {
			particlesSSBO.bufferSubData(Particle, particles[0..particleCount]);
			currentFrame.renderCommands.bindPipeline(currentFrame, pipeline, null);

			currentFrame.renderCommands.bindDescriptors(pipeline, &.{
				.{.image = .{.binding = 0, .image = particle_manager.textureArray.?.vulkanImage}},
				.{.image = .{.binding = 1, .image = particle_manager.emissionTextureArray.?.vulkanImage}},
				.{.ssbo = .{.binding = 13, .ssbo = particlesSSBO}},
				.{.ssbo = .{.binding = 14, .ssbo = particle_manager.particleTypesSSBO}},
			});
			currentFrame.renderCommands.pushConstants(pipeline, &Uniforms{
				.billboardMatrix = billboardMatrix.toGl(),
				.positionOffset = positionOffset,
				.ambientLight = ambientLight,
			});
			graphics.frame_uniforms.bindToPipeline(currentFrame.renderCommands, pipeline);

			currentFrame.renderCommands.bindVertexArray(chunk_meshing.vao);

			const maxQuads = chunk_meshing.maxQuadsInIndexBuffer;
			const count = @divCeil(particleCount, maxQuads);
			for (0..count) |i| {
				const particleOffset = (maxQuads*4)*i;
				const particleCurrentCount: u32 = @min(maxQuads, particleCount - maxQuads*i);
				currentFrame.renderCommands.drawIndexed(particleCurrentCount*6, .{.firstVertex = @intCast(particleOffset)});
			}
		} else {
			particlesSSBO.bufferSubData(Particle, particles[0..particleCount]);

			pipeline.bind(null);

			c.glUniform3fv(uniforms.ambientLight, 1, @ptrCast(&ambientLight));
			c.glUniform3fv(uniforms.positionOffset, 1, @ptrCast(&positionOffset));

			c.glUniformMatrix4fv(uniforms.billboardMatrix, 1, c.GL_TRUE, @ptrCast(&billboardMatrix));

			c.glActiveTexture(c.GL_TEXTURE0);
			particle_manager.textureArray.?.bind();
			c.glActiveTexture(c.GL_TEXTURE1);
			particle_manager.emissionTextureArray.?.bind();

			chunk_meshing.vao.bind();

			const maxQuads = chunk_meshing.maxQuadsInIndexBuffer;
			const count = @divCeil(particleCount, maxQuads);
			for (0..count) |i| {
				const particleOffset = (maxQuads*4)*i;
				const particleCurrentCount: u32 = @min(maxQuads, particleCount - maxQuads*i);
				c.glDrawElementsBaseVertex(c.GL_TRIANGLES, @intCast(particleCurrentCount*6), c.GL_UNSIGNED_INT, null, @intCast(particleOffset));
			}
		}
	}

	pub fn getParticleCount() u32 {
		return particleCount;
	}

	pub fn addParticlesFromNetwork(emitter: Emitter, pos: Vec3d, count: u32) void {
		mutex.lock();
		defer mutex.unlock();
		networkCreationQueue.append(main.worldArena, .{.emitter = emitter, .pos = pos, .count = count});
	}
};

pub const EmitterProperties = struct {
	speed: RandomRange(f32),
	lifeTime: RandomRange(f32),
	randomizeRotation: bool,

	pub fn parse(zon: ZonElement) EmitterProperties {
		return EmitterProperties{
			.speed = RandomRange(f32).fromZon(zon.getChild("speed")) orelse .init(1, 1.5),
			.lifeTime = RandomRange(f32).fromZon(zon.getChild("lifeTime")) orelse .init(0.75, 1),
			.randomizeRotation = zon.get(bool, "randomRotate") orelse true,
		};
	}
};

pub const DirectionMode = union(enum) {
	// The particle goes in the direction away from the center
	spread: void,
	// The particle goes in a random direction
	scatter: void,
	// The particle goes in the specified direction
	direction: Vec3f,

	pub fn parse(zon: ZonElement) !DirectionMode {
		const dirModeName = zon.get([]const u8, "mode") orelse @tagName(DirectionMode.spread);
		const dirMode = std.meta.stringToEnum(std.meta.Tag(DirectionMode), dirModeName) orelse return error.InvalidDirectionMode;
		return switch (dirMode) {
			.direction => .{.direction = zon.get(Vec3f, "direction") orelse .{0, 0, 1}},
			inline else => |mode| @unionInit(DirectionMode, @tagName(mode), {}),
		};
	}
};

pub const Emitter = struct { // MARK: Emitter
	typ: u16 = 0,
	collides: bool,
	spawnShape: SpawnShape,
	properties: EmitterProperties,
	mode: DirectionMode,

	pub const SpawnShape = union(enum) {
		point: SpawnPoint,
		sphere: SpawnSphere,
		cube: SpawnCube,

		pub fn spawn(self: SpawnShape, pos: Vec3d, properties: EmitterProperties, mode: DirectionMode) struct { Vec3d, Vec3f } {
			return switch (self) {
				inline else => |shape| shape.spawn(pos, properties, mode),
			};
		}

		pub fn parse(zon: ZonElement) !SpawnShape {
			const typeZon = zon.get([]const u8, "shape") orelse @tagName(SpawnShape.point);
			const spawnType = std.meta.stringToEnum(std.meta.Tag(SpawnShape), typeZon) orelse return error.InvalidType;
			return switch (spawnType) {
				inline else => |shape| @unionInit(SpawnShape, @tagName(shape), try @FieldType(SpawnShape, @tagName(shape)).parse(zon)),
			};
		}
	};

	pub const SpawnPoint = struct {
		pub fn spawn(_: SpawnPoint, pos: Vec3d, properties: EmitterProperties, mode: DirectionMode) struct { Vec3d, Vec3f } {
			const particlePos = pos;
			const speed: Vec3f = @splat(properties.speed.get(&main.seed));
			const dir: Vec3f = switch (mode) {
				.direction => |dir| vec.normalize(dir),
				.scatter, .spread => vec.normalize(random.nextFloatVectorSigned(3, &main.seed)),
			};
			const particleVel = dir*speed;

			return .{particlePos, particleVel};
		}

		pub fn parse(_: ZonElement) !SpawnPoint {
			return SpawnPoint{};
		}
	};

	pub const SpawnSphere = struct {
		radius: f32,

		pub fn spawn(self: SpawnSphere, pos: Vec3d, properties: EmitterProperties, mode: DirectionMode) struct { Vec3d, Vec3f } {
			const spawnPos: Vec3f = @splat(self.radius);
			var offsetPos: Vec3f = undefined;
			while (true) {
				offsetPos = random.nextFloatVectorSigned(3, &main.seed);
				if (vec.lengthSquare(offsetPos) <= 1) break;
			}
			const particlePos = pos + @as(Vec3d, @floatCast(offsetPos*spawnPos));
			const speed: Vec3f = @splat(properties.speed.get(&main.seed));
			const dir: Vec3f = switch (mode) {
				.direction => |dir| vec.normalize(dir),
				.scatter => vec.normalize(random.nextFloatVectorSigned(3, &main.seed)),
				.spread => @floatCast(offsetPos),
			};
			const particleVel = dir*speed;

			return .{particlePos, particleVel};
		}

		pub fn parse(zon: ZonElement) !SpawnSphere {
			return SpawnSphere{
				.radius = zon.get(f32, "radius") orelse 1,
			};
		}
	};

	pub const SpawnCube = struct {
		size: Vec3f,

		pub fn spawn(self: SpawnCube, pos: Vec3d, properties: EmitterProperties, mode: DirectionMode) struct { Vec3d, Vec3f } {
			const spawnPos: Vec3f = self.size;
			const offsetPos: Vec3f = random.nextFloatVectorSigned(3, &main.seed);
			const particlePos = pos + @as(Vec3d, @floatCast(offsetPos*spawnPos));
			const speed: Vec3f = @splat(properties.speed.get(&main.seed));
			const dir: Vec3f = switch (mode) {
				.direction => |dir| vec.normalize(dir),
				.scatter => vec.normalize(random.nextFloatVectorSigned(3, &main.seed)),
				.spread => vec.normalize(@as(Vec3f, @floatCast(offsetPos))),
			};
			const particleVel = dir*speed;

			return .{particlePos, particleVel};
		}

		pub fn parse(zon: ZonElement) !SpawnCube {
			return SpawnCube{
				.size = zon.get(Vec3f, "size") orelse @splat(zon.get(f32, "size") orelse 1),
			};
		}
	};

	pub fn init(id: []const u8, collides: bool, spawnShape: SpawnShape, properties: EmitterProperties, mode: DirectionMode) Emitter {
		const typ = particle_manager.particleTypeHashmap.get(id) orelse 0;

		return Emitter{
			.typ = typ,
			.collides = collides,
			.spawnShape = spawnShape,
			.properties = properties,
			.mode = mode,
		};
	}

	pub fn initFromZon(id: []const u8, collides: bool, zon: ZonElement) Emitter {
		const typ = particle_manager.particleTypeHashmap.get(id) orelse 0;
		const mode = DirectionMode.parse(zon) catch |err| blk: {
			std.log.err("Error while parsing direction mode: \"{s}\"", .{@errorName(err)});
			break :blk .spread;
		};
		const spawnShape = Emitter.SpawnShape.parse(zon) catch |err| blk: {
			std.log.err("Error while parsing particle spawn data: \"{s}\"", .{@errorName(err)});
			break :blk Emitter.SpawnShape{.point = .{}};
		};

		return Emitter{
			.typ = typ,
			.collides = collides,
			.spawnShape = spawnShape,
			.properties = EmitterProperties.parse(zon),
			.mode = mode,
		};
	}

	pub fn spawnParticles(self: Emitter, pos: Vec3d, spawnCount: u32) void {
		const count = @min(spawnCount, particle_system.maxCapacity - particle_system.particleCount);
		for (0..count) |_| {
			const particlePos, const particleVel = self.spawnShape.spawn(pos, self.properties, self.mode);

			const particleTypeLocal = particle_manager.typesLocal.items[self.typ];
			const particleType = particle_manager.types.items[self.typ];
			particle_system.addParticle(self.typ, particleTypeLocal, particleType, particlePos, particleVel, self.collides, self.properties);
		}
	}
};

pub const ParticleType = struct {
	frameCount: f32,
	startFrame: f32,
	size: f32,
};

pub const ParticleTypeLocal = struct {
	density: RandomRange(f32),
	rotVel: RandomRange(f32),
	dragCoefficient: RandomRange(f32),
	loopTime: ?RandomRange(f32),
	onCollide: main.callbacks.ParticleCollideCallback,
};

pub const Particle = extern struct {
	pos: [3]f32 align(16),
	rot: f32 = 0,
	currentFrame: f32 = 1,
	light: u32 = 0,
	typ: u32,
	// 4 bytes left for use
};

pub const ParticleLocal = struct {
	velAndRotationVel: Vec4f,
	frameRate: f32,
	density: f32,
	dragCoefficient: f32,
	collides: bool,
};
