const std = @import("std");

const main = @import("main");
const Block = main.blocks.Block;
const vec = main.vec;
const Vec3i = vec.Vec3i;
const ZonElement = main.ZonElement;

const Data = struct { windowName: []const u8 };

pub fn init(zon: ZonElement, _: main.callbacks.Creator) ?*Data {
	const result = main.worldArena.create(Data);
	result.* = .{
		.windowName = main.worldArena.dupe(u8, zon.get([]const u8, "name") orelse {
			std.log.err("Error: Missing field \"name\" for open_window event.", .{});
			return null;
		}),
	};
	return result;
}

pub fn run(self: *Data, _: main.callbacks.ClientBlockCallback.Params) main.callbacks.Result {
	main.gui.openWindow(self.windowName);
	main.window.setMouseGrabbed(false);
	return .handled;
}
