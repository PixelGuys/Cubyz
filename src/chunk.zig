const std = @import("std");
const builtin = @import("builtin");

const blocks = @import("blocks.zig");
const Block = blocks.Block;
const main = @import("main");
const settings = @import("settings.zig");
const vec = @import("vec.zig");
const Vec3i = vec.Vec3i;
const Vec3d = vec.Vec3d;

pub const chunkShift: u5 = 5;
pub const chunkSize: u31 = 1 << chunkShift;
pub const chunkSizeIterator: [chunkSize]u0 = undefined;
pub const chunkVolume: u31 = 1 << 3*chunkShift;
pub const chunkMask: i32 = chunkSize - 1;

/// Contains a bunch of constants used to describe neighboring blocks.
pub const Neighbor = enum(u3) { // MARK: Neighbor
	dirUp = 0,
	dirDown = 1,
	dirPosX = 2,
	dirNegX = 3,
	dirPosY = 4,
	dirNegY = 5,

	pub inline fn toInt(self: Neighbor) u3 {
		return @backingInt(self);
	}

	/// Index to relative position
	pub fn relX(self: Neighbor) i32 {
		const arr = [_]i32{0, 0, 1, -1, 0, 0};
		return arr[@backingInt(self)];
	}
	/// Index to relative position
	pub fn relY(self: Neighbor) i32 {
		const arr = [_]i32{0, 0, 0, 0, 1, -1};
		return arr[@backingInt(self)];
	}
	/// Index to relative position
	pub fn relZ(self: Neighbor) i32 {
		const arr = [_]i32{1, -1, 0, 0, 0, 0};
		return arr[@backingInt(self)];
	}
	/// Index to relative position
	pub fn relPos(self: Neighbor) Vec3i {
		return .{self.relX(), self.relY(), self.relZ()};
	}

	pub fn fromRelPos(pos: Vec3i) ?Neighbor {
		if (@reduce(.Add, @abs(pos)) != 1) {
			return null;
		}
		return switch (pos[0]) {
			1 => return .dirPosX,
			-1 => return .dirNegX,
			else => switch (pos[1]) {
				1 => return .dirPosY,
				-1 => return .dirNegY,
				else => switch (pos[2]) {
					1 => return .dirUp,
					-1 => return .dirDown,
					else => return null,
				},
			},
		};
	}

	/// Index to bitMask for bitmap direction data
	pub inline fn bitMask(self: Neighbor) u6 {
		return @as(u6, 1) << @backingInt(self);
	}
	/// To iterate over all neighbors easily
	pub const iterable = [_]Neighbor{@fromBackingInt(0), @fromBackingInt(1), @fromBackingInt(2), @fromBackingInt(3), @fromBackingInt(4), @fromBackingInt(5)};
	/// Marks the two dimension that are orthogonal
	pub fn orthogonalComponents(self: Neighbor) Vec3i {
		const arr = [_]Vec3i{
			.{1, 1, 0},
			.{1, 1, 0},
			.{0, 1, 1},
			.{0, 1, 1},
			.{1, 0, 1},
			.{1, 0, 1},
		};
		return arr[@backingInt(self)];
	}
	pub fn textureX(self: Neighbor) Vec3i {
		const arr = [_]Vec3i{
			.{-1, 0, 0},
			.{1, 0, 0},
			.{0, 1, 0},
			.{0, -1, 0},
			.{-1, 0, 0},
			.{1, 0, 0},
		};
		return arr[@backingInt(self)];
	}
	pub fn textureY(self: Neighbor) Vec3i {
		const arr = [_]Vec3i{
			.{0, -1, 0},
			.{0, -1, 0},
			.{0, 0, 1},
			.{0, 0, 1},
			.{0, 0, 1},
			.{0, 0, 1},
		};
		return arr[@backingInt(self)];
	}

	pub inline fn reverse(self: Neighbor) Neighbor {
		return @fromBackingInt(@backingInt(self) ^ 1);
	}

	pub inline fn isPositive(self: Neighbor) bool {
		return @backingInt(self) & 1 == 0;
	}
	pub const VectorComponentEnum = enum(u2) { x = 0, y = 1, z = 2 };
	pub fn vectorComponent(self: Neighbor) VectorComponentEnum {
		const arr = [_]VectorComponentEnum{.z, .z, .x, .x, .y, .y};
		return arr[@backingInt(self)];
	}

	pub fn extractDirectionComponent(self: Neighbor, in: anytype) @TypeOf(in[0]) {
		switch (self) {
			inline else => |val| {
				return in[@backingInt(comptime val.vectorComponent())];
			},
		}
	}

	// Returns the neighbor that is rotated by 90 degrees counterclockwise around the z axis.
	pub inline fn rotateZ(self: Neighbor) Neighbor {
		const arr = [_]Neighbor{.dirUp, .dirDown, .dirPosY, .dirNegY, .dirNegX, .dirPosX};
		return arr[@backingInt(self)];
	}
};

var memoryPool: main.heap.MemoryPool(Chunk) = .init(main.globalArena);
var serverPool: main.heap.MemoryPool(ServerChunk) = .init(main.globalArena);

pub const Lod = enum(u5) {
	@"1" = 0,
	@"2" = 1,
	@"4" = 2,
	@"8" = 3,
	@"16" = 4,
	@"32" = 5,

	const min: Lod = @fromBackingInt(@typeInfo(Lod).@"enum".field_values[0]);
	const max: Lod = blk: {
		const fields = @typeInfo(Lod).@"enum".field_values;
		const maxValue = fields[fields.len - 1];
		break :blk @fromBackingInt(maxValue);
	};

	pub inline fn next(self: Lod) Lod {
		return @fromBackingInt(@backingInt(self) + 1);
	}

	pub inline fn previous(self: Lod) Lod {
		return @fromBackingInt(@backingInt(self) - 1);
	}

	pub inline fn toInt(self: Lod) @typeInfo(Lod).@"enum".tag_type {
		return @backingInt(self);
	}

	pub inline fn voxelSize(self: Lod) u31 {
		return 1 << @backingInt(self);
	}

	pub inline fn chunkWidth(self: Lod) u31 {
		return self.voxelSize()*chunkSize;
	}

	pub inline fn voxelSizeShift(self: Lod) u5 {
		return self.toInt();
	}

	// Mask for converting global coordinates to Lod resolution coordinates.
	pub inline fn voxelSizeMask(self: Lod) i32 {
		return ~@as(i32, self.voxelSize() - 1);
	}

	// Mask for converting global coordinates to chunk local coordinates.
	pub inline fn localMask(self: Lod) i32 {
		return ~@as(i32, self.voxelSize()*chunkSize - 1);
	}

	test "Lod.voxelSize() min" {
		try std.testing.expectEqual(1, Lod.min.voxelSize());
	}

	test "Lod.voxelSize() max" {
		try std.testing.expectEqual(32, Lod.max.voxelSize());
	}

	test "Lod.chunkWidth() min" {
		try std.testing.expectEqual(32, Lod.min.chunkWidth());
	}

	test "Lod.chunkWidth() max" {
		try std.testing.expectEqual(1024, Lod.max.chunkWidth());
	}

	test "Lod.voxelSizeShift() min" {
		try std.testing.expectEqual(0, Lod.min.voxelSizeShift());
	}

	test "Lod.voxelSizeShift() max" {
		try std.testing.expectEqual(5, Lod.max.voxelSizeShift());
	}

	test "Lod.voxelSizeMask() min" {
		try std.testing.expectEqual(~@as(i32, 0b00000), Lod.min.voxelSizeMask());
	}

	test "Lod.voxelSizeMask() max" {
		try std.testing.expectEqual(~@as(i32, 0b11111), Lod.max.voxelSizeMask());
	}

	test "Lod.localMask() min" {
		try std.testing.expectEqual(~@as(i32, 31), Lod.min.localMask());
	}

	test "Lod.localMask() max" {
		try std.testing.expectEqual(~@as(i32, 1023), Lod.max.localMask());
	}
};

pub const ChunkPosition = struct { // MARK: ChunkPosition
	wx: i32,
	wy: i32,
	wz: i32,
	voxelSize: u31,

	pub fn initFromWorldPos(pos: Vec3i, voxelSize: u31) ChunkPosition {
		const mask = ~@as(i32, voxelSize*chunkSize - 1);
		return .{.wx = pos[0] & mask, .wy = pos[1] & mask, .wz = pos[2] & mask, .voxelSize = voxelSize};
	}

	pub fn hashCode(self: ChunkPosition) u32 {
		const shift: u5 = @truncate(@min(@ctz(self.wx), @ctz(self.wy), @ctz(self.wz)));
		return (((@as(u32, @bitCast(self.wx)) >> shift)*%31 +% (@as(u32, @bitCast(self.wy)) >> shift))*%31 +% (@as(u32, @bitCast(self.wz)) >> shift))*%31 +% self.voxelSize; // TODO: Can I use one of zigs standard hash functions?
	}

	pub fn equals(self: ChunkPosition, other: anytype) bool {
		if (@typeInfo(@TypeOf(other)) == .optional) {
			if (other) |notNull| return self.equals(notNull);
			return false;
		}
		if (@TypeOf(other) == ChunkPosition) {
			return std.meta.eql(self, other);
		}
		if (@TypeOf(other.*) == ServerChunk) {
			return self.equals(other.super.pos);
		}
		if (@typeInfo(@TypeOf(other)) == .pointer) {
			return self.equals(other.pos);
		}

		@compileError("Unsupported");
	}

	pub fn getMinDistanceSquared(self: ChunkPosition, playerPosition: Vec3i) i64 {
		const halfWidth: i32 = self.voxelSize*@divExact(chunkSize, 2);
		var dx: i64 = @abs(self.wx +% halfWidth -% playerPosition[0]);
		var dy: i64 = @abs(self.wy +% halfWidth -% playerPosition[1]);
		var dz: i64 = @abs(self.wz +% halfWidth -% playerPosition[2]);
		dx = @max(0, dx - halfWidth);
		dy = @max(0, dy - halfWidth);
		dz = @max(0, dz - halfWidth);
		return dx*dx + dy*dy + dz*dz;
	}

	fn getMinDistanceSquaredFloat(self: ChunkPosition, playerPosition: Vec3d) f64 {
		const adjustedPosition = @mod(playerPosition + @as(Vec3d, @splat(1 << 31)), @as(Vec3d, @splat(1 << 32))) - @as(Vec3d, @splat(1 << 31));
		const halfWidth: f64 = @floatFromInt(self.voxelSize*@divExact(chunkSize, 2));
		var dx = @abs(@as(f64, @floatFromInt(self.wx)) + halfWidth - adjustedPosition[0]);
		var dy = @abs(@as(f64, @floatFromInt(self.wy)) + halfWidth - adjustedPosition[1]);
		var dz = @abs(@as(f64, @floatFromInt(self.wz)) + halfWidth - adjustedPosition[2]);
		dx = @max(0, dx - halfWidth);
		dy = @max(0, dy - halfWidth);
		dz = @max(0, dz - halfWidth);
		return dx*dx + dy*dy + dz*dz;
	}

	pub fn getMaxDistanceSquared(self: ChunkPosition, playerPosition: Vec3d) f64 {
		const adjustedPosition = @mod(playerPosition + @as(Vec3d, @splat(1 << 31)), @as(Vec3d, @splat(1 << 32))) - @as(Vec3d, @splat(1 << 31));
		const halfWidth: f64 = @floatFromInt(self.voxelSize*@divExact(chunkSize, 2));
		var dx = @abs(@as(f64, @floatFromInt(self.wx)) + halfWidth - adjustedPosition[0]);
		var dy = @abs(@as(f64, @floatFromInt(self.wy)) + halfWidth - adjustedPosition[1]);
		var dz = @abs(@as(f64, @floatFromInt(self.wz)) + halfWidth - adjustedPosition[2]);
		dx = dx + halfWidth;
		dy = dy + halfWidth;
		dz = dz + halfWidth;
		return dx*dx + dy*dy + dz*dz;
	}

	pub fn getCenterDistanceSquared(self: ChunkPosition, playerPosition: Vec3d) f64 {
		const adjustedPosition = @mod(playerPosition + @as(Vec3d, @splat(1 << 31)), @as(Vec3d, @splat(1 << 32))) - @as(Vec3d, @splat(1 << 31));
		const halfWidth: f64 = @floatFromInt(self.voxelSize*@divExact(chunkSize, 2));
		const dx = @as(f64, @floatFromInt(self.wx)) + halfWidth - adjustedPosition[0];
		const dy = @as(f64, @floatFromInt(self.wy)) + halfWidth - adjustedPosition[1];
		const dz = @as(f64, @floatFromInt(self.wz)) + halfWidth - adjustedPosition[2];
		return dx*dx + dy*dy + dz*dz;
	}

	pub fn getPriority(self: ChunkPosition, playerPos: Vec3d) f32 {
		return -@as(f32, @floatCast(self.getMinDistanceSquaredFloat(playerPos)))/@as(f32, @floatFromInt(self.voxelSize*self.voxelSize)) + 2*@as(f32, @floatFromInt(std.math.log2_int(u31, self.voxelSize)*chunkSize*chunkSize));
	}
};

/// Position of a block in chunk relative coordinates, 1 unit is equivalent to the voxel size of the chunk.
pub const BlockPos = packed struct(u15) { // MARK: BlockPos
	z: u5,
	y: u5,
	x: u5,

	pub fn fromCoords(x: u5, y: u5, z: u5) BlockPos {
		return .{
			.x = x,
			.y = y,
			.z = z,
		};
	}

	pub fn fromWorldCoords(wx: i32, wy: i32, wz: i32) BlockPos {
		return .{
			.x = @intCast(wx & chunkMask),
			.y = @intCast(wy & chunkMask),
			.z = @intCast(wz & chunkMask),
		};
	}

	pub fn fromLodCoords(_x: i32, _y: i32, _z: i32, voxelSizeShift: u5) BlockPos {
		const x = _x >> voxelSizeShift;
		const y = _y >> voxelSizeShift;
		const z = _z >> voxelSizeShift;
		return .fromCoords(@intCast(x), @intCast(y), @intCast(z));
	}

	pub fn fromIndex(index: u15) BlockPos {
		return @bitCast(index);
	}

	pub fn toIndex(self: BlockPos) u15 {
		return @bitCast(self);
	}

	pub fn neighbor(self: BlockPos, n: Neighbor) struct { BlockPos, enum { inSameChunk, inNeighborChunk } } {
		const result: BlockPos, const isInNeighborChunk: bool = switch (n) {
			.dirUp => .{.fromCoords(self.x, self.y, self.z +% 1), self.z == chunkMask},
			.dirDown => .{.fromCoords(self.x, self.y, self.z -% 1), self.z == 0},
			.dirPosY => .{.fromCoords(self.x, self.y +% 1, self.z), self.y == chunkMask},
			.dirNegY => .{.fromCoords(self.x, self.y -% 1, self.z), self.y == 0},
			.dirPosX => .{.fromCoords(self.x +% 1, self.y, self.z), self.x == chunkMask},
			.dirNegX => .{.fromCoords(self.x -% 1, self.y, self.z), self.x == 0},
		};
		return .{result, if (isInNeighborChunk) .inNeighborChunk else .inSameChunk};
	}
};

pub const Chunk = struct { // MARK: Chunk
	pos: ChunkPosition,
	data: main.utils.PaletteCompressedRegion(Block, chunkVolume) = undefined,

	width: u31,
	voxelSizeShift: u5,
	voxelSizeMask: i32,

	blockPosToEntityDataMap: std.AutoHashMapUnmanaged(BlockPos, main.block_entity.BlockEntity),
	blockPosToEntityDataMapMutex: main.utils.Mutex,

	pub fn init(pos: ChunkPosition) *Chunk {
		const self = memoryPool.create();
		std.debug.assert((pos.voxelSize - 1 & pos.voxelSize) == 0);
		std.debug.assert(@mod(pos.wx, pos.voxelSize) == 0 and @mod(pos.wy, pos.voxelSize) == 0 and @mod(pos.wz, pos.voxelSize) == 0);
		const voxelSizeShift: u5 = @intCast(std.math.log2_int(u31, pos.voxelSize));
		self.* = Chunk{
			.pos = pos,
			.width = pos.voxelSize*chunkSize,
			.voxelSizeShift = voxelSizeShift,
			.voxelSizeMask = pos.voxelSize - 1,
			.blockPosToEntityDataMap = .{},
			.blockPosToEntityDataMapMutex = .{},
		};
		self.data.init();
		return self;
	}

	pub fn deinit(self: *Chunk) void {
		self.deinitContent();
		memoryPool.destroy(@alignCast(self));
	}

	fn deinitContent(self: *Chunk) void {
		std.debug.assert(self.blockPosToEntityDataMap.count() == 0);
		self.blockPosToEntityDataMap.deinit(main.globalAllocator.allocator);
		self.data.deferredDeinit();
	}

	pub fn unloadBlockEntities(self: *Chunk, comptime side: main.sync.Side) void {
		self.blockPosToEntityDataMapMutex.lock();
		defer self.blockPosToEntityDataMapMutex.unlock();
		var iterator = self.blockPosToEntityDataMap.iterator();
		while (iterator.next()) |elem| {
			const pos = elem.key_ptr.*;
			const entity = elem.value_ptr.*;
			const block = self.data.getValue(pos.toIndex());
			const blockEntity = block.blockEntity().?;
			switch (side) {
				.client => {
					blockEntity.onUnloadClient(entity);
				},
				.server => {
					blockEntity.onUnloadServer(entity);
				},
			}
		}
		self.blockPosToEntityDataMap.clearRetainingCapacity();
	}

	/// Updates a block if it is inside this chunk.
	/// Does not do any bound checks. They are expected to be done with the `liesInChunk` function.
	pub fn updateBlock(self: *Chunk, x: i32, y: i32, z: i32, newBlock: Block) void {
		const pos = BlockPos.fromLodCoords(x, y, z, self.voxelSizeShift);
		self.data.setValue(pos.toIndex(), newBlock);
	}

	/// Gets a block if it is inside this chunk.
	/// Does not do any bound checks. They are expected to be done with the `liesInChunk` function.
	pub fn getBlock(self: *const Chunk, x: i32, y: i32, z: i32) Block {
		const pos = BlockPos.fromLodCoords(x, y, z, self.voxelSizeShift);
		return self.data.getValue(pos.toIndex());
	}

	/// Checks if the given relative coordinates lie within the bounds of this chunk.
	pub fn liesInChunk(self: *const Chunk, x: i32, y: i32, z: i32) bool {
		return x >= 0 and x < self.width and y >= 0 and y < self.width and z >= 0 and z < self.width;
	}

	pub fn getLocalBlockPos(self: *const Chunk, worldPos: Vec3i) BlockPos {
		return .fromLodCoords(
			(worldPos[0] - self.pos.wx),
			(worldPos[1] - self.pos.wy),
			(worldPos[2] - self.pos.wz),
			self.voxelSizeShift,
		);
	}

	pub fn localToGlobalPosition(self: *const Chunk, pos: BlockPos) Vec3i {
		return .{
			(@as(i32, pos.x) << self.voxelSizeShift) + self.pos.wx,
			(@as(i32, pos.y) << self.voxelSizeShift) + self.pos.wy,
			(@as(i32, pos.z) << self.voxelSizeShift) + self.pos.wz,
		};
	}
};

pub const ServerChunk = struct { // MARK: ServerChunk
	super: Chunk,

	wasChanged: bool = false,
	generated: bool = false,
	wasStored: bool = false,
	shouldStoreNeighbors: bool = false,

	mutex: main.utils.Mutex = .{},
	refCount: std.atomic.Value(u16),

	pub fn initAndIncreaseRefCount(pos: ChunkPosition) *ServerChunk {
		const self = serverPool.create();
		std.debug.assert((pos.voxelSize - 1 & pos.voxelSize) == 0);
		std.debug.assert(@mod(pos.wx, pos.voxelSize) == 0 and @mod(pos.wy, pos.voxelSize) == 0 and @mod(pos.wz, pos.voxelSize) == 0);
		const voxelSizeShift: u5 = @intCast(std.math.log2_int(u31, pos.voxelSize));
		self.* = ServerChunk{
			.super = .{
				.pos = pos,
				.width = pos.voxelSize*chunkSize,
				.voxelSizeShift = voxelSizeShift,
				.voxelSizeMask = pos.voxelSize - 1,
				.blockPosToEntityDataMap = .{},
				.blockPosToEntityDataMapMutex = .{},
			},
			.refCount = .init(1),
		};
		self.super.data.init();
		return self;
	}

	pub fn deinit(self: *ServerChunk) void {
		std.debug.assert(self.refCount.raw == 0);
		const oldContext = main.sync.threadContext;
		defer main.sync.threadContext = oldContext;
		main.sync.threadContext = .chunkDeiniting;
		if (self.wasChanged) {
			self.save(main.server.world.?);
		}
		self.super.unloadBlockEntities(.server);
		self.super.deinitContent();
		serverPool.destroy(@alignCast(self));
	}

	pub fn setChanged(self: *ServerChunk) void {
		self.mutex.assertLocked();
		if (!self.wasChanged) {
			self.wasChanged = true;
			self.increaseRefCount();
			main.server.world.?.queueChunkUpdateAndDecreaseRefCount(self);
		}
	}

	pub fn increaseRefCount(self: *ServerChunk) void {
		const prevVal = self.refCount.fetchAdd(1, .monotonic);
		std.debug.assert(prevVal != 0);
	}

	pub fn decreaseRefCount(self: *ServerChunk) void {
		const prevVal = self.refCount.fetchSub(1, .monotonic);
		std.debug.assert(prevVal != 0);
		if (prevVal == 1) {
			self.deinit();
		}
	}

	/// Checks if the given relative coordinates lie within the bounds of this chunk.
	pub fn liesInChunk(self: *const ServerChunk, x: i32, y: i32, z: i32) bool {
		return self.super.liesInChunk(x, y, z);
	}

	/// This is useful to convert for loops to work for reduced resolution:
	/// Instead of using
	/// for(int x = start; x < end; x++)
	/// for(int x = chunk.startIndex(start); x < end; x += chunk.getVoxelSize())
	/// should be used to only activate those voxels that are used in Cubyz's downscaling technique.
	pub fn startIndex(self: *const ServerChunk, start: i32) i32 {
		return start + self.super.voxelSizeMask & ~self.super.voxelSizeMask; // Rounds up to the nearest valid voxel coordinate.
	}

	/// Gets a block if it is inside this chunk.
	/// Does not do any bound checks. They are expected to be done with the `liesInChunk` function.
	pub fn getBlock(self: *const ServerChunk, x: i32, y: i32, z: i32) Block {
		self.mutex.assertLocked();
		const pos = BlockPos.fromLodCoords(x, y, z, self.super.voxelSizeShift);
		return self.super.data.getValue(pos.toIndex());
	}

	/// Updates a block if it is inside this chunk.
	/// Does not do any bound checks. They are expected to be done with the `liesInChunk` function.
	pub fn updateBlockAndSetChanged(self: *ServerChunk, x: i32, y: i32, z: i32, newBlock: Block) void {
		self.mutex.assertLocked();
		const pos = BlockPos.fromLodCoords(x, y, z, self.super.voxelSizeShift);
		self.super.data.setValue(pos.toIndex(), newBlock);
		self.shouldStoreNeighbors = true;
		self.setChanged();
	}

	/// Updates a block if current value is air or the current block is degradable.
	/// Does not do any bound checks. They are expected to be done with the `liesInChunk` function.
	pub fn updateBlockIfDegradable(self: *ServerChunk, x: i32, y: i32, z: i32, newBlock: Block) void {
		self.mutex.assertLocked();
		const pos = BlockPos.fromLodCoords(x, y, z, self.super.voxelSizeShift);
		const oldBlock = self.super.data.getValue(pos.toIndex());
		if (oldBlock.typ == 0 or oldBlock.degradable()) {
			self.super.data.setValue(pos.toIndex(), newBlock);
		}
	}

	/// Updates a block if it is inside this chunk. Should be used in generation to prevent accidently storing these as changes.
	/// Does not do any bound checks. They are expected to be done with the `liesInChunk` function.
	pub fn updateBlockInGeneration(self: *ServerChunk, x: i32, y: i32, z: i32, newBlock: Block) void {
		self.mutex.assertLocked();
		const pos = BlockPos.fromLodCoords(x, y, z, self.super.voxelSizeShift);
		self.super.data.setValue(pos.toIndex(), newBlock);
	}

	/// Updates a block if it is inside this chunk. Should be used in generation to prevent accidently storing these as changes.
	/// Does not do any bound checks. They are expected to be done with the `liesInChunk` function.
	pub fn updateBlockColumnInGeneration(self: *ServerChunk, x: i32, y: i32, zStartInclusive: i32, zEndInclusive: i32, newBlock: Block) void {
		std.debug.assert(zStartInclusive <= zEndInclusive);
		self.mutex.assertLocked();
		const posStart = BlockPos.fromLodCoords(x, y, zStartInclusive, self.super.voxelSizeShift);
		const posEnd = BlockPos.fromLodCoords(x, y, zEndInclusive, self.super.voxelSizeShift);
		self.super.data.setValueInColumn(posStart.toIndex(), @as(usize, posEnd.toIndex()) + 1, newBlock);
	}

	fn updateFromLowerResolutionNoSimd(self: *ServerChunk, other: *ServerChunk) void { // TODO: Remove after updating Zig to 0.18.0
		const xOffset = if (other.super.pos.wx != self.super.pos.wx) chunkSize/2 else 0; // Offsets of the lower resolution chunk in this chunk.
		const yOffset = if (other.super.pos.wy != self.super.pos.wy) chunkSize/2 else 0;
		const zOffset = if (other.super.pos.wz != self.super.pos.wz) chunkSize/2 else 0;
		self.mutex.lock();
		defer self.mutex.unlock();
		other.mutex.assertLocked();

		var x: u31 = 0;
		while (x < chunkSize/2) : (x += 1) {
			var y: u31 = 0;
			while (y < chunkSize/2) : (y += 1) {
				var z: u31 = 0;
				while (z < chunkSize/2) : (z += 1) {
					// Count the neighbors for each subblock. An transparent block counts 5. A chunk border(unknown block) only counts 1.
					var neighborCount: [8]u31 = undefined;
					var octantBlocks: [8]Block = undefined;
					var maxCount: i32 = 0;
					var dx: u31 = 0;
					while (dx <= 1) : (dx += 1) {
						var dy: u31 = 0;
						while (dy <= 1) : (dy += 1) {
							var dz: u31 = 0;
							while (dz <= 1) : (dz += 1) {
								const pos = BlockPos.fromCoords(@intCast(x*2 + dx), @intCast(y*2 + dy), @intCast(z*2 + dz));
								const i = dx*4 + dz*2 + dy;
								octantBlocks[i] = other.super.data.getValue(pos.toIndex());
								octantBlocks[i].typ = octantBlocks[i].lodReplacement();
								if (octantBlocks[i].typ == 0) {
									neighborCount[i] = 0;
									continue; // I don't care about air blocks.
								}

								var count: u31 = 0;
								for (Neighbor.iterable) |n| {
									const neighborPos, const chunkLocation = pos.neighbor(n);
									if (chunkLocation == .inSameChunk) {
										if (other.super.data.getValue(neighborPos.toIndex()).transparent()) {
											count += 5;
										}
									} else {
										count += 1;
									}
								}
								maxCount = @max(maxCount, count);
								neighborCount[i] = count;
							}
						}
					}
					// Uses a specific permutation here that keeps high resolution patterns in lower resolution.
					const permutationStart = (x & 1)*4 + (z & 1)*2 + (y & 1);
					var block = Block{.typ = 0, .data = 0};
					for (0..8) |i| {
						const appliedPermutation = permutationStart ^ i;
						if (neighborCount[appliedPermutation] >= maxCount - 1) { // Avoid pattern breaks at chunk borders.
							block = octantBlocks[appliedPermutation];
						}
					}
					// Update the block:
					const thisPos = BlockPos.fromCoords(@intCast(x + xOffset), @intCast(y + yOffset), @intCast(z + zOffset));
					self.super.data.setValue(thisPos.toIndex(), block);
				}
			}
		}

		self.setChanged();
	}

	pub fn updateFromLowerResolution(self: *ServerChunk, other: *ServerChunk) void {
		if (other.super.pos.wz > 9000 and self.super.pos.voxelSize > 4) return; // We don't want to generate LODs for the sky
		if (builtin.os.tag == .macos) { // TODO: Remove after updating Zig to 0.18.0
			return self.updateFromLowerResolutionNoSimd(other);
		}
		const xOffset = if (other.super.pos.wx != self.super.pos.wx) chunkSize/2 else 0; // Offsets of the lower resolution chunk in this chunk.
		const yOffset = if (other.super.pos.wy != self.super.pos.wy) chunkSize/2 else 0;
		const zOffset = if (other.super.pos.wz != self.super.pos.wz) chunkSize/2 else 0;
		self.mutex.lock();
		defer self.mutex.unlock();
		self.mutex.assertLocked();

		// Count the neighbors for each subblock. An transparent block counts 5. A chunk border(unknown block) only counts 1.

		comptime std.debug.assert(chunkSize == 32);
		var isTransparent: [32][32]u32 = @splat(@splat(0));
		var count: [32][32][32]u8 = @splat(@splat(@splat(128)));
		for (0..32) |x| {
			for (0..32) |y| {
				for (0..32) |z| {
					const pos = BlockPos.fromCoords(@intCast(x), @intCast(y), @intCast(z));
					var block = other.super.data.getValue(pos.toIndex());
					block.typ = block.lodReplacement();
					if (block.typ == 0) count[x][y][z] = 0; // Air blocks should be avoided
					if (block.transparent()) isTransparent[x][y] |= @as(u32, 1) << @intCast(z);
				}
			}
		}
		for (0..32) |x| {
			for (0..32) |y| {
				var columnCount: @Vector(32, u8) = count[x][y];
				columnCount[0] += 1;
				columnCount[31] += 1;
				if (x == 0 or x == 31) columnCount += @splat(1);
				if (y == 0 or y == 31) columnCount += @splat(1);
				const zero: @Vector(32, u8) = @splat(0);
				const weight: @Vector(32, u8) = @splat(5);
				if (x != 0) {
					columnCount += @select(u8, @as(@Vector(32, bool), @bitCast(isTransparent[x - 1][y])), weight, zero);
				}
				if (x != 31) {
					columnCount += @select(u8, @as(@Vector(32, bool), @bitCast(isTransparent[x + 1][y])), weight, zero);
				}
				if (y != 0) {
					columnCount += @select(u8, @as(@Vector(32, bool), @bitCast(isTransparent[x][y - 1])), weight, zero);
				}
				if (y != 31) {
					columnCount += @select(u8, @as(@Vector(32, bool), @bitCast(isTransparent[x][y + 1])), weight, zero);
				}
				columnCount += @select(u8, @as(@Vector(32, bool), @bitCast(isTransparent[x][y] >> 1)), weight, zero);
				columnCount += @select(u8, @as(@Vector(32, bool), @bitCast(isTransparent[x][y] << 1)), weight, zero);
				count[x][y] = columnCount;
			}
		}

		for (0..chunkSize/2) |x| {
			for (0..chunkSize/2) |y| {
				for (0..chunkSize/2) |z| {
					var neighborCount: [8]u31 = undefined;
					var maxCount: i32 = 0;
					for (0..2) |dx| {
						for (0..2) |dy| {
							for (0..2) |dz| {
								const i = dx*4 + dy*2 + dz;
								neighborCount[i] = count[x*2 + dx][y*2 + dy][z*2 + dz];
								maxCount = @max(maxCount, neighborCount[i]);
							}
						}
					}
					// Uses a specific permutation here that keeps high resolution patterns in lower resolution.
					const permutationStart = (x & 1)*4 + (y & 1)*2 + (z & 1);
					var finalPermutation = permutationStart;
					for (0..8) |i| {
						const appliedPermutation = permutationStart ^ i;
						if (neighborCount[appliedPermutation] >= maxCount - 1) { // -1 to avoid pattern breaks at chunk borders.
							finalPermutation = appliedPermutation;
						}
					}
					const dx = finalPermutation/4 & 1;
					const dy = finalPermutation/2 & 1;
					const dz = finalPermutation & 1;
					const pos = BlockPos.fromCoords(@intCast(x*2 + dx), @intCast(y*2 + dy), @intCast(z*2 + dz));
					var block = other.super.data.getValue(pos.toIndex());
					block.typ = block.lodReplacement();
					// Update the block:
					const thisPos = BlockPos.fromCoords(@intCast(x + xOffset), @intCast(y + yOffset), @intCast(z + zOffset));
					self.super.data.setValue(thisPos.toIndex(), block);
				}
			}
		}

		self.setChanged();
	}

	pub fn save(self: *ServerChunk, world: *main.server.ServerWorld) void {
		self.mutex.lock();
		defer self.mutex.unlock();
		if (self.shouldStoreNeighbors and self.super.pos.voxelSize == 1) {
			// Store all the neighbor chunks as well:
			self.mutex.unlock();
			defer self.mutex.lock();
			var dx: i32 = -@as(i32, chunkSize);
			while (dx <= chunkSize) : (dx += chunkSize) {
				var dy: i32 = -@as(i32, chunkSize);
				while (dy <= chunkSize) : (dy += chunkSize) {
					var dz: i32 = -@as(i32, chunkSize);
					while (dz <= chunkSize) : (dz += chunkSize) {
						if (dx == 0 and dy == 0 and dz == 0) continue;
						const ch = main.server.world.?.getOrGenerateChunkAndIncreaseRefCount(.{
							.wx = self.super.pos.wx +% dx,
							.wy = self.super.pos.wy +% dy,
							.wz = self.super.pos.wz +% dz,
							.voxelSize = 1,
						});
						defer ch.decreaseRefCount();
						ch.mutex.lock();
						defer ch.mutex.unlock();
						if (!ch.wasStored) {
							ch.setChanged();
						}
					}
				}
			}
		}
		if (!self.wasStored and self.super.pos.voxelSize == 1) {
			// Store the surrounding map pieces as well:
			self.mutex.unlock();
			defer self.mutex.lock();
			const mapStartX = self.super.pos.wx -% main.server.terrain.surface_map.MapFragment.mapSize/2 & ~@as(i32, main.server.terrain.surface_map.MapFragment.mapMask);
			const mapStartY = self.super.pos.wy -% main.server.terrain.surface_map.MapFragment.mapSize/2 & ~@as(i32, main.server.terrain.surface_map.MapFragment.mapMask);
			for (0..2) |dx| {
				for (0..2) |dy| {
					const mapX = mapStartX +% main.server.terrain.surface_map.MapFragment.mapSize*@as(i32, @intCast(dx));
					const mapY = mapStartY +% main.server.terrain.surface_map.MapFragment.mapSize*@as(i32, @intCast(dy));
					const map = main.server.terrain.surface_map.getOrGenerateFragment(mapX, mapY, self.super.pos.voxelSize);
					if (!map.wasStored.swap(true, .monotonic)) {
						map.save(null, .{});
					}
				}
			}
		}
		self.wasStored = true;
		if (self.wasChanged) {
			const pos = self.super.pos;
			const regionSize = pos.voxelSize*chunkSize*main.server.storage.RegionFile.regionSize;
			const regionMask: i32 = regionSize - 1;
			const region = main.server.storage.loadRegionFileAndIncreaseRefCount(pos.wx & ~regionMask, pos.wy & ~regionMask, pos.wz & ~regionMask, pos.voxelSize);
			defer region.decreaseRefCount();
			const data = main.server.storage.chunk_compression.storeChunk(main.stackAllocator, &self.super, .toDisk, false);
			defer main.stackAllocator.free(data);
			region.storeChunk(
				data,
				@as(usize, @intCast(pos.wx -% region.pos.wx))/pos.voxelSize/chunkSize,
				@as(usize, @intCast(pos.wy -% region.pos.wy))/pos.voxelSize/chunkSize,
				@as(usize, @intCast(pos.wz -% region.pos.wz))/pos.voxelSize/chunkSize,
			);

			self.wasChanged = false;
			// Update the next lod chunk:
			if (pos.voxelSize != 1 << settings.highestSupportedLod) {
				var nextPos = pos;
				nextPos.wx &= ~@as(i32, pos.voxelSize*chunkSize);
				nextPos.wy &= ~@as(i32, pos.voxelSize*chunkSize);
				nextPos.wz &= ~@as(i32, pos.voxelSize*chunkSize);
				nextPos.voxelSize *= 2;
				const nextHigherLod = world.getOrGenerateChunkAndIncreaseRefCount(nextPos);
				defer nextHigherLod.decreaseRefCount();
				nextHigherLod.updateFromLowerResolution(self);
			}
		}
	}
};
