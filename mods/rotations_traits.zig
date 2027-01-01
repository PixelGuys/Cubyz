pub const @"cubyz:rotations_traits/_default" = @import("cubyz/rotations_traits/_default.zig");

pub const implementations = struct {
	pub const @"cubyz:branch" = .{
		@import("cubyz/rotations_traits/cubyz/branch.zig"),
	};
};

pub const Traits = struct {
	rotateZ: *const fn (data: u16, angle: @import("main").rotation.Degrees) u16 = @"cubyz:rotations_traits/_default".rotateZ,
};
