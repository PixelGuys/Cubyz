const std = @import("std");
const Atomic = std.atomic.Value;

const main = @import("main");
const assets = @import("assets.zig");
const itemdrop = @import("itemdrop.zig");
const ClientItemDropManager = itemdrop.ClientItemDropManager;
const items = @import("items.zig");
const ClientInventory = items.Inventory.ClientInventory;
const ZonElement = main.ZonElement;
const network = @import("network.zig");
const particles = @import("particles.zig");
const Connection = network.Connection;
const ConnectionManager = network.ConnectionManager;
const vec = @import("vec.zig");
const Vec2f = vec.Vec2f;
const Vec3i = vec.Vec3i;
const Vec3f = vec.Vec3f;
const Vec4f = vec.Vec4f;
const Vec3d = vec.Vec3d;
const Mat4f = vec.Mat4f;
const graphics = @import("graphics.zig");
const Fog = graphics.Fog;
const renderer = @import("renderer.zig");
const settings = @import("settings.zig");
const Block = main.blocks.Block;
const physics = main.physics;
const keyboard = main.keyboard;

pub const camera = struct { // MARK: camera
	pub var rotation: Vec3f = Vec3f{0, 0, 0};
	pub var direction: Vec3f = Vec3f{0, 0, 0};
	pub var viewMatrix: Mat4f = Mat4f.identity();
	pub fn moveRotation(mouseX: f32, mouseY: f32) void {
		// Mouse movement along the y-axis rotates the image along the x-axis.
		rotation[0] += mouseY;
		const bound = std.math.pi/2.0 - 0.001;
		rotation[0] = std.math.clamp(rotation[0], -bound, bound);
		// Mouse movement along the x-axis rotates the image along the z-axis.
		rotation[2] += mouseX;
	}

	pub fn updateViewMatrix() void {
		direction = vec.rotateZ(vec.rotateX(Vec3f{0, 1, 0}, -rotation[0]), -rotation[2]);
		viewMatrix = Mat4f.identity().mul(Mat4f.rotationX(rotation[0])).mul(Mat4f.rotationZ(rotation[2]));
	}
};

pub const DamageType = enum(u8) {
	heal = 0, // For when you are adding health
	kill = 1,
	fall = 2,
	heat = 3,
	spiky = 4,

	pub fn sendMessage(self: DamageType, name: []const u8) void {
		switch (self) {
			.heal => main.server.sendMessage("{s}§#ffffff was healed", .{name}),
			.kill => main.server.sendMessage("{s}§#ffffff was killed", .{name}),
			.fall => main.server.sendMessage("{s}§#ffffff died of fall damage", .{name}),
			.heat => main.server.sendMessage("{s}§#ffffff burned to death", .{name}),
			.spiky => main.server.sendMessage("{s}§#ffffff experienced death by 1000 needles", .{name}),
		}
	}
};

pub const player = struct { // MARK: player
	pub const EyeData = struct {
		pos: Vec3d = .{0, 0, 0},
		vel: Vec3d = .{0, 0, 0},
		coyote: f64 = 0.0,
		step: @Vector(3, bool) = .{false, false, false},
		box: physics.collision.Box = .{
			.min = -Vec3d{standingBoundingBoxExtent[0]*0.2, standingBoundingBoxExtent[1]*0.2, 0.6},
			.max = Vec3d{standingBoundingBoxExtent[0]*0.2, standingBoundingBoxExtent[1]*0.2, 0.9 - 0.05},
		},
		desiredPos: Vec3d = .{0, 0, 1.7 - standingBoundingBoxExtent[2]},
	};
	pub var super: main.server.Entity = .{};
	pub var eye: EyeData = .{};
	pub var crouching: bool = false;
	pub var id: main.entity.Entity = .noValue;
	pub var isFlying: Atomic(bool) = .init(false);
	pub var isGhost: Atomic(bool) = .init(false);
	pub var hyperSpeed: Atomic(bool) = .init(false);
	pub var mutex: main.utils.Mutex = .{};
	pub const inventorySize = 32;
	pub var inventory: ClientInventory = undefined;
	pub var selectedSlot: u32 = 0;
	pub const defaultBlockDamage: f32 = 1;
	pub var inputSpeed: f64 = 0;

	pub var selectionPosition1: ?Vec3i = null;
	pub var selectionPosition2: ?Vec3i = null;

	pub var friction: physics.FrictionState = .{.current = 0, .mobile = 0};
	pub var volumeProperties: physics.collision.VolumeProperties = .{.density = 0, .maxDensity = 0, .mobileFriction = 0, .terminalVelocity = 0, .climbingSpeed = 1.0};

	pub var onGround: bool = false;
	pub var jumpCooldown: f64 = 0;
	pub var jumpCoyote: f64 = 0;
	pub const jumpCooldownConstant = 0.3;
	pub const jumpCoyoteTimeConstant = 0.100;

	pub const standingBoundingBoxExtent: Vec3d = .{0.3, 0.3, 0.9};
	pub const crouchingBoundingBoxExtent: Vec3d = .{0.3, 0.3, 0.725};
	pub var crouchPerc: f32 = 0;

	pub var outerBoundingBoxExtent: Vec3d = standingBoundingBoxExtent;
	pub var outerBoundingBox: physics.collision.Box = .{
		.min = -standingBoundingBoxExtent,
		.max = standingBoundingBoxExtent,
	};
	pub const jumpHeight = 1.25;

	fn loadFrom(zon: ZonElement) !void {
		try super.loadFrom(id, zon, .client, undefined);
	}

	pub fn setPosBlocking(newPos: Vec3d) void {
		mutex.lock();
		defer mutex.unlock();
		super.pos = newPos;
	}

	pub fn getPosBlocking() Vec3d {
		mutex.lock();
		defer mutex.unlock();
		return super.pos;
	}

	pub fn getVelBlocking() Vec3d {
		mutex.lock();
		defer mutex.unlock();
		return super.vel;
	}

	pub fn getEyePosBlocking() Vec3d {
		mutex.lock();
		defer mutex.unlock();
		return eye.pos + super.pos + eye.desiredPos;
	}

	pub fn getEyeVelBlocking() Vec3d {
		mutex.lock();
		defer mutex.unlock();
		return eye.vel;
	}

	pub fn getEyeCoyoteBlocking() f64 {
		mutex.lock();
		defer mutex.unlock();
		return eye.coyote;
	}

	pub fn getJumpCoyoteBlocking() f64 {
		mutex.lock();
		defer mutex.unlock();
		return jumpCoyote;
	}

	pub fn updateGamemode(newGamemode: main.entity.components.@"cubyz:gamemode".Gamemode) void {
		if (newGamemode != .creative) {
			isFlying.store(false, .monotonic);
			isGhost.store(false, .monotonic);
			hyperSpeed.store(false, .monotonic);
		}
	}

	pub fn getGamemode() main.entity.components.@"cubyz:gamemode".Gamemode {
		const gamemode = main.entity.components.@"cubyz:gamemode".client.get(id) orelse return .survival;
		return gamemode;
	}

	pub fn isActuallyFlying() bool {
		return isFlying.load(.monotonic) and !isGhost.load(.monotonic);
	}

	pub fn steppingHeight() Vec3d {
		if (onGround) {
			return .{0, 0, 0.6};
		} else {
			return .{0, 0, 0.08};
		}
	}

	pub fn placeBlock(mods: main.Window.Key.Modifiers) void {
		if (main.renderer.mesh_selection.getSelection(inventory.getItem(selectedSlot), .client)) |selection| blk: {
			const mesh = main.renderer.mesh_storage.getMesh(.initFromWorldPos(selection.blockPos, 1)) orelse break :blk;
			const block = mesh.chunk.getBlock(selection.blockPos[0] - mesh.pos.wx, selection.blockPos[1] - mesh.pos.wy, selection.blockPos[2] - mesh.pos.wz);
			const onInteract = block.onInteract();
			if (!mods.shift) {
				if (onInteract.run(.{.blockPos = selection.blockPos, .block = block, .chunk = mesh.chunk}) == .handled) return;
			}
		}

		inventory.placeBlock(selectedSlot);
	}

	pub fn kill(spawnPos: Vec3d) void {
		player.super.pos = spawnPos;
		player.super.vel = .{0, 0, 0};

		player.super.health = player.super.maxHealth;
		player.super.energy = player.super.maxEnergy;

		player.eye = .{};
		player.jumpCoyote = 0;
	}

	pub fn dropFromHand(mods: main.Window.Key.Modifiers) void {
		if (mods.shift) {
			inventory.dropStack(selectedSlot);
		} else {
			inventory.dropOne(selectedSlot);
		}
	}

	pub fn breakBlock(deltaTime: f64) void {
		inventory.breakBlock(selectedSlot, deltaTime);
	}

	pub fn acquireSelectedBlock() void {
		if (main.renderer.mesh_selection.getSelection(inventory.getItem(selectedSlot), .client)) |selection| {
			const block = main.renderer.mesh_storage.getBlockFromRenderThread(selection.blockPos[0], selection.blockPos[1], selection.blockPos[2]) orelse return;

			const item: items.Item = for (0..items.itemListSize) |idx| {
				const baseItem: main.items.BaseItemIndex = @fromBackingInt(@intCast(idx));
				if (baseItem.block() == block.typ) {
					break .{.baseItem = baseItem};
				}
			} else return;

			// Check if there is already a slot with that item type
			for (0..12) |slotIdx| {
				if (std.meta.eql(inventory.getItem(slotIdx), item)) {
					if (getGamemode() == .creative) {
						inventory.fillFromCreative(@intCast(slotIdx), item);
					}
					selectedSlot = @intCast(slotIdx);
					return;
				}
			}

			if (getGamemode() == .creative) {
				const targetSlot = blk: {
					if (inventory.getItem(selectedSlot) == .null) break :blk selectedSlot;
					// Look for an empty slot
					for (0..12) |slotIdx| {
						if (inventory.getItem(slotIdx) == .null) {
							break :blk slotIdx;
						}
					}
					break :blk selectedSlot;
				};

				inventory.fillFromCreative(@intCast(targetSlot), item);
				selectedSlot = @intCast(targetSlot);
			}
		}
	}
};

pub const World = struct { // MARK: World
	conn: *Connection,
	manager: *ConnectionManager,
	name: []const u8,
	milliTime: i64,
	gameTime: Atomic(i64) = .init(0),
	dayTime: DayTime = .{},
	connected: bool = true,
	paused: bool = true,
	blockPalette: *assets.Palette = undefined,
	itemPalette: *assets.Palette = undefined,
	proceduralItemPalette: *assets.Palette = undefined,
	biomePalette: *assets.Palette = undefined,
	entityModelPalette: *assets.Palette = undefined,
	entityComponentPalette: *assets.Palette = undefined,
	itemDrops: ClientItemDropManager = undefined,
	playerBiome: Atomic(*const main.server.terrain.biomes.Biome) = undefined,

	shouldRestart: std.atomic.Value(bool) = .init(false),
	shouldReload: bool = false,

	fn connect(self: *World) !ZonElement {
		main.heap.allocators.createWorldArena();
		errdefer main.heap.allocators.destroyWorldArena();

		self.conn.handShakeState.store(if (self.shouldReload) .reload else .start, .monotonic);

		self.* = .{
			.conn = self.conn,
			.manager = self.manager,
			.name = "client",
			.milliTime = main.timestamp().toMilliseconds(),
		};

		return try network.protocols.handshake.clientSide(self.conn, settings.playerName);
	}

	pub fn init(self: *World, ip: []const u8, manager: *ConnectionManager) !ZonElement {
		self.conn = try Connection.init(manager, ip, null);
		errdefer self.conn.deinit();
		self.manager = manager;
		while (true) {
			return self.connect() catch |err| switch (err) {
				error.RestartAgain => {
					std.log.warn("Server restarted while joining", .{});
					continue;
				},
				inline else => |e| return e,
			};
		}
	}

	pub fn @"continue"(self: *World) !void {
		try self.finishHandshake(try self.connect());
	}

	pub fn deinit(self: *World) void {
		if (main.server.world != null) {
			main.server.stop(.stopAndWait);
		}

		if (main.settings.launch_config.vulkanTestingMode) {
			graphics.vulkan.waitForDeviceToFinish();
		}

		self.conn.deinit();

		self.connected = false;
		self.pause();
		self.manager.deinit();
	}
	pub fn pause(self: *World) void {
		main.threadPool.pause();
		defer main.threadPool.@"continue"();
		defer main.threadPool.updateTaskPriority();

		self.paused = true;

		// TODO: Close all world related guis.
		main.gui.inventory.deinit();
		main.gui.deinit();
		main.gui.init();
		player.inventory.deinit(main.globalAllocator);
		main.sync.client.reset();

		player.super.deinit(.client);
		main.entity.client.clear();
		main.systems.client.clear();
		self.itemDrops.deinit();
		self.blockPalette.deinit();
		self.itemPalette.deinit();
		self.proceduralItemPalette.deinit();
		self.biomePalette.deinit();
		self.entityComponentPalette.deinit();
		self.entityModelPalette.deinit();
		renderer.mesh_storage.deinit();
		renderer.mesh_storage.init();
		assets.unloadAssets();
		main.heap.allocators.destroyWorldArena();
	}

	pub fn finishHandshake(self: *World, zon: ZonElement) !void {
		self.conn.manager.world = self;
		main.game.world = self;
		errdefer main.heap.allocators.destroyWorldArena();
		errdefer self.conn.deinit();
		self.itemDrops.init(main.globalAllocator);
		errdefer self.itemDrops.deinit();

		// TODO: Consider using a per-world allocator.
		self.blockPalette = try assets.Palette.init(main.globalAllocator, zon.getChild("blockPalette"), "cubyz:air");
		errdefer self.blockPalette.deinit();
		self.biomePalette = try assets.Palette.init(main.globalAllocator, zon.getChild("biomePalette"), null);
		errdefer self.biomePalette.deinit();
		self.itemPalette = try assets.Palette.init(main.globalAllocator, zon.getChild("itemPalette"), null);
		errdefer self.itemPalette.deinit();
		self.proceduralItemPalette = try assets.Palette.init(main.globalAllocator, zon.getChild("toolPalette"), null);
		errdefer self.proceduralItemPalette.deinit();
		self.entityModelPalette = try assets.Palette.init(main.globalAllocator, zon.getChild("entityModelPalette"), "cubyz:missing");
		errdefer self.entityModelPalette.deinit();
		self.entityComponentPalette = try assets.Palette.init(main.globalAllocator, zon.getChild("entityComponentPalette"), null);
		errdefer self.entityComponentPalette.deinit();

		const path = main.stackAllocator.print("{s}/serverAssets", .{main.files.cubyzDirStr()});
		defer main.stackAllocator.free(path);
		try assets.loadWorldAssets(path, self.blockPalette, self.itemPalette, self.proceduralItemPalette, self.biomePalette, self.entityModelPalette, self.entityComponentPalette);
		player.id = @fromBackingInt(zon.get(u32, "player_id") orelse @backingInt(main.entity.Entity.noValue));
		player.inventory = ClientInventory.init(main.globalAllocator, player.inventorySize, .serverShared, .{.playerInventory = player.id}, .{});
		self.playerBiome = .init(main.server.terrain.biomes.getPlaceholderBiome());
		main.audio.setMusic(self.playerBiome.raw.preferredMusic);

		main.Window.setMouseGrabbed(true);
		main.blocks.meshes.generateTextureArray();
		main.particles.particle_manager.generateTextureArray();
		main.models.uploadModels();
		main.entityModel.loadModelsAndTexture();

		try player.loadFrom(zon.getChild("player"));
		main.network.protocols.handshake.signalLoadedAssets();

		self.paused = false;
	}

	pub fn update(self: *World, deltaTime: f64) void {
		const newTime: i64 = main.timestamp().toMilliseconds();
		while (self.milliTime +% 100 -% newTime < 0) {
			self.milliTime +%= 100;
			var curTime = self.gameTime.load(.monotonic);
			while (self.gameTime.cmpxchgWeak(curTime, curTime +% 1, .monotonic, .monotonic)) |actualTime| {
				curTime = actualTime;
			}
		}
		network.protocols.player_position.send(self.conn, player.getPosBlocking(), player.getVelBlocking(), @intCast(newTime & 65535));
		self.dayTime.update(deltaTime);
	}

	pub const DayTime = struct { // MARK: DayTime
		// Lengths of parts of the in-game day cycle in 100ms
		const dayDuration = 7200; // 12 minutes
		const duskDuration = 1200; // 2 minutes
		const nightDuration = 4800; // 8 minutes
		const dawnDuration = 1200; // 2 minutes

		pub const dayStart = 0;
		pub const duskStart = dayStart + dayDuration;
		pub const nightStart = duskStart + duskDuration;
		pub const dawnStart = nightStart + nightDuration;

		const dayCycleLength = dawnStart + dawnDuration; // 24 minutes or 14400 ticks

		// The celestial sphere spins about an axis raised celestialPoleAltitude above the horizon,
		// with the sun solarDeclination radians off the sphere's equator.
		// We can use the sunrise equation when the sun sits on the horizon:
		//     cos(sunsetHourAngle) = -tan(celestialPoleAltitude)*tan(solarDeclination)
		const daylightFraction = @as(f32, @floatFromInt(dayDuration + (dawnDuration + duskDuration)/2))/@as(f32, @floatFromInt(dayCycleLength));
		const sunsetHourAngle: f32 = std.math.pi*daylightFraction;
		const solarDeclination = std.math.degreesToRadians(23); // equals Earth's axial tilt since it's always the solstice, can later be used to position sun in the sky
		pub const celestialPoleAltitude = std.math.atan(-@cos(sunsetHourAngle)/@tan(solarDeclination));

		const minimumAmbientLight: f32 = 0.1;

		biomeFog: Fog = Fog{.skyColor = .{0.8, 0.8, 1}, .fogColor = .{0.8, 0.8, 1}, .density = 1.0/15.0/128.0, .fogLower = 100, .fogHigher = 1000},
		fog: Fog = Fog{.skyColor = .{0.8, 0.8, 1}, .fogColor = .{0.8, 0.8, 1}, .density = 1.0/15.0/128.0, .fogLower = 100, .fogHigher = 1000},
		ambientLight: f32 = 0,
		dayTime: i64 = 0,
		dayPhase: DayPhase = .{.day = 0},

		const DayPhase = union(enum) {
			day: f32,
			dusk: f32,
			night: f32,
			dawn: f32,
		};

		fn updateTimeOfDay(self: *DayTime) void {
			const dayTime: i64 = @intCast(@mod(world.?.gameTime.load(.monotonic), dayCycleLength));
			self.dayTime = dayTime;

			if (dayTime < duskStart) {
				self.dayPhase = .{.day = @as(f32, @floatFromInt(dayTime - dayStart))/@as(f32, @floatFromInt(dayDuration))};
				return;
			}

			if (dayTime < nightStart) {
				self.dayPhase = .{.dusk = @as(f32, @floatFromInt(dayTime - duskStart))/@as(f32, @floatFromInt(duskDuration))};
				return;
			}

			if (dayTime < dawnStart) {
				self.dayPhase = .{.night = @as(f32, @floatFromInt(dayTime - nightStart))/@as(f32, @floatFromInt(nightDuration))};
				return;
			}

			self.dayPhase = .{.dawn = @as(f32, @floatFromInt(dayTime - dawnStart))/@as(f32, @floatFromInt(dawnDuration))};
		}

		pub fn getDayProgress(self: *DayTime) f32 {
			return @as(f32, @floatFromInt(self.dayTime))/@as(f32, @floatFromInt(dayCycleLength));
		}

		pub fn getStarOpacity(self: *DayTime) f32 {
			return switch (self.dayPhase) {
				.day => 0,
				.dusk => |dusk| dusk,
				.night => 1,
				.dawn => |dawn| 1 - dawn,
			};
		}

		fn updateAmbientLight(self: *DayTime) void {
			self.ambientLight = switch (self.dayPhase) {
				.day => 1,
				.dusk => |dusk| 1 - dusk*(1 - minimumAmbientLight),
				.night => minimumAmbientLight,
				.dawn => |dawn| minimumAmbientLight + dawn*(1 - minimumAmbientLight),
			};
		}

		fn getSkyColorFactor(self: *DayTime) Vec3f {
			return switch (self.dayPhase) {
				.day => @splat(1),
				.night => @splat(0),
				.dusk, .dawn => |progress| {
					const solarPresence = if (self.dayPhase == .dusk) 1 - progress else progress;

					var skyColorFactor: Vec3f = undefined;
					// b:
					if (solarPresence < 0.5) {
						skyColorFactor[2] = 0;
					} else {
						skyColorFactor[2] = (solarPresence - 0.5)/0.5;
					}
					// g:
					if (solarPresence < 0.25) {
						skyColorFactor[1] = 0;
					} else if (solarPresence < 0.75) {
						skyColorFactor[1] = (solarPresence - 0.25)/0.5;
					} else {
						skyColorFactor[1] = 1;
					}
					// r:
					if (solarPresence < 0.5) {
						skyColorFactor[0] = solarPresence/0.5;
					} else {
						skyColorFactor[0] = 1;
					}

					return skyColorFactor;
				},
			};
		}

		pub fn update(self: *DayTime, deltaTime: f64) void {
			self.updateTimeOfDay();
			const biome = world.?.playerBiome.load(.monotonic);

			const t = 1 - @as(f32, @floatCast(@exp(-2*deltaTime)));

			self.biomeFog.fogColor += (biome.fogColor - self.biomeFog.fogColor)*@as(Vec3f, @splat(t));
			self.biomeFog.skyColor += (biome.skyColor - self.biomeFog.skyColor)*@as(Vec3f, @splat(t));
			self.biomeFog.density += (biome.fogDensity - self.biomeFog.density)*t;
			self.biomeFog.fogLower += (biome.fogLower - self.biomeFog.fogLower)*t;
			self.biomeFog.fogHigher += (biome.fogHigher - self.biomeFog.fogHigher)*t;

			const skyColorFactor = self.getSkyColorFactor();
			self.updateAmbientLight();

			self.fog.fogColor = self.biomeFog.fogColor*skyColorFactor;
			self.fog.skyColor = self.biomeFog.skyColor*skyColorFactor;
			self.fog.density = self.biomeFog.density;
			self.fog.fogLower = self.biomeFog.fogLower;
			self.fog.fogHigher = self.biomeFog.fogHigher;
		}
	};
};
pub var testWorld: World = undefined; // TODO:
pub var world: ?*World = null;

pub var projectionMatrix: Mat4f = Mat4f.identity();

var nextBlockPlaceTime: ?std.Io.Timestamp = null;
var nextBlockBreakTime: ?std.Io.Timestamp = null;

pub fn pressPlace(mods: main.Window.Key.Modifiers) void {
	const time = main.timestamp();
	nextBlockPlaceTime = time.addDuration(main.settings.updateRepeatDelay);
	player.placeBlock(mods);
}

pub fn releasePlace(_: main.Window.Key.Modifiers) void {
	nextBlockPlaceTime = null;
}

pub fn pressBreak(_: main.Window.Key.Modifiers) void {
	const time = main.timestamp();
	nextBlockBreakTime = time.addDuration(main.settings.updateRepeatDelay);
	player.breakBlock(0);
}

pub fn releaseBreak(_: main.Window.Key.Modifiers) void {
	nextBlockBreakTime = null;
}

pub fn pressAcquireSelectedBlock(_: main.Window.Key.Modifiers) void {
	player.acquireSelectedBlock();
}

pub fn flyToggle(_: main.Window.Key.Modifiers) void {
	if (player.getGamemode() != .creative) return;

	const newIsFlying = !player.isActuallyFlying();

	player.isFlying.store(newIsFlying, .monotonic);
	player.isGhost.store(false, .monotonic);
}

pub fn ghostToggle(_: main.Window.Key.Modifiers) void {
	if (player.getGamemode() != .creative) return;

	const newIsGhost = !player.isGhost.load(.monotonic);

	player.isGhost.store(newIsGhost, .monotonic);
	player.isFlying.store(newIsGhost, .monotonic);
}

pub fn hyperSpeedToggle(_: main.Window.Key.Modifiers) void {
	if (player.getGamemode() != .creative) return;

	player.hyperSpeed.store(!player.hyperSpeed.load(.monotonic), .monotonic);
}

pub fn getBlockWithSide(comptime side: main.sync.Side, x: i32, y: i32, z: i32) ?Block {
	if (side == .client) {
		return main.renderer.mesh_storage.getBlockFromRenderThread(x, y, z);
	} else {
		return main.server.world.?.getBlock(x, y, z);
	}
}

pub fn update(deltaTime: f64) void { // MARK: update()
	if (world.?.shouldRestart.load(.acquire)) {
		restart();
	}
	main.sync.client.update() catch |err| {
		std.log.err("Got error while processing server sync commands: {s}. Disconnecting", .{@errorName(err)});
		main.exitToMenu();
		return;
	};

	physics.calculateVolumeProperties(.client, &player.volumeProperties, player.super.pos, player.outerBoundingBox, physics.playerAirTerminalVelocity);
	if (player.isFlying.load(.monotonic)) {
		player.friction = .{.current = 20, .mobile = 20};
	} else {
		physics.calculateFriction(.client, &player.volumeProperties, &player.friction, player.super.pos, player.outerBoundingBox, player.onGround);
	}
	var acc = Vec3d{0, 0, 0};
	const speedMultiplier: f32 = if (player.hyperSpeed.load(.monotonic)) 4.0 else 1.0;

	const density = if (player.isFlying.load(.monotonic)) 0.0 else player.volumeProperties.density;
	const maxDensity = if (player.isFlying.load(.monotonic)) 0.0 else player.volumeProperties.maxDensity;
	const isClimbing = if(player.isFlying.load(.monotonic)) false else player.volumeProperties.climbable;
	const climbingSpeed = if(player.isFlying.load(.monotonic)) 1.0 else player.volumeProperties.climbingSpeed;

	var jumping = false;
	player.jumpCooldown -= deltaTime;
	// At equillibrium we want to have dv/dt = a - λv = 0 → a = λ*v
	const fricMul = speedMultiplier*player.friction.mobile;

	const horizontalForward = vec.rotateZ(Vec3d{0, 1, 0}, -camera.rotation[2]);
	const forward = vec.normalize(std.math.lerp(horizontalForward, camera.direction, @as(Vec3d, @splat(density/@max(1.0, maxDensity)))));
	const right = Vec3d{-horizontalForward[1], horizontalForward[0], 0};
	var movementDir: Vec3d = .{0, 0, 0};

	player.inputSpeed = 0;

	if (main.Window.grabbed) {
		const walkingSpeed: f64 = if (player.crouching) 2.5 else 4.5;
		var movementSpeed: f64 = walkingSpeed*@min(1, vec.length(Vec2f{
			@max(keyboard.key("forward").value, keyboard.key("backward").value),
			@max(keyboard.key("left").value, keyboard.key("right").value),
		}));

		var isSprintingOnGround = false;
		var speedModifier = walkingSpeed;
		const horizontalClimbSpeed = 8;
		if (isClimbing) {
			speedModifier = horizontalClimbSpeed;
		}
		if (keyboard.key("sprint").pressed and !player.crouching) {
			if (player.isGhost.load(.monotonic)) {
				speedModifier = 128;
			} else if (player.isFlying.load(.monotonic)) {
				speedModifier = 32;
			} else {
				isSprintingOnGround = true;
			}
		}

		if (keyboard.key("forward").value > 0.0) {
			var forwardSpeedModifier = speedModifier;
			if (isSprintingOnGround) forwardSpeedModifier = 8;

			const totalSpeed = forwardSpeedModifier*keyboard.key("forward").value;
			movementSpeed = @max(movementSpeed, totalSpeed);
			movementDir += forward*@as(Vec3d, @splat(totalSpeed));
		}
		if (keyboard.key("backward").value > 0.0) {
			const totalSpeed = speedModifier*keyboard.key("backward").value;
			movementSpeed = @max(movementSpeed, totalSpeed);
			movementDir += forward*@as(Vec3d, @splat(-totalSpeed));
		}
		if (keyboard.key("left").value > 0.0) {
			const totalSpeed = speedModifier*keyboard.key("left").value;
			movementSpeed = @max(movementSpeed, totalSpeed);
			movementDir += right*@as(Vec3d, @splat(totalSpeed));
		}
		if (keyboard.key("right").value > 0.0) {
			const totalSpeed = speedModifier*keyboard.key("right").value;
			movementSpeed = @max(movementSpeed, totalSpeed);
			movementDir += right*@as(Vec3d, @splat(-totalSpeed));
		}
		if (keyboard.key("jump").pressed) {
			if (player.isFlying.load(.monotonic)) {
				if (keyboard.key("sprint").pressed) {
					if (player.isGhost.load(.monotonic)) {
						movementSpeed = @max(movementSpeed, 60);
						movementDir[2] += 60;
					} else {
						movementSpeed = @max(movementSpeed, 25);
						movementDir[2] += 25;
					}
				} else {
					movementSpeed = @max(movementSpeed, 5.5);
					movementDir[2] += 5.5;
				}
			} else if ((player.onGround or player.jumpCoyote > 0.0) and player.jumpCooldown <= 0) {
				jumping = true;
				player.jumpCooldown = player.jumpCooldownConstant;
				if (!player.onGround) {
					player.eye.coyote = 0;
				}
				player.jumpCoyote = 0;
			} else if (!keyboard.key("fall").pressed) {
				movementSpeed = @max(movementSpeed, walkingSpeed);
				movementDir[2] += walkingSpeed;
			}
		} else {
			player.jumpCooldown = 0;
		}
		if (keyboard.key("fall").pressed) {
			if (player.isFlying.load(.monotonic)) {
				if (keyboard.key("sprint").pressed) {
					if (player.isGhost.load(.monotonic)) {
						movementSpeed = @max(movementSpeed, 60);
						movementDir[2] -= 60;
					} else {
						movementSpeed = @max(movementSpeed, 8)*keyboard.key("forward").value;
						movementDir += forward*@as(Vec3d, @splat(8*keyboard.key("forward").value));
					}
				} else {
					movementSpeed = @max(movementSpeed, walkingSpeed)*keyboard.key("forward").value;
					movementDir += forward*@as(Vec3d, @splat(walkingSpeed*keyboard.key("forward").value));
				}
			}
			if(keyboard.key("backward").value > 0.0) {
				movementSpeed = @max(movementSpeed, walkingSpeed)*keyboard.key("backward").value;
				movementDir += forward*@as(Vec3d, @splat(-walkingSpeed*keyboard.key("backward").value));
			}
			if(keyboard.key("left").value > 0.0) {
				movementSpeed = @max(movementSpeed, walkingSpeed)*keyboard.key("left").value;
				movementDir += right*@as(Vec3d, @splat(walkingSpeed*keyboard.key("left").value));
			}
			if(keyboard.key("right").value > 0.0) {
				movementSpeed = @max(movementSpeed, walkingSpeed)*keyboard.key("right").value;
				movementDir += right*@as(Vec3d, @splat(-walkingSpeed*keyboard.key("right").value));
			}
			if(keyboard.key("jump").pressed) {
				if(player.isFlying.load(.monotonic)) {
					if(keyboard.key("sprint").pressed) {
						if(player.isGhost.load(.monotonic)) {
							movementSpeed = @max(movementSpeed, 60);
							movementDir[2] += 60;
						} else {
							movementSpeed = @max(movementSpeed, 25);
							movementDir[2] += 25;
						}
					} else {
						movementSpeed = @max(movementSpeed, 5.5);
						movementDir[2] += 5.5;
					}
				} else if((player.onGround or player.jumpCoyote > 0.0) and player.jumpCooldown <= 0) {
					jumping = true;
					player.jumpCooldown = player.jumpCooldownConstant;
					if(!player.onGround) {
						player.eye.coyote = 0;
					}
					player.jumpCoyote = 0;
				} else if(!keyboard.key("fall").pressed) {
					movementSpeed = @max(movementSpeed, walkingSpeed);
					movementDir[2] += walkingSpeed*climbingSpeed;
				}
			} else {
				player.jumpCooldown = 0;
			}
			if(keyboard.key("fall").pressed) {
				if(player.isFlying.load(.monotonic)) {
					if(keyboard.key("sprint").pressed) {
						if(player.isGhost.load(.monotonic)) {
							movementSpeed = @max(movementSpeed, 60);
							movementDir[2] -= 60;
						} else {
							movementSpeed = @max(movementSpeed, 25);
							movementDir[2] -= 25;
						}
					} else {
						movementSpeed = @max(movementSpeed, 5.5);
						movementDir[2] -= 5.5;
					}
				} else if(!keyboard.key("jump").pressed) {
					movementSpeed = @max(movementSpeed, walkingSpeed);
					movementDir[2] -= walkingSpeed*climbingSpeed;
				}
			} else if (!keyboard.key("jump").pressed) {
				movementSpeed = @max(movementSpeed, walkingSpeed);
				movementDir[2] -= walkingSpeed*climbingSpeed;
			}
		}

		if (movementSpeed != 0 and vec.lengthSquare(movementDir) != 0) {
			if (vec.lengthSquare(movementDir) > movementSpeed*movementSpeed) {
				movementDir = vec.normalize(movementDir);
			} else {
				movementDir /= @splat(movementSpeed);
			}
			acc += movementDir*@as(Vec3d, @splat(movementSpeed*fricMul));
		}

		const newSlot: i32 = @as(i32, @intCast(player.selectedSlot)) -% main.Window.scrollOffsetInteger;
		player.selectedSlot = @intCast(@mod(newSlot, 12));

		const newPos = Vec2f{
			@floatCast(main.keyboard.key("cameraRight").value - main.keyboard.key("cameraLeft").value),
			@floatCast(main.keyboard.key("cameraDown").value - main.keyboard.key("cameraUp").value),
		}*@as(Vec2f, @splat(std.math.pi*settings.controllerSensitivity));
		main.game.camera.moveRotation(newPos[0]/64.0, newPos[1]/64.0);

		player.inputSpeed = movementSpeed*speedMultiplier;
	}

	player.crouching = main.Window.grabbed and keyboard.key("crouch").pressed and !player.isFlying.load(.monotonic);

	if (physics.collision.collides(.client, .x, 0, player.super.pos + player.standingBoundingBoxExtent - player.crouchingBoundingBoxExtent, .{
		.min = -player.standingBoundingBoxExtent,
		.max = player.standingBoundingBoxExtent,
	}) == null) {
		if (player.onGround) {
			if (player.crouching) {
				player.crouchPerc += @floatCast(deltaTime*10);
			} else {
				player.crouchPerc -= @floatCast(deltaTime*10);
			}
			player.crouchPerc = std.math.clamp(player.crouchPerc, 0, 1);
		}

		const smoothPerc = player.crouchPerc*player.crouchPerc*(3 - 2*player.crouchPerc);

		const newOuterBox = (player.crouchingBoundingBoxExtent - player.standingBoundingBoxExtent)*@as(Vec3d, @splat(smoothPerc)) + player.standingBoundingBoxExtent;

		player.super.pos += newOuterBox - player.outerBoundingBoxExtent + Vec3d{0.0, 0.0, 0.0001*@abs(newOuterBox[2] - player.outerBoundingBoxExtent[2])};

		player.outerBoundingBoxExtent = newOuterBox;

		player.outerBoundingBox = .{
			.min = -player.outerBoundingBoxExtent,
			.max = player.outerBoundingBoxExtent,
		};
		player.eye.box = .{
			.min = -Vec3d{player.outerBoundingBoxExtent[0]*0.2, player.outerBoundingBoxExtent[1]*0.2, player.outerBoundingBoxExtent[2] - 0.2},
			.max = Vec3d{player.outerBoundingBoxExtent[0]*0.2, player.outerBoundingBoxExtent[1]*0.2, player.outerBoundingBoxExtent[2] - 0.05},
		};
		player.eye.desiredPos = (Vec3d{0, 0, 1.3 - player.crouchingBoundingBoxExtent[2]} - Vec3d{0, 0, 1.7 - player.standingBoundingBoxExtent[2]})*@as(Vec3f, @splat(smoothPerc)) + Vec3d{0, 0, 1.7 - player.standingBoundingBoxExtent[2]};
	}

	const gravity: f64 = if (player.isFlying.load(.monotonic)) 0.0 else physics.baseGravity;
	const jumpHeight: f64 = if (jumping) player.jumpHeight else 0.0;
	var motion = physics.calculateMotion(.client, deltaTime, player.friction, player.volumeProperties, physics.playerDensity, player.super.pos, &player.super.vel, acc, gravity, jumpHeight);

	{
		player.mutex.lock();
		defer player.mutex.unlock();

		var stepAmount: f64 = 0.0;
		if (!player.isGhost.load(.monotonic)) {
			const steppingHeightLimit = player.eye.pos[2] - player.eye.box.min[2];
			stepAmount = physics.calculateWallCollision(.client, &motion, &player.super.pos, &player.super.vel, &player.onGround, player.friction, player.outerBoundingBox, player.steppingHeight()[2], steppingHeightLimit, player.crouching);
		}
		physics.calculateEyeMovement(.client, deltaTime, player.super.pos, player.super.vel, &player.eye, stepAmount);
		var didCollide: bool = false;
		const wasOnGround = player.onGround;
		const prevPos = player.super.pos;
		const prevVel = player.super.vel;
		if (!player.isGhost.load(.monotonic)) {
			const bouncinessMultiplier: f64 = if (player.isFlying.load(.monotonic)) 0.0 else if (player.crouching) 0.5 else 1.0;
			didCollide = physics.calculateVerticalCollision(.client, deltaTime, &player.super.pos, &player.super.vel, &player.jumpCoyote, &player.onGround, player.outerBoundingBox, motion, bouncinessMultiplier);
			if (didCollide) {
				const velocityChange = @abs(@abs(prevVel[2]) - @abs(player.super.vel[2]));
				const damage: f32 = @floatCast(@round(@max((velocityChange*velocityChange)/(2*physics.baseGravity) - 7, 0))/2);
				if (damage > 0.01) {
					main.sync.addHealth(-damage, .fall, .client, player.id);
				}
			}
			physics.calculateVerticalCollisionEyeMovement(deltaTime, &player.eye, didCollide, player.onGround, wasOnGround, prevPos, player.super.pos, prevVel, player.super.vel, motion, player.steppingHeight()[2]);
			physics.collision.touchBlocks(.client, &player.super, player.outerBoundingBox, deltaTime);
		} else {
			player.super.pos += motion;
		}

		player.eye.pos = @max(player.eye.box.min, @min(player.eye.pos, player.eye.box.max));
		player.eye.coyote -= deltaTime;
		player.jumpCoyote -= deltaTime;
	}

	const time = main.timestamp();
	if (nextBlockPlaceTime) |*placeTime| {
		if (placeTime.durationTo(time).nanoseconds >= 0) {
			placeTime.* = placeTime.addDuration(main.settings.updateRepeatSpeed);
			player.placeBlock(main.keyboard.key("placeBlock").modsOnPress);
		}
	}
	if (nextBlockBreakTime) |*breakTime| {
		if (breakTime.durationTo(time).nanoseconds >= 0 or player.getGamemode() != .creative) {
			breakTime.* = breakTime.addDuration(main.settings.updateRepeatSpeed);
			player.breakBlock(deltaTime);
		}
	}

	world.?.update(deltaTime);
	particles.particle_system.update(@floatCast(deltaTime));
}
pub fn restart() void {
	if (world) |_world| {
		_world.pause();

		while (true) {
			network.protocols.reload.informServerOfRestart(_world.conn);

			_world.@"continue"() catch |err| switch (err) {
				error.RestartAgain => {
					std.log.warn("Server restarted multiple times", .{});
					continue;
				},
				else => {
					std.log.err("Encountered error while opening world: {s}", .{@errorName(err)});
					main.gui.windowlist.notification.raiseNotification("Encountered error while opening world: {s}", .{@errorName(err)});
					world = null;

					main.gui.openWindow("main");
					return;
				},
			};

			break;
		}
		main.gui.openHud();
	}
}
