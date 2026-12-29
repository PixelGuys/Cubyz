const std = @import("std");
const builtin = @import("builtin");

const main = @import("main");
const NeverFailingAllocator = main.heap.NeverFailingAllocator;

const c = @import("c");

comptime {
	std.debug.assert(@as(u1, 1) == c.VK_TRUE and @as(u1, 0) == c.VK_FALSE); // Allows using @intFromBool to convert to vulkan types
}

const VkResultEnum = enum(c_int) { // MARK: VkResultEnum
	VK_SUCCESS = 0,
	VK_NOT_READY = 1,
	VK_TIMEOUT = 2,
	VK_EVENT_SET = 3,
	VK_EVENT_RESET = 4,
	VK_INCOMPLETE = 5,
	VK_ERROR_OUT_OF_HOST_MEMORY = -1,
	VK_ERROR_OUT_OF_DEVICE_MEMORY = -2,
	VK_ERROR_INITIALIZATION_FAILED = -3,
	VK_ERROR_DEVICE_LOST = -4,
	VK_ERROR_MEMORY_MAP_FAILED = -5,
	VK_ERROR_LAYER_NOT_PRESENT = -6,
	VK_ERROR_EXTENSION_NOT_PRESENT = -7,
	VK_ERROR_FEATURE_NOT_PRESENT = -8,
	VK_ERROR_INCOMPATIBLE_DRIVER = -9,
	VK_ERROR_TOO_MANY_OBJECTS = -10,
	VK_ERROR_FORMAT_NOT_SUPPORTED = -11,
	VK_ERROR_FRAGMENTED_POOL = -12,
	VK_ERROR_UNKNOWN = -13,
	VK_ERROR_OUT_OF_POOL_MEMORY = -1000069000,
	VK_ERROR_INVALID_EXTERNAL_HANDLE = -1000072003,
	VK_ERROR_FRAGMENTATION = -1000161000,
	VK_ERROR_INVALID_OPAQUE_CAPTURE_ADDRESS = -1000257000,
	VK_PIPELINE_COMPILE_REQUIRED = 1000297000,
	VK_ERROR_NOT_PERMITTED = -1000174001,
	VK_ERROR_SURFACE_LOST_KHR = -1000000000,
	VK_ERROR_NATIVE_WINDOW_IN_USE_KHR = -1000000001,
	VK_SUBOPTIMAL_KHR = 1000001003,
	VK_ERROR_OUT_OF_DATE_KHR = -1000001004,
	VK_ERROR_INCOMPATIBLE_DISPLAY_KHR = -1000003001,
	VK_ERROR_VALIDATION_FAILED_EXT = -1000011001,
	VK_ERROR_INVALID_SHADER_NV = -1000012000,
	VK_ERROR_IMAGE_USAGE_NOT_SUPPORTED_KHR = -1000023000,
	VK_ERROR_VIDEO_PICTURE_LAYOUT_NOT_SUPPORTED_KHR = -1000023001,
	VK_ERROR_VIDEO_PROFILE_OPERATION_NOT_SUPPORTED_KHR = -1000023002,
	VK_ERROR_VIDEO_PROFILE_FORMAT_NOT_SUPPORTED_KHR = -1000023003,
	VK_ERROR_VIDEO_PROFILE_CODEC_NOT_SUPPORTED_KHR = -1000023004,
	VK_ERROR_VIDEO_STD_VERSION_NOT_SUPPORTED_KHR = -1000023005,
	VK_ERROR_INVALID_DRM_FORMAT_MODIFIER_PLANE_LAYOUT_EXT = -1000158000,
	VK_ERROR_FULL_SCREEN_EXCLUSIVE_MODE_LOST_EXT = -1000255000,
	VK_THREAD_IDLE_KHR = 1000268000,
	VK_THREAD_DONE_KHR = 1000268001,
	VK_OPERATION_DEFERRED_KHR = 1000268002,
	VK_OPERATION_NOT_DEFERRED_KHR = 1000268003,
	VK_ERROR_INVALID_VIDEO_STD_PARAMETERS_KHR = -1000299000,
	VK_ERROR_COMPRESSION_EXHAUSTED_EXT = -1000338000,
	VK_PIPELINE_BINARY_MISSING_KHR = 1000483000,
	VK_ERROR_NOT_ENOUGH_SPACE_KHR = -1000483000,
	VK_ERROR_INCOMPATIBLE_SHADER_BINARY_EXT = 1000482000,
	VK_RESULT_MAX_ENUM = 2147483647,
};

pub fn checkResult(result: c.VkResult) void {
	const resultEnum = std.enums.fromInt(VkResultEnum, result) orelse {
		std.debug.panic("Unknown Vulkan error code {}", .{result});
	};
	if (resultEnum == .VK_SUCCESS) return;
	std.debug.panic("Vulkan call failed: {s}", .{@tagName(resultEnum)});
}

pub fn checkResultErr(result: c.VkResult) !void {
	const resultEnum = std.enums.fromInt(VkResultEnum, result) orelse {
		std.log.err("Encountered a vulkan error with unknown error code {}", .{result});
		return error.VulkanError;
	};
	if (resultEnum == .VK_SUCCESS) return;
	std.log.err("Encountered a vulkan error: {s}", .{@tagName(resultEnum)});
	return error.VulkanError;
}

fn checkResultIfAvailable(result: anytype) void {
	if (@TypeOf(result) != void) {
		checkResult(result);
	}
}

fn allocEnumerationGeneric(function: anytype, allocator: NeverFailingAllocator, args: anytype) []@typeInfo(@typeInfo(@TypeOf(function)).@"fn".param_types[@typeInfo(@TypeOf(function)).@"fn".param_types.len - 1].?).pointer.child {
	const T = @typeInfo(@typeInfo(@TypeOf(function)).@"fn".param_types[@typeInfo(@TypeOf(function)).@"fn".param_types.len - 1].?).pointer.child;
	var count: u32 = 0;
	while (true) {
		checkResultIfAvailable(@call(.auto, function, args ++ .{&count, null}));
		const list = allocator.alloc(T, count);
		const result = @call(.auto, function, args ++ .{&count, list.ptr});
		if (@TypeOf(result) != void and result == c.VK_INCOMPLETE) {
			allocator.free(list);
			continue;
		}
		checkResultIfAvailable(result);

		if (count < list.len) return allocator.realloc(list, count);
		return list;
	}
}

// MARK: Enumerators

pub fn enumerateInstanceLayerProperties(allocator: NeverFailingAllocator) []c.VkLayerProperties {
	return allocEnumerationGeneric(c.vkEnumerateInstanceLayerProperties, allocator, .{});
}

pub fn enumerateInstanceExtensionProperties(allocator: NeverFailingAllocator, layerName: ?[*:0]const u8) []c.VkExtensionProperties {
	return allocEnumerationGeneric(c.vkEnumerateInstanceExtensionProperties, allocator, .{layerName});
}

pub fn enumeratePhysicalDevices(allocator: NeverFailingAllocator) []c.VkPhysicalDevice {
	return allocEnumerationGeneric(c.vkEnumeratePhysicalDevices, allocator, .{instance});
}

pub fn enumerateDeviceExtensionProperties(allocator: NeverFailingAllocator, dev: c.VkPhysicalDevice, layerName: ?[*:0]const u8) []c.VkExtensionProperties {
	return allocEnumerationGeneric(c.vkEnumerateDeviceExtensionProperties, allocator, .{dev, layerName});
}

pub fn getPhysicalDeviceQueueFamilyProperties(allocator: NeverFailingAllocator, dev: c.VkPhysicalDevice) []c.VkQueueFamilyProperties {
	return allocEnumerationGeneric(c.vkGetPhysicalDeviceQueueFamilyProperties, allocator, .{dev});
}

pub fn getPhysicalDeviceSurfaceFormatsKHR(allocator: NeverFailingAllocator, dev: c.VkPhysicalDevice) []c.VkSurfaceFormatKHR {
	return allocEnumerationGeneric(c.vkGetPhysicalDeviceSurfaceFormatsKHR, allocator, .{dev, surface});
}

pub fn getPhysicalDeviceSurfacePresentModesKHR(allocator: NeverFailingAllocator, dev: c.VkPhysicalDevice) []c.VkPresentModeKHR {
	return allocEnumerationGeneric(c.vkGetPhysicalDeviceSurfacePresentModesKHR, allocator, .{dev, surface});
}

// MARK: globals

var instance: c.VkInstance = undefined;
var surface: c.VkSurfaceKHR = undefined;
var physicalDevice: c.VkPhysicalDevice = undefined;
pub var device: c.VkDevice = undefined;
var graphicsQueue: c.VkQueue = undefined;
var presentQueue: c.VkQueue = undefined;

pub var version: packed struct(u32) {
	patch: u12,
	minor: u10,
	major: u7,
	variant: u3,
} = @bitCast(@as(u32, 0));

pub var interestingExtensions: struct {
	VK_KHR_buffer_device_address: bool = false, // #2960
	VK_EXT_fragment_shader_interlock: bool = false, // #817
	VK_EXT_descriptor_buffer: bool = false, // for bindless
	VK_EXT_descriptor_heap: bool = false, // for bindless
	VK_EXT_descriptor_indexing: bool = false, // for bindless
	VK_EXT_mutable_descriptor_type: bool = false, // also for bindless
} = .{};

// MARK: init

pub fn init(window: ?*c.GLFWwindow) !void {
	// NOTE(blackedout): glad is currently not used on macOS
	if (builtin.target.os.tag != .macos) {
		if (c.gladLoaderLoadVulkan(null, null, null) == 0) {
			@panic("GLAD failed to load Vulkan functions");
		}
	}
	createInstance();
	errdefer c.vkDestroyInstance(instance, null);
	checkResult(c.glfwCreateWindowSurface(instance, window, null, &surface));
	errdefer c.vkDestroySurfaceKHR(instance, surface, null);
	try pickPhysicalDevice();
	if (builtin.target.os.tag != .macos) {
		if (c.gladLoaderLoadVulkan(instance, physicalDevice, null) == 0) {
			@panic("GLAD failed to load Vulkan functions");
		}
	}
	createLogicalDevice();
	if (builtin.target.os.tag != .macos) {
		if (c.gladLoaderLoadVulkan(instance, physicalDevice, device) == 0) {
			@panic("GLAD failed to load Vulkan functions");
		}
	}
	SwapChain.globalInit();
	upload.init();
	gpu_allocator.init();
}

pub fn deinit() void {
	gpu_garbage_collection.deinit();
	upload.deinit();
	gpu_allocator.deinit();
	SwapChain.globalDeinit();
	c.vkDestroyDevice(device, null);
	c.vkDestroySurfaceKHR(instance, surface, null);
	c.vkDestroyInstance(instance, null);
}

// MARK: Utility

pub fn waitForDeviceToFinish() void {
	checkResult(c.vkDeviceWaitIdle(device));
}

// MARK: Instance

const validationLayers: []const [*:0]const u8 = &.{
	"VK_LAYER_KHRONOS_validation",
};

fn checkValidationLayerSupport() bool {
	if (builtin.optimize != .debug) return false;
	const availableLayers = enumerateInstanceLayerProperties(main.stackAllocator);
	defer main.stackAllocator.free(availableLayers);
	for (validationLayers) |layerName| continueOuter: {
		for (availableLayers) |layerProperties| {
			if (std.mem.eql(u8, std.mem.span(layerName), std.mem.span(@as([*:0]const u8, @ptrCast(&layerProperties.layerName))))) {
				break :continueOuter;
			}
		}
		std.log.warn("Couldn't find validation layer {s}", .{layerName});
		return false;
	}
	return true;
}

pub fn createInstance() void {
	const appInfo = c.VkApplicationInfo{
		.sType = c.VK_STRUCTURE_TYPE_APPLICATION_INFO,
		.pApplicationName = "Cubyz",
		.applicationVersion = c.VK_MAKE_VERSION(0, 0, 0),
		.pEngineName = "Cubyz",
		.engineVersion = c.VK_MAKE_VERSION(0, 0, 0),
		.apiVersion = if (builtin.target.os.tag == .macos) c.VK_API_VERSION_1_4 else c.VK_API_VERSION_1_3,
	};
	var glfwExtensionCount: u32 = 0;
	const glfwExtensions: [*c][*c]const u8 = c.glfwGetRequiredInstanceExtensions(&glfwExtensionCount);
	if (glfwExtensions == null) {
		@panic("glfwGetRequiredInstanceExtensions returned a null pointer. This may be a problem with your Vulkan driver.");
	}

	const availableExtensions = enumerateInstanceExtensionProperties(main.stackAllocator, null);
	defer main.stackAllocator.free(availableExtensions);
	std.log.debug("Availabe vulkan instance extensions:", .{});
	for (availableExtensions) |ext| {
		std.log.debug("\t{s}", .{@as([*:0]const u8, @ptrCast(&ext.extensionName))});
	}

	var createFlags: u32 = 0;
	var extensions: main.ListManaged([*c]const u8) = .init(main.stackAllocator);
	defer extensions.deinit();
	extensions.appendSlice(glfwExtensions[0..glfwExtensionCount]);

	if (builtin.target.os.tag == .macos) {
		// NOTE(blackedout): These constants may not be available for other targets because currently only macOS uses higher version headers
		extensions.appendSlice(&.{
			c.VK_KHR_PORTABILITY_ENUMERATION_EXTENSION_NAME,
			c.VK_KHR_GET_PHYSICAL_DEVICE_PROPERTIES_2_EXTENSION_NAME,
		});
		createFlags |= c.VK_INSTANCE_CREATE_ENUMERATE_PORTABILITY_BIT_KHR;
	}

	const createInfo = c.VkInstanceCreateInfo{
		.sType = c.VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO,
		.flags = createFlags,
		.pApplicationInfo = &appInfo,
		.enabledExtensionCount = @intCast(extensions.items.len),
		.ppEnabledExtensionNames = extensions.items.ptr,
		.ppEnabledLayerNames = validationLayers.ptr,
		.enabledLayerCount = if (checkValidationLayerSupport()) validationLayers.len else 0,
	};
	checkResult(c.vkCreateInstance(&createInfo, null, &instance));
}

// MARK: Physical Device

const deviceExtensions = blk: {
	const baseDeviceExtensions = [_][*:0]const u8{
		c.VK_KHR_SWAPCHAIN_EXTENSION_NAME,
		c.VK_KHR_PUSH_DESCRIPTOR_EXTENSION_NAME,
	};
	if (builtin.target.os.tag == .macos) {
		break :blk baseDeviceExtensions ++ [_][*:0]const u8{c.VK_KHR_PORTABILITY_SUBSET_EXTENSION_NAME};
	}
	break :blk baseDeviceExtensions;
};

const DeviceProperties = struct {
	v10: c.VkPhysicalDeviceProperties,
	v11: c.VkPhysicalDeviceVulkan11Properties,
	v12: c.VkPhysicalDeviceVulkan12Properties,
	v13: c.VkPhysicalDeviceVulkan13Properties,

	fn getFromDevice(dev: c.VkPhysicalDevice) DeviceProperties {
		var self: DeviceProperties = undefined;
		var properties: c.VkPhysicalDeviceProperties2 = .{
			.sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_PROPERTIES_2,
			.pNext = self.chain(),
		};
		c.vkGetPhysicalDeviceProperties2(dev, &properties);
		self.v10 = properties.properties;
		return self;
	}

	fn chain(self: *DeviceProperties) *anyopaque {
		self.v11.sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_PROPERTIES;
		self.v11.pNext = &self.v12;
		self.v12.sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_PROPERTIES;
		self.v12.pNext = &self.v13;
		self.v13.sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_PROPERTIES;
		self.v13.pNext = null;
		return &self.v11;
	}
};

const DeviceFeatures = struct {
	v10: c.VkPhysicalDeviceFeatures,
	v11: c.VkPhysicalDeviceVulkan11Features,
	v12: c.VkPhysicalDeviceVulkan12Features,
	v13: c.VkPhysicalDeviceVulkan13Features,

	fn getFromDevice(dev: c.VkPhysicalDevice) DeviceFeatures {
		var self: DeviceFeatures = undefined;
		var features: c.VkPhysicalDeviceFeatures2 = .{
			.sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2,
			.pNext = self.chain(),
		};
		c.vkGetPhysicalDeviceFeatures2(dev, &features);
		self.v10 = features.features;
		return self;
	}

	fn chain(self: *DeviceFeatures) *anyopaque {
		self.v11.sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES;
		self.v11.pNext = &self.v12;
		self.v12.sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES;
		self.v12.pNext = &self.v13;
		self.v13.sType = c.VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES;
		self.v13.pNext = null;
		return &self.v11;
	}
};

const deviceFeatures: DeviceFeatures = .{
	.v10 = .{
		// needed for indirect chunk rendering
		.multiDrawIndirect = c.VK_TRUE,
		.drawIndirectFirstInstance = c.VK_TRUE,
		.vertexPipelineStoresAndAtomics = c.VK_TRUE,
		.fragmentStoresAndAtomics = c.VK_TRUE,
		// needed for colored glass
		.dualSrcBlend = c.VK_TRUE,
		// needed to prevent near-plane clipping
		.depthClamp = c.VK_TRUE,
	},
	.v11 = .{
		// Allows accessing gl_BaseInstance
		.shaderDrawParameters = c.VK_TRUE,
	},
	.v12 = .{},
	.v13 = .{
		// together they replace render passes, device support is basically at 100%
		.synchronization2 = c.VK_TRUE,
		.dynamicRendering = c.VK_TRUE,
	},
};

const optionalDeviceFeatures: DeviceFeatures = .{
	.v10 = .{
		.samplerAnisotropy = c.VK_TRUE,
	},
	.v11 = .{},
	.v12 = .{},
	.v13 = .{},
};

pub var enabledDeviceFeatures: DeviceFeatures = undefined;
pub var deviceProperties: DeviceProperties = undefined;

const QueueFamilyIndidices = struct {
	graphicsFamily: ?u32 = null,
	presentFamily: ?u32 = null,

	fn isComplete(self: QueueFamilyIndidices) bool {
		return self.graphicsFamily != null and self.presentFamily != null;
	}
};

fn findQueueFamilies(dev: c.VkPhysicalDevice) QueueFamilyIndidices {
	var result: QueueFamilyIndidices = .{};
	const queueFamilies = getPhysicalDeviceQueueFamilyProperties(main.stackAllocator, dev);
	defer main.stackAllocator.free(queueFamilies);
	for (queueFamilies, 0..) |family, i| {
		if (family.queueFlags & c.VK_QUEUE_GRAPHICS_BIT != 0 and family.queueFlags & c.VK_QUEUE_COMPUTE_BIT != 0) {
			result.graphicsFamily = @intCast(i);
		}
		var presentSupport: u32 = 0;
		checkResult(c.vkGetPhysicalDeviceSurfaceSupportKHR(dev, @intCast(i), surface, &presentSupport));
		if (presentSupport != 0) {
			result.presentFamily = @intCast(i);
		}
	}
	return result;
}

fn checkDeviceExtensionSupport(dev: c.VkPhysicalDevice) bool {
	const availableExtension = enumerateDeviceExtensionProperties(main.stackAllocator, dev, null);
	defer main.stackAllocator.free(availableExtension);
	for (deviceExtensions) |requiredName| continueOuter: {
		for (availableExtension) |available| {
			if (std.mem.eql(u8, std.mem.span(requiredName), std.mem.span(@as([*:0]const u8, @ptrCast(&available.extensionName))))) {
				break :continueOuter;
			}
		}
		std.log.warn("Rejecting device because extension {s} was not found", .{requiredName});
		return false;
	}
	return true;
}

fn getDeviceScore(dev: c.VkPhysicalDevice) f32 {
	var baseProperties: c.VkPhysicalDeviceProperties = undefined;
	c.vkGetPhysicalDeviceProperties(dev, &baseProperties);
	// We issue core dynamic rendering, synchronization2 and copy2 commands.
	if (baseProperties.apiVersion < c.VK_API_VERSION_1_3) {
		std.log.warn("Rejecting device {s}: Vulkan 1.3 required", .{@as([*:0]const u8, @ptrCast(&baseProperties.deviceName))});
		return 0;
	}
	const properties: DeviceProperties = .getFromDevice(dev);
	const features: DeviceFeatures = .getFromDevice(dev);
	std.log.debug("Device: {s}", .{@as([*:0]const u8, @ptrCast(&properties.v10.deviceName))});
	std.log.debug("Properties: {}", .{properties});
	std.log.debug("Features: {}", .{features});

	const baseScore: f32 = switch (properties.v10.deviceType) {
		c.VK_PHYSICAL_DEVICE_TYPE_CPU => 1e-9,
		c.VK_PHYSICAL_DEVICE_TYPE_DISCRETE_GPU => 1e9,
		c.VK_PHYSICAL_DEVICE_TYPE_INTEGRATED_GPU => 1,
		else => 0.1,
	};

	const availableExtension = enumerateDeviceExtensionProperties(main.stackAllocator, dev, null);
	defer main.stackAllocator.free(availableExtension);
	std.log.debug("Device extensions:", .{});
	for (availableExtension) |ext| {
		std.log.debug("\t{s}", .{@as([*:0]const u8, @ptrCast(&ext.extensionName))});
	}
	if (!findQueueFamilies(dev).isComplete() or !checkDeviceExtensionSupport(dev)) return 0;

	inline for (@typeInfo(@TypeOf(deviceFeatures)).@"struct".field_names) |ver| {
		inline for (@typeInfo(@TypeOf(@field(deviceFeatures, ver))).@"struct".field_names) |name| {
			if (comptime std.mem.eql(u8, name, "sType")) continue;
			if (comptime std.mem.eql(u8, name, "pNext")) continue;
			if (@field(@field(deviceFeatures, ver), name) == c.VK_TRUE and @field(@field(features, ver), name) == c.VK_FALSE) {
				std.log.warn("Rejecting device: {s} is not supported", .{name});
				return 0;
			}
		}
	}

	return baseScore;
}

fn pickPhysicalDevice() !void {
	const devices = enumeratePhysicalDevices(main.stackAllocator);
	defer main.stackAllocator.free(devices);
	if (devices.len == 0) {
		return error.NoDevicesFound;
	}
	var bestScore: f32 = 0;
	for (devices) |dev| {
		const score = getDeviceScore(dev);
		if (score > bestScore) {
			bestScore = score;
			physicalDevice = dev;
		}
	}

	if (bestScore == 0) {
		return error.NoCapableDeviceFound;
	}

	var properties: c.VkPhysicalDeviceProperties = undefined;
	c.vkGetPhysicalDeviceProperties(physicalDevice, &properties);
	version = @bitCast(properties.apiVersion);

	const availableExtension = enumerateDeviceExtensionProperties(main.stackAllocator, physicalDevice, null);
	defer main.stackAllocator.free(availableExtension);
	for (availableExtension) |ext| {
		inline for (@typeInfo(@TypeOf(interestingExtensions)).@"struct".field_names) |extensionName| {
			if (std.mem.eql(u8, ext.extensionName[0..extensionName.len], extensionName)) {
				@field(interestingExtensions, extensionName) = true;
			}
		}
	}

	std.log.info("Selected device {s}", .{@as([*:0]const u8, @ptrCast(&properties.deviceName))});
}

// MARK: Logical Device

fn createLogicalDevice() void {
	const indices = findQueueFamilies(physicalDevice);
	var uniqueFamilies: std.AutoHashMapUnmanaged(u32, void) = .{};
	defer uniqueFamilies.deinit(main.stackAllocator.allocator);
	_ = uniqueFamilies.getOrPut(main.stackAllocator.allocator, indices.graphicsFamily.?) catch unreachable;
	_ = uniqueFamilies.getOrPut(main.stackAllocator.allocator, indices.presentFamily.?) catch unreachable;

	var queueCreateInfos: main.ListManaged(c.VkDeviceQueueCreateInfo) = .init(main.stackAllocator);
	defer queueCreateInfos.deinit();
	var iterator = uniqueFamilies.keyIterator();
	while (iterator.next()) |queueFamily| {
		queueCreateInfos.append(.{
			.sType = c.VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO,
			.queueFamilyIndex = queueFamily.*,
			.queueCount = 1,
			.pQueuePriorities = &@as(f32, 1.0),
		});
	}

	deviceProperties = .getFromDevice(physicalDevice);
	enabledDeviceFeatures = deviceFeatures;
	const availableFeatures: DeviceFeatures = .getFromDevice(physicalDevice);
	inline for (@typeInfo(@TypeOf(optionalDeviceFeatures)).@"struct".field_names) |ver| {
		inline for (@typeInfo(@TypeOf(@field(optionalDeviceFeatures, ver))).@"struct".field_names) |name| {
			if (comptime std.mem.eql(u8, name, "sType")) continue;
			if (comptime std.mem.eql(u8, name, "pNext")) continue;
			if (@field(@field(optionalDeviceFeatures, ver), name) == c.VK_TRUE) {
				if (@field(@field(availableFeatures, ver), name) == c.VK_TRUE) {
					std.log.info("Enabling optional feature {s}", .{name});
					@field(@field(enabledDeviceFeatures, ver), name) = c.VK_TRUE;
				} else {
					std.log.info("Optional feature {s} is not supported", .{name});
				}
			}
		}
	}

	const createInfo: c.VkDeviceCreateInfo = .{
		.sType = c.VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO,
		.pNext = enabledDeviceFeatures.chain(),
		.pQueueCreateInfos = queueCreateInfos.items.ptr,
		.queueCreateInfoCount = @intCast(queueCreateInfos.items.len),
		.pEnabledFeatures = &enabledDeviceFeatures.v10,
		.ppEnabledExtensionNames = &deviceExtensions,
		.enabledExtensionCount = @intCast(deviceExtensions.len),
	};
	checkResult(c.vkCreateDevice(physicalDevice, &createInfo, null, &device));
	c.vkGetDeviceQueue(device, indices.graphicsFamily.?, 0, &graphicsQueue);
	c.vkGetDeviceQueue(device, indices.presentFamily.?, 0, &presentQueue);
}

pub const Semaphore = struct { // MARK: Semaphore
	handle: c.VkSemaphore,

	pub fn init() Semaphore {
		var result: c.VkSemaphore = undefined;
		const semaphoreInfo = c.VkSemaphoreCreateInfo{
			.sType = c.VK_STRUCTURE_TYPE_SEMAPHORE_CREATE_INFO,
		};
		checkResult(c.vkCreateSemaphore(device, &semaphoreInfo, null, &result));
		main.utils.leak.registerAllocation(.{.allocator = .vulkanSemaphore, .pointer = result}, .{});
		return .{.handle = result};
	}
	fn privateDeinit(self: Semaphore) void {
		main.utils.leak.freeAllocation(.{.allocator = .vulkanSemaphore, .pointer = self.handle});
		c.vkDestroySemaphore(device, self.handle, null);
	}
	pub fn deferredDeinit(self: Semaphore) void {
		gpu_garbage_collection.deferredFree(.{.semaphore = self});
	}
};

pub const Fence = struct { // MARK: Fence
	handle: c.VkFence,

	pub fn init(createSignaled: bool) Fence {
		var result: c.VkFence = undefined;
		const fenceInfo = c.VkFenceCreateInfo{
			.sType = c.VK_STRUCTURE_TYPE_FENCE_CREATE_INFO,
			.flags = if (createSignaled) c.VK_FENCE_CREATE_SIGNALED_BIT else 0,
		};
		checkResult(c.vkCreateFence(device, &fenceInfo, null, &result));
		main.utils.leak.registerAllocation(.{.allocator = .vulkanFence, .pointer = result}, .{});
		return .{.handle = result};
	}
	fn privateDeinit(self: Fence) void {
		main.utils.leak.freeAllocation(.{.allocator = .vulkanFence, .pointer = self.handle});
		c.vkDestroyFence(device, self.handle, null);
	}
	pub fn deferredDeinit(self: Fence) void {
		gpu_garbage_collection.deferredFree(.{.fence = self});
	}

	pub fn waitAndReset(self: Fence) void {
		checkResult(c.vkWaitForFences(device, 1, &self.handle, c.VK_TRUE, c.UINT64_MAX));
		checkResult(c.vkResetFences(device, 1, &self.handle));
	}
};

pub const upload = struct { // MARK: upload
	var commands: main.graphics.CommandBuffer = undefined;
	// Uploads can start before the next image is acquired. Keep one spare pool
	// so beginRender has waited for the previous user's frame fence before reuse.
	const frameCount = frames.len + 1;
	var pools: [frameCount]CommandArena = undefined;
	var staging: [frameCount]Buffer.StagingArena = @splat(.{});
	var activePool: usize = 0;

	fn init() void {
		for (&pools) |*pool| pool.* = .init();
		beginRecording();
	}

	fn deinit() void {
		for (&pools) |*pool| pool.deinit();
		for (&staging) |*arena| arena.deinit();
	}

	fn beginRecording() void {
		commands = pools[activePool].createBuffer();
		commands.beginRecording(c.VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT);
	}

	pub fn commandBuffer() main.graphics.CommandBuffer {
		Buffer.flushUploads();
		return commands;
	}

	fn changeFrame() void {
		activePool = (activePool + 1)%frameCount;
		pools[activePool].reset();
		staging[activePool].reset();
		beginRecording();
	}
};

pub const Frame = struct { // MARK: Frame
	fence: Fence = undefined,
	swapChainImage: c.VkImage = undefined,
	swapChainImageView: c.VkImageView = undefined,

	commandArena: CommandArena = undefined,
	guiCommands: main.graphics.CommandBuffer = undefined,
	renderCommands: main.graphics.CommandBuffer = undefined,
	extent: c.VkExtent2D,

	minDepth: f32 = 0,
	maxDepth: f32 = 1,

	pub fn init() Frame {
		return .{
			.fence = .init(true),
			.swapChainImage = undefined,
			.swapChainImageView = undefined,
			.commandArena = .init(),
			.guiCommands = undefined,
			.renderCommands = undefined,
			.extent = undefined,
		};
	}

	pub fn deinit(self: Frame) void {
		self.fence.privateDeinit();
		self.commandArena.deinit();
	}

	pub fn beginRender(self: *Frame) void {
		self.commandArena.reset();
		self.guiCommands = self.commandArena.createBuffer();
		self.renderCommands = self.commandArena.createBuffer();

		self.guiCommands.beginRecording(0);
		main.gui.windowlist.gpu_performance_measuring.startQuery(.screenbuffer_clear, self.guiCommands);
		self.guiCommands.pipelineBarrier(.{.imageMemoryBarriers = &.{
			.{
				.sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
				.srcStageMask = c.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
				.srcAccessMask = 0,
				.dstStageMask = c.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
				.dstAccessMask = c.VK_ACCESS_COLOR_ATTACHMENT_READ_BIT | c.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
				.oldLayout = c.VK_IMAGE_LAYOUT_UNDEFINED,
				.newLayout = c.VK_IMAGE_LAYOUT_ATTACHMENT_OPTIMAL,
				.image = self.swapChainImage,
				.subresourceRange = .{.aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .levelCount = 1, .layerCount = 1},
			},
		}});
		self.guiCommands.beginRendering(.{
			.textures = &.{
				.{
					.imageView = self.swapChainImageView,
					.layout = c.VK_IMAGE_LAYOUT_ATTACHMENT_OPTIMAL,
					.loadOp = .dontCare,
					.storeOp = .store,
				},
			},
			.renderArea = .{.extent = self.extent},
		});
		main.gui.windowlist.gpu_performance_measuring.stopQuery(self.guiCommands);
		self.renderCommands.beginRecording(0);
	}

	const EndRenderOptions = struct {
		imageAvailable: ?Semaphore = null,
		renderFinished: ?Semaphore = null,
		transitionToPresent: bool = false,
		guiRenderingEnded: bool = false,
	};
	pub fn endRender(self: Frame, options: EndRenderOptions) void {
		Buffer.flushUploads();
		upload.commands.endRecording();
		self.renderCommands.endRecording();
		if (!options.guiRenderingEnded) self.guiCommands.endRendering();
		if (options.transitionToPresent) {
			self.guiCommands.pipelineBarrier(.{.imageMemoryBarriers = &.{
				.{
					.sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
					.srcStageMask = c.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
					.srcAccessMask = c.VK_ACCESS_COLOR_ATTACHMENT_WRITE_BIT,
					.dstStageMask = c.VK_PIPELINE_STAGE_2_COLOR_ATTACHMENT_OUTPUT_BIT,
					.dstAccessMask = 0,
					.oldLayout = c.VK_IMAGE_LAYOUT_ATTACHMENT_OPTIMAL,
					.newLayout = c.VK_IMAGE_LAYOUT_PRESENT_SRC_KHR,
					.image = self.swapChainImage,
					.subresourceRange = .{.aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .levelCount = 1, .layerCount = 1},
				},
			}});
		}
		self.guiCommands.endRecording();
		// Only the GUI touches the acquired image. Keep its semaphore wait
		// separate so uploads and offscreen rendering can start immediately.
		const commands = [_]c.VkCommandBuffer{upload.commands.handle, self.renderCommands.handle};
		const waitStage: c.VkPipelineStageFlags = c.VK_PIPELINE_STAGE_COLOR_ATTACHMENT_OUTPUT_BIT;
		const submits = [_]c.VkSubmitInfo{
			.{
				.sType = c.VK_STRUCTURE_TYPE_SUBMIT_INFO,
				.commandBufferCount = commands.len,
				.pCommandBuffers = &commands,
			},
			.{
				.sType = c.VK_STRUCTURE_TYPE_SUBMIT_INFO,
				.waitSemaphoreCount = @intFromBool(options.imageAvailable != null),
				.pWaitSemaphores = if (options.imageAvailable) |*semaphore| &semaphore.handle else null,
				.pWaitDstStageMask = &waitStage,
				.commandBufferCount = 1,
				.pCommandBuffers = &self.guiCommands.handle,
				.signalSemaphoreCount = @intFromBool(options.renderFinished != null),
				.pSignalSemaphores = if (options.renderFinished) |*semaphore| &semaphore.handle else null,
			},
		};
		checkResult(c.vkQueueSubmit(graphicsQueue, submits.len, &submits, self.fence.handle));

		// Panorama faces are submitted between screen frames and share the pool.
		if (options.transitionToPresent) upload.changeFrame() else upload.beginRecording();
	}
};

var frames: [2]Frame = undefined;

pub const SwapChain = struct { // MARK: SwapChain
	handle: c.VkSwapchainKHR,
	images: []c.VkImage,
	imageViews: []c.VkImageView,
	renderFinished: []Semaphore,
	imageAvailable: [frames.len]Semaphore,
	config: Configuration,
	currentImageIndex: u32,
	suboptimal: bool,

	pub var imageFormat: c.VkFormat = undefined;
	var instance: ?*SwapChain = null;
	var vsync: bool = undefined;
	var state: enum { ready, check, outdated } = .outdated;

	const Configuration = struct {
		extent: c.VkExtent2D,
		transform: c.VkSurfaceTransformFlagBitsKHR,
		compositeAlpha: c.VkCompositeAlphaFlagBitsKHR,
		presentMode: c.VkPresentModeKHR,
		imageCount: u32,
	};

	const SupportDetails = struct {
		capabilities: c.VkSurfaceCapabilitiesKHR,
		formats: []const c.VkSurfaceFormatKHR,
		presentModes: []const c.VkPresentModeKHR,

		fn init(allocator: NeverFailingAllocator, physical: c.VkPhysicalDevice) SupportDetails {
			var result: SupportDetails = undefined;
			checkResult(c.vkGetPhysicalDeviceSurfaceCapabilitiesKHR(physical, surface, &result.capabilities));
			result.formats = getPhysicalDeviceSurfaceFormatsKHR(allocator, physical);
			result.presentModes = getPhysicalDeviceSurfacePresentModesKHR(allocator, physical);
			return result;
		}

		fn deinit(self: SupportDetails, allocator: NeverFailingAllocator) void {
			allocator.free(self.formats);
			allocator.free(self.presentModes);
		}

		fn chooseFormat(self: SupportDetails) c.VkFormat {
			for ([_]c.VkFormat{c.VK_FORMAT_B8G8R8A8_UNORM, c.VK_FORMAT_R8G8B8A8_UNORM}) |preferred| {
				for (self.formats) |format| {
					if (format.colorSpace != c.VK_COLOR_SPACE_SRGB_NONLINEAR_KHR) continue;
					if (format.format == preferred or format.format == c.VK_FORMAT_UNDEFINED) return preferred;
				}
			}
			@panic("Couldn't find a compatible UNORM swapchain format");
		}

		fn chooseSwapPresentMode(self: SupportDetails, sync: bool) c.VkPresentModeKHR {
			if (!sync) {
				for ([_]c.VkPresentModeKHR{c.VK_PRESENT_MODE_MAILBOX_KHR, c.VK_PRESENT_MODE_IMMEDIATE_KHR}) |mode| {
					if (std.mem.indexOfScalar(c.VkPresentModeKHR, self.presentModes, mode) != null) return mode;
				}
			}
			return c.VK_PRESENT_MODE_FIFO_KHR;
		}

		fn chooseImageCount(self: SupportDetails) u32 {
			// Keep one image available for presentation while both frame slots are in use.
			const count = @max(self.capabilities.minImageCount, frames.len + 1);
			const limit = self.capabilities.maxImageCount;
			return if (limit == 0) count else @min(count, limit);
		}

		fn chooseCompositeAlpha(self: SupportDetails) c.VkCompositeAlphaFlagBitsKHR {
			const supported = self.capabilities.supportedCompositeAlpha;
			if (supported & c.VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR != 0) return c.VK_COMPOSITE_ALPHA_OPAQUE_BIT_KHR;
			if (supported & c.VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR != 0) return c.VK_COMPOSITE_ALPHA_INHERIT_BIT_KHR;
			if (supported & c.VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR != 0) return c.VK_COMPOSITE_ALPHA_PRE_MULTIPLIED_BIT_KHR;
			return c.VK_COMPOSITE_ALPHA_POST_MULTIPLIED_BIT_KHR;
		}

		fn chooseSwapExtent(self: SupportDetails) c.VkExtent2D {
			if (self.capabilities.currentExtent.width != std.math.maxInt(u32)) {
				return self.capabilities.currentExtent;
			}
			var width: i32 = undefined;
			var height: i32 = undefined;
			c.glfwGetFramebufferSize(main.window.window, &width, &height);
			if (width <= 0 or height <= 0) return .{};
			return .{
				.width = @min(self.capabilities.maxImageExtent.width, @max(self.capabilities.minImageExtent.width, @max(0, width))),
				.height = @min(self.capabilities.maxImageExtent.height, @max(self.capabilities.minImageExtent.height, @max(0, height))),
			};
		}
	};

	fn createImageView(image: c.VkImage) c.VkImageView {
		const createInfo: c.VkImageViewCreateInfo = .{
			.sType = c.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
			.image = image,
			.viewType = c.VK_IMAGE_VIEW_TYPE_2D,
			.format = imageFormat,
			.components = .{
				.a = c.VK_COMPONENT_SWIZZLE_IDENTITY,
				.r = c.VK_COMPONENT_SWIZZLE_IDENTITY,
				.g = c.VK_COMPONENT_SWIZZLE_IDENTITY,
				.b = c.VK_COMPONENT_SWIZZLE_IDENTITY,
			},
			.subresourceRange = .{
				.aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT,
				.baseMipLevel = 0,
				.levelCount = 1,
				.baseArrayLayer = 0,
				.layerCount = 1,
			},
		};
		var result: c.VkImageView = undefined;
		checkResult(c.vkCreateImageView(device, &createInfo, null, &result));
		return result;
	}

	fn globalInit() void {
		vsync = main.settings.vsync;
		for (&frames) |*frame| {
			frame.* = .init();
		}

		// Pipelines need the format even when startup is minimized.
		const support = SupportDetails.init(main.stackAllocator, physicalDevice);
		defer support.deinit(main.stackAllocator);
		imageFormat = support.chooseFormat();
		state = .outdated;
		recreate(support);
	}

	fn globalDeinit() void {
		if (SwapChain.instance) |chain| chain.privateDeinit();
		SwapChain.instance = null;
		for (&frames) |frame| {
			frame.deinit();
		}
	}

	fn init(oldInstance: ?*SwapChain, config: Configuration) ?*SwapChain {
		var self: *SwapChain = main.globalAllocator.create(SwapChain);
		self.config = config;
		self.suboptimal = false;

		var createInfo: c.VkSwapchainCreateInfoKHR = .{
			.sType = c.VK_STRUCTURE_TYPE_SWAPCHAIN_CREATE_INFO_KHR,
			.surface = surface,
			.minImageCount = config.imageCount,
			.imageFormat = imageFormat,
			.imageColorSpace = c.VK_COLOR_SPACE_SRGB_NONLINEAR_KHR,
			.imageExtent = config.extent,
			.imageArrayLayers = 1,
			.imageUsage = c.VK_IMAGE_USAGE_COLOR_ATTACHMENT_BIT,
			.preTransform = config.transform,
			.compositeAlpha = config.compositeAlpha,
			.presentMode = config.presentMode,
			.clipped = c.VK_TRUE,
			.oldSwapchain = if (oldInstance) |swapChain| swapChain.handle else null,
		};
		const queueFamilies = findQueueFamilies(physicalDevice);
		const queueFamilyIndices = [_]u32{queueFamilies.graphicsFamily.?, queueFamilies.presentFamily.?};
		if (queueFamilyIndices[0] != queueFamilyIndices[1]) {
			createInfo.imageSharingMode = c.VK_SHARING_MODE_CONCURRENT;
			createInfo.queueFamilyIndexCount = @intCast(queueFamilyIndices.len);
			createInfo.pQueueFamilyIndices = &queueFamilyIndices;
		} else {
			createInfo.imageSharingMode = c.VK_SHARING_MODE_EXCLUSIVE;
		}

		const result = c.vkCreateSwapchainKHR(device, &createInfo, null, &self.handle);
		if (result == c.VK_ERROR_OUT_OF_DATE_KHR) {
			main.globalAllocator.destroy(self);
			return null;
		}
		checkResult(result);
		var newImageCount: u32 = undefined;
		checkResult(c.vkGetSwapchainImagesKHR(device, self.handle, &newImageCount, null));
		self.images = main.globalAllocator.alloc(c.VkImage, newImageCount);
		checkResult(c.vkGetSwapchainImagesKHR(device, self.handle, &newImageCount, self.images.ptr));
		const mode = switch (config.presentMode) {
			c.VK_PRESENT_MODE_MAILBOX_KHR => "Mailbox",
			c.VK_PRESENT_MODE_IMMEDIATE_KHR => "Immediate",
			else => "FIFO",
		};
		std.log.info("Creating swapchain of size {}×{} with {} images ({s})", .{config.extent.width, config.extent.height, newImageCount, mode});

		self.imageViews = main.globalAllocator.alloc(c.VkImageView, newImageCount);
		for (0..self.images.len) |i| {
			self.imageViews[i] = createImageView(self.images[i]);
		}
		self.renderFinished = main.globalAllocator.alloc(Semaphore, newImageCount);
		for (0..self.renderFinished.len) |i| {
			self.renderFinished[i] = .init();
		}
		for (0..self.imageAvailable.len) |i| {
			self.imageAvailable[i] = .init();
		}
		return self;
	}

	fn privateDeinit(self: *SwapChain) void {
		for (self.imageAvailable) |semaphore| {
			semaphore.privateDeinit();
		}
		for (0..self.renderFinished.len) |i| {
			self.renderFinished[i].privateDeinit();
		}
		main.globalAllocator.free(self.renderFinished);
		for (self.imageViews) |imageView| {
			c.vkDestroyImageView(device, imageView, null);
		}
		main.globalAllocator.free(self.imageViews);
		main.globalAllocator.free(self.images);
		c.vkDestroySwapchainKHR(device, self.handle, null);
		main.globalAllocator.destroy(self);
	}

	fn recreate(support: SupportDetails) void {
		const config: Configuration = .{
			.extent = support.chooseSwapExtent(),
			.transform = support.capabilities.currentTransform,
			.compositeAlpha = support.chooseCompositeAlpha(),
			.presentMode = support.chooseSwapPresentMode(vsync),
			.imageCount = support.chooseImageCount(),
		};
		if (config.extent.width == 0 or config.extent.height == 0) return;
		const old = SwapChain.instance;
		if (old) |chain| {
			// OUT_OF_DATE requires a new swapchain even if its parameters match.
			if (state == .check and std.meta.eql(chain.config, config)) {
				state = .ready;
				return;
			}
			waitForDeviceToFinish();
		}
		SwapChain.instance = .init(old, config);
		state = if (SwapChain.instance == null) .outdated else .ready;
		// Passing oldSwapchain retires it even if creation fails.
		if (old) |chain| chain.privateDeinit();
	}

	pub fn requestResize() void {
		if (state == .ready) state = .check;
	}

	fn handleSuboptimal(self: *SwapChain) void {
		// Some drivers keep returning SUBOPTIMAL even at the preferred extent.
		if (!self.suboptimal) requestResize();
		self.suboptimal = true;
	}

	fn beginRender() ?*Frame {
		if (state != .ready) {
			const support = SupportDetails.init(main.stackAllocator, physicalDevice);
			defer support.deinit(main.stackAllocator);
			recreate(support);
			if (state != .ready) return null;
		}
		const chain = SwapChain.instance orelse return null;
		const frame = &frames[frameIndex];
		// Wait before reusing the acquire semaphore. Reset only when we are
		// committed to submitting work that will signal the fence again.
		checkResult(c.vkWaitForFences(device, 1, &frame.fence.handle, c.VK_TRUE, c.UINT64_MAX));
		const result = c.vkAcquireNextImageKHR(device, chain.handle, 100*std.time.ns_per_ms, chain.imageAvailable[frameIndex].handle, null, &chain.currentImageIndex);
		switch (result) {
			c.VK_ERROR_OUT_OF_DATE_KHR => {
				state = .outdated;
				return null;
			},
			c.VK_TIMEOUT, c.VK_NOT_READY => return null,
			// SUBOPTIMAL still acquired an image and signaled its semaphore.
			c.VK_SUBOPTIMAL_KHR => chain.handleSuboptimal(),
			else => checkResult(result),
		}
		checkResult(c.vkResetFences(device, 1, &frame.fence.handle));
		frame.swapChainImage = chain.images[chain.currentImageIndex];
		frame.swapChainImageView = chain.imageViews[chain.currentImageIndex];
		frame.extent = chain.config.extent;
		frame.beginRender();
		return frame;
	}

	fn endRender() void {
		const chain = SwapChain.instance.?;
		frames[frameIndex].endRender(.{
			.imageAvailable = chain.imageAvailable[frameIndex],
			.renderFinished = chain.renderFinished[chain.currentImageIndex],
			.transitionToPresent = true,
		});

		const presentInfo: c.VkPresentInfoKHR = .{
			.sType = c.VK_STRUCTURE_TYPE_PRESENT_INFO_KHR,
			.waitSemaphoreCount = 1,
			.pWaitSemaphores = &chain.renderFinished[chain.currentImageIndex].handle,
			.swapchainCount = 1,
			.pSwapchains = &chain.handle,
			.pImageIndices = &chain.currentImageIndex,
		};
		const result = c.vkQueuePresentKHR(presentQueue, &presentInfo);
		frameIndex = (frameIndex + 1)%frames.len;
		switch (result) {
			c.VK_ERROR_OUT_OF_DATE_KHR => state = .outdated,
			c.VK_SUBOPTIMAL_KHR => chain.handleSuboptimal(),
			else => checkResult(result),
		}
	}

	pub fn setVsync(value: bool) void {
		if (vsync != value) {
			vsync = value;
			requestResize();
		}
	}

	test "VSync off prefers mailbox, then immediate, then FIFO" {
		const modes = [_]c.VkPresentModeKHR{c.VK_PRESENT_MODE_FIFO_KHR, c.VK_PRESENT_MODE_IMMEDIATE_KHR, c.VK_PRESENT_MODE_MAILBOX_KHR};
		var support: SupportDetails = .{.formats = &.{}, .capabilities = .{}, .presentModes = &modes};
		try std.testing.expect(support.chooseSwapPresentMode(true) == c.VK_PRESENT_MODE_FIFO_KHR);
		try std.testing.expect(support.chooseSwapPresentMode(false) == c.VK_PRESENT_MODE_MAILBOX_KHR);
		support.presentModes = modes[0..2];
		try std.testing.expect(support.chooseSwapPresentMode(false) == c.VK_PRESENT_MODE_IMMEDIATE_KHR);
		support.presentModes = modes[0..1];
		try std.testing.expect(support.chooseSwapPresentMode(false) == c.VK_PRESENT_MODE_FIFO_KHR);
	}

	test "swapchain image count respects surface limits including an unbounded maximum" {
		var support: SupportDetails = .{.formats = &.{}, .presentModes = &.{}, .capabilities = .{.minImageCount = 2, .maxImageCount = 16}};
		try std.testing.expectEqual(@as(u32, 3), support.chooseImageCount());
		support.capabilities.maxImageCount = 2;
		try std.testing.expectEqual(@as(u32, 2), support.chooseImageCount());
		support.capabilities.maxImageCount = 0;
		support.capabilities.minImageCount = 4;
		try std.testing.expectEqual(@as(u32, 4), support.chooseImageCount());
	}
};

pub const CommandArena = struct { // MARK: CommandArena
	handle: c.VkCommandPool,
	buffers: main.List(c.VkCommandBuffer) = .empty,
	currentBuffer: usize = 0,

	fn init() CommandArena {
		const queueFamilies = findQueueFamilies(physicalDevice);
		const poolInfo = c.VkCommandPoolCreateInfo{
			.sType = c.VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO,
			.flags = 0,
			.queueFamilyIndex = queueFamilies.graphicsFamily.?,
		};
		var result: CommandArena = .{.handle = undefined};
		checkResult(c.vkCreateCommandPool(device, &poolInfo, null, &result.handle));
		return result;
	}

	fn deinit(self: CommandArena) void {
		if (self.buffers.items.len != 0) {
			c.vkFreeCommandBuffers(device, self.handle, @intCast(self.buffers.items.len), @ptrCast(self.buffers.items.ptr));
		}
		self.buffers.deinit(main.globalAllocator);
		c.vkDestroyCommandPool(device, self.handle, null);
	}

	fn createBuffer(self: *CommandArena) main.graphics.CommandBuffer {
		defer self.currentBuffer += 1;

		if (self.currentBuffer < self.buffers.items.len) {
			return .{.handle = self.buffers.items[self.currentBuffer]};
		}

		var result: c.VkCommandBuffer = undefined;
		const allocInfo = c.VkCommandBufferAllocateInfo{
			.sType = c.VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO,
			.commandPool = self.handle,
			.level = c.VK_COMMAND_BUFFER_LEVEL_PRIMARY,
			.commandBufferCount = 1,
		};
		checkResult(c.vkAllocateCommandBuffers(device, &allocInfo, &result));

		self.buffers.append(main.globalAllocator, result);
		return .{.handle = result};
	}

	fn reset(self: *CommandArena) void {
		checkResult(c.vkResetCommandPool(device, self.handle, 0));
		self.currentBuffer = 0;
	}
};

pub const QueryPool = struct { // Mark: QueryPool
	handle: c.VkQueryPool,
	queryCount: u32,

	const Type = enum(c.VkQueryType) {
		occlusion = c.VK_QUERY_TYPE_OCCLUSION,
		pipelineStatistics = c.VK_QUERY_TYPE_PIPELINE_STATISTICS,
		timestamp = c.VK_QUERY_TYPE_TIMESTAMP,
	};

	pub fn init(count: u32, typ: Type) QueryPool {
		var result: QueryPool = .{
			.handle = undefined,
			.queryCount = count,
		};
		const createInfo: c.VkQueryPoolCreateInfo = .{
			.sType = c.VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO,
			.queryType = @backingInt(typ),
			.queryCount = count,
		};
		checkResult(c.vkCreateQueryPool(device, &createInfo, null, &result.handle));
		return result;
	}

	pub fn deinit(self: QueryPool) void {
		c.vkDestroyQueryPool(device, self.handle, null);
	}

	pub fn reset(self: QueryPool) void {
		c.vkCmdResetQueryPool(upload.commandBuffer().handle, self.handle, 0, self.queryCount);
	}

	pub fn getResults(self: QueryPool, out: []u32, firstQuery: u32) void {
		checkResult(c.vkGetQueryPoolResults(device, self.handle, firstQuery, @intCast(out.len), out.len*@sizeOf(u32), out.ptr, @sizeOf(u32), c.VK_QUERY_RESULT_WAIT_BIT));
	}

	pub fn writeTimestamp(self: QueryPool, commandBuffer: main.graphics.CommandBuffer, index: u32) void {
		c.vkCmdWriteTimestamp2(commandBuffer.handle, c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT, self.handle, index);
	}
};

pub const Buffer = struct { // MARK: Buffer
	handle: c.VkBuffer,
	allocation: c.VmaAllocation,

	const BufferOptions = struct {
		usage: c.VkBufferUsageFlags,
		hostAccessible: bool = false,
		alignment: usize = 0,
	};
	pub fn init(size: usize, options: BufferOptions) Buffer {
		std.debug.assert(size != 0); // Vulkan cannot handle empty buffers
		var self: Buffer = undefined;
		const bufferInfo: c.VkBufferCreateInfo = .{
			.sType = c.VK_STRUCTURE_TYPE_BUFFER_CREATE_INFO,
			.size = size,
			.usage = options.usage,
		};
		const allocCreateInfo: c.VmaAllocationCreateInfo = .{
			.usage = c.VMA_MEMORY_USAGE_AUTO,
			.flags = if (options.hostAccessible) c.VMA_ALLOCATION_CREATE_HOST_ACCESS_SEQUENTIAL_WRITE_BIT else 0,
			.minAlignment = options.alignment,
		};
		checkResult(c.vmaCreateBuffer(gpu_allocator.handle, &bufferInfo, &allocCreateInfo, &self.handle, &self.allocation, null));
		main.utils.leak.registerAllocation(.{.allocator = .vulkanBuffer, .pointer = self.handle}, .{});
		return self;
	}

	fn privateDeinit(self: Buffer) void {
		main.utils.leak.freeAllocation(.{.allocator = .vulkanBuffer, .pointer = self.handle});
		c.vmaDestroyBuffer(gpu_allocator.handle, self.handle, self.allocation);
	}

	pub fn deferredDeinit(self: Buffer) void {
		gpu_garbage_collection.deferredFree(.{.buf = self});
	}

	pub fn uploadData(self: Buffer, offset: usize, data: []const u8) void {
		if (data.len == 0) return;
		const staging = createStagingBuffer(data.len, .{});
		@memcpy(staging.mapping, data);
		self.uploadStaged(staging, offset);
	}

	pub const Staging = struct {
		buffer: Buffer,
		mapping: []u8,
		offset: usize = 0,

		fn flush(self: Staging) void {
			checkResult(c.vmaFlushAllocation(gpu_allocator.handle, self.buffer.allocation, self.offset, self.mapping.len));
		}

		fn deinit(self: Staging) void {
			c.vmaUnmapMemory(gpu_allocator.handle, self.buffer.allocation);
			self.buffer.privateDeinit();
		}
	};

	/// Each upload pool owns its mapped pages until the corresponding frame completes.
	const StagingArena = struct {
		const pageSize = 1024*1024;
		pages: main.List(Staging) = .empty,
		used: usize = 0,

		fn deinit(self: *StagingArena) void {
			for (self.pages.items) |page| page.deinit();
			self.pages.deinit(main.globalAllocator);
		}

		fn reset(self: *StagingArena) void {
			// Retain one normal page, not the peak allocation from loading a world.
			while (self.pages.items.len > 1) self.pages.pop().deinit();
			if (self.pages.items.len == 1 and self.pages.items[0].mapping.len > pageSize) self.pages.pop().deinit();
			self.used = 0;
		}

		fn tryAlloc(self: *StagingArena, page: Staging, len: usize, alignment: usize, hostAlignment: usize) ?Staging {
			const offset = std.mem.alignForward(usize, self.used, alignment);
			if (offset > page.mapping.len or len > page.mapping.len - offset) return null;
			if (@intFromPtr(page.mapping.ptr)%hostAlignment != 0) return null;
			self.used = offset + len;
			return .{.buffer = page.buffer, .mapping = page.mapping[offset..self.used], .offset = offset};
		}

		fn alloc(self: *StagingArena, len: usize, hostAlignment: usize) Staging {
			// Noncoherent atoms constrain buffer offsets, not host addresses.
			const atomSize: usize = @intCast(deviceProperties.v10.limits.nonCoherentAtomSize);
			const alignment = @max(16, hostAlignment, atomSize);
			if (self.pages.items.len != 0) {
				const page = self.pages.items[self.pages.items.len - 1];
				if (self.tryAlloc(page, len, alignment, hostAlignment)) |slice| return slice;
			}

			const capacity = @max(pageSize, len);
			const buffer: Buffer = .init(capacity, .{.usage = c.VK_BUFFER_USAGE_TRANSFER_SRC_BIT, .hostAccessible = true, .alignment = alignment});
			var gpuMemory: ?*anyopaque = undefined;
			checkResult(c.vmaMapMemory(gpu_allocator.handle, buffer.allocation, &gpuMemory));
			const mapping = @as([*]u8, @ptrCast(gpuMemory.?))[0..capacity];
			self.pages.append(main.globalAllocator, .{.buffer = buffer, .mapping = mapping});
			self.used = len;
			return .{.buffer = buffer, .mapping = mapping[0..len]};
		}
	};

	pub fn createStagingBuffer(len: usize, options: struct { alignment: usize = 0 }) Staging {
		return upload.staging[upload.activePool].alloc(len, @max(1, options.alignment));
	}

	const Upload = struct {
		source: Staging,
		dest: Buffer,
		offset: usize,

		fn overlaps(self: Upload, other: Upload) bool {
			return self.dest.handle == other.dest.handle and self.offset < other.offset + other.source.mapping.len and other.offset < self.offset + self.source.mapping.len;
		}
	};
	var pending: [64]Upload = undefined;
	var pendingCount: usize = 0;

	test "staging slices respect alignment and overlapping destinations split batches" {
		var bytes: [132]u8 align(64) = undefined;
		const buffer = std.mem.zeroes(Buffer);
		const page: Staging = .{.buffer = buffer, .mapping = bytes[4..]};
		var arena: StagingArena = .{};
		const first = arena.tryAlloc(page, 3, 64, 4).?;
		try std.testing.expect(arena.tryAlloc(page, 65, 64, 4) == null);
		const second = arena.tryAlloc(page, 64, 64, 4).?;
		try std.testing.expect(first.offset == 0 and second.offset == 64);
		try std.testing.expect(arena.tryAlloc(page, 1, 64, 4) == null);

		const a: Upload = .{.source = first, .dest = buffer, .offset = 0};
		const b: Upload = .{.source = second, .dest = buffer, .offset = 3};
		try std.testing.expect(!a.overlaps(b) and !b.overlaps(a));
		try std.testing.expect(a.overlaps(.{.source = second, .dest = buffer, .offset = 2}));
	}

	pub fn uploadStaged(self: Buffer, staging: Staging, offset: usize) void {
		staging.flush();
		const copy: Upload = .{.source = staging, .dest = self, .offset = offset};
		// A second write to the same range needs an intervening dependency.
		for (pending[0..pendingCount]) |previous| {
			if (previous.overlaps(copy)) {
				flushUploads();
				break;
			}
		}
		pending[pendingCount] = copy;
		pendingCount += 1;
		if (pendingCount == pending.len) flushUploads();
	}

	/// Batch consecutive independent copies before recording other upload commands.
	fn flushUploads() void {
		if (pendingCount == 0) return;
		var barriers: [pending.len]c.VkBufferMemoryBarrier2 = undefined;
		const batch = barriers[0..pendingCount];
		for (batch, pending[0..pendingCount]) |*barrier, copy| {
			barrier.* = .{
				.sType = c.VK_STRUCTURE_TYPE_BUFFER_MEMORY_BARRIER_2,
				.srcStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
				.srcAccessMask = c.VK_ACCESS_2_MEMORY_WRITE_BIT,
				.dstStageMask = c.VK_PIPELINE_STAGE_2_COPY_BIT,
				.dstAccessMask = c.VK_ACCESS_2_TRANSFER_WRITE_BIT,
				.buffer = copy.dest.handle,
				.offset = copy.offset,
				.size = copy.source.mapping.len,
			};
		}
		upload.commands.pipelineBarrier(.{.bufferMemoryBarriers = batch});
		for (batch, pending[0..pendingCount]) |*barrier, copy| {
			upload.commands.copyBuffer(copy.dest, copy.offset, copy.source.buffer, copy.source.offset, copy.source.mapping.len);
			barrier.srcStageMask = c.VK_PIPELINE_STAGE_2_COPY_BIT;
			barrier.srcAccessMask = c.VK_ACCESS_2_TRANSFER_WRITE_BIT;
			barrier.dstStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT;
			barrier.dstAccessMask = c.VK_ACCESS_2_MEMORY_READ_BIT | c.VK_ACCESS_2_MEMORY_WRITE_BIT;
		}
		upload.commands.pipelineBarrier(.{.bufferMemoryBarriers = batch});
		pendingCount = 0;
	}
};

pub const Image = struct { // MARK: Image
	handle: c.VkImage = undefined,
	allocation: c.VmaAllocation = undefined,
	mipLevels: u32,
	size: main.vec.Vec3i,
	view: c.VkImageView = undefined,
	sampler: c.VkSampler = undefined,
	format: c.VkFormat,

	pub const ImageOptions = struct {
		usage: c.VkImageUsageFlags,
		hostAccessible: bool = false,
		flags: c.VkImageCreateFlags = 0,
		imageViewType: c.VkImageViewType = c.VK_IMAGE_VIEW_TYPE_2D,
		format: c.VkFormat = c.VK_FORMAT_R8G8B8A8_UNORM,
		mipLevels: u32 = 1,
		arrayLayers: u32 = 1,
		samples: c.VkSampleCountFlags = c.VK_SAMPLE_COUNT_1_BIT,

		magFilter: Filter = .nearest,
		minFilter: Filter = .nearest,
		mipmapFilter: Filter = .nearest,
		addressMode: AddressMode = .repeat,
		mipLodBias: f32 = 0,
		maxAnisotropy: ?f32 = null,
		aspect: Aspect = .{.color = true},

		pub const Aspect = packed struct(u32) {
			color: bool = false,
			depth: bool = false,
			stencil: bool = false,
			metadata: bool = false,
			plane0: bool = false,
			plane1: bool = false,
			plane2: bool = false,
			_: u25 = 0,
		};

		pub const Filter = enum(c.VkFilter) {
			nearest = c.VK_FILTER_NEAREST,
			linear = c.VK_FILTER_LINEAR,
		};

		pub const AddressMode = enum(c.VkSamplerAddressMode) {
			repeat = c.VK_SAMPLER_ADDRESS_MODE_REPEAT,
			mirroredRepeat = c.VK_SAMPLER_ADDRESS_MODE_MIRRORED_REPEAT,
			clampToEdge = c.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_EDGE,
			clampToBorder = c.VK_SAMPLER_ADDRESS_MODE_CLAMP_TO_BORDER,
			mirrorClampToEdge = c.VK_SAMPLER_ADDRESS_MODE_MIRROR_CLAMP_TO_EDGE,
		};
	};
	pub fn init(size: main.vec.Vec3i, options: ImageOptions) Image {
		var self: Image = .{
			.mipLevels = options.mipLevels,
			.size = size,
			.format = options.format,
		};
		const imageInfo: c.VkImageCreateInfo = .{
			.sType = c.VK_STRUCTURE_TYPE_IMAGE_CREATE_INFO,
			.flags = options.flags | switch (options.imageViewType) {
				c.VK_IMAGE_VIEW_TYPE_CUBE, c.VK_IMAGE_VIEW_TYPE_CUBE_ARRAY => @as(u32, c.VK_IMAGE_CREATE_CUBE_COMPATIBLE_BIT),
				else => 0,
			},
			.imageType = switch (options.imageViewType) {
				c.VK_IMAGE_VIEW_TYPE_1D => c.VK_IMAGE_TYPE_1D,
				c.VK_IMAGE_VIEW_TYPE_2D => c.VK_IMAGE_TYPE_2D,
				c.VK_IMAGE_VIEW_TYPE_3D => c.VK_IMAGE_TYPE_3D,
				c.VK_IMAGE_VIEW_TYPE_CUBE => c.VK_IMAGE_TYPE_2D,
				c.VK_IMAGE_VIEW_TYPE_1D_ARRAY => c.VK_IMAGE_TYPE_1D,
				c.VK_IMAGE_VIEW_TYPE_2D_ARRAY => c.VK_IMAGE_TYPE_2D,
				c.VK_IMAGE_VIEW_TYPE_CUBE_ARRAY => c.VK_IMAGE_TYPE_2D,
				else => unreachable,
			},
			.format = options.format,
			.extent = .{.width = @intCast(size[0]), .height = @intCast(size[1]), .depth = @intCast(size[2])},
			.mipLevels = options.mipLevels,
			.arrayLayers = options.arrayLayers,
			.samples = options.samples,
			.tiling = c.VK_IMAGE_TILING_OPTIMAL,
			.usage = options.usage,
			.sharingMode = c.VK_SHARING_MODE_EXCLUSIVE,
			.initialLayout = c.VK_IMAGE_LAYOUT_UNDEFINED,
		};
		const allocCreateInfo: c.VmaAllocationCreateInfo = .{
			.usage = c.VMA_MEMORY_USAGE_AUTO,
			.flags = if (options.hostAccessible) c.VMA_ALLOCATION_CREATE_HOST_ACCESS_SEQUENTIAL_WRITE_BIT else 0,
		};
		checkResult(c.vmaCreateImage(gpu_allocator.handle, &imageInfo, &allocCreateInfo, &self.handle, &self.allocation, null));

		self.view = self.createImageView(.{
			.type = options.imageViewType,
			.aspect = options.aspect,
			.mipLevels = options.mipLevels,
			.arrayLayers = options.arrayLayers,
		});

		const samplerInfo: c.VkSamplerCreateInfo = .{
			.sType = c.VK_STRUCTURE_TYPE_SAMPLER_CREATE_INFO,
			.magFilter = @backingInt(options.magFilter),
			.minFilter = @backingInt(options.minFilter),
			.mipmapMode = switch (options.mipmapFilter) {
				.nearest => c.VK_SAMPLER_MIPMAP_MODE_NEAREST,
				.linear => c.VK_SAMPLER_MIPMAP_MODE_LINEAR,
			},
			.addressModeU = @backingInt(options.addressMode),
			.addressModeV = @backingInt(options.addressMode),
			.addressModeW = @backingInt(options.addressMode),
			.mipLodBias = std.math.clamp(options.mipLodBias, -deviceProperties.v10.limits.maxSamplerLodBias, deviceProperties.v10.limits.maxSamplerLodBias),
			.anisotropyEnable = if (options.maxAnisotropy != null and enabledDeviceFeatures.v10.samplerAnisotropy == c.VK_TRUE) c.VK_TRUE else c.VK_FALSE,
			.maxAnisotropy = std.math.clamp(options.maxAnisotropy orelse 1, 1, deviceProperties.v10.limits.maxSamplerAnisotropy),
			.compareEnable = c.VK_FALSE, // TODO: This may be useful for shadow map sampling
			.minLod = 0,
			.maxLod = c.VK_LOD_CLAMP_NONE,
			.borderColor = c.VK_BORDER_COLOR_FLOAT_TRANSPARENT_BLACK,
			.unnormalizedCoordinates = c.VK_FALSE,
		};
		checkResult(c.vkCreateSampler(device, &samplerInfo, null, &self.sampler));

		main.utils.leak.registerAllocation(.{.allocator = .vulkanImage, .pointer = self.handle}, .{});

		return self;
	}

	fn privateDeinit(self: Image) void {
		main.utils.leak.freeAllocation(.{.allocator = .vulkanImage, .pointer = self.handle});
		c.vkDestroySampler(device, self.sampler, null);
		c.vkDestroyImageView(device, self.view, null);
		c.vmaDestroyImage(gpu_allocator.handle, self.handle, self.allocation);
	}

	pub fn deferredDeinit(self: Image) void {
		gpu_garbage_collection.deferredFree(.{.image = self});
	}

	pub const ImageViewOptions = struct {
		type: c.VkImageViewType,
		aspect: ImageOptions.Aspect = .{.color = true},
		baseMipLevel: u32 = 0,
		mipLevels: u32 = 1,
		baseArrayLayer: u32 = 0,
		arrayLayers: u32 = 1,
	};

	fn createImageView(self: Image, options: ImageViewOptions) c.VkImageView {
		var result: c.VkImageView = undefined;
		const imageViewInfo: c.VkImageViewCreateInfo = .{
			.sType = c.VK_STRUCTURE_TYPE_IMAGE_VIEW_CREATE_INFO,
			.image = self.handle,
			.format = self.format,
			.subresourceRange = .{
				.aspectMask = @backingInt(options.aspect),
				.baseMipLevel = options.baseMipLevel,
				.levelCount = options.mipLevels,
				.baseArrayLayer = options.baseArrayLayer,
				.layerCount = options.arrayLayers,
			},
			.viewType = options.type,
		};
		checkResult(c.vkCreateImageView(device, &imageViewInfo, null, &result));
		return result;
	}

	pub fn createTemporaryImageView(self: Image, options: ImageViewOptions) c.VkImageView {
		const result = createImageView(self, options);
		gpu_garbage_collection.deferredFree(.{.imageView = result});
		return result;
	}

	const UploadDataConfig = struct {
		preserveContents: bool = false,
		imageOffset: c.struct_VkOffset3D = .{},
		imageExtent: c.struct_VkExtent3D,
		arrayLayer: u32 = 0,
		mipLevel: u32 = 0,
		aspect: ImageOptions.Aspect = .{.color = true},
	};

	pub fn uploadData(self: Image, data: []const u8, config: UploadDataConfig) void {
		if (data.len == 0) return;
		const staging = Buffer.createStagingBuffer(data.len, .{});
		@memcpy(staging.mapping, data);
		var regions = [_]c.VkBufferImageCopy2{.{
			.sType = c.VK_STRUCTURE_TYPE_BUFFER_IMAGE_COPY_2,
			.imageSubresource = .{
				.aspectMask = @backingInt(config.aspect),
				.mipLevel = config.mipLevel,
				.baseArrayLayer = config.arrayLayer,
				.layerCount = 1,
			},
			.imageOffset = config.imageOffset,
			.imageExtent = config.imageExtent,
		}};
		self.uploadStaged(staging, .{
			.preserveContents = config.preserveContents,
			.range = .{.aspectMask = @backingInt(config.aspect), .baseMipLevel = config.mipLevel, .levelCount = 1, .baseArrayLayer = config.arrayLayer, .layerCount = 1},
			.regions = &regions,
		});
	}

	/// Region offsets are relative to the staging slice and consumed by this call.
	pub fn uploadStaged(self: Image, staging: Buffer.Staging, config: struct {
		range: c.VkImageSubresourceRange,
		regions: []c.VkBufferImageCopy2,
		preserveContents: bool = false,
	}) void {
		staging.flush();
		for (config.regions) |*region| region.bufferOffset += staging.offset;
		upload.commandBuffer().pipelineBarrier(.{.imageMemoryBarriers = &.{
			.{
				.sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
				.srcStageMask = if (config.preserveContents) c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT else c.VK_PIPELINE_STAGE_2_NONE,
				.srcAccessMask = if (config.preserveContents) c.VK_ACCESS_2_MEMORY_READ_BIT | c.VK_ACCESS_2_MEMORY_WRITE_BIT else c.VK_ACCESS_2_NONE,
				.dstStageMask = c.VK_PIPELINE_STAGE_2_TRANSFER_BIT,
				.dstAccessMask = c.VK_ACCESS_2_TRANSFER_WRITE_BIT,
				.oldLayout = if (config.preserveContents) c.VK_IMAGE_LAYOUT_READ_ONLY_OPTIMAL else c.VK_IMAGE_LAYOUT_UNDEFINED,
				.newLayout = c.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
				.image = self.handle,
				.subresourceRange = config.range,
			},
		}});
		upload.commands.copyBufferToImage(self, c.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, staging.buffer, config.regions);
		upload.commands.pipelineBarrier(.{.imageMemoryBarriers = &.{
			.{
				.sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
				.srcStageMask = c.VK_PIPELINE_STAGE_2_TRANSFER_BIT,
				.srcAccessMask = c.VK_ACCESS_2_TRANSFER_WRITE_BIT,
				.dstStageMask = c.VK_PIPELINE_STAGE_2_ALL_GRAPHICS_BIT | c.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
				.dstAccessMask = c.VK_ACCESS_2_SHADER_READ_BIT,
				.oldLayout = c.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
				.newLayout = c.VK_IMAGE_LAYOUT_READ_ONLY_OPTIMAL,
				.image = self.handle,
				.subresourceRange = config.range,
			},
		}});
	}

	pub fn uploadImage(dest: Image, source: Image) void {
		upload.commandBuffer().pipelineBarrier(.{.imageMemoryBarriers = &.{
			.{
				.sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
				.srcStageMask = c.VK_PIPELINE_STAGE_2_NONE,
				.srcAccessMask = c.VK_ACCESS_2_NONE,
				.dstStageMask = c.VK_PIPELINE_STAGE_2_TRANSFER_BIT,
				.dstAccessMask = c.VK_ACCESS_2_TRANSFER_WRITE_BIT,
				.oldLayout = c.VK_IMAGE_LAYOUT_UNDEFINED,
				.newLayout = c.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
				.image = dest.handle,
				.subresourceRange = .{.aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .levelCount = dest.mipLevels, .layerCount = 1},
			},
			.{
				.sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
				.srcStageMask = c.VK_PIPELINE_STAGE_2_ALL_COMMANDS_BIT,
				.srcAccessMask = c.VK_ACCESS_2_MEMORY_READ_BIT | c.VK_ACCESS_2_MEMORY_WRITE_BIT,
				.dstStageMask = c.VK_PIPELINE_STAGE_2_TRANSFER_BIT,
				.dstAccessMask = c.VK_ACCESS_2_TRANSFER_READ_BIT,
				.oldLayout = c.VK_IMAGE_LAYOUT_READ_ONLY_OPTIMAL,
				.newLayout = c.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
				.image = source.handle,
				.subresourceRange = .{.aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .levelCount = source.mipLevels, .layerCount = 1},
			},
		}});
		upload.commands.copyImageToImage(dest, c.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL, source, c.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL, &.{
			.{
				.sType = c.VK_STRUCTURE_TYPE_IMAGE_COPY_2,
				.srcSubresource = .{
					.aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT,
					.mipLevel = 0,
					.baseArrayLayer = 0,
					.layerCount = 1,
				},
				.srcOffset = .{},
				.dstSubresource = .{
					.aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT,
					.mipLevel = 0,
					.baseArrayLayer = 0,
					.layerCount = 1,
				},
				.dstOffset = .{},
				.extent = .{.width = @intCast(source.size[0]), .height = @intCast(source.size[1]), .depth = @intCast(source.size[2])},
			},
		});
		upload.commands.pipelineBarrier(.{.imageMemoryBarriers = &.{
			.{
				.sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
				.srcStageMask = c.VK_PIPELINE_STAGE_2_TRANSFER_BIT,
				.srcAccessMask = c.VK_ACCESS_2_TRANSFER_WRITE_BIT,
				.dstStageMask = c.VK_PIPELINE_STAGE_2_ALL_GRAPHICS_BIT | c.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
				.dstAccessMask = c.VK_ACCESS_2_SHADER_READ_BIT,
				.oldLayout = c.VK_IMAGE_LAYOUT_TRANSFER_DST_OPTIMAL,
				.newLayout = c.VK_IMAGE_LAYOUT_READ_ONLY_OPTIMAL,
				.image = dest.handle,
				.subresourceRange = .{.aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .levelCount = dest.mipLevels, .layerCount = 1},
			},
			.{
				.sType = c.VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER_2,
				.srcStageMask = c.VK_PIPELINE_STAGE_2_TRANSFER_BIT,
				.srcAccessMask = c.VK_ACCESS_2_TRANSFER_READ_BIT,
				.dstStageMask = c.VK_PIPELINE_STAGE_2_ALL_GRAPHICS_BIT | c.VK_PIPELINE_STAGE_2_COMPUTE_SHADER_BIT,
				.dstAccessMask = c.VK_ACCESS_2_SHADER_READ_BIT,
				.oldLayout = c.VK_IMAGE_LAYOUT_TRANSFER_SRC_OPTIMAL,
				.newLayout = c.VK_IMAGE_LAYOUT_READ_ONLY_OPTIMAL,
				.image = source.handle,
				.subresourceRange = .{.aspectMask = c.VK_IMAGE_ASPECT_COLOR_BIT, .levelCount = source.mipLevels, .layerCount = 1},
			},
		}});
	}
};

pub const gpu_allocator = struct { // MARK: gpu_allocator
	pub var handle: c.VmaAllocator = undefined;

	fn init() void {
		var vkFunctions: c.VmaVulkanFunctions = undefined;
		if (builtin.os.tag == .macos) {
			vkFunctions = .{
				.vkGetInstanceProcAddr = c.vkGetInstanceProcAddr,
				.vkGetDeviceProcAddr = c.vkGetDeviceProcAddr,
				.vkCreateImage = c.vkCreateImage,
			};
		} else {
			vkFunctions = .{
				.glad_vkGetInstanceProcAddr = c.glad_vkGetInstanceProcAddr,
				.glad_vkGetDeviceProcAddr = c.glad_vkGetDeviceProcAddr,
				.glad_vkCreateImage = c.glad_vkCreateImage,
			};
		}
		const allocatorCreateInfo: c.VmaAllocatorCreateInfo = .{
			.flags = 0,
			.physicalDevice = physicalDevice,
			.device = device,
			.pVulkanFunctions = &vkFunctions,
			.instance = instance,
		};
		checkResult(c.vmaCreateAllocator(&allocatorCreateInfo, &gpu_allocator.handle));
	}

	fn deinit() void {
		c.vmaDestroyAllocator(gpu_allocator.handle);
	}
};

pub const gpu_garbage_collection = struct { // MARK: gpu_garbage_collection
	const Entry = union(enum) {
		buf: Buffer,
		image: Image,
		imageView: c.VkImageView,
		semaphore: Semaphore,
		fence: Fence,

		fn deinit(self: Entry) void {
			switch (self) {
				.imageView => |imageView| c.vkDestroyImageView(device, imageView, null),
				inline else => |item| item.privateDeinit(),
			}
		}
	};
	var currentList: usize = 0;
	/// Can be used to track the total frames passed for outside memory management.
	pub var currentFrame: usize = 0;
	var lists: [frames.len + 1]main.List(Entry) = @splat(.empty);

	fn deinit() void {
		for (lists) |list| {
			for (list.items) |entry| {
				entry.deinit();
			}
			list.deinit(main.globalAllocator);
		}
	}

	fn cleanupFrame() void {
		currentList += 1;
		currentFrame +%= 1;
		if (currentList == lists.len) currentList = 0;
		for (lists[currentList].items) |entry| {
			entry.deinit();
		}
		lists[currentList].clearRetainingCapacity();
	}

	pub fn deferredFree(entry: Entry) void {
		lists[currentList].append(main.globalAllocator, entry);
	}
};

var frameIndex: usize = 0;

pub fn beginRender() ?*Frame {
	return SwapChain.beginRender();
}

pub fn endRender() void {
	SwapChain.endRender();
	gpu_garbage_collection.cleanupFrame();
}
