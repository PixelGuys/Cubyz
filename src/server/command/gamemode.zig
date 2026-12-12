const std = @import("std");

const main = @import("main");
const command = main.server.command;
const Source = command.Source;

pub const description = "Get or set a player's gamemode.";
pub const usage =
	\\/gamemode <survival/creative>
	\\/gamemode @playerIndex <survival/creative>
	\\/gamemode
	\\/gamemode @playerIndex
;

pub const Args = union(enum) {
	@"/gamemode <playerIndex> <mode>": struct { playerIndex: ?command.PlayerIndex, mode: ?main.entity.components.@"cubyz:gamemode".Gamemode },
};

pub fn execute(args: Args, source: Source) void {
	switch (args) {
		.@"/gamemode <playerIndex> <mode>" => |params| {
			const target = command.Target.fromPlayerIndex(params.playerIndex, source) catch return;

			if (params.mode) |mode| {
				main.entity.components.@"cubyz:gamemode".server.put(target.user.id, mode);
			} else {
				source.sendMessage("#ffff00{s}", .{@tagName(main.entity.components.@"cubyz:gamemode".server.get(target.user.id) orelse .survival)});
			}
		},
	}
}
