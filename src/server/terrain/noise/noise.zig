/// Like fractal_noise, except in 3D and it generates values on demand and caches results, instead of generating everything at once.
pub const CachedFractalNoise3D = @import("CachedFractalNoise3D.zig");

/// Like fractal_noise, except in 1D.
pub const fractal_noise_1d = @import("fractal_noise_1d.zig");

/// Like fractal_noise, except in 3D.
pub const fractal_noise_3d = @import("fractal_noise_3d.zig");

/// Uses a recursive subdivision algorithm to generate a noise map.
pub const fractal_noise = @import("fractal_noise.zig");

/// Like fractal_noise, except it generates values on demand and caches results, instead of generating everything at once.
pub const CachedFractalNoise = @import("CachedFractalNoise.zig");

/// The same as fractal noise, but uses random weigths during interpolation phase.
/// This generates a rough terrain with some cliffs.
pub const randomly_weighted_fractal_noise = @import("randomly_weighted_fractal_noise.zig");

/// Blue noise (aka Poisson Disk Sampling) is a pattern that ensures that all points have a minimum distance towards their neigbors.
/// This contains a static blue noise pattern that is calculated once and then used everywhere around the world. because it is so big the player will never notice issues.
pub const blue_noise = @import("blue_noise.zig");

pub const perlin_noise = @import("perlin_noise.zig");

pub const value_noise = @import("value_noise.zig");
