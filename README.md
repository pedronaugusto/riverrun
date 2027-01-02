# riverrun

riverrun reads, checks and runs stories written in `.river` files.

- `riverrun`, the runtime: a compiled story told over the host's facts, on std and aegis alone.
- `riverrun-compiler`: the reader, the checker against a host's vocabulary, and the compiler. A game runs it at
  build time with `addStory`, which embeds the compiled story in a module, with the packages its vocabulary
  registers (their kinds of section, tags, checks and passes) on one riverrun.
- `riverrun-tools` and the `riverrun` program, which the game's build makes with its vocabulary in it:
  `riverrun check` checks a story exactly as that build does, without building the game, `riverrun tag` gives
  every line and choice its id, `riverrun play` plays it as the game would, in a terminal or from a script of
  inputs that writes a transcript, and `riverrun translate` writes a language's file and keeps it up to date.

A compiled story is graph data, specified in [docs/format.md](docs/format.md), so any engine's runtime can read
it. The design is [docs/design.md](docs/design.md). A writer starts with [the manual](docs/manual/README.md).

## Install

Requires Zig 0.17.1. Fetch with [bay](https://github.com/pedronaugusto/bay), which pins the newest release:

```sh
bay add https://github.com/pedronaugusto/riverrun
```

Without bay:

```sh
zig fetch --save "git+https://github.com/pedronaugusto/riverrun#v0.3.0"
```

The runtime is the `riverrun` module, on aegis alone. A game's build compiles its stories with `addStory`, which takes
the dependency as `riverrun.building(b)` asks for it, the `.river` files, and the Zig file that declares the game's
vocabulary:

```zig
const riverrun = @import("riverrun");
const river = b.dependency("riverrun", riverrun.building(b));
const story = riverrun.addStory(b, river, .{
    .files = &.{b.path("story/main.river")},
    .vocabulary = b.path("src/vocabulary.zig"),
    .translations = &.{.{ .name = "fr", .file = b.path("po/fr.po") }},
});
exe.root_module.addImport("story", story.module);
// zig-out/bin/riverrun, with the game's vocabulary: riverrun check story/*.river
b.installArtifact(story.program);
// zig build story: the story checked, the game not built
b.step("story", "Check the story").dependOn(&story.check.step);
```

The compiler fetches xenoglyph and strand, and the program ensign, lazily, only for a build that compiles a story.

## The program

```
riverrun check [--release] FILE…        check the story as the game's build does; exit 1 on an error
riverrun tag [--check] FILE…            give every line and choice its id, ^ and six letters and digits
riverrun play [options] FILE…           play the story as the game would
riverrun translate --to PATH FILE…      write a language's file, or bring it up to date with the story
riverrun compile --graph P --words P FILE…   what addStory runs
```

A translation is a gettext PO file a language, which translators' tools open. A line is found in it by its id, and
its entry keeps the words it was made from:

```
$ riverrun translate --to po/fr.po --locale fr story/*.river     # begin one, or bring it up to date
$ riverrun check --translation po/fr.po story/*.river
po/fr.po:14:8-14:31: warning: these words were made for an older line, `The river is up.`, which is now `The river is up {0} hands.`: `riverrun translate` brings the file up to date
```

A line with no words, or with words made for an older line, is a warning, and an error with `--release`; a value the
line has not is always an error.

A bracket among a line's words marks some of them for the game, or one place in them:

```
ADA: The [wave 2]whole river[/wave] moved.[pause 0.5/]
```

The session's `line.text` is `The whole river moved.`, and `line.marks` holds `wave` with `2` on bytes 4 to 15, and
`pause` with `0.5` at byte 22, both worked out after every value is put in.

`riverrun play` starts where the game starts the story (or `--from SECTION`), with what the game has done
(`--set 'spot = door'`, `--wait 27`, `--call 'start bounty target=wolf'`), and runs the story's rules and its
packages' runtimes as the game does. In a terminal a writer types a choice's number, an outcome when one is asked,
or `:facts`, `:set`, `:wait`, `:back`, `:restart`, `:quit`, `:help`, and the calls the game makes into its packages,
which each package offers and `:help` lists (cairn's `:start QUEST ROLE=THING…`). With `--script PATH`, `--input ROW`
or a script on standard input every row is given up front and the transcript is written to standard output; a
run-time error is placed at the effect or condition that met it; the exit status is 0 at the story's end, 3 waiting
for an input the script did not give, 4 stopped on a run-time error, 1 when the story does not check or a row
cannot be taken. `riverrun <command> --help` says the rest; the design's "The program" says it all.

An editor asks after every keystroke. `riverrun-tools`' `Manuscript` takes a page's new text, half a word at its end or
not, and gives every mistake in the story with its place, none hiding another:

```
var m: Manuscript = try .read(gpa, &.{.{ .path = "main.river", .text = text }});
try m.check(options);
try m.edit(0, typed); // that page is read again, and no other
try m.check(options); // the whole story, since a name on one page is used on any
for (m.diags.list.items) |d| show(m.files[d.span.file].place(d.span), d.message);
```

An engine that is not Zig's links `zig-out/lib/libriverrun.a` and includes `zig-out/include/riverrun.h`, both from
`zig build` in this package (`-Dlinkage=dynamic` for a shared library), and tells what `riverrun compile` wrote:

```
riverrun_story *story;
riverrun_status status = riverrun_open(&options, &story); /* the story's bytes, an allocator, the queries it asks */
if (status) return fail(riverrun_status_text(status));
riverrun_start(story, 0, landing);

riverrun_step step;
while (!(status = riverrun_next(story, 0, &step)) && step.kind != RIVERRUN_END) {
    if (step.kind == RIVERRUN_LINE) say(step.name, step.text);
    if (step.kind == RIVERRUN_CHOICES) riverrun_choose(story, 0, pick(step.choices, step.choices_len));
    riverrun_apply(story, 0); /* sets its facts, performs its actions */
}
riverrun_close(story);
```

A story is one HTML file for a reader who has neither the game nor the program: it fetches nothing, plays with the
runtime above compiled to WebAssembly, and is played by mouse, keyboard or screen reader:

```
const player = riverrun.addPlayer(b, b.dependency("riverrun", riverrun.inPage(b)), .{ .vocabulary = b.path("src/vocabulary.zig") });
const page = riverrun.addPage(b, story.program, player, &.{b.path("story/main.river")}, .{ .title = "The ferry" });
b.getInstallStep().dependOn(&b.addInstallFile(page, "ferry.html").step); // zig-out/ferry.html
```

A condition asked in more than one place has a name, and is worked out each time it is read:

```
conditions:
  can_cross  when { coins >= fare and not flooded }

== landing
* { can_cross } Get in.
```

`riverrun graph` draws how the sections lead to one another, for Mermaid or for Graphviz, and `riverrun count` says how
much there is to act and to translate. Both write what `river.graph.of` gives of a checked story:

```
$ riverrun count story/*.river
  lines  choices    words
      1        2        4  (narration and choices)
      2        0        9  Ada
      3        2       13  (the whole story)

      2        2       12  landing
      1        0        1  far_bank
```

## Scope

riverrun owns story: content, flow, facts and tags. It owns no time, rendering, input or mechanic, reads no file
while a story runs, and builds in no host's words: every scope, tag and fact name is the host's vocabulary.

## Testing

`bay test` runs the unit suite: the reader, the checker and the compiler on stories and on a whole story read,
checked, compiled and told; the runtime on compiled stories; and the program, with the documentation's stories
checked by it, and played by it from a script, and every run the manual shows pinned. Properties hold the reader to
printing any bytes back, `riverrun tag` to adding ids and nothing else, the whole compiler to giving a story or
diagnostics for any text, never a crash, and play to a transcript and a named ending for any story and any script,
to telling what the walk tells, to going back and forward again as if never gone back, and to placing a run-time
error at the effect that met it; `bay fuzz` fuzzes them.

## Stability

riverrun is 0.x and tracks Zig 0.17.x. A breaking change comes only in a minor release
(0.1 to 0.2), with a CHANGELOG entry saying what changed and what to write instead; a
patch release never breaks.

## Licence

MIT. See [LICENSE](LICENSE).
