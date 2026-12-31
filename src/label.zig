const std = @import("std");

const main = @import("main");

var labelList: main.List([]const u8) = .empty;
var tagIds: std.StringHashMapUnmanaged(Label) = .{};

pub const Label = enum(u32) {
	_,

	pub fn initLabels() void {
		inline for (@typeInfo(Label).@"enum".field_names) |tag| {
			std.debug.assert(Label.find(tag) == @field(Label, tag));
		}
	}

	pub fn resetLabels() void {
		labelList = .empty;
		tagIds = .{};
	}

	pub fn get(tag: []const u8) ?Label {
		return tagIds.get(tag);
	}

	pub fn find(tag: []const u8) Label {
		if (tagIds.get(tag)) |res| return res;
		const result: Label = @fromBackingInt(@intCast(labelList.items.len));
		const dupedLabel = main.worldArena.dupe(u8, tag);
		labelList.append(main.worldArena, dupedLabel);
		tagIds.put(main.worldArena.allocator, dupedLabel, result) catch unreachable;
		return result;
	}

	pub fn loadLabelsFromZon(_allocator: main.heap.NeverFailingAllocator, zon: main.ZonElement) []Label {
		const result = _allocator.alloc(Label, zon.toSlice().len);
		for (zon.toSlice(), 0..) |tagZon, i| {
			result[i] = Label.find(tagZon.as([]const u8) orelse blk: {
				std.log.err("Label array field {s} has incorrect type, expected string", .{@tagName(tagZon)});
				break :blk "incorrect";
			});
		}
		return result;
	}

	pub fn getName(tag: Label) []const u8 {
		return labelList.items[@backingInt(tag)];
	}
};
