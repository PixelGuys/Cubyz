const std = @import("std");

const main = @import("main");

pub const Data = struct { block: main.blocks.Block };

pub fn init(zon: main.ZonElement, _: main.callbacks.Creator) ?*Data {
	const result = main.worldArena.create(Data);
	result.* = .{
		.block = main.blocks.parseBlock(zon.get([]const u8, "block") orelse {
			std.log.err("Missing field \"block\" for replace_block event", .{});
			return null;
		}),
	};
	return result;
}

pub fn run(data: *Data, params: main.callbacks.ServerBlockCallback.Params) main.callbacks.Result {
	const wx = params.chunk.super.pos.wx + params.blockPos.x;
	const wy = params.chunk.super.pos.wy + params.blockPos.y;
	const wz = params.chunk.super.pos.wz + params.blockPos.z;

	_ = main.server.world.?.cmpxchgBlock(wx, wy, wz, params.block, data.block, .{});
	return .handled;
}
