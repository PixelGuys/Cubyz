const std = @import("std");

const main = @import("main");
const ProceduralItem = main.items.ProceduralItem;

pub const Data = packed struct(u128) { tag: main.Tag, desc_present: bool, desc: main.Label, pad: u63 = undefined };

pub const priority = 1;

pub fn loadData(zon: main.ZonElement) Data {
	if (zon.get([]const u8, "desc")) |desc| 
	{
		return .{
			.tag = .find(zon.get([]const u8, "tag") orelse "incorrect"),
			.desc_present = true,
			.desc = main.Label.find(desc),
		};
	}
	return .{
		.tag = .find(zon.get([]const u8, "tag") orelse "incorrect"),
		.desc_present =  false,
		.desc = .find("incorrect"),
	};
}

pub fn combineModifiers(data1: Data, data2: Data) ?Data {
	if (data1.tag != data2.tag) return null;
	return data1;
}

pub fn observeTag(data: Data) main.Tag {
	return data.tag;
}

pub fn printTooltip(outString: *main.ListManaged(u8), data: Data) void {
	if (data.desc_present) {
		outString.print("{s}", .{data.desc.getName()});
	} else {
		outString.print("#0066ff**Adds tag:**#808080 {s}", .{data.tag.getName()});
	}
}
