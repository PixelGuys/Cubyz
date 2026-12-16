const main = @import("main");
const Neighbor = main.chunk.Neighbor;
const Degrees = main.rotation.Degrees;
const branch = main.rotation.rotations.@"cubyz:branch";
const BranchData = branch.BlockData;

pub fn rotateZ(data: u16, angle: Degrees) u16 {
	@setEvalBranchQuota(65_536);

	comptime var rotationTable: [4][16]u8 = undefined;
	comptime for (0..16) |i| {
		rotationTable[0][i] = @intCast(i << 2);
	};
	comptime for (1..4) |a| {
		for (0..16) |i| {
			const old: BranchData = .init(rotationTable[a - 1][i]);
			var new: BranchData = .init(0);

			new.setConnection(Neighbor.dirPosX.rotateZ(), old.isConnected(Neighbor.dirPosX));
			new.setConnection(Neighbor.dirNegX.rotateZ(), old.isConnected(Neighbor.dirNegX));
			new.setConnection(Neighbor.dirPosY.rotateZ(), old.isConnected(Neighbor.dirPosY));
			new.setConnection(Neighbor.dirNegY.rotateZ(), old.isConnected(Neighbor.dirNegY));

			rotationTable[a][i] = new.enabledConnections;
		}
	};
	if (data > 0b111111) return 0;
	const rotationIndex = (data & 0b111100) >> 2;
	const upDownFlags = data & 0b000011;
	const runtimeTable = rotationTable;
	return runtimeTable[@backingInt(angle)][rotationIndex] | upDownFlags;
}
