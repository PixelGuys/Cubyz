const std = @import("std");
const builtin = @import("builtin");

const main = @import("main");
const NeverFailingAllocator = main.heap.NeverFailingAllocator;
const ListManaged = main.ListManaged;

pub const ZonElement = union(enum) { // MARK: ZonElement
	int: i128,
	float: f64,
	string: []const u8,
	stringOwned: []const u8,
	bool: bool,
	null: void,
	array: *ListManaged(ZonElement),
	object: *std.StringHashMap(ZonElement),

	pub fn initObject(allocator: NeverFailingAllocator) ZonElement {
		const map = allocator.create(std.StringHashMap(ZonElement));
		map.* = .init(allocator.allocator);
		return .{.object = map};
	}

	pub fn initArray(allocator: NeverFailingAllocator) ZonElement {
		const list = allocator.create(ListManaged(ZonElement));
		list.* = .init(allocator);
		return .{.array = list};
	}

	pub fn getArray(self: *const ZonElement, T: type, replacements: T) T {
		var returnArray: T = @splat(undefined);
		for (0..@typeInfo(T).array.len) |i| {
			returnArray[i] = self.getAtIndex(@typeInfo(T).array.child, i, replacements[i]);
		}
		return returnArray;
	}

	pub fn getAtIndex(self: *const ZonElement, comptime T: type, index: usize, replacement: T) T {
		if (self.* != .array) {
			return replacement;
		} else {
			if (index < self.array.items.len) {
				return self.array.items[index].as(T) orelse replacement;
			} else {
				return replacement;
			}
		}
	}

	pub fn get(self: *const ZonElement, comptime T: type, key: []const u8) ?T {
		if (self.* != .object) return null;
		if (self.object.get(key)) |elem| {
			return elem.as(T);
		} else {
			return null;
		}
	}

	pub fn getChild(self: *const ZonElement, key: []const u8) ZonElement {
		return self.getChildOrNull(key) orelse .null;
	}

	pub fn getChildOrNull(self: *const ZonElement, key: []const u8) ?ZonElement {
		if (self.* == .object) return self.object.get(key);
		return null;
	}

	pub fn removeChild(self: *const ZonElement, key: []const u8) ?ZonElement {
		if (self.* != .object) return null;
		return (self.object.fetchRemove(key) orelse return null).value;
	}

	pub fn clone(self: *const ZonElement, allocator: NeverFailingAllocator) ZonElement {
		return switch (self.*) {
			.int, .float, .string, .bool, .null => self.*,
			.stringOwned => |stringOwned| .{.stringOwned = allocator.allocator.dupe(u8, stringOwned) catch unreachable},
			.array => |array| blk: {
				const out = ZonElement.initArray(allocator);

				for (0..array.items.len) |i| {
					out.array.append(array.items[i].clone(allocator));
				}

				break :blk out;
			},
			.object => |object| blk: {
				const out = ZonElement.initObject(allocator);

				var iter = object.iterator();
				while (iter.next()) |entry| {
					out.put(entry.key_ptr.*, entry.value_ptr.clone(allocator));
				}

				break :blk out;
			},
		};
	}

	pub const JoinPriority = enum { preferLeft, preferRight };

	fn joinGetNew(left: ZonElement, priority: JoinPriority, right: ZonElement, allocator: NeverFailingAllocator) ZonElement {
		switch (left) {
			.int, .float, .string, .stringOwned, .bool, .null => {
				return switch (priority) {
					.preferLeft => left.clone(allocator),
					.preferRight => right.clone(allocator),
				};
			},
			.array => {
				const out = left.clone(allocator);
				for (right.array.items) |item| {
					out.array.append(item.clone(allocator));
				}
				return out;
			},
			.object => {
				const out = left.clone(allocator);

				out.join(priority, right);
				return out;
			},
		}

		return .null;
	}

	pub fn join(left: *const ZonElement, priority: JoinPriority, right: ZonElement) void {
		if (right == .null) {
			return;
		}
		if (left.* != .object or right != .object) {
			if (!builtin.is_test) std.log.err("Trying to join zon that isn't an object.", .{}); // TODO: #1275
			return;
		}

		var iter = right.object.iterator();
		while (iter.next()) |entry| {
			if (left.object.get(entry.key_ptr.*)) |val| {
				left.put(entry.key_ptr.*, val.joinGetNew(priority, entry.value_ptr.*, .{.allocator = left.object.allocator, .IAssertThatTheProvidedAllocatorCantFail = {}}));
			} else {
				left.put(entry.key_ptr.*, entry.value_ptr.clone(.{.allocator = left.object.allocator, .IAssertThatTheProvidedAllocatorCantFail = {}}));
			}
		}
	}

	pub fn as(self: *const ZonElement, comptime T: type) ?T {
		const typeInfo: std.lang.Type = @typeInfo(T);
		switch (typeInfo) {
			.int => {
				switch (self.*) {
					.int => return std.math.cast(T, self.int),
					.float => return std.math.lossyCast(T, std.math.round(self.float)),
					else => return null,
				}
			},
			.float => {
				switch (self.*) {
					.int => return @floatFromInt(self.int),
					.float => return @floatCast(self.float),
					else => return null,
				}
			},
			.vector => {
				const len = typeInfo.vector.len;
				const elems = self.toSlice();
				if (elems.len != len) return null;
				var result: T = undefined;
				inline for (0..len) |i| {
					result[i] = elems[i].as(typeInfo.vector.child) orelse return null;
				}
				return result;
			},
			.@"enum" => {
				return std.meta.stringToEnum(T, self.as([]const u8) orelse return null);
			},
			else => {
				switch (T) {
					[]const u8 => {
						switch (self.*) {
							.string => return self.string,
							.stringOwned => return self.stringOwned,
							else => return null,
						}
					},
					bool => {
						switch (self.*) {
							.bool => return self.bool,
							else => return null,
						}
					},
					else => {
						@compileError("Unsupported type '" ++ @typeName(T) ++ "'.");
					},
				}
			},
		}
	}

	fn createElementFromRandomType(value: anytype, allocator: std.mem.Allocator) ZonElement {
		switch (@typeInfo(@TypeOf(value))) {
			.void => return .null,
			.null => return .null,
			.bool => return .{.bool = value},
			.int, .comptime_int => return .{.int = value},
			.float, .comptime_float => return .{.float = value},
			.@"union" => {
				if (@TypeOf(value) == ZonElement) {
					return value;
				} else {
					@compileError("Unknown value type.");
				}
			},
			.pointer => |ptr| {
				if (ptr.child == u8 and ptr.size == .slice) {
					return .{.string = value};
				} else {
					const childInfo = @typeInfo(ptr.child);
					if (ptr.size == .one and childInfo == .array and childInfo.array.child == u8) {
						return .{.string = value};
					} else {
						@compileError("Unknown value type.");
					}
				}
			},
			.optional => {
				if (value) |val| {
					return createElementFromRandomType(val, allocator);
				} else {
					return .null;
				}
			},
			.vector => {
				const len = @typeInfo(@TypeOf(value)).vector.len;
				const result = initArray(main.heap.NeverFailingAllocator{.allocator = allocator, .IAssertThatTheProvidedAllocatorCantFail = {}});
				result.array.ensureCapacity(len);
				inline for (0..len) |i| {
					result.array.appendAssumeCapacity(createElementFromRandomType(value[i], allocator));
				}
				return result;
			},
			.@"enum" => {
				return createElementFromRandomType(@tagName(value), allocator);
			},
			else => {
				if (@TypeOf(value) == ZonElement) {
					return value;
				} else {
					@compileError("Unknown value type.");
				}
			},
		}
	}

	pub fn append(self: *const ZonElement, value: anytype) void {
		self.array.append(createElementFromRandomType(value, self.array.allocator.allocator));
	}

	pub fn put(self: *const ZonElement, key: []const u8, value: anytype) void {
		const result = createElementFromRandomType(value, self.object.allocator);

		if (self.object.contains(key)) {
			self.getChild(key).deinit(NeverFailingAllocator{.allocator = self.object.allocator, .IAssertThatTheProvidedAllocatorCantFail = {}});

			self.object.put(key, result) catch unreachable;
			return;
		}

		self.object.put(self.object.allocator.dupe(u8, key) catch unreachable, result) catch unreachable;
	}

	pub fn putOwnedString(self: *const ZonElement, key: []const u8, value: []const u8) void {
		const result = ZonElement{.stringOwned = self.object.allocator.dupe(u8, value) catch unreachable};

		if (self.object.contains(key)) {
			self.getChild(key).deinit(NeverFailingAllocator{.allocator = self.object.allocator, .IAssertThatTheProvidedAllocatorCantFail = {}});

			self.object.put(key, result) catch unreachable;
			return;
		}

		self.object.put(self.object.allocator.dupe(u8, key) catch unreachable, result) catch unreachable;
	}

	pub fn toSlice(self: *const ZonElement) []ZonElement {
		switch (self.*) {
			.array => |arr| {
				return arr.items;
			},
			else => return &.{},
		}
	}

	pub fn deinit(self: *const ZonElement, allocator: NeverFailingAllocator) void {
		switch (self.*) {
			.int, .float, .bool, .null, .string => return,
			.stringOwned => {
				allocator.free(self.stringOwned);
			},
			.array => {
				for (self.array.items) |*elem| {
					elem.deinit(allocator);
				}
				self.array.clearAndFree();
				allocator.destroy(self.array);
			},
			.object => {
				var iterator = self.object.iterator();
				while (true) {
					const elem = iterator.next() orelse break;
					allocator.free(elem.key_ptr.*);
					elem.value_ptr.deinit(allocator);
				}
				self.object.clearAndFree();
				allocator.destroy(self.object);
			},
		}
	}

	pub fn isNull(self: *const ZonElement) bool {
		return self.* == .null;
	}

	fn escape(list: *ListManaged(u8), string: []const u8) void {
		for (string) |char| {
			switch (char) {
				'\\' => list.appendSlice("\\\\"),
				'\n' => list.appendSlice("\\n"),
				'\"' => list.appendSlice("\\\""),
				'\t' => list.appendSlice("\\t"),
				else => list.append(char),
			}
		}
	}
	fn writeTabs(list: *ListManaged(u8), tabs: u32) void {
		for (0..tabs) |_| {
			list.append('\t');
		}
	}
	fn isValidIdentifierName(str: []const u8) bool {
		if (str.len == 0) return false;
		if (!std.ascii.isAlphabetic(str[0]) and str[0] != '_') return false;
		for (str[1..]) |c| {
			if (!std.ascii.isAlphanumeric(c) and c != '_') return false;
		}
		return true;
	}
	fn recurseToString(zon: ZonElement, list: *ListManaged(u8), tabs: u32, comptime visualCharacters: bool) void {
		switch (zon) {
			.int => |value| {
				list.print("{d}", .{value});
			},
			.float => |value| {
				list.print("{e}", .{value});
			},
			.bool => |value| {
				if (value) {
					list.appendSlice("true");
				} else {
					list.appendSlice("false");
				}
			},
			.null => {
				list.appendSlice("null");
			},
			.string, .stringOwned => |value| {
				if (isValidIdentifierName(value)) {
					// Can use an enum literal:
					list.append('.');
					list.appendSlice(value);
				} else {
					list.append('\"');
					escape(list, value);
					list.append('\"');
				}
			},
			.array => |array| {
				if (visualCharacters) list.append('.');
				list.append('{');
				for (array.items, 0..) |elem, i| {
					if (i != 0) {
						list.append(',');
					}
					if (visualCharacters) list.append('\n');
					if (visualCharacters) writeTabs(list, tabs + 1);
					recurseToString(elem, list, tabs + 1, visualCharacters);
				}
				if (visualCharacters and array.items.len != 0) list.append(',');
				if (visualCharacters) list.append('\n');
				if (visualCharacters) writeTabs(list, tabs);
				list.append('}');
			},
			.object => |obj| {
				if (visualCharacters) list.append('.');
				list.append('{');
				var iterator = obj.iterator();
				var first: bool = true;
				while (true) {
					const elem = iterator.next() orelse break;
					if (!first) {
						list.append(',');
					}
					if (visualCharacters) list.append('\n');
					if (visualCharacters) writeTabs(list, tabs + 1);
					if (isValidIdentifierName(elem.key_ptr.*)) {
						if (visualCharacters) list.append('.');
						list.appendSlice(elem.key_ptr.*);
					} else {
						if (visualCharacters) list.append('@');
						list.append('\"');
						escape(list, elem.key_ptr.*);
						list.append('\"');
					}
					if (visualCharacters) list.append(' ');
					list.append('=');
					if (visualCharacters) list.append(' ');

					recurseToString(elem.value_ptr.*, list, tabs + 1, visualCharacters);
					first = false;
				}
				if (visualCharacters and !first) list.append(',');
				if (visualCharacters) list.append('\n');
				if (visualCharacters) writeTabs(list, tabs);
				list.append('}');
			},
		}
	}
	pub fn toString(zon: ZonElement, allocator: NeverFailingAllocator) []const u8 {
		var string: ListManaged(u8) = .init(allocator);
		recurseToString(zon, &string, 0, true);
		return string.toOwnedSlice();
	}

	/// Ignores all the visual characters(spaces, tabs and newlines) and allows adding a custom prefix(which is for example required by networking).
	pub fn toStringEfficient(zon: ZonElement, allocator: NeverFailingAllocator, prefix: []const u8) []const u8 {
		var string: ListManaged(u8) = .init(allocator);
		string.appendSlice(prefix);
		recurseToString(zon, &string, 0, false);
		return string.toOwnedSlice();
	}

	pub fn parseFromString(allocator: NeverFailingAllocator, filePath: ?[]const u8, string: []const u8) ZonElement {
		var index: u32 = 0;
		parser.skipWhitespaceAndComments(string, &index);
		return parser.parseElement(allocator, .{.filePath = filePath}, string, &index);
	}

	/// Save data must contain a single complete value. Never return a recovered partial tree.
	pub fn parseFromStringChecked(allocator: NeverFailingAllocator, filePath: ?[]const u8, string: []const u8) error{InvalidZon}!ZonElement {
		if (string.len > std.math.maxInt(u32) - 8) return error.InvalidZon;
		var index: u32 = 0;
		var invalid = false;
		parser.skipWhitespaceAndComments(string, &index);
		const result = parser.parseElement(allocator, .{.filePath = filePath, .invalid = &invalid}, string, &index);
		parser.skipWhitespaceAndComments(string, &index);
		if (invalid or index != string.len) {
			result.deinit(allocator);
			return error.InvalidZon;
		}
		return result;
	}
};

const parser = struct { // MARK: parser
	const Context = struct {
		filePath: ?[]const u8 = null,
		invalid: ?*bool = null,
		depth: usize = 0,

		fn reject(self: Context) void {
			if (self.invalid) |invalid| invalid.* = true;
		}

		fn failed(self: Context) bool {
			return if (self.invalid) |invalid| invalid.* else false;
		}
	};

	/// All whitespaces from unicode 14.
	const whitespaces = [_][]const u8{"\u{0009}", "\u{000A}", "\u{000B}", "\u{000C}", "\u{000D}", "\u{0020}", "\u{0085}", "\u{00A0}", "\u{1680}", "\u{2000}", "\u{2001}", "\u{2002}", "\u{2003}", "\u{2004}", "\u{2005}", "\u{2006}", "\u{2007}", "\u{2008}", "\u{2009}", "\u{200A}", "\u{2028}", "\u{2029}", "\u{202F}", "\u{205F}", "\u{3000}"};

	fn skipWhitespaceAndComments(chars: []const u8, index: *u32) void {
		outerLoop: while (index.* < chars.len) {
			for (whitespaces) |whitespace| {
				if (!std.mem.startsWith(u8, chars[index.*..], whitespace)) continue;
				index.* += @intCast(whitespace.len);
				continue :outerLoop;
			}
			if (std.mem.startsWith(u8, chars[index.*..], "//")) {
				while (index.* < chars.len and chars[index.*] != '\n') index.* += 1;
				continue :outerLoop;
			}
			// Next character is no whitespace.
			return;
		}
	}

	/// Assumes that the region starts with a number character ('+', '-', '.' or a digit).
	fn parseNumber(chars: []const u8, index: *u32) ZonElement {
		var sign: i2 = 1;
		if (chars[index.*] == '-') {
			sign = -1;
			index.* += 1;
		} else if (chars[index.*] == '+') {
			index.* += 1;
		}
		var intPart: i128 = 0;
		if (index.* + 1 < chars.len and chars[index.*] == '0' and chars[index.* + 1] == 'x') {
			// Parse hex int
			index.* += 2;
			while (index.* < chars.len) : (index.* += 1) {
				switch (chars[index.*]) {
					'0', '1', '2', '3', '4', '5', '6', '7', '8', '9' => {
						intPart = (chars[index.*] - '0') +% intPart*%16;
					},
					'a', 'b', 'c', 'd', 'e', 'f' => {
						intPart = (chars[index.*] - 'a' + 10) +% intPart*%16;
					},
					'A', 'B', 'C', 'D', 'E', 'F' => {
						intPart = (chars[index.*] - 'A' + 10) +% intPart*%16;
					},
					else => {
						break;
					},
				}
			}
			return .{.int = sign*%intPart};
		}
		if (index.* + 1 < chars.len and chars[index.*] == '0' and chars[index.* + 1] == 'b') {
			// Parse binary int
			index.* += 2;
			while (index.* < chars.len) : (index.* += 1) {
				switch (chars[index.*]) {
					'0', '1' => {
						intPart = (chars[index.*] - '0') +% intPart*%2;
					},
					else => {
						break;
					},
				}
			}
			return .{.int = sign*%intPart};
		}
		while (index.* < chars.len) : (index.* += 1) {
			switch (chars[index.*]) {
				'0', '1', '2', '3', '4', '5', '6', '7', '8', '9' => {
					intPart = (chars[index.*] - '0') +% intPart*%10;
				},
				else => {
					break;
				},
			}
		}
		if (index.* >= chars.len or (chars[index.*] != '.' and chars[index.*] != 'e' and chars[index.*] != 'E')) { // This is an int
			return .{.int = sign*%intPart};
		}
		// So this is a float apparently.

		var floatPart: f64 = 0;
		var currentFactor: f64 = 0.1;
		if (chars[index.*] == '.') {
			index.* += 1;
			while (index.* < chars.len) : (index.* += 1) {
				switch (chars[index.*]) {
					'0', '1', '2', '3', '4', '5', '6', '7', '8', '9' => {
						floatPart += @as(f64, @floatFromInt(chars[index.*] - '0'))*currentFactor;
						currentFactor *= 0.1;
					},
					else => {
						break;
					},
				}
			}
		}
		var exponent: i64 = 0;
		var exponentSign: i2 = 1;
		if (index.* < chars.len and (chars[index.*] == 'e' or chars[index.*] == 'E')) {
			index.* += 1;
			if (index.* < chars.len and chars[index.*] == '-') {
				exponentSign = -1;
				index.* += 1;
			} else if (index.* < chars.len and chars[index.*] == '+') {
				index.* += 1;
			}
			while (index.* < chars.len) : (index.* += 1) {
				switch (chars[index.*]) {
					'0', '1', '2', '3', '4', '5', '6', '7', '8', '9' => {
						exponent = (chars[index.*] - '0') +% exponent*%10;
					},
					else => {
						break;
					},
				}
			}
		}
		return .{.float = @as(f64, @floatFromInt(sign))*(@as(f64, @floatFromInt(intPart)) + floatPart)*std.math.pow(f64, 10, @as(f64, @floatFromInt(exponentSign*%exponent)))};
	}

	fn parseNumericValue(ctx: Context, chars: []const u8, index: *u32) ZonElement {
		const start = index.*;
		const number = parseNumber(chars, index);
		if (ctx.invalid == null) return number;

		const token = chars[start..index.*];
		switch (number) {
			.int => return .{.int = std.fmt.parseInt(i128, token, 0) catch {
				ctx.reject();
				return .null;
			}},
			.float => {
				const value = std.fmt.parseFloat(f64, token) catch {
					ctx.reject();
					return .null;
				};
				if (!std.math.isFinite(value)) ctx.reject();
				return .{.float = value};
			},
			else => unreachable,
		}
	}

	fn parseString(allocator: NeverFailingAllocator, ctx: Context, chars: []const u8, index: *u32) []const u8 {
		var builder: ListManaged(u8) = .init(allocator);
		while (index.* < chars.len) : (index.* += 1) {
			if (chars[index.*] == '\"') {
				index.* += 1;
				return builder.toOwnedSlice();
			} else if (chars[index.*] == '\\') {
				index.* += 1;
				if (index.* >= chars.len) break;
				switch (chars[index.*]) {
					't' => {
						builder.append('\t');
					},
					'n' => {
						builder.append('\n');
					},
					'r' => {
						builder.append('\r');
					},
					else => {
						builder.append(chars[index.*]);
					},
				}
			} else {
				builder.append(chars[index.*]);
			}
		}
		ctx.reject();
		return builder.toOwnedSlice();
	}

	fn parseIdentifierOrStringOrEnumLiteral(allocator: NeverFailingAllocator, ctx: Context, chars: []const u8, index: *u32) []const u8 {
		var builder: ListManaged(u8) = .init(allocator);
		if (index.* < chars.len and chars[index.*] == '@') {
			index.* += 1;
			if (index.* >= chars.len or chars[index.*] != '"') ctx.reject();
		}
		if (index.* >= chars.len) {
			ctx.reject();
			return &.{};
		}
		if (chars[index.*] == '"') {
			index.* += 1;
			return parseString(allocator, ctx, chars, index);
		}
		if (!std.ascii.isAlphabetic(chars[index.*]) and chars[index.*] != '_') ctx.reject();
		while (index.* < chars.len) : (index.* += 1) {
			switch (chars[index.*]) {
				'a'...'z', 'A'...'Z', '0'...'9', '_' => |c| builder.append(c),
				else => break,
			}
		}
		return builder.toOwnedSlice();
	}

	fn parseArray(allocator: NeverFailingAllocator, ctx: Context, chars: []const u8, index: *u32) ZonElement {
		const list = allocator.create(ListManaged(ZonElement));
		list.* = .init(allocator);
		while (!ctx.failed() and index.* < chars.len) {
			skipWhitespaceAndComments(chars, index);
			if (index.* >= chars.len) break;
			if (chars[index.*] == '}') {
				index.* += 1;
				return .{.array = list};
			}
			list.append(parseElement(allocator, ctx, chars, index));
			skipWhitespaceAndComments(chars, index);
			if (index.* < chars.len and chars[index.*] == ',') {
				index.* += 1;
			} else if (index.* < chars.len and chars[index.*] != '}') {
				ctx.reject();
			}
		}
		printError(ctx, chars, index.*, "Unexpected end of file in array parsing.");
		return .{.array = list};
	}

	fn parseObject(allocator: NeverFailingAllocator, ctx: Context, chars: []const u8, index: *u32) ZonElement {
		const map = allocator.create(std.StringHashMap(ZonElement));
		map.* = .init(allocator.allocator);
		while (!ctx.failed() and index.* < chars.len) {
			skipWhitespaceAndComments(chars, index);
			if (index.* >= chars.len) break;
			if (chars[index.*] == '}') {
				index.* += 1;
				return .{.object = map};
			}
			if (chars[index.*] == '.') index.* += 1; // Just ignoring the dot in front of identifiers, the file might as well not have for all I care.
			const keyIndex = index.*;
			const key: []const u8 = parseIdentifierOrStringOrEnumLiteral(allocator, ctx, chars, index);
			skipWhitespaceAndComments(chars, index);
			while (index.* < chars.len and chars[index.*] != '=') {
				printError(ctx, chars, index.*, "Unexpected character in object parsing, expected '='.");
				if (ctx.failed()) break;
				index.* += 1;
			}
			if (index.* >= chars.len or ctx.failed()) {
				allocator.free(key);
				break;
			}
			index.* += 1;
			skipWhitespaceAndComments(chars, index);
			const value: ZonElement = parseElement(allocator, ctx, chars, index);
			if (map.fetchPut(key, value) catch unreachable) |old| {
				printError(ctx, chars, keyIndex, "Duplicate key.");
				// fetchPut keeps the original key and replaces only the value.
				allocator.free(key);
				old.value.deinit(allocator);
			}
			skipWhitespaceAndComments(chars, index);
			if (index.* < chars.len and chars[index.*] == ',') {
				index.* += 1;
			} else if (index.* < chars.len and chars[index.*] != '}') {
				ctx.reject();
			}
		}
		printError(ctx, chars, index.*, "Unexpected end of file in object parsing.");
		return .{.object = map};
	}

	fn printError(ctx: Context, chars: []const u8, index: u32, msg: []const u8) void {
		if (ctx.invalid != null) {
			ctx.reject();
			return;
		}
		var lineNumber: u32 = 1;
		var lineStart: u32 = 0;
		var i: u32 = 0;
		while (i < index and i < chars.len) : (i += 1) {
			if (chars[i] == '\n') {
				lineNumber += 1;
				lineStart = i + 1;
			}
		}
		while (i < chars.len) : (i += 1) {
			if (chars[i] == '\n') {
				break;
			}
		}
		const lineEnd: u32 = i;
		if (ctx.filePath) |_filePath| {
			std.log.err("In file {s}:", .{_filePath});
		}
		std.log.err("Error in line {}: {s}", .{lineNumber, msg});
		std.log.err("{s}", .{chars[lineStart..lineEnd]});
		// Mark the position:
		var message: [512]u8 = undefined;
		i = lineStart;
		var outputI: u32 = 0;
		while (i < index and i < chars.len) : (i += 1) {
			if ((chars[i] & 128) != 0 and (chars[i] & 64) == 0) {
				// Not the start of a utf8 character
				continue;
			}
			if (chars[i] == '\t') {
				message[outputI] = '\t';
			} else {
				message[outputI] = ' ';
			}
			outputI += 1;
			if (outputI >= message.len) {
				return; // 512 characters is too long for this output to be helpful.
			}
		}
		message[outputI] = '^';
		outputI += 1;
		std.log.err("{s}", .{message[0..outputI]});
	}

	/// Assumes that the region starts with a non-space character.
	fn parseElement(allocator: NeverFailingAllocator, ctx: Context, chars: []const u8, index: *u32) ZonElement {
		if (index.* >= chars.len) {
			printError(ctx, chars, index.*, "Unexpected end of file.");
			return .null;
		}
		if (ctx.invalid != null and ctx.depth >= 128) {
			ctx.reject();
			return .null;
		}
		sw: switch (chars[index.*]) {
			'0', '1', '2', '3', '4', '5', '6', '7', '8', '9', '+', '-' => {
				return parseNumericValue(ctx, chars, index);
			},
			't' => { // Value can only be true.
				if (index.* + 3 >= chars.len) {
					printError(ctx, chars, index.*, "Unexpected end of file.");
				} else if (chars[index.* + 1] != 'r' or chars[index.* + 2] != 'u' or chars[index.* + 3] != 'e') {
					printError(ctx, chars, index.*, "Unknown expression, interpreting as true.");
				}
				index.* += 4;
				return .{.bool = true};
			},
			'f' => { // Value can only be false.
				if (index.* + 4 >= chars.len) {
					printError(ctx, chars, index.*, "Unexpected end of file.");
				} else if (chars[index.* + 1] != 'a' or chars[index.* + 2] != 'l' or chars[index.* + 3] != 's' or chars[index.* + 4] != 'e') {
					printError(ctx, chars, index.*, "Unknown expression, interpreting as false.");
				}
				index.* += 5;
				return .{.bool = false};
			},
			'n' => { // Value can only be null.
				if (index.* + 3 >= chars.len) {
					printError(ctx, chars, index.*, "Unexpected end of file.");
				} else if (chars[index.* + 1] != 'u' or chars[index.* + 2] != 'l' or chars[index.* + 3] != 'l') {
					printError(ctx, chars, index.*, "Unknown expression, interpreting as null.");
				}
				index.* += 4;
				return .{.null = {}};
			},
			'\"' => {
				index.* += 1;
				return .{.stringOwned = parseString(allocator, ctx, chars, index)};
			},
			'.' => {
				index.* += 1;
				if (index.* >= chars.len) {
					printError(ctx, chars, index.*, "Unexpected end of file.");
					return .null;
				}
				if (chars[index.*] == '{') continue :sw '{';
				if (std.ascii.isDigit(chars[index.*])) {
					index.* -= 1;
					return parseNumericValue(ctx, chars, index);
				}
				return .{.stringOwned = parseIdentifierOrStringOrEnumLiteral(allocator, ctx, chars, index)};
			},
			'{' => {
				index.* += 1;
				skipWhitespaceAndComments(chars, index);
				var foundEqualSign: bool = false;
				var i: usize = index.*;
				while (i < chars.len) : (i += 1) {
					if (chars[i] == '"') {
						i += 1;
						while (i < chars.len and chars[i] != '"') {
							if (chars[i] == '\\') i += 1;
							i += 1;
						}
						continue;
					}
					if (chars[i] == ',' or chars[i] == '{' or chars[i] == '}') break;
					if (chars[i] == '=') {
						foundEqualSign = true;
						break;
					}
				}
				var child = ctx;
				child.depth += 1;
				if (foundEqualSign) {
					return parseObject(allocator, child, chars, index);
				} else {
					return parseArray(allocator, child, chars, index);
				}
			},
			else => {
				printError(ctx, chars, index.*, "Unexpected character.");
				index.* += 1;
				return .null;
			},
		}
	}
};

// ––––––––––––––––––––––––––––––––––––––––––––––––––––––––––––
// MARK: Testing
// ––––––––––––––––––––––––––––––––––––––––––––––––––––––––––––

test "skipWhitespaceAndComments" {
	var index: u32 = 0;
	var testString: []const u8 = "  fbdn  ";
	parser.skipWhitespaceAndComments(testString, &index);
	try std.testing.expectEqual(index, 2);
	testString = "\nĦŊ@Λħŋ";
	index = 0;
	parser.skipWhitespaceAndComments(testString, &index);
	try std.testing.expectEqual(index, 1);
	testString = "\tβρδ→øβν";
	index = 0;
	parser.skipWhitespaceAndComments(testString, &index);
	try std.testing.expectEqual(index, 1);
	testString = "\t  \n \t  a lot of whitespaces";
	index = 0;
	parser.skipWhitespaceAndComments(testString, &index);
	try std.testing.expectEqual(index, 8);
	testString = " unicode whitespace";
	index = 0;
	parser.skipWhitespaceAndComments(testString, &index);
	try std.testing.expectEqual(index, 3);
	testString = "starting     in the middle";
	index = 8;
	parser.skipWhitespaceAndComments(testString, &index);
	try std.testing.expectEqual(index, 13);
	testString = "// this should all get skipped\nBut Not this";
	index = 0;
	parser.skipWhitespaceAndComments(testString, &index);
	try std.testing.expectEqual(index, 31);
}

test "number parsing" {
	// Integers:
	var index: u32 = 0;
	try std.testing.expectEqual(parser.parseNumber("0", &index), ZonElement{.int = 0});
	index = 0;
	try std.testing.expectEqual(parser.parseNumber("+0", &index), ZonElement{.int = 0});
	index = 0;
	try std.testing.expectEqual(parser.parseNumber("abcd", &index), ZonElement{.int = 0});
	index = 0;
	try std.testing.expectEqual(parser.parseNumber("-0+1", &index), ZonElement{.int = 0});
	index = 5;
	try std.testing.expectEqual(parser.parseNumber(" abcd185473896", &index), ZonElement{.int = 185473896});
	index = 0;
	try std.testing.expectEqual(parser.parseNumber("0xff34786056.0", &index), ZonElement{.int = 0xff34786056});
	index = 0;
	try std.testing.expectEqual(parser.parseNumber("0b01010010", &index), ZonElement{.int = 0b01010010});
	// Floats:
	index = 0;
	try std.testing.expectEqual(parser.parseNumber("0.0", &index), ZonElement{.float = 0.0});
	index = 0;
	try std.testing.expectEqual(parser.parseNumber("0e10e10", &index), ZonElement{.float = 0.0});
	index = 0;
	try std.testing.expectEqual(parser.parseNumber("-0.0.0", &index), ZonElement{.float = 0.0});
	index = 0;
	try std.testing.expectEqual(parser.parseNumber("0xabcd.0e10+-+-", &index), ZonElement{.int = 0xabcd});
	index = 0;
	try std.testing.expectApproxEqAbs(parser.parseNumber("1.234589e10", &index).float, 1.234589e10, 1.0);
	index = 5;
	try std.testing.expectApproxEqAbs(parser.parseNumber("_____0.0000000000234589e10abcdfe", &index).float, 0.234589, 1e-10);
}

test "element parsing" {
	var wrap = main.heap.ErrorHandlingAllocator.init(std.testing.allocator);
	const allocator = wrap.allocator();
	// Integers:
	var index: u32 = 0;
	try std.testing.expectEqual(parser.parseElement(allocator, .{}, "0", &index), ZonElement{.int = 0});
	index = 0;
	try std.testing.expectEqual(parser.parseElement(allocator, .{}, "0xff34786056.0, true", &index), ZonElement{.int = 0xff34786056});
	// Floats:
	index = 10;
	try std.testing.expectEqual(parser.parseElement(allocator, .{}, ".{.abcd = 0.0,}", &index), ZonElement{.float = 0.0});
	index = 0;
	try std.testing.expectApproxEqAbs((parser.parseElement(allocator, .{}, "1543.234589e10", &index)).float, 1543.234589e10, 1.0);
	index = 5;
	try std.testing.expectApproxEqAbs((parser.parseElement(allocator, .{}, "_____0.0000000000675849301354e10abcdfe", &index)).float, 0.675849301354, 1e-10);
	// Null:
	index = 0;
	try std.testing.expectEqual(parser.parseElement(allocator, .{}, "null", &index), ZonElement{.null = {}});
	// true:
	index = 0;
	try std.testing.expectEqual(parser.parseElement(allocator, .{}, "true", &index), ZonElement{.bool = true});
	// false:
	index = 0;
	try std.testing.expectEqual(parser.parseElement(allocator, .{}, "false", &index), ZonElement{.bool = false});

	// String:
	index = 0;
	var result: ZonElement = parser.parseElement(allocator, .{}, "\"abcd\\\"\\\\ħσ→ ↑Φ∫€ ⌬ ε→Π\"", &index);
	try std.testing.expectEqualStrings("abcd\"\\ħσ→ ↑Φ∫€ ⌬ ε→Π", result.as([]const u8).?);
	result.deinit(allocator);
	index = 0;
	result = parser.parseElement(allocator, .{}, "\"12345", &index);
	try std.testing.expectEqualStrings("12345", result.as([]const u8).?);
	result.deinit(allocator);

	// Object:
	index = 0;
	result = parser.parseElement(allocator, .{}, ".{.name = 1}", &index);
	try std.testing.expectEqual(.object, std.meta.activeTag(result));
	try std.testing.expectEqual(result.object.get("name"), ZonElement{.int = 1});
	result.deinit(allocator);
	index = 0;
	result = parser.parseElement(allocator, .{}, ".{@\"object\"=.{},}", &index);
	try std.testing.expectEqual(.object, std.meta.activeTag(result));
	try std.testing.expectEqual(.array, std.meta.activeTag(result.object.get("object") orelse .null));
	result.deinit(allocator);
	index = 0;
	result = parser.parseElement(allocator, .{}, ".{   .object1   =   \"\"  \n, .object2  =\t.{\n},.object3   =1.0e4\t,@\"\nobject1\"=.{},@\"\tobject1θ\"=.{},}", &index);
	try std.testing.expectEqual(.object, std.meta.activeTag(result));
	try std.testing.expectEqual(.float, std.meta.activeTag(result.object.get("object3") orelse .null));
	try std.testing.expectEqual(.stringOwned, std.meta.activeTag(result.object.get("object1") orelse .null));
	try std.testing.expectEqual(.array, std.meta.activeTag(result.object.get("\nobject1") orelse .null));
	try std.testing.expectEqual(.array, std.meta.activeTag(result.object.get("\tobject1θ") orelse .null));
	result.deinit(allocator);

	// Array:
	index = 0;
	result = parser.parseElement(allocator, .{}, ".{.name,1}", &index);
	try std.testing.expectEqual(.array, std.meta.activeTag(result));
	try std.testing.expectEqual(.stringOwned, std.meta.activeTag(result.array.items[0]));
	try std.testing.expectEqual(ZonElement{.int = 1}, result.array.items[1]);
	result.deinit(allocator);
	index = 0;
	result = parser.parseElement(allocator, .{}, ".{   \"name\"\t1\n,    17.1}", &index);
	try std.testing.expectEqual(.array, std.meta.activeTag(result));
	try std.testing.expectEqual(.stringOwned, std.meta.activeTag(result.array.items[0]));
	try std.testing.expectEqual(ZonElement{.int = 1}, result.array.items[1]);
	try std.testing.expectEqual(ZonElement{.float = 17.1}, result.array.items[2]);
	result.deinit(allocator);
}

test "checked save parsing rejects partial values and releases them" {
	var wrap = main.heap.ErrorHandlingAllocator.init(std.testing.allocator);
	const allocator = wrap.allocator();
	const invalid = [_][]const u8{
		"",                  "/",             "\xe2",   ".{.name = \"unfinished", ".{\"unfinished\\", ".{.a = .{1, 2}",
		".{.a = 1, .a = 2}", ".{.a = 1, .b}", ".{1 2}", ".{.a = tru}",            ".{} trailing",     "1e+",
		"0x",                "-",
	};
	for (invalid) |text| {
		try std.testing.expectError(error.InvalidZon, ZonElement.parseFromStringChecked(allocator, null, text));
	}
	const saved = try ZonElement.parseFromStringChecked(allocator, null, ".{.items = .{1, 2}, .name = .world,} // eof");
	defer saved.deinit(allocator);
	try std.testing.expectEqual(@as(usize, 2), saved.object.get("items").?.array.items.len);
}

test "merging" {
	var wrap = main.heap.ErrorHandlingAllocator.init(std.testing.allocator);
	const allocator = wrap.allocator();

	const zon1 = ZonElement.parseFromString(allocator, null, ".{.object1 = \"\", .object2 = .{}, .object3 = 1.0e4, @\"\nobject1\" = .{}, @\"\tobject1θ\" = .{}}");
	defer zon1.deinit(allocator);

	const zon2 = ZonElement.parseFromString(allocator, null, ".{.object5 = 1}");
	zon2.join(.preferRight, zon1);
	try std.testing.expectEqual(.object, std.meta.activeTag(zon2));
	try std.testing.expectEqual(.float, std.meta.activeTag(zon2.object.get("object3") orelse .null));
	try std.testing.expectEqual(.stringOwned, std.meta.activeTag(zon2.object.get("object1") orelse .null));
	try std.testing.expectEqual(.array, std.meta.activeTag(zon2.object.get("\nobject1") orelse .null));
	try std.testing.expectEqual(.array, std.meta.activeTag(zon2.object.get("\tobject1θ") orelse .null));
	try std.testing.expectEqual(.int, std.meta.activeTag(zon2.object.get("object5") orelse .null));
	zon2.deinit(allocator);

	const zon3 = ZonElement.parseFromString(allocator, null, "1");
	zon3.join(.preferRight, zon1);
	zon3.deinit(allocator);

	const zon4 = ZonElement.parseFromString(allocator, null, "true");
	zon1.join(.preferRight, zon4);
	zon4.deinit(allocator);

	const zon5 = ZonElement.parseFromString(allocator, null, ".{.object1 = \"\", .object2 = .{}, .object3 = 1.0e4, @\"\nobject1\" = .{}, @\"\tobject1θ\" = .{}}");
	defer zon5.deinit(allocator);

	const zon6 = ZonElement.parseFromString(allocator, null, ".{.object5 = 1}");
	zon5.join(.preferLeft, zon6);
	try std.testing.expectEqual(.object, std.meta.activeTag(zon5));
	try std.testing.expectEqual(.float, std.meta.activeTag(zon5.object.get("object3") orelse .null));
	try std.testing.expectEqual(.stringOwned, std.meta.activeTag(zon5.object.get("object1") orelse .null));
	try std.testing.expectEqual(.array, std.meta.activeTag(zon5.object.get("\nobject1") orelse .null));
	try std.testing.expectEqual(.array, std.meta.activeTag(zon5.object.get("\tobject1θ") orelse .null));
	try std.testing.expectEqual(.int, std.meta.activeTag(zon5.object.get("object5") orelse .null));
	zon6.deinit(allocator);

	const zon7 = ZonElement.parseFromString(allocator, null, "1");
	zon5.join(.preferLeft, zon7);
	zon7.deinit(allocator);

	const zon8 = ZonElement.parseFromString(allocator, null, "true");
	zon8.join(.preferLeft, zon5);
	zon8.deinit(allocator);

	const zon9 = ZonElement.parseFromString(allocator, null, ".{.a = 1, .b = .{.a = 2, .b = 3}}");
	defer zon9.deinit(allocator);
	const zon10 = ZonElement.parseFromString(allocator, null, ".{.c = \"foo\", .b = .{.a = \"bar\"}}");
	defer zon10.deinit(allocator);
	zon9.join(.preferLeft, zon10);
	try std.testing.expectEqual(zon9.get(i32, "a"), 1);
	try std.testing.expectEqualSlices(u8, zon9.get([]const u8, "c").?, "foo");
	try std.testing.expectEqual(zon9.getChild("b").get(i32, "a"), 2);
	try std.testing.expectEqual(zon9.getChild("b").get(i32, "b"), 3);

	const zon11 = ZonElement.parseFromString(allocator, null, ".{.a = 1, .b = .{.a = 2, .b = 3}}");
	defer zon11.deinit(allocator);
	const zon12 = ZonElement.parseFromString(allocator, null, ".{.c = \"foo\", .b = .{.a = \"bar\"}}");
	defer zon12.deinit(allocator);
	zon11.join(.preferRight, zon12);
	try std.testing.expectEqual(zon11.get(i32, "a"), 1);
	try std.testing.expectEqualSlices(u8, zon11.get([]const u8, "c").?, "foo");
	try std.testing.expectEqualSlices(u8, zon11.getChild("b").get([]const u8, "a").?, "bar");
	try std.testing.expectEqual(zon11.getChild("b").get(i32, "b"), 3);
}
