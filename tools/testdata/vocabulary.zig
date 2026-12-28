//! The vocabulary of addStory's test host: a tag of a section's, one of a
//! section's or a line's, a mark, and one package registered beside them.

const riverrun = @import("riverrun-compiler");
const stall = @import("stall-compiler");

const schema: riverrun.check.Schema = .{ .keys = &.{
    .{ .name = "stall", .on = .{ .section = true } },
    .{ .name = "mood", .on = .{ .section = true, .line = true }, .value = .text },
    .{ .name = "wave", .on = .{ .words = true }, .value = .number },
} };

pub const options: riverrun.check.Options = .{ .schema = &schema };
pub const packages: []const riverrun.Package = &.{stall.package};
