const std = @import("std");

const main = @import("main");
const utils = main.utils;

const c = @import("c");

pub const music_tracks = @import("audio/music_tracks.zig");

const StbVorbisErrorEnum = enum(c_int) {
	unknown_error = -1,
	no_error = 0,
	need_more_data = 1,
	invalid_api_mixing = 2,
	outofmem = 3,
	feature_not_supported = 4,
	too_many_channels = 5,
	file_open_failure = 6,
	seek_without_length = 7,
	unexpected_eof = 10,
	seek_invalid = 11,
	invalid_setup = 20,
	invalid_stream = 21,
	missing_capture_pattern = 30,
	invalid_stream_structure_version = 31,
	continued_packet_flag_invalid = 32,
	incorrect_stream_serial_number = 33,
	invalid_first_page = 34,
	bad_packet_type = 35,
	cant_find_last_page = 36,
	seek_failed = 37,
	ogg_skeleton_not_supported = 38,
};

pub fn getStbVorbisError(result: c_int) StbVorbisErrorEnum {
	const resultEnum = std.enums.fromInt(StbVorbisErrorEnum, result) orelse {
		std.log.err("Encountered an STB Vorbis error with unknown error code {}", .{result});
		return .unknown_error;
	};

	return resultEnum;
}

fn handleError(miniaudioError: c.ma_result) !void {
	if (miniaudioError != c.MA_SUCCESS) {
		std.log.err("miniaudio error: {s}", .{c.ma_result_description(miniaudioError)});
		return error.miniaudioError;
	}
}

const AudioData = struct { // MARK: AudioData
	audioId: []const u8,
	data: []f32 = &.{},
	references: std.atomic.Value(u32) = .init(1),

	fn open_vorbis_file_by_id(id: []const u8, subPath: []const u8) ?*c.stb_vorbis {
		const colonIndex = std.mem.indexOfScalar(u8, id, ':') orelse {
			std.log.err("Invalid music id: {s}. Must be addon:file_name", .{id});
			return null;
		};
		const addon = id[0..colonIndex];
		const fileName = id[colonIndex + 1 ..];
		const path1 = main.stackAllocator.printSentinel("assets/{s}/{s}/{s}.ogg", .{addon, subPath, fileName}, 0);
		defer main.stackAllocator.free(path1);
		var err1: c_int = 0;
		if (c.stb_vorbis_open_filename(path1.ptr, &err1, null)) |ogg_stream| return ogg_stream;

		const path2 = main.stackAllocator.printSentinel("{s}/serverAssets/{s}/{s}/{s}.ogg", .{main.files.cubyzDirStr(), addon, subPath, fileName}, 0);
		defer main.stackAllocator.free(path2);
		var err2: c_int = 0;
		if (c.stb_vorbis_open_filename(path2.ptr, &err2, null)) |ogg_stream| return ogg_stream;
		if (@import("build_options").fontOnly and std.mem.eql(u8, subPath, "music") and getStbVorbisError(err1) == .file_open_failure and getStbVorbisError(err2) == .file_open_failure) return null;
		std.log.err("Couldn't handle or find audio file. ID: \"{s}\". Searched path: \"{s}\" (error: {any}) and \"{s}\" (error: {any})", .{id, path1, getStbVorbisError(err1), path2, getStbVorbisError(err2)});
		return null;
	}

	fn init(musicId: []const u8, subPath: []const u8) *AudioData {
		const self = main.globalAllocator.create(AudioData);
		self.* = .{.audioId = main.globalAllocator.dupe(u8, musicId)};

		if (open_vorbis_file_by_id(musicId, subPath)) |stream| {
			defer c.stb_vorbis_close(stream);
			const info = c.stb_vorbis_get_info(stream);
			const frames: usize = c.stb_vorbis_stream_length_in_samples(stream);
			if (frames > 0 and frames <= std.math.maxInt(c_int)/2 and info.sample_rate > 0) {
				const decoded = main.globalAllocator.alloc(f32, frames*2);
				// stb counts the destination in floats but returns frames. For mono it zeroes the right channel.
				const count: usize = @intCast(c.stb_vorbis_get_samples_float_interleaved(stream, 2, decoded.ptr, @intCast(decoded.len)));
				if (count > 0) {
					const stereo = decoded[0 .. count*2];
					if (info.channels == 1) duplicateMono(stereo);
					if (info.sample_rate == sampleRate) {
						self.data = if (count == frames) decoded else main.globalAllocator.realloc(decoded, stereo.len);
						return self;
					}
					self.data = resampleStereo(stereo, info.sample_rate);
				}
				main.globalAllocator.free(decoded);
				if (self.data.len != 0) return self;
			}
		}
		// The mixer always consumes a complete stereo frame, even for missing or empty tracks.
		self.data = main.globalAllocator.alloc(f32, 2);
		@memset(self.data, 0);
		return self;
	}

	fn duplicateMono(stereo: []f32) void {
		for (0..stereo.len/2) |i| stereo[2*i + 1] = stereo[2*i];
	}

	fn resampleStereo(stereo: []const f32, sourceRate: u32) []f32 {
		const frames = stereo.len/2;
		const newFrames = @max(1, frames*sampleRate/sourceRate);
		const result = main.globalAllocator.alloc(f32, newFrames*2);
		for (0..newFrames) |i| {
			const position = i*sourceRate;
			const first = position/sampleRate;
			const second = @min(first + 1, frames - 1);
			const fraction = @as(f32, @floatFromInt(position%sampleRate))/sampleRate;
			inline for (0..2) |ch| {
				result[2*i + ch] = stereo[2*first + ch]*(1 - fraction) + stereo[2*second + ch]*fraction;
			}
		}
		return result;
	}

	// Cache.find calls this while holding the bucket lock. A playing track can outlive eviction.
	fn retain(self: *AudioData) void {
		_ = self.references.fetchAdd(1, .monotonic);
	}

	fn release(self: *AudioData) void {
		if (self.references.fetchSub(1, .acq_rel) != 1) return;
		main.globalAllocator.free(self.data);
		main.globalAllocator.free(self.audioId);
		main.globalAllocator.destroy(self);
	}

	pub fn hashCode(self: *const AudioData) u32 {
		var result: u32 = 0;
		for (self.audioId) |char| {
			result = result + char;
		}
		return result;
	}

	pub fn equals(self: *const AudioData, _other: ?*const AudioData) bool {
		if (_other) |other| {
			return std.mem.eql(u8, self.audioId, other.audioId);
		} else return false;
	}
};

var activeTasks: main.List([]const u8) = .empty; // MARK: Music
var taskMutex: main.utils.Mutex = .{};

var musicCache: utils.Cache(AudioData, 4, 4, AudioData.release) = .{};

fn findMusic(musicId: []const u8) ?*AudioData {
	{
		taskMutex.lock();
		defer taskMutex.unlock();
		if (musicCache.find(AudioData{.audioId = musicId}, AudioData.retain)) |musicData| {
			return musicData;
		}
		for (activeTasks.items) |taskFileName| {
			if (std.mem.eql(u8, musicId, taskFileName)) {
				return null;
			}
		}
	}
	MusicLoadTask.schedule(musicId);
	return null;
}

const MusicLoadTask = struct {
	musicId: []const u8,

	const vtable = utils.ThreadPool.VTable{
		.getPriority = main.meta.castFunctionSelfToAnyopaque(getPriority),
		.isStillNeeded = main.meta.castFunctionSelfToAnyopaque(isStillNeeded),
		.run = main.meta.castFunctionSelfToAnyopaque(run),
		.clean = main.meta.castFunctionSelfToAnyopaque(clean),
		.taskType = .misc,
	};

	pub fn schedule(musicId: []const u8) void {
		const task = main.globalAllocator.create(MusicLoadTask);
		task.* = MusicLoadTask{
			.musicId = main.globalAllocator.dupe(u8, musicId),
		};
		taskMutex.lock();
		activeTasks.append(main.globalAllocator, task.musicId);
		taskMutex.unlock();
		main.threadPool.addTask(task, &vtable);
	}

	pub fn getPriority(_: *MusicLoadTask) f32 {
		return std.math.floatMax(f32);
	}

	pub fn isStillNeeded(_: *MusicLoadTask) bool {
		return true;
	}

	pub fn run(self: *MusicLoadTask) void {
		defer self.clean();
		const data = AudioData.init(self.musicId, "music");
		const hasOld = musicCache.addToCache(data, data.hashCode());
		if (hasOld) |old| {
			old.release();
		}
	}

	pub fn clean(self: *MusicLoadTask) void {
		taskMutex.lock();
		var index: usize = 0;
		while (index < activeTasks.items.len) : (index += 1) {
			if (activeTasks.items[index].ptr == self.musicId.ptr) break;
		}
		_ = activeTasks.swapRemove(index);
		taskMutex.unlock();
		main.globalAllocator.free(self.musicId);
		main.globalAllocator.destroy(self);
	}
};

// TODO: Proper sound and music system

var device: c.ma_device = undefined;
var deviceStarted = false;

const sampleRate = 44100;

pub fn init() error{miniaudioError}!void {
	var config = c.ma_device_config_init(c.ma_device_type_playback);
	config.playback.format = c.ma_format_f32;
	config.playback.channels = 2;
	config.sampleRate = sampleRate;
	config.dataCallback = &miniaudioCallback;
	config.pUserData = null;

	try handleError(c.ma_device_init(null, &config, &device));

	errdefer c.ma_device_uninit(&device);
	try handleError(c.ma_device_start(&device));
	deviceStarted = true;
}

pub fn deinit() void {
	if (deviceStarted) {
		c.ma_device_uninit(&device);
		deviceStarted = false;
	}
	mutex.lock();
	defer mutex.unlock();
	main.threadPool.closeAllTasksOfType(&MusicLoadTask.vtable);
	// A worker can have dequeued a task before publishing it in ThreadPool.currentTasks.
	while (true) {
		taskMutex.lock();
		const done = activeTasks.items.len == 0;
		taskMutex.unlock();
		if (done) break;
		main.io.sleep(.fromMilliseconds(1), .awake) catch {};
	}
	activeTasks.deinit(main.globalAllocator);
	activeTasks = .empty;
	current_music.stop();
	musicCache.clear();
	main.globalAllocator.free(preferredMusic);
	preferredMusic = "";
}

const current_music = struct {
	var track: ?*AudioData = null;
	var animationAmplitude: f32 = undefined;
	var animationVelocity: f32 = undefined;
	var animationDecaying: bool = undefined;
	var animationProgress: f32 = undefined;
	var interpolationPolynomial: [4]f32 = undefined;
	var pos: usize = undefined;

	fn stop() void {
		if (track) |data| data.release();
		track = null;
	}

	fn init(data: *AudioData) void {
		track = data;
		animationAmplitude = 0;
		animationVelocity = 0;
		animationDecaying = false;
		animationProgress = 0;
		interpolationPolynomial = utils.unitIntervalSpline(f32, animationAmplitude, animationVelocity, 1, 0);
		pos = 0;
	}

	fn evaluatePolynomial() void {
		const t = animationProgress;
		const t2 = t*t;
		const t3 = t2*t;
		const a = interpolationPolynomial;
		animationAmplitude = a[0] + a[1]*t + a[2]*t2 + a[3]*t3; // value
		animationVelocity = a[1] + 2*a[2]*t + 3*a[3]*t2;
	}
};

const animationLengthInSeconds = 5.0;

var mutex: main.utils.Mutex = .{};
var preferredMusic: []const u8 = "";

pub fn setMusicVolume(volume: f32) void {
	mutex.lock();
	defer mutex.unlock();
	main.settings.musicVolume = volume;
}

pub fn setMusic(music: []const u8) void {
	mutex.lock();
	defer mutex.unlock();
	if (std.mem.eql(u8, music, preferredMusic)) return;
	main.globalAllocator.free(preferredMusic);
	preferredMusic = main.globalAllocator.dupe(u8, music);
}

fn mixMusic(buffer: []f32) void {
	mutex.lock();
	defer mutex.unlock();
	if (current_music.track == null) {
		if (preferredMusic.len == 0) return;
		current_music.init(findMusic(preferredMusic) orelse return);
	}
	const track = current_music.track.?;
	if (!std.mem.eql(u8, preferredMusic, track.audioId)) {
		if (!current_music.animationDecaying) {
			if (preferredMusic.len != 0) {
				// Prefetch only. The cache retains its own reference.
				if (findMusic(preferredMusic)) |next| next.release();
			}
			current_music.animationDecaying = true;
			current_music.animationProgress = 0;
			current_music.interpolationPolynomial = utils.unitIntervalSpline(f32, current_music.animationAmplitude, current_music.animationVelocity, 0, 0);
		}
	} else if (current_music.animationDecaying) { // We returned to the biome before the music faded away.
		current_music.animationDecaying = false;
		current_music.animationProgress = 0;
		current_music.interpolationPolynomial = utils.unitIntervalSpline(f32, current_music.animationAmplitude, current_music.animationVelocity, 1, 0);
	}

	// Copy the music to the buffer.
	var i: usize = 0;
	while (i < buffer.len) : (i += 2) {
		current_music.animationProgress += 1.0/(animationLengthInSeconds*sampleRate);
		var amplitude: f32 = main.settings.musicVolume;
		if (current_music.animationProgress > 1) {
			if (current_music.animationDecaying) {
				current_music.stop();
				return;
			}
		} else {
			current_music.evaluatePolynomial();
			amplitude *= current_music.animationAmplitude;
		}
		buffer[i] += amplitude*track.data[current_music.pos];
		buffer[i + 1] += amplitude*track.data[current_music.pos + 1];
		current_music.pos += 2;
		if (current_music.pos >= track.data.len) {
			current_music.pos = 0;
		}
	}
}

fn miniaudioCallback(
	maDevice: ?*anyopaque,
	output: ?*anyopaque,
	input: ?*const anyopaque,
	frameCount: u32,
) callconv(.c) void {
	_ = input;
	_ = maDevice;
	const valuesPerBuffer = 2*frameCount; // Stereo
	const buffer = @as([*]f32, @ptrCast(@alignCast(output)))[0..valuesPerBuffer];
	@memset(buffer, 0);
	mixMusic(buffer);
}

test "mono decode and interpolation keep paired channels and the last frame" {
	var decoded = [_]f32{0, 0, 1, 0, -1, 0};
	AudioData.duplicateMono(&decoded);
	const stereo = AudioData.resampleStereo(&decoded, 22050);
	defer main.globalAllocator.free(stereo);
	try std.testing.expectEqualSlices(f32, &.{0, 0, 0.5, 0.5, 1, 1, 0, 0, -1, -1, -1, -1}, stereo);

	const short = AudioData.resampleStereo(&.{0.25, -0.5}, 48000);
	defer main.globalAllocator.free(short);
	try std.testing.expectEqualSlices(f32, &.{0.25, -0.5}, short);
}

test "a playing track remains alive after the cache releases it" {
	var cache: utils.Cache(AudioData, 1, 1, AudioData.release) = .{};
	defer cache.clear();
	const data = main.globalAllocator.create(AudioData);
	data.* = .{
		.audioId = main.globalAllocator.dupe(u8, "test:track"),
		.data = main.globalAllocator.dupe(f32, &.{0.25, -0.5}),
	};
	try std.testing.expect(cache.addToCache(data, data.hashCode()) == null);
	const playing = cache.find(AudioData{.audioId = "test:track"}, AudioData.retain) orelse return error.TrackNotFound;
	defer playing.release();
	cache.clear();
	try std.testing.expectEqualSlices(f32, &.{0.25, -0.5}, playing.data);
}
