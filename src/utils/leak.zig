const std = @import("std");
const builtin = @import("builtin");

const main = @import("main");

const traceCount = if (std.debug.sys_can_stack_trace) 10 else 0;

const Identifier = struct {
	pointer: ?*const anyopaque,
	allocator: union(enum) {
		cpuHeap,
		gpuHeap: ?*const anyopaque,
		pipeline,
		vulkanBuffer,
		vulkanFence,
		vulkanImage,
		vulkanSemaphore,
	},
};

var allocationHashMap: std.AutoHashMapUnmanaged(Identifier, [traceCount]usize) = .empty;
var mutex: main.utils.Mutex = .{};

pub fn registerAllocation(identifier: Identifier, options: struct { returnAddress: ?usize = null }) void {
	if (!builtin.mode.runtimeSafety()) return;

	var trace: [traceCount]usize = undefined;
	const st = std.debug.captureCurrentStackTrace(.{.first_address = options.returnAddress orelse @returnAddress()}, &trace);
	@memset(trace[@min(st.return_addresses.len, traceCount)..], 0);

	mutex.lock();
	defer mutex.unlock();
	const result = allocationHashMap.getOrPut(std.heap.page_allocator, identifier) catch @panic("OOM");
	if (result.found_existing) {
		std.log.err("Allocated item from {} allocator twice: Previous allocation was in {f} New allocation in {f}", .{
			identifier.allocator,
			getTrace(result.value_ptr),
			getTrace(&trace),
		});
	}
	result.value_ptr.* = trace;
}

pub fn freeAllocation(identifier: Identifier) void {
	if (!builtin.mode.runtimeSafety()) return;

	mutex.lock();
	defer mutex.unlock();
	if (!allocationHashMap.remove(identifier)) {
		var trace: [traceCount]usize = undefined;
		const st = std.debug.captureCurrentStackTrace(.{.first_address = @returnAddress()}, &trace);
		@memset(trace[@min(st.return_addresses.len, traceCount)..], 0);
		std.log.err("Double free of allocation from {} allocator: {f}", .{identifier.allocator, getTrace(&trace)});
	}
}

fn getTrace(trace: *[traceCount]usize) std.debug.FormatStackTrace {
	var len: usize = 0;
	while (len < traceCount and trace[len] != 0) {
		len += 1;
	}
	return .{
		.stack_trace = .{
			.return_addresses = trace[0..len],
			.skipped = if (len < traceCount) .none else .unknown,
		},
		.terminal_mode = std.log.terminalMode(),
	};
}

pub fn checkForLeaks() bool {
	if (!builtin.mode.runtimeSafety()) return false;

	mutex.lock();
	defer mutex.unlock();
	var foundLeak = false;
	var iterator = allocationHashMap.iterator();
	while (iterator.next()) |elem| {
		std.log.err("Leaked item from {} allocator: {f}", .{
			elem.key_ptr.allocator,
			getTrace(elem.value_ptr),
		});
		foundLeak = true;
	}
	return foundLeak;
}

test "no leak" {
	registerAllocation(.{.allocator = .vulkanBuffer, .pointer = @ptrFromInt(1)}, .{});
	freeAllocation(.{.allocator = .vulkanBuffer, .pointer = @ptrFromInt(1)});
	try std.testing.expect(!checkForLeaks());
}

test "leak" {
	registerAllocation(.{.allocator = .vulkanBuffer, .pointer = @ptrFromInt(1)}, .{});
	try std.testing.expect(checkForLeaks());
}

test "different allocator same address" {
	registerAllocation(.{.allocator = .vulkanBuffer, .pointer = @ptrFromInt(1)}, .{});
	registerAllocation(.{.allocator = .vulkanImage, .pointer = @ptrFromInt(1)}, .{});
	freeAllocation(.{.allocator = .vulkanBuffer, .pointer = @ptrFromInt(1)});
	freeAllocation(.{.allocator = .vulkanImage, .pointer = @ptrFromInt(1)});
	try std.testing.expect(!checkForLeaks());
}
