const std = @import("std");
const c = @import("c");

const main = @import("main");
const blocks = @import("blocks.zig");
const Block = blocks.Block;
const graphics = @import("graphics.zig");
const Color = graphics.Color;
const Tag = main.Tag;
const ZonElement = main.ZonElement;
const List = main.List;
const BinaryReader = main.utils.BinaryReader;
const BinaryWriter = main.utils.BinaryWriter;
const NeverFailingAllocator = main.heap.NeverFailingAllocator;
const chunk = main.chunk;
const random = @import("random.zig");
const vec = @import("vec.zig");
const Mat4f = vec.Mat4f;
const Vec2f = vec.Vec2f;
const Vec2i = vec.Vec2i;
const Vec3i = vec.Vec3i;
const Vec3f = vec.Vec3f;

const modifierList = @import("proceduralItem/modifiers/_list.zig");
const modifierRestrictionList = @import("proceduralItem/modifiers/restrictions/_list.zig");

pub const recipes = @import("items/recipes.zig");

pub const Inventory = @import("Inventory.zig");

const Material = struct { // MARK: Material
	massDamage: f32 = undefined,
	hardnessDamage: f32 = undefined,
	durability: f32 = undefined,
	swingSpeed: f32 = undefined,

	textureRoughness: f32 = undefined,
	colorPalette: []Color = undefined,
	outlineColorLight: Color = undefined,
	outlineColorShadow: Color = undefined,
	modifiers: []Modifier = undefined,

	fn loadColorsFromTexture(self: *Material, allocator: NeverFailingAllocator, colorTexturePath: []const u8, colorReplacementTexturePath: []const u8) !void {
		if (colorTexturePath.len == 0) return error.@"Missing attribute 'colorTexture'";
		const image = graphics.Image.readFromFile(main.stackAllocator, colorTexturePath, .{.orientation = .asIs}) catch try graphics.Image.readFromFile(main.stackAllocator, colorReplacementTexturePath, .{.orientation = .asIs});
		defer image.deinit(main.stackAllocator);

		if (image.width < 2 or image.height < 2) return error.@"Color texture must be at least 2x2 pixels";

		self.colorPalette = allocator.alloc(Color, image.width);
		for (0..image.width) |x| {
			self.colorPalette[x] = image.getRGB(x, 0);
		}
		const shadow = image.getRGB(0, 1);
		if (shadow.a != 255) return error.@"outlineColorShadow pixel (0,1) must be fully opaque";
		self.outlineColorShadow = shadow;
		const light = image.getRGB(1, 1);
		if (light.a != 255) return error.@"outlineColorLight pixel (1,1) must be fully opaque";
		self.outlineColorLight = light;
	}

	pub fn init(self: *Material, allocator: NeverFailingAllocator, zon: ZonElement, colorTexturePath: []const u8, colorReplacementTexturePath: []const u8) void {
		self.massDamage = zon.get(f32, "massDamage") orelse blk: {
			std.log.err("Couldn't find material attribute 'massDamage'", .{});
			break :blk 0;
		};
		self.hardnessDamage = zon.get(f32, "hardnessDamage") orelse blk: {
			std.log.err("Couldn't find material attribute 'hardnessDamage'", .{});
			break :blk 0;
		};
		self.durability = zon.get(f32, "durability") orelse blk: {
			std.log.err("Couldn't find material attribute 'durability'", .{});
			break :blk 0;
		};
		self.swingSpeed = zon.get(f32, "swingSpeed") orelse blk: {
			std.log.err("Couldn't find material attribute 'swingSpeed'", .{});
			break :blk 0;
		};
		self.textureRoughness = @max(0, zon.get(f32, "textureRoughness") orelse 1.0);
		self.loadColorsFromTexture(allocator, colorTexturePath, colorReplacementTexturePath) catch |err| {
			std.log.err("Could not load material colors. Tried '{s}' and '{s}': {s}", .{colorTexturePath, colorReplacementTexturePath, @errorName(err)});
			const defaultImage = graphics.Image.defaultImage;
			self.colorPalette = allocator.alloc(Color, defaultImage.width);
			for (0..defaultImage.width) |x| {
				self.colorPalette[x] = defaultImage.getRGB(x, 0);
			}
			self.outlineColorShadow = defaultImage.getRGB(0, 1);
			self.outlineColorLight = defaultImage.getRGB(1, 1);
		};
		const modifiersZon = zon.getChild("modifiers");
		self.modifiers = allocator.alloc(Modifier, modifiersZon.toSlice().len);
		for (modifiersZon.toSlice(), self.modifiers) |item, *modifier| {
			const id = item.get([]const u8, "id") orelse "not specified";
			const vTable = modifiers.get(id) orelse blk: {
				std.log.err("Couldn't find modifier with id '{s}'. Replacing it with 'base_stat'", .{id});
				break :blk modifiers.get("base_stat").?;
			};
			modifier.* = .{
				.vTable = vTable,
				.data = vTable.loadData(item),
				.restriction = ModifierRestriction.loadFromZon(allocator, item.getChild("restriction")),
			};
		}
	}

	pub fn hashCode(self: Material) u32 {
		var hash: u32 = 0;
		hash = 101*%hash +% @as(u32, @bitCast(self.massDamage));
		hash = 101*%hash +% @as(u32, @bitCast(self.hardnessDamage));
		hash = 101*%hash +% @as(u32, @bitCast(self.durability));
		hash = 101*%hash +% @as(u32, @bitCast(self.swingSpeed));
		hash = 101*%hash +% @as(u32, @bitCast(self.textureRoughness));
		hash ^= hash >> 24;
		return hash;
	}

	fn getProperty(self: Material, prop: MaterialProperty) f32 {
		switch (prop) {
			inline else => |field| return @field(self, @tagName(field)),
		}
	}

	pub fn printTooltip(self: Material, outString: *main.ListManaged(u8)) void {
		if (self.modifiers.len == 0) {
			outString.appendSlice("§#808080Material\n");
		}
		for (self.modifiers) |modifier| {
			if (modifier.restriction.vTable == modifierRestrictions.get("always").?) {
				modifier.printTooltip(outString);
				outString.appendSlice("\n");
			} else {
				outString.appendSlice("§#808080if ");
				modifier.restriction.printTooltip(outString, .{});
				outString.appendSlice("\n  ");
				modifier.printTooltip(outString);
				outString.appendSlice("\n");
			}
		}
	}
};

pub const ModifierRestriction = struct {
	vTable: *const VTable,
	data: *anyopaque,

	pub const PrintOptions = struct {
		negated: bool = false,
	};

	pub const VTable = struct {
		satisfied: *const fn (data: *anyopaque, proceduralItem: *const ProceduralItem, x: i32, y: i32) bool,
		loadFromZon: *const fn (allocator: NeverFailingAllocator, zon: ZonElement) *anyopaque,
		printTooltip: *const fn (data: *anyopaque, outString: *main.ListManaged(u8), options: PrintOptions) void,
	};

	pub fn satisfied(self: ModifierRestriction, proceduralItem: *const ProceduralItem, x: i32, y: i32) bool {
		return self.vTable.satisfied(self.data, proceduralItem, x, y);
	}

	pub fn loadFromZon(allocator: NeverFailingAllocator, zon: ZonElement) ModifierRestriction {
		const id = zon.get([]const u8, "id") orelse "always";
		const vTable = modifierRestrictions.get(id) orelse blk: {
			std.log.err("Couldn't find modifier restriction with id '{s}'. Replacing it with 'always'", .{id});
			break :blk modifierRestrictions.get("always").?;
		};
		return .{
			.vTable = vTable,
			.data = vTable.loadFromZon(allocator, zon),
		};
	}

	pub fn printTooltip(self: ModifierRestriction, outString: *main.ListManaged(u8), options: PrintOptions) void {
		self.vTable.printTooltip(self.data, outString, options);
	}
};

const Modifier = struct {
	data: VTable.Data,
	restriction: ModifierRestriction,
	vTable: *const VTable,

	pub const VTable = struct {
		const Data = packed struct(u128) { pad: u128 };
		combineModifiers: *const fn (data1: Data, data2: Data) ?Data,
		changeProceduralItemParametersFlat: *const fn (proceduralItem: *ProceduralItem, data: Data) void,
		changeProceduralItemParametersMult: *const fn (proceduralItem: *ProceduralItem, data: Data) void,
		changeProceduralItemParameters: *const fn (proceduralItem: *ProceduralItem, data: Data) void,
		changeBlockDamage: *const fn (damage: f32, block: Block, data: Data) f32,
		printTooltip: *const fn (outString: *main.ListManaged(u8), data: Data) void,
		loadData: *const fn (zon: ZonElement) Data,
		priority: f32,

		const defaults = struct {
			pub fn changeProceduralItemParameters(_: *ProceduralItem, _: Data) void {}
			pub fn changeProceduralItemParametersFlat(_: *ProceduralItem, _: Data) void {}
			pub fn changeProceduralItemParametersMult(_: *ProceduralItem, _: Data) void {}
			pub fn changeBlockDamage(damage: f32, _: Block, _: Data) f32 {
				return damage;
			}
		};

		inline fn initFromModifierStruct(comptime ModifierStruct: type) VTable {
			return comptime .{
				.changeProceduralItemParametersFlat = @ptrCast(if (@hasDecl(ModifierStruct, "changeProceduralItemParametersFlat")) &ModifierStruct.changeProceduralItemParametersFlat else &VTable.defaults.changeProceduralItemParametersFlat),
				.changeProceduralItemParametersMult = @ptrCast(if (@hasDecl(ModifierStruct, "changeProceduralItemParametersMult")) &ModifierStruct.changeProceduralItemParametersMult else &VTable.defaults.changeProceduralItemParametersMult),
				.changeProceduralItemParameters = @ptrCast(if (@hasDecl(ModifierStruct, "changeProceduralItemParameters")) &ModifierStruct.changeProceduralItemParameters else &VTable.defaults.changeProceduralItemParameters),
				.changeBlockDamage = @ptrCast(if (@hasDecl(ModifierStruct, "changeBlockDamage")) &ModifierStruct.changeBlockDamage else &VTable.defaults.changeBlockDamage),
				.combineModifiers = @ptrCast(&ModifierStruct.combineModifiers),
				.printTooltip = @ptrCast(&ModifierStruct.printTooltip),
				.loadData = @ptrCast(&ModifierStruct.loadData),
				.priority = ModifierStruct.priority,
			};
		}
	};

	pub fn combineModifiers(a: Modifier, b: Modifier) ?Modifier {
		std.debug.assert(a.vTable == b.vTable);
		return .{
			.data = a.vTable.combineModifiers(a.data, b.data) orelse return null,
			.vTable = a.vTable,
			.restriction = undefined,
		};
	}

	pub fn changeProceduralItemParametersFlat(self: Modifier, proceduralItem: *ProceduralItem) void {
		self.vTable.changeProceduralItemParametersFlat(proceduralItem, self.data);
	}

	pub fn changeProceduralItemParametersMult(self: Modifier, proceduralItem: *ProceduralItem) void {
		self.vTable.changeProceduralItemParametersMult(proceduralItem, self.data);
	}

	pub fn changeProceduralItemParameters(self: Modifier, proceduralItem: *ProceduralItem) void {
		self.vTable.changeProceduralItemParameters(proceduralItem, self.data);
	}

	pub fn changeBlockDamage(self: Modifier, damage: f32, block: Block) f32 {
		return self.vTable.changeBlockDamage(damage, block, self.data);
	}

	pub fn printTooltip(self: Modifier, outString: *main.ListManaged(u8)) void {
		self.vTable.printTooltip(outString, self.data);
	}
};

const MaterialProperty = enum {
	massDamage,
	hardnessDamage,
	durability,
	swingSpeed,

	fn fromString(string: []const u8) ?MaterialProperty {
		return std.meta.stringToEnum(MaterialProperty, string) orelse {
			std.log.err("Couldn't find material property {s}.", .{string});
			return null;
		};
	}
};

const ItemTexture = struct {
	black: graphics.Texture,
	white: ?graphics.Texture,

	var itemImagePipeline: graphics.Pipeline = undefined;
	var itemImageUniforms: struct {
		screen: c_int,
		start: c_int,
		size: c_int,
		color: c_int,
		uvOffset: c_int,
		uvDim: c_int,
	} = undefined;

	fn globalInit() void {
		itemImagePipeline = graphics.Pipeline.init(
			"assets/cubyz/shaders/graphics/Image.vert",
			"assets/cubyz/shaders/items/item_image.frag",
			"",
			&itemImageUniforms,
			graphics.draw.SimpleVertex2D,
			.{
				.bindings = &.{.sampler(0, .{.fragment = true}), .sampler(1, .{.fragment = true})},
				.rasterState = .{.cullMode = .none},
				.depthStencilState = .{.depthTest = false, .depthWrite = false},
				.blendState = .{.attachments = &.{.{
					.srcColorBlendFactor = .one,
					.dstColorBlendFactor = .src1Color,
					.colorBlendOp = .add,
					.srcAlphaBlendFactor = .one,
					.dstAlphaBlendFactor = .src1Alpha,
					.alphaBlendOp = .add,
				}}, .formats = &.{.swapChain}},
				.inputAssemblyState = .{.topology = .triangleStrip},
				.pushConstantSize = @sizeOf(graphics.draw.ImageUniforms),
			},
		);
	}
	fn globalDeinit() void {
		itemImagePipeline.deinit();
	}

	pub fn deinit(self: ItemTexture) void {
		self.black.deinit();
		if (self.white) |white| {
			white.deinit();
		}
	}

	pub fn render(self: ItemTexture, currentFrame: *graphics.vulkan.Frame, _pos: Vec2f, _dim: Vec2f) void {
		if (self.white == null) {
			graphics.draw.image(currentFrame, self.black, _pos, _dim);
			return;
		}

		if (main.settings.launch_config.vulkanTestingMode) {
			currentFrame.guiCommands.bindPipeline(currentFrame, itemImagePipeline, graphics.draw.getScissor());
			currentFrame.guiCommands.bindDescriptors(itemImagePipeline, &.{
				.{.image = .{.binding = 0, .image = self.black.vulkanImage}},
				.{.image = .{.binding = 1, .image = self.white.?.vulkanImage}},
			});
			graphics.draw.customShadedImage(currentFrame, @as(graphics.draw.ImageUniforms, undefined), itemImagePipeline, _pos, _dim);
		}
	}
};

pub const BaseItemIndex = enum(u16) { // MARK: BaseItemIndex
	_,

	pub fn fromId(_id: []const u8) ?BaseItemIndex {
		return reverseIndices.get(_id);
	}
	pub fn image(self: BaseItemIndex) graphics.Image {
		return itemList[@backingInt(self)].image;
	}
	pub fn texture(self: BaseItemIndex) ?ItemTexture {
		return itemList[@backingInt(self)].texture;
	}
	pub fn id(self: BaseItemIndex) []const u8 {
		return itemList[@backingInt(self)].id;
	}
	pub fn name(self: BaseItemIndex) []const u8 {
		return itemList[@backingInt(self)].name;
	}
	pub fn tags(self: BaseItemIndex) []const Tag {
		return itemList[@backingInt(self)].tags;
	}
	pub fn stackSize(self: BaseItemIndex) u16 {
		return itemList[@backingInt(self)].stackSize;
	}
	pub fn material(self: BaseItemIndex) ?Material {
		return itemList[@backingInt(self)].material;
	}
	pub fn block(self: BaseItemIndex) ?u16 {
		return itemList[@backingInt(self)].block;
	}
	pub fn displayBlockData(self: BaseItemIndex) ?u16 {
		return itemList[@backingInt(self)].displayBlockData;
	}
	pub fn hasTag(self: BaseItemIndex, tag: Tag) bool {
		return itemList[@backingInt(self)].hasTag(tag);
	}
	pub fn hashCode(self: BaseItemIndex) u32 {
		return itemList[@backingInt(self)].hashCode();
	}
	pub fn getTexture(self: BaseItemIndex) ItemTexture {
		return itemList[@backingInt(self)].getTexture();
	}
	pub fn getTooltip(self: BaseItemIndex) []const u8 {
		return itemList[@backingInt(self)].getTooltip();
	}
	pub fn getDisplayBlock(self: BaseItemIndex) ?Block {
		return itemList[@backingInt(self)].getDisplayBlock();
	}
};

pub const BaseItem = struct { // MARK: BaseItem
	image: graphics.Image,
	texture: ?ItemTexture, // TODO: Properly deinit
	id: []const u8,
	name: []const u8,
	tags: []const Tag,
	tooltip: []const u8,

	stackSize: u16,
	material: ?Material,
	block: ?u16,
	displayBlockData: ?u16,
	foodValue: f32, // TODO: Effects.

	fn init(self: *BaseItem, allocator: NeverFailingAllocator, texturePath: []const u8, replacementTexturePath: []const u8, colorTexturePath: []const u8, colorReplacementTexturePath: []const u8, id: []const u8, zon: ZonElement) void {
		self.id = allocator.dupe(u8, id);
		if (texturePath.len == 0) {
			self.image = graphics.Image.defaultImage;
		} else {
			self.image = graphics.Image.readFromFile(allocator, texturePath, .{.orientation = .asIs}) catch graphics.Image.readFromFile(allocator, replacementTexturePath, .{.orientation = .asIs}) catch blk: {
				std.log.err("Item texture not found in {s} and {s}.", .{texturePath, replacementTexturePath});
				break :blk graphics.Image.defaultImage;
			};
		}
		self.name = allocator.dupe(u8, zon.get([]const u8, "name") orelse id);
		self.tags = Tag.loadTagsFromZon(allocator, zon.getChild("tags"));
		self.stackSize = zon.get(u16, "stackSize") orelse 120;
		const material = zon.getChild("material");
		if (material == .object) {
			self.material = Material{};
			self.material.?.init(allocator, material, colorTexturePath, colorReplacementTexturePath);
		} else {
			self.material = null;
		}
		self.block = blk: {
			break :blk blocks.getTypeById(zon.get([]const u8, "block") orelse break :blk null);
		};
		self.displayBlockData = zon.get(u16, "displayBlockData");

		self.texture = null;
		self.foodValue = zon.get(f32, "food") orelse 0;

		var tooltip: main.ListManaged(u8) = .init(allocator);
		tooltip.appendSlice(self.name);
		tooltip.append('\n');
		if (self.material) |mat| {
			mat.printTooltip(&tooltip);
		}
		if (self.tags.len != 0) {
			tooltip.appendSlice("§#808080");
			for (self.tags, 0..) |tag, i| {
				if (i != 0) tooltip.append(' ');
				tooltip.append('.');
				tooltip.appendSlice(tag.getName());
			}
		}
		if (tooltip.items[tooltip.items.len - 1] == '\n') {
			_ = tooltip.swapRemove(tooltip.items.len - 1);
		}
		self.tooltip = tooltip.toOwnedSlice();
	}

	fn hashCode(self: BaseItem) u32 {
		var hash: u32 = 0;
		for (self.id) |char| {
			hash = hash*%33 +% char;
		}
		return hash;
	}

	pub fn getTexture(self: *BaseItem) ItemTexture {
		if (self.texture == null) {
			if (self.image.imageData.ptr == graphics.Image.defaultImage.imageData.ptr) {
				if (self.getDisplayBlock()) |block| {
					self.texture = block_texture.generateBlockTexture(block);
				} else {
					self.texture = .{.black = .initFromImage(self.image), .white = null};
				}
			} else {
				self.texture = .{.black = .initFromImage(self.image), .white = null};
			}
		}
		return self.texture.?;
	}

	fn getTooltip(self: BaseItem) []const u8 {
		return self.tooltip;
	}

	pub fn hasTag(self: *const BaseItem, tag: Tag) bool {
		for (self.tags) |other| {
			if (other == tag) return true;
		}
		return false;
	}

	pub fn getDisplayBlock(self: *const BaseItem) ?Block {
		if (self.block) |blockType| {
			const data = if (self.displayBlockData) |d| d else (Block{.typ = blockType, .data = 0}).mode().naturalStandard;
			return .{.typ = blockType, .data = data};
		}
		return null;
	}
};

const block_texture = struct { // MARK: block_texture
	var ubo: graphics.frame_uniforms.StaticUbo = undefined;
	var uniforms: struct {
		transparent: c_int,
	} = undefined;
	const Uniforms = extern struct {
		transparent: c_int,
	};
	var pipeline: graphics.Pipeline = undefined;
	var depthTexture: graphics.Texture = undefined;
	const textureSize = 128;

	fn init() void {
		pipeline = graphics.Pipeline.init(
			"assets/cubyz/shaders/items/item_texture_post.vert",
			"assets/cubyz/shaders/items/item_texture_post.frag",
			"",
			&uniforms,
			graphics.draw.SimpleVertex2D,
			.{
				.bindings = &.{
					.sampler(3, .{.fragment = true}),
				},
				.rasterState = .{.cullMode = .none},
				.depthStencilState = .{.depthTest = false, .depthWrite = false},
				.blendState = .{.attachments = &.{.noBlending}, .formats = &.{.{.custom = c.VK_FORMAT_R8G8B8A8_UNORM}}},
				.inputAssemblyState = .{.topology = .triangleStrip},
				.pushConstantSize = @sizeOf(Uniforms),
			},
		);
		depthTexture = undefined;
		var data: [128*128]f32 = undefined;

		const zMax: f32 = 134;
		const near = main.renderer.zNear;
		const far = main.renderer.zFar;
		const depth = ((far + near)/(near - far)*(-zMax) + 2*near*far/(near - far))/zMax*0.5 + 0.5;

		@memset(&data, depth);

		if (main.settings.launch_config.vulkanTestingMode) {
			depthTexture.vulkanImage = .init(.{textureSize, textureSize, 1}, .{
				.usage = c.VK_IMAGE_USAGE_TRANSFER_DST_BIT | c.VK_IMAGE_USAGE_SAMPLED_BIT,
				.format = c.VK_FORMAT_D32_SFLOAT,
				.aspect = .{.depth = true},
			});
			depthTexture.vulkanImage.uploadData(std.mem.sliceAsBytes(&data), .{.imageExtent = .{.width = textureSize, .height = textureSize, .depth = 1}, .aspect = .{.depth = true}});
		} else {
			c.glGenTextures(1, &depthTexture.textureID);
			depthTexture.bind();
			c.glTexImage2D(c.GL_TEXTURE_2D, 0, c.GL_R32F, textureSize, textureSize, 0, c.GL_RED, c.GL_FLOAT, &data);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MIN_FILTER, c.GL_NEAREST);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_MAG_FILTER, c.GL_NEAREST);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_S, c.GL_REPEAT);
			c.glTexParameteri(c.GL_TEXTURE_2D, c.GL_TEXTURE_WRAP_T, c.GL_REPEAT);
		}

		ubo = .init(.{
			.projectionMatrix = Mat4f.perspective(0.013, 1, 64, 256).toGl(),
			.viewMatrix = Mat4f.identity().mul(Mat4f.rotationX(std.math.pi/4.0)).mul(Mat4f.rotationZ(1.0*std.math.pi/4.0)).toGl(),
			.playerPositionInteger = @splat(0),
			.playerPositionFraction = blk: {
				const i = 4; // Easily switch between the 8 diagonal coordinates.
				var x: f32 = -65.5 + 1.5;
				var y: f32 = -65.5 + 1.5;
				var z: f32 = -92.631 + 1.5;
				if (i & 1 != 0) x = -x + 3;
				if (i & 2 != 0) y = -y + 3;
				if (i & 4 != 0) z = -z + 3;
				break :blk .{x, y, z};
			},
		});
	}
	fn deinit() void {
		pipeline.deinit();
		depthTexture.deinit();
		ubo.deinit();
	}

	fn generateBlockSingleTexture(currentFrame: *graphics.vulkan.Frame, allocation: graphics.SubAllocation, chunkAllocation: graphics.SubAllocation, indexCount: u32, block: main.blocks.Block, clearColor: [4]f32) graphics.Texture {
		var frameBuffer: graphics.FrameBuffer = .init(textureSize, textureSize, c.VK_FORMAT_R16G16B16A16_SFLOAT, false, .nearest, .repeat);
		defer frameBuffer.deinit();

		if (main.settings.launch_config.vulkanTestingMode) {
			frameBuffer.bindAndClear(graphics.vulkan.upload.commandBuffer(), .{.clearColor = .{.clearColor = .{.float32 = clearColor}}, .clearDepth = .dontCare});
		} else {
			frameBuffer.bind();
			frameBuffer.clear(clearColor);
		}

		{
			if (block.transparent()) {
				main.renderer.chunk_meshing.bindTransparentShaderAndUniforms(graphics.vulkan.upload.commandBuffer(), currentFrame, ubo, depthTexture.vulkanImage, .{1, 1, 1}, 0.25, 0);
			} else {
				main.renderer.chunk_meshing.bindShaderAndUniforms(graphics.vulkan.upload.commandBuffer(), currentFrame, ubo, .{1, 1, 1}, 0.25, 0);
			}

			if (main.settings.launch_config.vulkanTestingMode) {
				graphics.vulkan.upload.commandBuffer().drawIndexed(indexCount, .{.firstVertex = allocation.start*4, .firstInstance = chunkAllocation.start});
			}
		}

		var finalFrameBuffer: graphics.FrameBuffer = .init(textureSize, textureSize, c.VK_FORMAT_R8G8B8A8_UNORM, false, .nearest, .repeat);
		defer if (!main.settings.launch_config.vulkanTestingMode) c.glDeleteFramebuffers(1, &finalFrameBuffer.frameBuffer);
		var texture = graphics.Texture{.textureID = finalFrameBuffer.texture, .vulkanImage = undefined};

		if (main.settings.launch_config.vulkanTestingMode) {
			graphics.vulkan.upload.commandBuffer().endRendering();
			frameBuffer.prepareTexturesForBinding(graphics.vulkan.upload.commandBuffer(), .{});
			finalFrameBuffer.bindAndClear(graphics.vulkan.upload.commandBuffer(), .{.clearColor = .dontCare, .clearDepth = .dontCare});

			graphics.vulkan.upload.commandBuffer().bindPipeline(currentFrame, pipeline, null);
			const uniformData: Uniforms = .{
				.transparent = if (block.transparent()) c.VK_TRUE else c.VK_FALSE,
			};
			graphics.vulkan.upload.commandBuffer().pushConstants(pipeline, &uniformData);
			graphics.vulkan.upload.commandBuffer().bindDescriptors(pipeline, &.{
				.{.image = .{.binding = 3, .image = frameBuffer.color}},
			});
			graphics.vulkan.upload.commandBuffer().bindVertexArray(graphics.draw.rectVao);
			graphics.vulkan.upload.commandBuffer().draw(4, 0);

			graphics.vulkan.upload.commandBuffer().endRendering();
			finalFrameBuffer.prepareTexturesForBinding(graphics.vulkan.upload.commandBuffer(), .{});
			texture.vulkanImage = finalFrameBuffer.color;
		} else {
			c.glDisable(c.GL_CULL_FACE);
			finalFrameBuffer.bind();
			pipeline.bind(null);
			c.glUniform1i(uniforms.transparent, if (block.transparent()) c.GL_TRUE else c.GL_FALSE);
			frameBuffer.bindTexture(c.GL_TEXTURE3);

			graphics.draw.rectVao.bind();
			c.glDrawArrays(c.GL_TRIANGLE_STRIP, 0, 4);

			c.glBindFramebuffer(c.GL_FRAMEBUFFER, 0);

			c.glViewport(0, 0, main.Window.width, main.Window.height);
		}
		return texture;
	}

	pub fn generateBlockTexture(block: main.blocks.Block) ItemTexture {
		if (!main.settings.launch_config.vulkanTestingMode) {
			c.glViewport(0, 0, textureSize, textureSize);
		}

		var fakeFrame: graphics.vulkan.Frame = undefined;
		fakeFrame.extent = .{.width = textureSize, .height = textureSize};
		fakeFrame.minDepth = 0;
		fakeFrame.maxDepth = 1;

		var faceData: main.ListManaged(main.renderer.chunk_meshing.FaceData) = .init(main.stackAllocator);
		defer faceData.deinit();
		const model = main.blocks.meshes.model(block).model();
		const pos: main.chunk.BlockPos = .fromCoords(1, 1, 1);
		if (block.hasBackFace()) {
			model.appendInternalQuadsToList(&faceData, block, pos, true);
			for (main.chunk.Neighbor.iterable) |neighbor| {
				model.appendNeighborFacingQuadsToList(&faceData, block, neighbor, pos, true);
			}
		}
		model.appendInternalQuadsToList(&faceData, block, pos, false);
		for (main.chunk.Neighbor.iterable) |neighbor| {
			model.appendNeighborFacingQuadsToList(&faceData, block, neighbor, pos.neighbor(neighbor)[0], false);
		}

		for (faceData.items) |*face| {
			face.position.lightIndex = 0;
		}
		var allocation: graphics.SubAllocation = .{.start = 0, .len = 0};
		main.renderer.chunk_meshing.faceBuffers[0].uploadData(faceData.items, &allocation);
		defer main.renderer.chunk_meshing.faceBuffers[0].free(allocation);
		var lightAllocation: graphics.SubAllocation = .{.start = 0, .len = 0};
		main.renderer.chunk_meshing.lightBuffers[0].uploadData(&.{0xffffffff, 0xffffffff, 0xffffffff, 0xffffffff}, &lightAllocation);
		defer main.renderer.chunk_meshing.lightBuffers[0].free(lightAllocation);

		var chunkAllocation: graphics.SubAllocation = .{.start = 0, .len = 0};
		main.renderer.chunk_meshing.chunkBuffer.uploadData(&.{.{
			.position = .{0, 0, 0},
			.min = undefined,
			.max = undefined,
			.voxelSize = 1,
			.lightStart = lightAllocation.start,
			.vertexStartOpaque = undefined,
			.faceCountsByNormalOpaque = undefined,
			.vertexStartTransparent = undefined,
			.vertexCountTransparent = undefined,
			.visibilityState = 0,
			.oldVisibilityState = 0,
		}}, &chunkAllocation);
		defer main.renderer.chunk_meshing.chunkBuffer.free(chunkAllocation);

		const black = generateBlockSingleTexture(&fakeFrame, allocation, chunkAllocation, @intCast(6*faceData.items.len), block, if (block.transparent()) .{0, 0, 0, 1} else @splat(0));

		if (block.transparent()) {
			const white = generateBlockSingleTexture(&fakeFrame, allocation, chunkAllocation, @intCast(6*faceData.items.len), block, @splat(1));

			return .{.black = black, .white = white};
		}

		return .{.black = black, .white = null};
	}
};

const allNeighborOffsets = [_][2]i8{.{-1, -1}, .{0, -1}, .{1, -1}, .{-1, 0}, .{1, 0}, .{-1, 1}, .{0, 1}, .{1, 1}};
const orthogonalOffsets = [_][2]i8{.{0, -1}, .{-1, 0}, .{1, 0}, .{0, 1}};
const diagonalOffsets = [_][2]i8{.{-1, -1}, .{1, -1}, .{-1, 1}, .{1, 1}};

/// Generates the texture of a ProceduralItem using the material information.
const texture_generator = struct { // MARK: texture_generator
	fn generateHeightMap(itemGrid: *[16][16]?BaseItemIndex, seed: *u64) [17][17]f32 {
		var heightMap: [17][17]f32 = undefined;
		var x: u8 = 0;
		while (x < 17) : (x += 1) {
			var y: u8 = 0;
			while (y < 17) : (y += 1) {
				heightMap[x][y] = 0;
				// The heighmap basically consists of the amount of neighbors this pixel has.
				// Also check if there are different neighbors.
				const oneItem = itemGrid[if (x == 0) x else x - 1][if (y == 0) y else y - 1];
				var hasDifferentItems: bool = false;
				var dx: i32 = -1;
				while (dx <= 0) : (dx += 1) {
					if (x + dx < 0 or x + dx >= 16) continue;
					var dy: i32 = -1;
					while (dy <= 0) : (dy += 1) {
						if (y + dy < 0 or y + dy >= 16) continue;
						const otherItem = itemGrid[@intCast(x + dx)][@intCast(y + dy)];
						heightMap[x][y] = if (otherItem) |item| (if (item.material()) |material| 1 + (4*random.nextFloat(seed) - 2)*material.textureRoughness else 0) else 0;
						if (otherItem != oneItem) {
							hasDifferentItems = true;
						}
					}
				}

				// If there is multiple items at this junction, make it go inward to make embedded parts stick out more:
				if (hasDifferentItems) {
					heightMap[x][y] -= 1;
				}

				// Take into account further neighbors with lower priority:
				dx = -2;
				while (dx <= 1) : (dx += 1) {
					if (x + dx < 0 or x + dx >= 16) continue;
					var dy: i32 = -2;
					while (dy <= 1) : (dy += 1) {
						if (y + dy < 0 or y + dy >= 16) continue;
						const otherItem = itemGrid[@intCast(x + dx)][@intCast(y + dy)];
						const dVec = Vec2f{@as(f32, @floatFromInt(dx)) + 0.5, @as(f32, @floatFromInt(dy)) + 0.5};
						heightMap[x][y] += if (otherItem != null) 1.0/vec.dot(dVec, dVec) else 0;
					}
				}
			}
		}
		return heightMap;
	}

	fn calculateRawLight(heightMap: *const [17][17]f32, pos: [2]u8) f32 {
		const lightTL = heightMap[pos[0] + 1][pos[1] + 1] - heightMap[pos[0]][pos[1]];
		const lightTR = heightMap[pos[0]][pos[1] + 1] - heightMap[pos[0] + 1][pos[1]];
		var light = (lightTL*2 + lightTR)/3; // value of this typically ranges from -7 to 5
		light += 4; // illuminate everything by an amount
		light /= 8; // near-normalize the light value
		return light;
	}

	fn calculateLight(heightMap: *const [17][17]f32, pos: [2]u8) f32 {
		return @max(@min(calculateRawLight(heightMap, pos), 1), 0);
	}

	fn materialAt(materialGrid: *const [16][16]?BaseItemIndex, pos: ?[2]u8) ?Material {
		const p = pos orelse return null;
		const item = materialGrid[p[0]][p[1]] orelse return null;
		return item.material();
	}

	fn neighborCoord(pos: [2]u8, offset: [2]i8) ?[2]u8 {
		const nx = @as(i32, pos[0]) + offset[0];
		const ny = @as(i32, pos[1]) + offset[1];
		if (nx < 0 or nx >= 16 or ny < 0 or ny >= 16) return null;
		return .{@intCast(nx), @intCast(ny)};
	}

	fn tipCornerDirection(materialGrid: *const [16][16]?BaseItemIndex, pos: [2]u8) ?[2]i8 {
		var found: ?[2]i8 = null;
		var count: u32 = 0;
		for (allNeighborOffsets) |offset| {
			if (materialAt(materialGrid, neighborCoord(pos, offset)) != null) {
				count += 1;
				found = offset;
			}
		}

		if (count == 1) {
			const offset = found.?;
			if (offset[0] != 0 and offset[1] != 0) return .{-offset[0], -offset[1]};
			const turnDiagonals: [2][2]i8 = if (offset[0] != 0) .{.{offset[0], -1}, .{offset[0], 1}} else .{.{-1, offset[1]}, .{1, offset[1]}};
			var current = neighborCoord(pos, offset).?;
			while (true) {
				const occ0 = materialAt(materialGrid, neighborCoord(current, turnDiagonals[0])) != null;
				const occ1 = materialAt(materialGrid, neighborCoord(current, turnDiagonals[1])) != null;
				if (occ0 and occ1) return null;
				if (occ0 or occ1) {
					const turn = if (occ0) turnDiagonals[0] else turnDiagonals[1];
					return .{-turn[0], -turn[1]};
				}
				const next = neighborCoord(current, offset) orelse return null;
				if (materialAt(materialGrid, next) == null) return null;
				current = next;
			}
		}

		if (count == 3) {
			for (diagonalOffsets) |d| {
				if (materialAt(materialGrid, neighborCoord(pos, d)) != null and
					materialAt(materialGrid, neighborCoord(pos, .{d[0], 0})) != null and
					materialAt(materialGrid, neighborCoord(pos, .{0, d[1]})) != null)
				{
					return .{-d[0], -d[1]};
				}
			}
		}
		return null;
	}

	fn isOutlinePixel(materialGrid: *const [16][16]?BaseItemIndex, pos: [2]u8) bool {
		for (orthogonalOffsets) |offset| {
			if (materialAt(materialGrid, neighborCoord(pos, offset)) != null) return true;
		}
		for (diagonalOffsets) |offset| {
			const m = neighborCoord(pos, offset) orelse continue;
			if (materialAt(materialGrid, m) == null) continue;
			const corner = tipCornerDirection(materialGrid, m) orelse continue;
			if (corner[0] == -offset[0] and corner[1] == -offset[1]) return true;
		}
		return false;
	}

	fn neighborWeight(offset: [2]i8) f32 {
		return if (offset[0] != 0 and offset[1] != 0) 1.0/@sqrt(2.0) else 1.0;
	}

	fn mostCommonNeighborMaterial(materialGrid: *const [16][16]?BaseItemIndex, heightMap: *const [17][17]f32, pos: [2]u8, offsets: []const [2]i8) ?Material {
		const Tally = struct { item: BaseItemIndex, score: f32, lightWeight: f32 };
		var tallies: main.List(Tally) = .empty;
		defer tallies.deinit(main.stackAllocator);

		outer: for (offsets) |offset| {
			const neighborPos = neighborCoord(pos, offset) orelse continue;
			const item = materialGrid[neighborPos[0]][neighborPos[1]] orelse continue;
			if (item.material() == null) continue;
			const score = neighborWeight(offset);
			const light = calculateRawLight(heightMap, neighborPos);

			for (tallies.items) |*tally| {
				if (tally.item == item) {
					tally.score += score;
					tally.lightWeight += light;
					continue :outer;
				}
			}
			tallies.append(main.stackAllocator, .{.item = item, .score = score, .lightWeight = light});
		}

		var best: ?Tally = null;
		for (tallies.items) |tally| {
			const better = best == null or tally.score > best.?.score or
				(tally.score == best.?.score and tally.lightWeight > best.?.lightWeight) or
				(tally.score == best.?.score and tally.lightWeight == best.?.lightWeight and @backingInt(tally.item) < @backingInt(best.?.item));
			if (better) best = tally;
		}
		return if (best) |b| b.item.material() else null;
	}

	fn findNeighborMaterial(materialGrid: *const [16][16]?BaseItemIndex, heightMap: *const [17][17]f32, pos: [2]u8) ?Material {
		if (!isOutlinePixel(materialGrid, pos)) return null;
		return mostCommonNeighborMaterial(materialGrid, heightMap, pos, &allNeighborOffsets);
	}

	pub fn generate(proceduralItem: *ProceduralItem) void {
		const img = proceduralItem.image;
		for (0..16) |x| {
			for (0..16) |y| {
				const source = proceduralItem.type.pixelSources()[x][y];
				const sourceOverlay = proceduralItem.type.pixelSourcesOverlay()[x][y];
				if (sourceOverlay < 25 and proceduralItem.craftingGrid[sourceOverlay] != null) {
					proceduralItem.materialGrid[x][y] = proceduralItem.craftingGrid[sourceOverlay];
				} else if (source < 25) {
					proceduralItem.materialGrid[x][y] = proceduralItem.craftingGrid[source];
				} else {
					proceduralItem.materialGrid[x][y] = null;
				}
			}
		}

		var seed: u64 = proceduralItem.seed;
		random.scrambleSeed(&seed);

		// Generate a height map, which will be used for lighting calulations.
		const heightMap = generateHeightMap(&proceduralItem.materialGrid, &seed);
		var x: u8 = 0;
		while (x < 16) : (x += 1) {
			var y: u8 = 0;
			while (y < 16) : (y += 1) {
				if (proceduralItem.materialGrid[x][y]) |item| {
					if (item.material()) |material| {
						// Calculate the lighting based on the nearest free space:
						const light = calculateLight(&heightMap, .{x, y});
						const colorIndex: usize = @round(light*@as(f32, @floatFromInt(material.colorPalette.len - 1)));
						img.setRGB(x, y, material.colorPalette[colorIndex]);
					} else {
						img.setRGB(x, y, if ((x ^ y) & 1 == 0) Color{.r = 255, .g = 0, .b = 255, .a = 255} else Color{.r = 0, .g = 0, .b = 0, .a = 255});
					}
				} else if (findNeighborMaterial(&proceduralItem.materialGrid, &heightMap, .{x, y})) |material| {
					const light = calculateLight(&heightMap, .{x, y});
					img.setRGB(x, y, if (light > 0.5) material.outlineColorLight else material.outlineColorShadow);
				} else {
					img.setRGB(x, y, Color{.r = 0, .g = 0, .b = 0, .a = 0});
				}
			}
		}
	}
};

/// Determines the physical properties of a proceduralItem to calculate in-game parameters such as durability and speed.
const procedural_item_physics = struct { // MARK: procedural_item_physics
	/// Determines all the basic properties of the proceduralItem.
	pub fn evaluateProceduralItem(proceduralItem: *ProceduralItem) void {
		proceduralItem.properties = @splat(0);
		var tempModifiers: main.List(Modifier) = .empty;
		defer tempModifiers.deinit(main.stackAllocator);
		for (proceduralItem.type.properties()) |property| {
			if (property.destination == null) continue;
			var sum: f32 = 0;
			var weight: f32 = 0;
			for (0..25) |i| {
				const material = (proceduralItem.craftingGrid[i] orelse continue).material() orelse continue;
				sum += property.weights[i]*material.getProperty(property.source orelse break);
				weight += property.weights[i];
			}
			if (weight == 0) continue;
			switch (property.method) {
				.sum => {},
				.average => {
					sum /= weight;
				},
			}
			sum *= property.resultScale;
			proceduralItem.setProperty(property.destination.?, proceduralItem.getProperty(property.destination.?) + sum);
		}
		if (proceduralItem.getProperty(.damage) < 1) proceduralItem.setProperty(.damage, 1/(2 - proceduralItem.getProperty(.damage)));
		if (proceduralItem.getProperty(.swingSpeed) < 1) proceduralItem.setProperty(.swingSpeed, 1/(2 - proceduralItem.getProperty(.swingSpeed)));
		for (0..25) |i| {
			const material = (proceduralItem.craftingGrid[i] orelse continue).material() orelse continue;
			outer: for (material.modifiers) |newMod| {
				if (!newMod.restriction.satisfied(proceduralItem, @intCast(i%5), @intCast(i/5))) continue;
				for (tempModifiers.items) |*oldMod| {
					if (oldMod.vTable == newMod.vTable) {
						oldMod.* = oldMod.combineModifiers(newMod) orelse continue;
						continue :outer;
					}
				}
				tempModifiers.append(main.stackAllocator, newMod);
			}
		}
		std.sort.insertion(Modifier, tempModifiers.items, {}, struct {
			fn lessThan(_: void, lhs: Modifier, rhs: Modifier) bool {
				return lhs.vTable.priority < rhs.vTable.priority;
			}
		}.lessThan);
		proceduralItem.modifiers = main.globalAllocator.dupe(Modifier, tempModifiers.items);
		for (tempModifiers.items) |mod| {
			mod.changeProceduralItemParametersFlat(proceduralItem);
		}
		for (tempModifiers.items) |mod| {
			mod.changeProceduralItemParametersMult(proceduralItem);
		}
		for (tempModifiers.items) |mod| {
			mod.changeProceduralItemParameters(proceduralItem);
		}

		proceduralItem.setProperty(.damage, @round(10*proceduralItem.getProperty(.damage))/10);
		proceduralItem.setProperty(.swingSpeed, @round(10*proceduralItem.getProperty(.swingSpeed))/10);
		proceduralItem.setProperty(.maxDurability, @round(proceduralItem.getProperty(.maxDurability)));
		if (proceduralItem.getProperty(.maxDurability) < 1) proceduralItem.setProperty(.maxDurability, 1);
		proceduralItem.durability = std.math.lossyCast(u32, proceduralItem.getProperty(.maxDurability));

		if (!checkConnectivity(proceduralItem)) {
			proceduralItem.setProperty(.maxDurability, 0);
			proceduralItem.durability = 1;
		}
		proceduralItem.finishedPropertyEvaluation = true;
	}

	fn checkConnectivity(proceduralItem: *ProceduralItem) bool {
		var gridCellsReached: [16][16]bool = @splat(@splat(false));
		var floodfillQueue = main.utils.CircularBufferQueue(Vec2i).init(main.stackAllocator, 16);
		defer floodfillQueue.deinit();
		outer: for (proceduralItem.materialGrid, 0..) |row, x| {
			for (row, 0..) |entry, y| {
				if (entry != null) {
					floodfillQueue.pushBack(.{@intCast(x), @intCast(y)});
					gridCellsReached[x][y] = true;
					break :outer;
				}
			}
		}
		while (floodfillQueue.popFront()) |pos| {
			for (allNeighborOffsets) |offset| {
				const delta = Vec2i{offset[0], offset[1]};
				const newPos = pos + delta;
				if (newPos[0] < 0 or newPos[0] >= gridCellsReached.len) continue;
				if (newPos[1] < 0 or newPos[1] >= gridCellsReached.len) continue;
				const x: usize = @intCast(newPos[0]);
				const y: usize = @intCast(newPos[1]);
				if (gridCellsReached[x][y]) continue;
				if (proceduralItem.materialGrid[x][y] == null) continue;
				gridCellsReached[x][y] = true;
				floodfillQueue.pushBack(newPos);
			}
		}
		for (proceduralItem.materialGrid, 0..) |row, x| {
			for (row, 0..) |entry, y| {
				if (entry != null and !gridCellsReached[x][y]) {
					return false;
				}
			}
		}
		return true;
	}
};

const SlotInfo = packed struct { // MARK: SlotInfo
	disabled: bool = false,
	optional: bool = false,
};

const PropertyMatrix = struct { // MARK: PropertyMatrix
	source: ?MaterialProperty,
	destination: ?ProceduralItemProperty,
	weights: [25]f32,
	resultScale: f32,
	method: Method,

	const Method = enum {
		average,
		sum,

		fn fromString(string: []const u8) ?Method {
			return std.meta.stringToEnum(Method, string) orelse {
				std.log.err("Couldn't find property matrix method {s}.", .{string});
				return null;
			};
		}
	};
};

pub const ProceduralItemTypeIndex = enum(u16) {
	_,

	const ProceduralItemTypeIterator = struct {
		i: u16 = 0,

		pub fn next(self: *ProceduralItemTypeIterator) ?ProceduralItemTypeIndex {
			if (self.i >= proceduralItemTypeList.items.len) return null;
			defer self.i += 1;
			return @fromBackingInt(self.i);
		}
	};

	pub fn toBytes(self: ProceduralItemTypeIndex, writer: *BinaryWriter) void {
		writer.writeEnum(ProceduralItemTypeIndex, self);
	}

	pub fn fromBytes(reader: *BinaryReader) !ProceduralItemTypeIndex {
		const result = try reader.readEnum(ProceduralItemTypeIndex);
		if (@backingInt(result) >= proceduralItemTypeList.items.len) return error.InvalidEnumTag;
		return result;
	}

	pub fn iterator() ProceduralItemTypeIterator {
		return .{};
	}
	pub fn fromId(_id: []const u8) ?ProceduralItemTypeIndex {
		return proceduralItemTypeIdToIndex.get(_id);
	}
	pub fn id(self: ProceduralItemTypeIndex) []const u8 {
		return proceduralItemTypeList.items[@backingInt(self)].id;
	}
	pub fn tags(self: ProceduralItemTypeIndex) []const Tag {
		return proceduralItemTypeList.items[@backingInt(self)].tags;
	}
	pub fn properties(self: ProceduralItemTypeIndex) []const PropertyMatrix {
		return proceduralItemTypeList.items[@backingInt(self)].properties;
	}
	pub fn slotInfos(self: ProceduralItemTypeIndex) *const [25]SlotInfo {
		return &proceduralItemTypeList.items[@backingInt(self)].slotInfos;
	}
	pub fn pixelSources(self: ProceduralItemTypeIndex) *const [16][16]u8 {
		return &proceduralItemTypeList.items[@backingInt(self)].pixelSources;
	}
	pub fn pixelSourcesOverlay(self: ProceduralItemTypeIndex) *const [16][16]u8 {
		return &proceduralItemTypeList.items[@backingInt(self)].pixelSourcesOverlay;
	}
};

pub const ProceduralItemType = struct { // MARK: ProceduralItemType
	id: []const u8,
	tags: []main.Tag,
	properties: []PropertyMatrix,
	slotInfos: [25]SlotInfo,
	pixelSources: [16][16]u8,
	pixelSourcesOverlay: [16][16]u8,
};

pub const ProceduralItemProperty = enum(u32) {
	damage,
	maxDurability,
	/// how long it takes before the next swing happens
	swingSpeed,

	pub fn fromString(string: []const u8) ?ProceduralItemProperty {
		return std.meta.stringToEnum(ProceduralItemProperty, string) orelse {
			std.log.err("Couldn't find procedural Item property {s}.", .{string});
			return null;
		};
	}
};

pub const ProceduralItem = struct { // MARK: ProceduralItem
	const craftingGridSize = 25;
	const CraftingGridMask = @Int(.unsigned, craftingGridSize);

	craftingGrid: [craftingGridSize]?BaseItemIndex,
	materialGrid: [16][16]?BaseItemIndex,
	modifiers: []Modifier,
	tooltip: main.ListManaged(u8),
	image: graphics.Image,
	texture: ?graphics.Texture,
	seed: u32,
	type: ProceduralItemTypeIndex,
	finishedPropertyEvaluation: bool = false,

	properties: [@typeInfo(ProceduralItemProperty).@"enum".field_names.len]f32 = @splat(0),

	durability: u32,

	///  Where the player holds the procedural Item.
	handlePosition: Vec2f,
	/// Moment of inertia relative to the handle.
	inertiaHandle: f32,

	/// Where the procedural Item rotates around when being thrown.
	centerOfMass: Vec2f,
	/// Moment of inertia relative to the center of mass.
	inertiaCenterOfMass: f32,

	pub fn init() *ProceduralItem {
		const self = main.globalAllocator.create(ProceduralItem);
		self.image = graphics.Image.init(main.globalAllocator, 16, 16);
		self.texture = null;
		self.tooltip = .init(main.globalAllocator);
		return self;
	}

	pub fn deinit(self: *const ProceduralItem) void {
		// TODO: This is leaking textures!
		// if(self.texture) |texture| {
		// texture.deinit();
		// }
		self.image.deinit(main.globalAllocator);
		self.tooltip.deinit();
		main.globalAllocator.free(self.modifiers);
		main.globalAllocator.destroy(self);
	}

	pub fn clone(self: *const ProceduralItem) *ProceduralItem {
		const result = main.globalAllocator.create(ProceduralItem);
		result.* = .{
			.craftingGrid = self.craftingGrid,
			.materialGrid = self.materialGrid,
			.modifiers = main.globalAllocator.dupe(Modifier, self.modifiers),
			.tooltip = .init(main.globalAllocator),
			.image = graphics.Image.init(main.globalAllocator, self.image.width, self.image.height),
			.texture = null,
			.seed = self.seed,
			.type = self.type,
			.properties = self.properties,
			.durability = self.durability,
			.handlePosition = self.handlePosition,
			.inertiaHandle = self.inertiaHandle,
			.centerOfMass = self.centerOfMass,
			.inertiaCenterOfMass = self.inertiaCenterOfMass,
		};
		@memcpy(result.image.imageData, self.image.imageData);
		return result;
	}

	fn initFromCraftingGrid(craftingGrid: [25]?BaseItemIndex, seed: u32, typ: ProceduralItemTypeIndex) *ProceduralItem {
		const self = init();
		self.seed = seed;
		self.craftingGrid = craftingGrid;
		self.type = typ;
		// Produce the procedural Item and its textures:
		// The material grid, which comes from texture generation, is needed on both server and client, to generate the procedural item properties.
		texture_generator.generate(self);
		procedural_item_physics.evaluateProceduralItem(self);
		return self;
	}

	pub fn initFromInventory(inventory: Inventory) ?*ProceduralItem {
		std.debug.assert(inventory.source == .workbench);
		const slotInfos = inventory.source.workbench.proceduralItemIndex.slotInfos();
		var availableItems: [25]?main.items.BaseItemIndex = undefined;

		for (0..25) |i| {
			if (inventory._items[i].item == .baseItem) {
				availableItems[i] = inventory._items[i].item.baseItem;
			} else {
				if (!slotInfos[i].optional and !slotInfos[i].disabled) {
					return null;
				}
				availableItems[i] = null;
			}
		}
		var hash = std.hash.Crc32.init();
		for (availableItems) |item| {
			if (item != null) {
				hash.update(item.?.id());
			} else {
				hash.update("none");
			}
		}
		return initFromCraftingGrid(availableItems, hash.final(), inventory.source.workbench.proceduralItemIndex);
	}

	pub fn initFromZon(zon: ZonElement) *ProceduralItem {
		const self = initFromCraftingGrid(extractItemsFromZon(zon.getChild("grid")), zon.get(u32, "seed") orelse 0, ProceduralItemTypeIndex.fromId(zon.get([]const u8, "type") orelse "cubyz:pickaxe") orelse blk: {
			std.log.err("Couldn't find procedural item with type {s}. Replacing it with cubyz:pickaxe", .{zon.get([]const u8, "type") orelse "cubyz:pickaxe"});
			break :blk ProceduralItemTypeIndex.fromId("cubyz:pickaxe") orelse @panic("cubyz:pickaxe procedural item not found. Did you load the game with the correct assets?");
		});
		self.durability = zon.get(u32, "durability") orelse std.math.lossyCast(u32, self.getProperty(.maxDurability));
		return self;
	}

	fn extractItemsFromZon(zonArray: ZonElement) [craftingGridSize]?BaseItemIndex {
		var items: [craftingGridSize]?BaseItemIndex = undefined;
		for (&items, 0..) |*item, i| {
			item.* = .fromId(zonArray.getAtIndex([]const u8, i, "null"));
			if (item.* != null and item.*.?.material() == null) item.* = null;
		}
		return items;
	}

	pub fn save(self: *const ProceduralItem, allocator: NeverFailingAllocator) ZonElement {
		const zonObject = ZonElement.initObject(allocator);
		const zonArray = ZonElement.initArray(allocator);
		for (self.craftingGrid) |nullableItem| {
			if (nullableItem) |item| {
				zonArray.array.append(.{.string = item.id()});
			} else {
				zonArray.array.append(.null);
			}
		}
		zonObject.put("grid", zonArray);
		zonObject.put("durability", self.durability);
		zonObject.put("seed", self.seed);
		zonObject.put("type", self.type.id());
		return zonObject;
	}

	pub fn fromBytes(reader: *BinaryReader) !*ProceduralItem {
		const durability = try reader.readInt(u32);
		const seed = try reader.readInt(u32);
		const typ = try reader.readEnum(ProceduralItemTypeIndex);

		var craftingGridMask = try reader.readInt(CraftingGridMask);
		var craftingGrid: [craftingGridSize]?BaseItemIndex = @splat(null);

		while (craftingGridMask != 0) {
			const i = @ctz(craftingGridMask);
			craftingGridMask &= ~(@as(CraftingGridMask, 1) << @intCast(i));
			craftingGrid[i] = try reader.readEnum(BaseItemIndex);
		}
		const self = initFromCraftingGrid(craftingGrid, seed, typ);

		self.durability = durability;
		return self;
	}

	pub fn toBytes(self: ProceduralItem, writer: *BinaryWriter) void {
		writer.writeInt(u32, self.durability);
		writer.writeInt(u32, self.seed);
		writer.writeEnum(ProceduralItemTypeIndex, self.type);

		var craftingGridMask: CraftingGridMask = 0;
		for (0..craftingGridSize) |i| {
			if (self.craftingGrid[i] != null) {
				craftingGridMask |= @as(CraftingGridMask, 1) << @intCast(i);
			}
		}
		writer.writeInt(CraftingGridMask, craftingGridMask);

		for (0..craftingGridSize) |i| {
			if (self.craftingGrid[i]) |baseItem| {
				writer.writeEnum(BaseItemIndex, baseItem);
			}
		}
	}

	pub fn hashCode(self: ProceduralItem) u32 {
		var hash: u32 = 0;
		for (self.craftingGrid) |nullItem| {
			if (nullItem) |item| {
				hash = 33*%hash +% item.material().?.hashCode();
			}
		}
		return hash;
	}

	pub fn getItemAt(self: *const ProceduralItem, x: i32, y: i32) ?BaseItemIndex {
		if (x < 0 or x >= 5) return null;
		if (y < 0 or y >= 5) return null;
		return self.craftingGrid[@intCast(x + y*5)];
	}

	pub fn getProperty(self: *ProceduralItem, prop: ProceduralItemProperty) f32 {
		return self.properties[@backingInt(prop)];
	}

	pub fn setProperty(self: *ProceduralItem, prop: ProceduralItemProperty, value: f32) void {
		std.debug.assert(!self.finishedPropertyEvaluation);
		self.properties[@backingInt(prop)] = value;
	}

	fn getTexture(self: *ProceduralItem) graphics.Texture {
		if (self.texture == null) {
			self.texture = graphics.Texture.initFromImage(self.image);
		}
		return self.texture.?;
	}

	fn getTooltip(self: *ProceduralItem) []const u8 {
		self.tooltip.clearRetainingCapacity();
		self.tooltip.print(
			\\{s}
			\\{d:.1} swings/s
			\\Damage: {d:.1}
			\\Durability: {}/{}
		, .{
			self.type.id(),
			self.getProperty(.swingSpeed),
			self.getProperty(.damage),
			self.durability,
			std.math.lossyCast(u32, self.getProperty(.maxDurability)),
		});
		if (self.modifiers.len != 0) {
			self.tooltip.appendSlice("\nModifiers:\n");
			for (self.modifiers) |modifier| {
				modifier.printTooltip(&self.tooltip);
				self.tooltip.appendSlice("§\n");
			}
			_ = self.tooltip.pop();
		}
		return self.tooltip.items;
	}

	pub fn hasTag(self: *ProceduralItem, tag: Tag) bool {
		for (self.type.tags()) |proceduralItemTag| {
			if (proceduralItemTag == tag) return true;
		}
		return false;
	}

	pub fn isEffectiveOn(self: *ProceduralItem, block: Block) bool {
		for (block.tags()) |tag| {
			if (self.hasTag(tag)) return true;
		}
		return false;
	}

	pub fn getBlockDamage(self: *ProceduralItem, block: Block) f32 {
		var damage = self.getProperty(.damage);
		for (self.modifiers) |modifier| {
			damage = modifier.changeBlockDamage(damage, block);
		}
		if (self.isEffectiveOn(block)) {
			return damage;
		}
		return main.game.player.defaultBlockDamage;
	}

	pub fn onUseReturnBroken(self: *ProceduralItem) bool {
		self.durability -|= 1;
		return self.durability == 0;
	}

	pub fn canPutIntoWorkbenchCallback(source: Inventory.Source, item: Item, slot: usize) bool {
		if (source.workbench.proceduralItemIndex.slotInfos()[slot].disabled) return false;
		return switch (item) {
			.null => true,
			.baseItem => |baseItem| baseItem.material() != null,
			.proceduralItem => false,
		};
	}
};

const ItemType = enum(u7) {
	baseItem,
	proceduralItem,
	null,
};

pub const Item = union(ItemType) { // MARK: Item
	baseItem: BaseItemIndex,
	proceduralItem: *ProceduralItem,
	null: void,

	pub fn init(zon: ZonElement) !Item {
		if (BaseItemIndex.fromId(zon.get([]const u8, "item") orelse "null")) |baseItem| {
			return Item{.baseItem = baseItem};
		} else {
			const proceduralItemZon = zon.getChild("tool");
			if (proceduralItemZon != .object) return error.ItemNotFound;
			return Item{.proceduralItem = ProceduralItem.initFromZon(proceduralItemZon)};
		}
	}

	pub fn deinit(self: Item) void {
		switch (self) {
			.baseItem, .null => {},
			.proceduralItem => |_proceduralItem| {
				_proceduralItem.deinit();
			},
		}
	}

	pub fn clone(self: Item) Item {
		switch (self) {
			.baseItem, .null => return self,
			.proceduralItem => |proceduralItem| {
				return .{.proceduralItem = proceduralItem.clone()};
			},
		}
	}

	pub fn stackSize(self: Item) u16 {
		switch (self) {
			.baseItem => |_baseItem| {
				return _baseItem.stackSize();
			},
			.proceduralItem => {
				return 1;
			},
			.null => {
				return 0;
			},
		}
	}

	pub fn insertIntoZon(self: Item, allocator: NeverFailingAllocator, zonObject: ZonElement) void {
		switch (self) {
			.baseItem => |_baseItem| {
				zonObject.put("item", _baseItem.id());
			},
			.proceduralItem => |_proceduralItem| {
				zonObject.put("tool", _proceduralItem.save(allocator));
			},
			.null => unreachable,
		}
	}

	pub fn fromBytes(reader: *BinaryReader) !Item {
		const typ = try reader.readEnum(ItemType);
		switch (typ) {
			.baseItem => {
				const index = try reader.readEnum(BaseItemIndex);
				return .{.baseItem = itemDeduplicationMap[@backingInt(index)]};
			},
			.proceduralItem => {
				return .{.proceduralItem = try ProceduralItem.fromBytes(reader)};
			},
			.null => return error.UnexpectedItemType, // null should be handled at the call-site
		}
	}

	pub fn toBytes(self: Item, writer: *BinaryWriter) void {
		writer.writeEnum(ItemType, self);
		switch (self) {
			.baseItem => writer.writeEnum(BaseItemIndex, self.baseItem),
			.proceduralItem => |proceduralItem| proceduralItem.toBytes(writer),
			.null => unreachable,
		}
	}

	pub fn getTexture(self: Item) ItemTexture {
		return switch (self) {
			.baseItem => |_baseItem| _baseItem.getTexture(),
			.proceduralItem => |_proceduralItem| .{.black = _proceduralItem.getTexture(), .white = null},
			.null => unreachable,
		};
	}

	pub fn id(self: Item) ?[]const u8 {
		switch (self) {
			.proceduralItem => |proceduralItem| {
				return proceduralItem.type.id();
			},
			.baseItem => |item| {
				return item.id();
			},
			.null => return null,
		}
	}

	pub fn getTooltip(self: Item) ?[]const u8 {
		switch (self) {
			.baseItem => |_baseItem| {
				return _baseItem.getTooltip();
			},
			.proceduralItem => |_proceduralItem| {
				return _proceduralItem.getTooltip();
			},
			.null => return null,
		}
	}

	pub fn getImage(self: Item) graphics.Image {
		switch (self) {
			.baseItem => |_baseItem| {
				return _baseItem.image();
			},
			.proceduralItem => |_proceduralItem| {
				return _proceduralItem.image;
			},
			.null => unreachable,
		}
	}

	pub fn hashCode(self: Item) u32 {
		return switch (self) {
			.null => unreachable,
			inline else => |item| item.hashCode(),
		};
	}

	pub fn render(self: Item, currentFrame: *graphics.vulkan.Frame, pos: Vec2f, slotSize: Vec2f, border: f32) void {
		self.getTexture().render(currentFrame, pos + @as(Vec2f, @splat(border)), slotSize - @as(Vec2f, @splat(2*border)));

		if (self == .proceduralItem) {
			const proceduralItem = self.proceduralItem;
			const durabilityPercentage = @as(f32, @floatFromInt(proceduralItem.durability))/proceduralItem.getProperty(.maxDurability);

			if (durabilityPercentage < 1) {
				const width = durabilityPercentage*(slotSize[0] - 2*border);
				{
					const oldColor = graphics.draw.setColor(0xff000000);
					defer graphics.draw.restoreColor(oldColor);
					graphics.draw.rect(currentFrame, pos + Vec2f{border, 15*(slotSize[1] - border)/16.0}, .{slotSize[0] - 2*border, (slotSize[1] - 2*border)/16.0});
				}

				const red = std.math.lossyCast(u8, (2 - durabilityPercentage*2)*255);
				const green = std.math.lossyCast(u8, durabilityPercentage*2*255);

				{
					const oldColor = graphics.draw.setColor(0xff000000 | (@as(u32, red) << 16) | (@as(u32, green) << 8));
					defer graphics.draw.restoreColor(oldColor);
					graphics.draw.rect(currentFrame, pos + Vec2f{border, 15*(slotSize[1] - border)/16.0}, .{width, (slotSize[1] - 2*border)/16.0});
				}
			}
		}
	}
};

pub const ItemStack = struct { // MARK: ItemStack
	item: Item = .null,
	amount: u16 = 0,

	pub fn load(zon: ZonElement) !ItemStack {
		return .{
			.item = try Item.init(zon),
			.amount = zon.get(u16, "amount") orelse return error.InvalidAmount,
		};
	}

	pub fn deinit(self: *ItemStack) void {
		self.item.deinit();
	}

	pub fn clone(self: *const ItemStack) ItemStack {
		return .{
			.item = self.item.clone(),
			.amount = self.amount,
		};
	}

	pub fn empty(self: *const ItemStack) bool {
		return self.amount == 0;
	}

	pub fn storeToZon(self: *const ItemStack, allocator: NeverFailingAllocator, zonObject: ZonElement) void {
		if (self.item != .null) {
			self.item.insertIntoZon(allocator, zonObject);
			zonObject.put("amount", self.amount);
		}
	}

	pub fn fromBytes(reader: *BinaryReader) !ItemStack {
		const amount = try reader.readVarInt(u16);
		if (amount == 0) {
			return .{};
		}
		const item = try Item.fromBytes(reader);
		return .{
			.item = item,
			.amount = amount,
		};
	}

	pub fn toBytes(self: *const ItemStack, writer: *BinaryWriter) void {
		if (self.item != .null) {
			writer.writeVarInt(u16, self.amount);
			self.item.toBytes(writer);
		} else {
			writer.writeVarInt(u16, 0);
		}
	}
};

pub const Recipe = struct { // MARK: Recipe
	sourceItems: []BaseItemIndex,
	sourceAmounts: []u16,
	resultItem: BaseItemIndex,
	resultAmount: u16,
	craftingTags: []const Tag,

	fn getValidRecipe(self: Recipe) error{Invalid}!*Recipe {
		outer: for (main.items.getRecipes()) |*recipe| {
			if (recipe.resultItem != self.resultItem) continue;
			if (recipe.resultAmount != self.resultAmount) continue;
			if (recipe.sourceItems.len != self.sourceItems.len) continue;
			if (recipe.craftingTags.len != self.craftingTags.len) continue;
			for (recipe.sourceItems, recipe.sourceAmounts, self.sourceItems, self.sourceAmounts) |recipeItem, recipeAmount, selfItem, selfAmount| {
				if (recipeItem != selfItem) continue :outer;
				if (recipeAmount != selfAmount) continue :outer;
			}
			for (recipe.craftingTags, self.craftingTags) |recipeCraftingTag, selfCraftingTag| {
				if (recipeCraftingTag != selfCraftingTag) continue :outer;
			}
			return recipe;
		}
		return error.Invalid;
	}

	pub fn toBytes(self: *const Recipe, writer: *BinaryWriter) void {
		writer.writeEnum(BaseItemIndex, self.resultItem);
		writer.writeVarInt(u16, self.resultAmount);
		writer.writeVarInt(usize, self.sourceItems.len);
		for (self.sourceItems, self.sourceAmounts) |item, amount| {
			writer.writeEnum(BaseItemIndex, item);
			writer.writeVarInt(u16, amount);
		}
		writer.writeVarInt(usize, self.craftingTags.len);
		for (self.craftingTags) |tag| {
			writer.writeSliceWithSize(tag.getName());
		}
	}

	pub fn fromBytes(reader: *BinaryReader) !*Recipe {
		const resultItem = try reader.readEnum(BaseItemIndex);
		const resultAmount = try reader.readVarInt(u16);
		const sourceCount = try reader.readVarInt(usize);

		var sourceItems: main.List(BaseItemIndex) = .initCapacity(main.stackAllocator, @min(256, sourceCount));
		defer sourceItems.deinit(main.stackAllocator);
		var sourceAmounts: main.List(u16) = .initCapacity(main.stackAllocator, @min(256, sourceCount));
		defer sourceAmounts.deinit(main.stackAllocator);

		while (reader.remaining.len > 0 and sourceItems.items.len < sourceCount) {
			sourceItems.append(main.stackAllocator, try reader.readEnum(BaseItemIndex));
			sourceAmounts.append(main.stackAllocator, try reader.readVarInt(u16));
		}

		const tagCount = try reader.readVarInt(usize);
		var craftingTagTypes: main.List(Tag) = .initCapacity(main.stackAllocator, @min(256, tagCount));
		defer craftingTagTypes.deinit(main.stackAllocator);

		while (craftingTagTypes.items.len < tagCount) {
			craftingTagTypes.append(main.stackAllocator, Tag.get(try reader.readSliceWithSize()) orelse return error.invalidTag);
		}

		return getValidRecipe(.{.sourceItems = sourceItems.items, .sourceAmounts = sourceAmounts.items, .resultItem = resultItem, .resultAmount = resultAmount, .craftingTags = craftingTagTypes.items});
	}
};

var proceduralItemTypeList: List(ProceduralItemType) = .empty;
var proceduralItemTypeIdToIndex: std.StringHashMapUnmanaged(ProceduralItemTypeIndex) = .{};

var reverseIndices: std.StringHashMapUnmanaged(BaseItemIndex) = .{};
var modifiers: std.StringHashMapUnmanaged(*const Modifier.VTable) = .{};
var modifierRestrictions: std.StringHashMapUnmanaged(*const ModifierRestriction.VTable) = .{};
pub var itemListSize: u16 = 0;
pub var itemList: [65536]BaseItem = undefined;

// Due to migrations multiple indices can map to the same item. This must be resolved during inventory loading using this map.
var itemDeduplicationMap: [65536]BaseItemIndex = undefined;

var recipeList: main.ListManaged(Recipe) = .init(main.worldArena);

pub fn hasRegistered(id: []const u8) bool {
	return reverseIndices.contains(id);
}

pub fn hasRegisteredProceduralItem(id: []const u8) bool {
	return proceduralItemTypeIdToIndex.contains(id);
}

pub fn iterator() std.StringHashMap(BaseItemIndex).ValueIterator {
	return reverseIndices.valueIterator();
}

pub fn getRecipes() []Recipe {
	return recipeList.items;
}

pub fn globalInit(headless: bool) void {
	proceduralItemTypeIdToIndex = .{};

	itemListSize = 0;
	inline for (@typeInfo(modifierList).@"struct".decl_names) |decl| {
		const ModifierStruct: type = @field(modifierList, decl);
		modifiers.put(main.globalArena.allocator, decl, &Modifier.VTable.initFromModifierStruct(ModifierStruct)) catch unreachable;
	}
	inline for (@typeInfo(modifierRestrictionList).@"struct".decl_names) |decl| {
		const ModifierRestrictionStruct = @field(modifierRestrictionList, decl);
		modifierRestrictions.put(main.globalArena.allocator, decl, &.{
			.satisfied = comptime main.meta.castFunctionSelfToAnyopaque(ModifierRestrictionStruct.satisfied),
			.loadFromZon = comptime main.meta.castFunctionReturnToAnyopaque(ModifierRestrictionStruct.loadFromZon),
			.printTooltip = comptime main.meta.castFunctionSelfToAnyopaque(ModifierRestrictionStruct.printTooltip),
		}) catch unreachable;
	}
	Inventory.client.init();

	if (!headless) block_texture.init();
	if (!headless) ItemTexture.globalInit();
}

pub fn globalDeinit(headless: bool) void {
	Inventory.client.deinit();
	if (!headless) block_texture.deinit();
	if (!headless) ItemTexture.globalDeinit();
}

pub fn reset() void {
	for (itemList[0..itemListSize]) |item| {
		if (item.texture) |tex| tex.deinit();
	}
	proceduralItemTypeList = .empty;
	proceduralItemTypeIdToIndex = .{};
	reverseIndices = .{};
	recipeList.clearAndFree();
	itemListSize = 0;
}

pub fn register(_: []const u8, texturePath: []const u8, replacementTexturePath: []const u8, colorTexturePath: []const u8, colorReplacementTexturePath: []const u8, id: []const u8, zon: ZonElement) *BaseItem {
	const newItem = &itemList[itemListSize];
	defer itemListSize += 1;

	newItem.init(main.worldArena, texturePath, replacementTexturePath, colorTexturePath, colorReplacementTexturePath, id, zon);
	const result = reverseIndices.getOrPut(main.worldArena.allocator, newItem.id) catch unreachable;
	if (!result.found_existing) {
		result.value_ptr.* = @fromBackingInt(itemListSize);
	}
	itemDeduplicationMap[itemListSize] = result.value_ptr.*;

	std.log.debug("Registered item: {d: >5} '{s}'", .{itemListSize, id});
	return newItem;
}

fn loadPixelSources(assetFolder: []const u8, id: []const u8, layerPostfix: []const u8, pixelSources: *[16][16]u8) void {
	var split = std.mem.splitScalar(u8, id, ':');
	const mod = split.first();
	const proceduralItem = split.rest();
	const path = main.stackAllocator.print("{s}/{s}/tools/{s}{s}.png", .{assetFolder, mod, proceduralItem, layerPostfix});
	defer main.stackAllocator.free(path);
	const image = main.graphics.Image.readFromFile(main.stackAllocator, path, .{.orientation = .openGl}) catch |err| blk: {
		if (err != error.FileNotFound) {
			std.log.err("Error while reading procedural item image '{s}': {s}", .{path, @errorName(err)});
		}
		const replacementPath = main.stackAllocator.print("assets/{s}/tools/{s}{s}.png", .{mod, proceduralItem, layerPostfix});
		defer main.stackAllocator.free(replacementPath);
		break :blk main.graphics.Image.readFromFile(main.stackAllocator, replacementPath, .{.orientation = .openGl}) catch |err2| {
			if (layerPostfix.len == 0 or err2 != error.FileNotFound) {
				std.log.err("Error while reading procedural item image. Tried '{s}' and '{s}': {s}", .{path, replacementPath, @errorName(err2)});
			}
			break :blk main.graphics.Image.emptyImage;
		};
	};
	defer image.deinit(main.stackAllocator);
	if ((image.width != 16 or image.height != 16) and image.imageData.ptr != main.graphics.Image.emptyImage.imageData.ptr) {
		std.log.err("Truncating image for {s} with incorrect dimensions. Should be 16×16.", .{id});
	}
	for (0..16) |x| {
		for (0..16) |y| {
			const color = if (image.width != 0 and image.height != 0) image.getRGB(@min(image.width - 1, x), image.height - 1 - @min(image.height - 1, y)) else main.graphics.Color{.r = 0, .g = 0, .b = 0, .a = 0};
			pixelSources[x][y] = blk: {
				if (color.a == 0) break :blk 255;
				const xPos = color.r/52;
				const yPos = color.b/52;
				break :blk xPos + 5*yPos;
			};
		}
	}
}

pub fn registerProceduralItem(assetFolder: []const u8, id: []const u8, zon: ZonElement) void {
	var slotInfos: [25]SlotInfo = @splat(.{});
	for (zon.getChild("disabled").toSlice(), 0..) |zonDisabled, i| {
		if (i >= 25) {
			std.log.err("disabled array of {s} has too many entries", .{id});
			break;
		}
		slotInfos[i].disabled = (zonDisabled.as(usize) orelse 0) != 0;
	}
	for (zon.getChild("optional").toSlice(), 0..) |zonDisabled, i| {
		if (i >= 25) {
			std.log.err("disabled array of {s} has too many entries", .{id});
			break;
		}
		slotInfos[i].optional = (zonDisabled.as(usize) orelse 0) != 0;
	}
	var parameterMatrices: main.List(PropertyMatrix) = .empty;
	defer parameterMatrices.deinit(main.stackAllocator);
	for (zon.getChild("parameters").toSlice()) |paramZon| {
		const val = parameterMatrices.addOne(main.stackAllocator);
		val.source = MaterialProperty.fromString(paramZon.get([]const u8, "source") orelse "not specified");
		val.destination = ProceduralItemProperty.fromString(paramZon.get([]const u8, "destination") orelse "not specified");
		val.resultScale = paramZon.get(f32, "factor") orelse 1.0;
		val.method = PropertyMatrix.Method.fromString(paramZon.get([]const u8, "method") orelse "not specified") orelse .sum;
		const matrixZon = paramZon.getChild("matrix");
		var total_weight: f32 = 0.0;
		for (0..25) |i| {
			val.weights[i] = matrixZon.getAtIndex(f32, i, 0.0);
		}
		for (0..25) |i| {
			total_weight += val.weights[i];
		}
		for (0..25) |i| {
			if (val.weights[i] != 0x0) {
				val.weights[i] /= total_weight;
			}
		}
	}
	var pixelSources: [16][16]u8 = undefined;
	loadPixelSources(assetFolder, id, "", &pixelSources);
	var pixelSourcesOverlay: [16][16]u8 = undefined;
	loadPixelSources(assetFolder, id, "_overlay", &pixelSourcesOverlay);

	const idDupe = main.worldArena.dupe(u8, id);
	proceduralItemTypeList.append(main.worldArena, .{
		.id = idDupe,
		.tags = Tag.loadTagsFromZon(main.worldArena, zon.getChild("tags")),
		.slotInfos = slotInfos,
		.properties = main.worldArena.dupe(PropertyMatrix, parameterMatrices.items),
		.pixelSources = pixelSources,
		.pixelSourcesOverlay = pixelSourcesOverlay,
	});
	proceduralItemTypeIdToIndex.put(main.worldArena.allocator, idDupe, @fromBackingInt(@intCast(proceduralItemTypeList.items.len - 1))) catch unreachable;

	std.log.debug("Registered procedural item: '{s}'", .{id});
}

pub fn registerRecipes(zon: ZonElement) void {
	for (zon.toSlice()) |recipeZon| {
		recipes.parseRecipe(recipeZon, &recipeList) catch |err| {
			const recipeString = recipeZon.toString(main.stackAllocator);
			defer main.stackAllocator.free(recipeString);
			std.log.err("Skipping recipe with error {s}:\n{s}", .{@errorName(err), recipeString});
			continue;
		};
	}
}
