const std = @import("std");

const main = @import("main");
const ProceduralItem = main.items.ProceduralItem;

pub const Data = packed struct(u128) { tag: main.Tag, pad: u96 = undefined };

pub const priority = 1;

pub fn loadData(zon: main.ZonElement) Data {
	return .{.tag = .find(zon.get([]const u8, "tag") orelse "incorrect")};
}

pub fn combineModifiers(data1: Data, data2: Data) ?Data {
	if (data1.tag != data2.tag) return null;
	return data1;
}

pub fn observeTag(data: Data) main.Tag {
	return data.tag;
}

pub fn printTooltip(outString: *main.ListManaged(u8), data: Data) void {
	outString.print("#0066ff**Adds tag:**#808080 {s}", .{data.tag.getName()}); //just print out the tag of the item!
}
