# Changelog

All notable changes are documented here, following Keep a Changelog 1.1.0.

## [Unreleased]

## [0.3.1] - 2027-01-02

### Added

- `saved`: the `Reader` and the `Writer` of saved bytes that facts and flows are saved with, for a package that keeps
  saves of its own. A count is checked against a limit and the bytes that are left before memory is reserved for it.

### Changed

- Pins strand 0.21.0 and ensign 0.7.0; developed on preflight 0.29.0.

### Fixed

- A count in a snapshot of facts that the bytes after it could not hold is refused (`Truncated`) before memory is
  reserved for it.

## [0.3.0] - 2026-12-29

### Breaking

- A bracket among a line's or a choice's words is a mark, where it was words: `He said [sic] so.` reports a mark never
  ended, and `\[sic\]` writes the brackets a player reads. A tag's value that ends in `/` is quoted.
- `how_many` is riverrun's, so no query takes the name; `story.Term.Op` (`story.format.Term.Op`) and
  `check.symbols.Ref` have a member `how_many`, which a `switch` that lists them all names.
- `addCheck` in `build.zig` (`build.zig.addCheck`) takes `translations` among its options, with a default.
- The compiled format is version 4 (`story.format.major`): a template holds marks, `[` and `]` that are words are
  escaped in it, and a term counts a set. A story of an earlier version is refused as `UnsupportedVersion` and compiled
  again. What a player saved is not: a save made with the story as it was loads into the same story compiled again.
- `syntax.ast.Piece.Kind` has `mark`, and `check.Checker.Schema.Place` (`check.Schema.Place`) has `words`: a `switch`
  that lists them all names it.
- `story.template.Error` has `BadMark`, which `story.template.validate` and `story.checkStrings` give; what
  `story.template.render` is given has a `mark` beside `value`, `branch` and `category`.
- `syntax.ast.Stmt.kind` and `syntax.ast.Expr.kind` have `broken`, what the reader refused, which a `switch` that lists
  them all names. A tree with one never comes without an error in the diagnostics.
- `syntax.ast.Decl.kind` has `conditions`, `check.symbols.Named` and `check.symbols.Ref` have `condition`, which a
  `switch` that lists them all names, and `check.Checked` has a field `conditions`, which one made by hand gives. A
  name in a typed expression may be a condition's: what it asks is `check.Checked.conditions`' `when`. A row
  `conditions:` against the margin begins the block, where it was narration or a row outside a section.
- `syntax.ast.File.refused` takes the place of `syntax.ast.File.unread_writes`: the names whose declaration was refused.
  The fact an effect refused would have written is `writes` of the `syntax.ast.Broken` its row is.
- `Manuscript` has fields `trees` and `held`, which `Manuscript.read` fills: one is made by it and never by hand. With a
  default, and for whoever lists the fields: `check.Checker.conditions`, `check.Checker.naming`,
  `check.Checker.refused`, `check.Checker.astray`, `compile.Compiler.lines_at`, `run.text.Filled.numbers`,
  `run.text.Filled.language` and `run.text.Worded.marks`.

### Added

- Marks: `The [wave 2]whole river[/wave] moved.[pause 0.5/]` tells the game about some of a line's words, or about one
  place in them. `run.Line.marks` and `run.Choice.marks` give each by its key, its values and the bytes of the finished
  text it is on, after every value is put in, and the text comes out clean. The vocabulary declares a mark's key as a
  tag's, with `.on = .{ .words = true }`, and one that is never ended, or ends in another branch than it began in, is
  an error at its place. A translation is held to the line's marks.
- A condition with a name, `can_cross  when { coins >= fare and not flooded }` under `conditions:`, read by it wherever
  a condition stands. It is worked out at each reading, so a rule that reads one wakes when a fact inside it changes,
  and the check sees through it: its types, facts that do not exist, one that can never hold, one that comes back to
  itself, a moment read where none is seen.
- The graph and the counts of a story: `river.graph.of` gives every section and part with its lines, choices and words,
  every way written from one to another, and how much each speaker says. `riverrun graph` prints it for Mermaid or, with
  `--as dot`, for Graphviz, and `riverrun count` prints the counts.
- A story as a page: `riverrun.addPage` makes one HTML file of a story, and `riverrun page` is what it runs. The page
  fetches nothing, plays with the player `riverrun play` is, compiled to WebAssembly with the game's vocabulary
  (`riverrun.addPlayer`, asked for with `riverrun.inPage`), keeps the reader's place, and is played by mouse, keyboard
  or screen reader. `riverrun-tools`' `page` is what both are made of, `Play.Options.seed` what a telling's shuffles
  come from, and `transcript.Transcript.callText` is public.
- A C boundary: the library `riverrun`, static or with `-Dlinkage=dynamic` dynamic, and its header `riverrun.h`, which
  `zig build` installs. `riverrun_open` makes one handle of a compiled story, its facts, its flows and its rules, with
  the host's allocator and the host's queries bound by name; every function that can fail returns a status, what it
  hands out is the story's until the time the header says, and the header's version is checked first.
- Errors as the writer types: the reader keeps what it can of a row it refuses, with the rows under it, and the checker
  goes on from there, so no mistake hides another and none is told again as what follows from it. `Manuscript.edit`
  gives one page a new text and reads that page alone; `Manuscript.check` then checks the story again. `syntax.isName`
  tells whether a text is a name, and `syntax.source.Diagnostics.addAll` joins two lists.
- `how_many(carrying)`: how many values a set holds, an int in a condition, a sum or words.
- Translations, as gettext PO files. `riverrun translate --to po/fr.po --locale fr FILE…` writes a language's file, an
  entry a line by its id with who speaks and what each place holds, and brings it up to date after an edit: a reworded
  line keeps its words, marked `fuzzy` beside the line they were made for, and one gone from the story is kept to come
  back with it. `riverrun check --translation PATH` holds a file to the story, each problem at its place, and
  `riverrun play --translation PATH` tells the story in it.
- `addStory` takes `StoryOptions.translations`: each file is held to the story by the build, and the story's module has
  `translations`, each its name and its string table, which a session takes as its words. `addCheck` takes
  `translations` too, and `riverrun compile` `--translation` with `--translated`.
- `riverrun-compiler`'s `translate`: `untranslated`, `update` and `table`, and `translate.po`, the reader and writer of
  the files; `Manuscript.translation`, `Manuscript.table` and `Manuscript.update`.
- `compile.Compiler.Where.lines`: where each line of the string table is written.

### Changed

- Pins aegis 0.7.0, xenoglyph 0.8.0, strand 0.19.0 and ensign 0.6.0.

### Fixed

- A line held while the session is given another language's words has its plurals chosen by that language, where they
  kept the category of the first.
- A line, a choice or an effect with tags under it is placed at its own row by `compile.Compiler.Where`, where it was
  placed at its last tag, which a run-time error then showed.

## [0.2.3] - 2026-12-27

### Fixed

- Two stories of one name in one build under `--fuzz`, each of as many files, are each compiled to files of their
  own: they shared them, and a game could embed the other's story. The same holds for one story compiled with two
  vocabularies.
- A story compiled again while a game that embeds it is compiled, as a build under `--fuzz` does where a package is a
  dependency more than once, is never read cut short.

## [0.2.2] - 2026-12-27

### Added

- The package carries the manual's stories and mistakes (`docs/manual/stories`, `docs/manual/mistakes`), and its
  build the runs the manual shows, `manual_runs`, for a package that adds to riverrun's program.

### Changed

- A package that stands on another riverrun than the story's is refused with what to do where the two are pinned at
  different commits: pin the riverrun it pins.
- The README's fetch line names the release.

## [0.2.1] - 2026-12-25

### Fixed

- riverrun compiles for 32-bit targets, WebAssembly among them, where 0.2.0 stopped at an alignment error.

## [0.2.0] - 2026-12-25

### Breaking

- A speaker a module declares has its words in the string table under its qualified name, `cast:harbour.ada` and
  `cast:harbour.ada:who`, as its name in the graph is; the root module's keep `cast:ada`. Two modules may each declare
  a speaker of one name. A translation of a story with modules moves those ids.
- `facts.SetError` has `NotUtf8`: a text fact holds UTF-8 alone, so a scope that is saved can always be restored. A
  query that answers with a text that is not UTF-8 stops the story with `QueryWrongKind`, as one past `max_text`
  does. The errors of whatever sets a fact have it too, and a `switch` that lists them all names it
  (`facts.Memory.set`, `facts.Memory.setKey`, `facts.Store.VTable.set`, `facts.Store.VTable.setKey`,
  `facts.Store.set`, `facts.Store.setKey`, `facts.apply`, `run.text.Error`, `run.Session.Error`, `react.Rules.Error`,
  `react.Rules.init`, `react.Rules.migrate`, `react.Rules.settle`, `react.Rules.start`, `react.Rules.step`,
  `react.Watch.Error`, `react.Watch.add`, `react.Watch.bump`, `react.Watch.holds`, `react.Watch.step`,
  `Play.Failure`).
- Effects handed over together happen in the order written: each is worked out over what those before it leave, in a
  row, under a line, in a rule, and among the rules of one round. `[a = 1] [b = a]` sets both to 1, where `b` was
  given what `a` held before.
- `run.text.fill` works out the slots and moves nothing, with no `run.text.Alternatives` to pass: that type is gone.
  `run.text.write` gives the words with the slots they were written from (`Worded`), and `run.text.move` moves those
  on. `run.text.render` does all three. Where `fill` took `.keep` (`run.text.Alternatives.keep`) it is called without
  it; where it took `.move` (`run.text.Alternatives.move`), `run.text.move` is called once the words are said.
- A pool that gives more than eight candidates at once is refused where it is written, by `story.Builder.section` and
  by a story's reader, with `PickTooLarge`; the bound is `story.max_pick`. `run.Error` no longer has it, so a
  `switch` over a session's or a play's errors drops it (`run.Session.choose`, `run.Session.cursor`,
  `run.Session.flowAt`, `run.Session.held`, `run.Session.interrupt`, `run.Session.metAt`, `run.Session.next`,
  `run.Session.offerAgain`, `run.Session.outcome`, `run.Session.start`, `run.Session.stop`, `run.Session.told`,
  `run.Session.toldEffects`, `Play.Stop.failure`, `transcript.describe`).
- `story.BuildError` has `TooManyValues`, for an expression that holds more than 64 values at once, and `story.Error`
  and it have `PickTooLarge` and `TooManyBlocks`, for a story of more than 256 blocks. A `switch` that lists every
  error of building, compiling or loading a story names them (`compile.Compiler.Error`, `compile.Compiler.back`,
  `compile.Compiler.choiceList`, `compile.Compiler.define`, `compile.Compiler.effectList`, `compile.Compiler.err`,
  `compile.Compiler.escaped`, `compile.Compiler.expr`, `compile.Compiler.exprAt`, `compile.Compiler.node`,
  `compile.Compiler.place`, `compile.Compiler.qualified`, `compile.Compiler.refuse`, `compile.Compiler.tags`,
  `compile.Error`, `compile.Pass.run`, `compile.condition`, `compile.run`, `Manuscript.build`, `Manuscript.compile`,
  `trial.Fault.unbuilt`, `trial.Fault.unloaded`, `walk.LoadError`, `walk.Loaded.init`, `story.Builder.block`,
  `story.Builder.builtinCall`, `story.Builder.bytes`, `story.Builder.candidate`, `story.Builder.castMember`,
  `story.Builder.choiceList`, `story.Builder.effectList`, `story.Builder.enumeration`, `story.Builder.expr`,
  `story.Builder.externFn`, `story.Builder.fact`, `story.Builder.init`, `story.Builder.int`, `story.Builder.line`,
  `story.Builder.literal`, `story.Builder.node`, `story.Builder.refKind`, `story.Builder.reserve`,
  `story.Builder.scope`, `story.Builder.sinceChanged`, `story.Builder.stamp`, `story.Builder.state`,
  `story.Builder.stringBytes`, `story.Builder.tagList`, `story.Builder.text`, `story.Builder.thing`,
  `story.Builder.visits`, `story.Story.init`, `story.Strings.init`).
- Saved cursors are version 3, and `Session.restoreCursors` refuses those of versions 1 and 2 with
  `UnsupportedVersion`: a host whose players hold them starts the section again. Facts' snapshots are unchanged.
- `run.Session.speaker` takes an arena, where a name with a mark a template escapes is written, and may run out of
  memory.
- `run.RefLookup` is made with `RefLookup.init(gpa, &story, &host)` once the things are resolved, and freed with
  `deinit`: it finds a thing in the same time however many the story names, where each key saved or restored looked
  through them all. Its fields `run.RefLookup.story` and `run.RefLookup.host` are gone.
- `story.Story.condition` is `story.Story.conditions`, one `Conditions` for a package's block, whose `check` takes
  each condition the block names: `var conditions = s.conditions(); try conditions.check(range)`. Together they are
  checked in time as the story's size, however many the block names.
- `check.symbols.Speaker.display` is always given: an extra's is its words as `extras:` writes them, where it was null.
- `check.Checked.value_first`, and `check.Checker.value_first` before it, hold a `check.symbols.ValueFirst` for each
  row that begins with a value: the line its id and its tags are given to, and its words, which were all they held.
- A `(moment)` lasts until every `Watch` over the store has seen it, where the first to step ended it for the others: a
  host steps each `Watch` and `Rules` it keeps, or lets it go with `deinit`, and lets each go before the store. One
  kept and never stepped keeps every moment on.
- `facts.Changes` has two fields more, `restored` and `readers`, and `facts.Memory` one, `cleared`, which their
  `init` makes: a store of the host's own makes its `Changes` with `Changes.init`, not field by field.
- `react.Watch.moments` is gone, as a `react.Watch` keeps which moments are over apart from the story's list of them:
  they are the facts whose `role` is `.moment`.
- `Play.entered` and `Play.told_in` are gone, and `Play.stacked` holds what each interruption the flow is within goes
  back to, the innermost last: a scene still to be told, or null for what was begun before it.
  `Session.interruptions` says how many the flow is within. A `Play` made field by field, and not by `Play.init`, needs
  its private `choosing_arena`.

### Added

- The JSON form of a story lists its rules, its version, its facts' keys, bounds and kinds of thing, its queries'
  stamps, and each candidate's weight, visits and state.
- `facts.Ahead`, a store over another that shows what effects not yet applied will leave, and `run.eval.effects`,
  which works out a run of effects over it: what a package that emits effects of its own uses.
- `Watch.evaluate`, `finish` and `again`: a step in two halves, for a client whose own work on what was evaluated may
  fail.
- `Watch.more`: whether the budget stopped the last `evaluate` before a condition it was to evaluate, which a budget of
  exactly as many does not.
- `Session.interruptions`: how many places a flow was interrupted at and has yet to go back to, or ended without
  going back to, for a host that tells several scenes one under another.
- `Watch.evaluateToo`: a condition the budget left, evaluated in the step all the same, for a client that acts on
  several together.
- `Watch.view`: the facts as a watch's conditions read them, where a moment it has seen is over though the store holds
  it on for another watch: what a client works out its effects over. `Changes.join`, `leave` and `readByAll`, and
  `facts.Reader`: whether every reader of a store has read a fact's latest change.
- `Session.endedIn`: the section a flow ended in, for a host whose mechanic goes on from there; one whose last step is
  a call ended where it called.

### Changed

- Pins aegis 0.6.0, xenoglyph 0.7.0, strand 0.18.0 and ensign 0.5.0.

### Fixed

- A label written under what stands on a gather's row (a choice, a condition, another gather) is declared like any
  other: flow goes to it, and the story compiles.
- An outcome kept in a fact a section keeps per thing (`[agreed = persuade(12)]` in a repeating quest) is refused
  where it is written, and a graph holding one is refused: an outcome is written with no key.
- A graph's gender slot asks of a member of the cast by one int within the cast's table, or of a thing; any other is
  refused when the graph is read.
- A scene that opens with its first part is come back to at that part: a flow to the scene that uses up its choices
  reaches what follows them, and is told of where it runs off.
- The checker finds which sections lead back to each other in one walk over the story's flows, so a story of thousands
  of sections is checked as fast, for its size, as a small one.
- A snapshot holding a fact that was kept per something else than the story keeps it per now (things, then items) is
  restored, that fact dropped and reported as one of another kind is; the snapshot was refused whole.
- A scope reset or restored wakes the conditions that read one key of a fact kept per thing, when it takes that key's
  value away: `Memory` stamps the key as changed then.
- `since_changed` goes on from where a save left it when a scope is restored under a live `Watch` or `Rules`, rather
  than starting again from nothing. A store of the host's own calls `Changes.putBack` for each fact a restore gives
  back.
- A watched condition that reads one key, or asks a query with one stamp, several times is filed there once, so
  `Watch.remove` takes it out whole.
- A comparison of two builtins that move with clocks, and any builtin that moves with one outside a comparison, wakes
  when its clock moves.
- A `Watch` with a budget goes on at the condition the last step stopped at, so each marked condition is evaluated in
  its turn however many keep changing; and a moment is over once every condition that reads it has seen it, whatever
  else is marked.
- A story's rules and a package's watched conditions over one store each see a `(moment)` once, whichever steps first
  and however often, in a game and in `riverrun play`; whichever stepped first ended it for the other, so in a play a
  quest never saw one.
- A `Watch.step` or `Rules.step` that fails loses nothing: every condition it had marked stays marked, no rule is
  recorded as fired, moments are held, and the next step does what it would have.
- `Rules.migrate` works each migration out over what those of the versions before it leave, so a save several versions
  behind ends where one migrated at every version would; and a save whose version is past any a story has, either way,
  is migrated or left alone at once.
- A call or an interruption that fails (a query of the pool it goes to the game could not answer, calls nested too
  deep) leaves the flow where it was, with nothing counted and no return kept, so going on tells each step once.
- Alternatives move on only when their words are said: one inside a branch that was not chosen, in a choice passed
  over with none open, or in a line whose words or effects failed stays where it is.
- Words chosen by a condition hold alternatives and selections, as the grammar says: every form parts its words at a
  `|` outside braces, and a `\{` or `\}` written for itself opens and closes none.
- A row indented less than those above it under a choice, a line or a part, yet more than what it would belong to, is
  an error at every level; at a section's, it was read as the section's own.
- `:wait` past what an int holds is refused, and the play goes on, whoever keeps the clock: where a package kept it,
  the play stopped.
- An input a `Play` refuses while choices wait leaves them on offer as they were, whatever it was refused by.
- Choices waiting in a `Play` when a rule or a package asks the game an outcome are offered again, as they then hold,
  once it is given; the play stopped.
- What `Play.next` returns is valid until the next input, a line and an effects step told before others among them.
- A play follows a tag that leads on from the section the flow ended in, one that ends in effects or in a call among
  them, and tells a heading where effects or an action are the first of a section.
- A section's own fact is named outside it, `harbour.asked`, where a module has the section's name too and no fact of
  that one.
- A name a section declares within it that a section of a registered kind brings into the story is refused whichever
  of the two sections comes first.
- A section of more than 65,535 parts, or a type of more than as many values, is refused where it is written, however
  long its list; the checker stopped.
- A line without a written id is given one of its own where two modules each have a section of one name with the same
  line.
- What a package's pass adds past what a compiled story holds is reported by the package's name, not as the last
  section's; `compile.run` returns `PassFailed` for it.
- An error in the argument of a query a row begins with is said once.
- `Memory.setKey` refuses a key past the items a fact is kept per, with `ItemOutOfRange`, so what it holds can be saved.
- The JSON form of a story names the fact a condition reads per thing, watches or counts on, what a builtin's call
  names, and the key an item is added to or taken from a set for.
- A `Watch.add`, `Watch.init`, `Watch.step` or `Rules.init` that runs out of memory leaves nothing marked, listed or
  held of what it did not finish.
- A set gains and loses an item written with digits, `[lived += 1969]`, as it is asked for one.
- `Session.told` is null once a flow has ended, as after a start or a stop.
- `Host.resolve` keeps the handles by the allocator the host was bound with, whichever it is called with.
- A weighted pool draws only the candidates it gives, the same ones, however many hold.
- A story's lines, things and changes kept by a clock are each looked up once as they are built, however many it has.
- A story or a string table is checked in time as its size: records may share a range of at most 64 terms, or a
  template of 64 bytes, a candidate is one section's, and a story carries at most 256 blocks (`TooManyBlocks`).
- A translation whose slot has more than 32 branches is refused when the table is read.
- A speaker's name and a tag's words come back as they were written, `Ada | Otto`, with no backslashes: `Session.speaker`
  gives the one, `Strings.words` the other. A string table whose words for a speaker name a slot does not serve the
  story.
- An expression nests 32 parentheses, calls and `not`s deep, as its message says, where it held four parentheses. One
  that holds more values at once than a compiled story works out, 64, is refused where it is written.
- An expression that begins with a letter no name holds, `été`, is reported with the whole letter.
- A row of gathers or conditions one after another nests at most 32 deep, as rows do, and is refused past that; one of
  thousands stopped the reader.
- `{ else }` after a gather's mark, a part's heading or a condition on its row is refused; what was under it was always
  said.
- Words after a section's kind, `== bounty (quest) [title a]`, between `when` and its braces, `when not { met }`, and
  after a facts heading's scope are refused; they were read as nothing.
- `Play.startWith` refusing a choice or an outcome leaves the play starting with nothing given.
- A scene waiting to come up in a play is told, though another comes due during the one before it.
- What each `--call`, `--set` and `--wait` told is told, though one before it left an outcome owed.
- A name a play took for a thing of one kind is free for another once the input that named it is gone back from or
  refused.
- `Play.init` that runs out of memory frees what it made and leaves the loaded story without it.
- `:set greet("Smith, J") = 3` answers a query whose words hold a comma.
- `riverrun play` tells a scene that comes due several times in one move that often, and one that says nothing, or
  goes straight on to another section, once: each was told again after the story's end, the second until the play
  stopped as one that goes round (`Endless`).
- Rules with a budget fire what they would with none: a rules section is evaluated whole in one step, where one split
  between two fired a rule in each. A budget of 0 evaluates one condition a step, as 1 does; it evaluated none, ever.
- `Rules.settle` with a budget goes on until no marked rule is left to evaluate, where it ended at the first step that
  fired none.
- Cursors restored under a recompiled story find a step with no line id (effects, a condition, a call) after the line
  or choice it came after: it was taken for whatever step of its kind stood at its old place, and a flow holding a line
  went on at another step, or ended.
- A story with an error is refused however many warnings come before it: `syntax.Diagnostics` counts every error it is
  given, and lists one in a warning's place past 1,024. Such a story was compiled, or stopped the compiler.
- Narration that begins with a value is spaced as it is written, `{name(to)}'s parcel`, where a space always followed
  the value; and it may begin with several, `{first} {last} came in.`, which was refused as a condition.
- A part that is called, `-> greet ->`, goes back with `<-` and is reached again after its choices are used up, with
  no warning that nothing calls it or reaches what follows them.
- A row that runs off its end with a condition or a value before its words is reported once.
- A role that is a `one of` is said by its value's name in a line, as any fact is; it was said as nothing.
- A host with no tag schema has its own tags carried unchecked beside the packages it joins: a package's keys made each
  of the host's an error. `check.Schema.open` says so.
- A quoted text in a condition holds any mark: `{ title = "Dr: Who" }`, `{ title = "a}b" }` and one with ` as ` in it
  were read as if the mark were the row's.
- `*Run.`, `+Run.`, `-(ask)` and `=part`, with no space after the mark, are the choice, the label and the part they say,
  as the grammar has them; each was narration, said to the player. A choice with no words is refused.
- A name that begins with a digit, `one of 1st, 2nd` or `2nd_visit: bool`, is read and written like any other; it could
  be declared and nowhere used.
- A fact, a constant or an extern named by digits alone, `12: bool`, is refused where it is declared: it was taken, and
  every place that read it read the number.
- A constant's name and a scope's, `facts (…):`, are held to be names where they are written: `dies at = 3` was taken,
  and could never be read.
- Three things a story may not hold are refused where they are written, saying what to change: `facts (story):`, whose
  scope is riverrun's own; more than 32 options in one `{shuffle: …}`; and a section's part named as a module's section
  is, `kitchen.day`. The compiler refused each as a fault of riverrun's.
- `Host.resolve` refuses a thing a resolver answers with the handle 0, which is no thing, as one the host does not know:
  it was taken, and that thing then equalled nothing.
- A play that refuses an input while an action a rule asked owes its outcome goes back as before: `:back` after such a
  refusal could stop the program.
- A graph in which a section, a thing or anything else the story declares has a name of more than 256 bytes is refused
  when it is read, as the builder refuses to write one: a save of it could not be loaded, or stopped the program.
- `checkStrings` takes time as the story's and the table's size, however many texts a graph gives one line: the lines
  of more than 64 bytes, each counted every time a text uses it, together fit the table's bytes.
- An extra is shown, and given to a translator, as `extras:` writes it: `Old Marta` was given as `old marta`.
- Narration that begins with the name of another module's speaker and a colon is not told of as a line: no line there
  can be that speaker's.

## [0.1.1] - 2026-12-20

### Changed

- Pins xenoglyph 0.6.3 and strand 0.16.1 and ensign 0.4.2 and aegis 0.5.1.
- Development on preflight 0.23.1, the workflow generated for it; `site` in ci/preflight.json says what the package
  is in a release's `site.json`.

## [0.1.0] - 2026-12-20

### Added

- The checker warns of narration that reads like a line: its first words a speaker's id, name or an extra's words,
  then a colon (`Ada: …`, `ADA:No space.`, `ADA : …`), naming the form a line takes; narration with a colon after
  other words is not warned of.
- The checker warns of a line that can say nothing (a `{once: …}` used up, words chosen with none) and carries
  effects: such a line is not delivered, and its effects are applied only when it says something.
- `Play.Event.outcome`: the outcome the game gave, written into its fact, told as `[fact = value]`.
- `ast.File.rowAt`, `Checker.row`: a statement's own row, where what is about it is placed.
- The manual, `docs/manual/`: its index and frame, and chapters 1 to 6 for a writer (a page of words, choices,
  facts and conditions, telling the game, scenes and flow, text that varies and its ids), each over a running story
  in `docs/manual/stories/`, its mistakes in `docs/manual/mistakes/`, and a play of it. Every story it shows is
  checked and prints nothing, every run it shows is pinned in the test step (`bay dev manual-test` alone), and
  `bay manual` builds the program its stories are written for.
- The manual's chapters 7 to 9 and 12 to 14: the game's vocabulary (for the writer, and for the programmer who
  wires the game: the vocabulary file, `extern:`, facts the game writes, facts kept per thing, `const:`, modules,
  counting, the build), pools, rules, what the checker proves (each kind of message, widths and limits, exit
  statuses, the loop an AI runs), worked scenes, and the reference card with the grammar; each over stories that
  check, with their mistakes and pinned plays. The manual's game knows its things, a night of rooms, and a width.
- The manual holds every block it shows: a ` ```zig ` block is rows of a Zig file the test step builds (the
  vocabulary, or a game's build compiled against riverrun's own, `docs/manual/stories/07/game/build.zig`, whose
  rows the README shows too), a ` ```text ` block rows of the design's grammar or of a pinned run's output, and a
  block of any other language fails the test. The grammar is in `docs/design.md`, the design of record, and the
  reference card's is held to it. The index links chapters 10 and 11, cairn's quests and tide's time.
- `addExcerptsTest` takes `sources` (Zig files a ` ```zig ` block shows rows of, as written or all less indented),
  `texts` (files a ` ```text ` block shows rows of, beside the runs' outputs) and `every` (every fenced block must
  be one it holds); `excerpts.withinIndented`, `Shown.sources`, `texts`, `every`. A document shows at least one
  block it holds, of any kind.
- `addShownRuns`: runs of the program a package's documents show (`ShownRun`: a folder, the arguments, the file
  holding what it prints, the exit status), each run with nothing on standard input and held to its file byte for
  byte and to its status. `addExcerptsTest` takes them (`runs`) and holds every ` ```console ` block, `$ riverrun …`
  and what it printed, to one of them whole, and every ` ```river refused ` block to a story a shown `riverrun check`
  refuses, and fails on a run no document shows; and stories shown before and after `riverrun tag` (`tagged`) to
  what `tag` writes. `excerpts.unshown` takes `Shown` (stories and runs); `excerpts.retagged`.
- `riverrun play` takes the calls a game makes into its packages as inputs: each package offers them as commands
  (`riverrun.Running.commands`: a name, what it applies to in the story, typed parameters, words for `:help`), which
  `:help` lists, a script's row is read against and refused in words, `:back` and a script give again, and
  `--call` gives before the story starts. `Play.commands`, `Input.command`.
- Every run-time error is placed where what met it is written: the effect being worked out or applied (the Nth of a
  run, under a line, in a rule, in a package's), the condition or value being evaluated (a rule's, a stage's), the
  choice, or the step. `story.At`; `compile.Where.effects`, `Where.terms`, `Where.of`; `run.Session.metAt` and
  `toldEffects`; `react.Rules.metAt` and `Fired.written`; `Watch.met`; `eval.Context.met`; `Running.Told.stopAt`,
  `News.written`.
- A query a package asks while it works out what happened is told under that news (`Event.news.asked`).
- A story that goes round without waiting is stopped where it goes round, with the sections it keeps coming back
  to; the bound is the story's own steps and 10,000 more, so a story that only goes on is never stopped.
- `riverrun play`: a story played as its game would play it, the writer in the game's place, in a terminal or from
  a script of inputs (`--script`, `--input`, standard input) that writes a plain, stable transcript and exits 0 at
  the story's end, 3 waiting for an input the script did not give, 4 on a run-time error, 1 when a row cannot be
  taken. It starts at the game's entry or `--from SECTION`, with `--set` and `--wait` for what the game has set;
  runs the story's rules and its packages' runtimes; answers each query with what the player set, else its type's
  first value, told where it is asked; waits for a choice or an action's outcome; applies a line's effects when the
  line is delivered; follows a section's tag that leads on; and places a run-time error at the step it is about. In
  play: `:facts`, `:set` (a fact, a fact kept per thing, a query's answer), `:wait`, `:back`, `:restart`, `:quit`,
  `:help`.
- `riverrun-tools`: `Play`, the one session the terminal, scripts and the editor drive (`next` gives what the game
  is given, `give` takes what it gives back, `back`, `restart`, `startWith`); `transcript`, the written form;
  `script`, rows read against a play. `walk.Loaded` answers queries through `answers`, starts a new game
  (`fresh`) and names things; `walk` gives each line's owed outcomes and reports each step (`Options.seen`).
- `riverrun.Running`, in `Package.running`: a package's runtime as a story is played without the game (`start`,
  `step`, `advance`, `bump`, `builtins`), saying what it did as news; `join` collects them into `Joined.running`.
- `compile.Compiled.where`: where each step and choice of the graph is written, for tools.
- `run.Session.offerAgain` (choices offered again as the facts now hold), `cursor` (where a flow goes on from: the
  step a named error is about) and `told` (the step last handed over); `facts.Effect.dupe` and `facts.dupeValue`.

- `riverrun`, the program a writer runs, its arguments read by ensign: `riverrun check` checks a story exactly as
  the game's build does (read, checked with the vocabulary's packages, compiled in memory, nothing written),
  `riverrun tag` writes ` ^id` at the end of every line and choice that has none and changes nothing else
  (`--check` reports them instead), and `riverrun compile` is what `addStory` runs. A game's build makes it with its
  vocabulary and packages in it, `addProgram`, which `addStory` uses and returns (`Story.program`), with
  `Story.check`, a step that checks the story's files; `addCheck` checks any files with a program. Every command
  prints a diagnostic as `path:line:col-line:col: severity: message` (the end just past the range), a file it
  cannot read as `path: error: …`, and what is about no file as `riverrun: error: …`; it exits 0 with no error, 1
  with one, 2 on a mistaken command line.
- Ids `riverrun tag` writes: a letter then five letters or digits from Crockford's base 32, lowercase, made from a
  hash of the line's section, part, place and words, hashed again until unused in the story's files: the same files
  always get the same ids, and a written id never changes.
- `riverrun-tools` (`tools(dep)`), the model every tool shows: `Manuscript` (a story's files, their trees and every
  diagnostic, read, checked and compiled as the build does), `report`, `tag`, `walk` (a compiled story loaded and
  told a bounded number of steps), `trial` (a story put through all of it, as the whole compiler's property does,
  with a package's own runtime run over it) and `excerpts`. `addExcerptsTest` holds every story a package's
  documents show to rows of the stories its tests check.
- The whole compiler's property: any text, one file or two, a story written to check or the proof with a file
  changed, through the reader, the checker with a package registered and the compiler, is a story told with every
  choice taken, or diagnostics placed in the files; fuzzed by the `fuzz` step.
- The documentation's stories are checked by `riverrun check` in the tests (`docs/examples/`).
- Integer `+` and `-` (docs/design.md, "Counting"): between int facts, constants, numbers, query answers, visit
  counts and int builtins, wherever an int stands: a comparison's sides, an effect's value and amount
  (`[trust += favour]`), a value a line says (`{owed - paid}`) or chooses its words by. They bind tighter than the
  comparisons and run left to right; parentheses group. `*`, `/` and `%` are refused naming the game as what
  computes formulas, a `-` before a name is refused, and so is a sum before an effect's `=`, `+=` or `-=`.
  `ast.Expr.Op.add` and `.sub`.
- A sum past what an i64 holds is `error.Overflow` at run time, evaluated with aegis's checked ints, never a wrap;
  the checker refuses one that always overflows.
- The checker works out each int expression's least and most (`check/interval.zig`): a bounded fact's bounds,
  a constant's and a number's value, anything an int holds otherwise, and a sum's from its sides. A comparison
  whose sides cannot meet folds to never or always, so `{ a + b > 300 }` over two ints bounded at 100 is reported as
  never offered; a set whose every possible value lies past the fact's bounds is refused.
- A watched comparison that reads one clock once, added or subtracted among anything else (`hour >= arrived + 3`),
  waits in the clock's heap where it next flips, worked out anew each time it is evaluated, so it moves when
  `arrived` changes; it wakes only at the instant its operator flips at. One that reads two clocks wakes when
  either moves.
- A speaker's delivery, the screenwriter's parenthetical: `DAD (quietly): I'd do it again.` It fills one tag of the
  line, of the key `check.Options.delivery` names, typed by the host's schema like any key: a closed list is
  checked, and a key typed as text puts the words in the string table beside the line. The line's text is still
  exactly what follows `:`. `ast.Line.delivery`; `check.Checked.tagsOf` gives a line's tags with it among them.
- The checker holds a name to one form: a tag whose key is an action (`[cutscene x]` for `[cutscene(x)]`), an
  effect that calls a key of the schema, and an extern action that is also a key of the host's or a registered
  kind's schema are refused, each naming the form meant.
- A control character in a row (a lone carriage return, NUL, any C0 or C1 control but a tab, DEL) is reported over
  its bytes; the row is kept as written, so the file still prints back.
- Every construct carries its range: each bracket (`Tag.span`, an effects step's `Stmt.span`), each brace and
  parenthetical (`Cond.cond_span`, `Cond.else_span`, `Choice.cond_span`, `Subsection.when_span`, `FlowIf.span`,
  `Section.kind_span`, `Facts.scope_span`, `Gather.label_span`, `Fact.marks`, `Extern.action_span`,
  `Extern.reads_span`, `Delivery.span`), a type where it is written (`Fact.type_span`, `Fact.key_span`,
  `Param.type_span`, `Extern.returns_span`), `Bounds.span`, an effect's (`Effect.span()`), `Flow.span` and
  `Call.span`. The spans property covers them: a field `x_span` is a node beside the others, and what `x` holds
  lies inside it.
- The reader keeps every byte. A file's tree holds its rows (`ast.File.rows`, `ast.Row`): each row's indentation,
  words, id, comment, the spaces before each and at its end, and its line ending (LF, CRLF, or none on a last row
  with no newline), and a UTF-8 byte-order mark the file begins with (`ast.File.bom`). `syntax.print` writes the
  tree as text: a file the reader takes prints back byte for byte, whatever is wrong in it.
- Every node of the tree carries the range it is written in: the file, the declarations and their entries
  (`Decl`, `CastEntry`, `Facts`, `Fact`, `Const`, `Extern`, `Param`, `Stamp`), sections and parts, tags, statements
  (from the first word to the end of the last thing under it), the pieces of text and a selection's branches, and
  expressions (an operator's from its left side to its right).
- Properties of the reader, run by the test step and fuzzed with the rest: any bytes print back from their tree, or
  are refused whole (not UTF-8, or past the size limit) and said to be; every node lies inside its parent and apart
  from its siblings, the root is the whole file and every diagnostic lies inside it; every name is exactly the range
  its word is written in. The proof story prints back byte for byte.

### Changed

- Pins aegis 0.5.0, xenoglyph 0.6.2, strand 0.16.0 and ensign 0.4.1, and requires Zig 0.17.1
  (`minimum_zig_version`), the family's Zig; development on preflight 0.21.1 and shakedown 0.8.0, with the release
  tier's Linux legs laid out by their measured seconds (`legs_seconds` in ci/workflow.json).
- preflight is a development dependency alone, where `.dependencies` listed it too: a game that depends on riverrun
  no longer fetches preflight and its tools.
- The properties over any bytes (facts and flows restored, stories and templates read, a checked story, a damaged
  story and string table) run under shakedown's `check`, as the reader's already did, where they ran on
  `std.testing.fuzz`: a failure shrinks to a tape that replays it.
- A `one of` fact always holds one of its values: it starts, and a reset puts it back, at its first listed value;
  `facts.Value.none` is gone, a snapshot and the JSON form always name the value, and a value a save names that the
  story no longer lists is lost to the first value and reported. A `one of` moment lists first the value meaning
  nothing happened. design.md "Where a value starts" says it once for every type.
- The cast note is the rest of the row after the quoted name: `ada "Ada" keeps the ferry`. A note after a dash
  (`—`, `–`, `-`) is refused, naming the row without it. Every story here and in the manual is rewritten so.
- The checker's reach is the runtime's: a choice point is passed where every choice there can be used up (a `*`
  whose body leads back to it) or closed, so "nothing reaches this" is said only where that cannot happen. A way past
  choices all used up by the scene's own flows can run off its end. A run-off is reported at the last row of each
  way that runs off, naming the scene or the part (was: on the scene's or part's name, once).
- A line whose words come out empty is not handed to the game, and its effects go with it (`run.Session.next`).
- The transcript tells a heading only where the place changes: `--from section.part` tells `== section` then
  `= part` once; a part of the section the flow is in tells `= part` alone (`Event.section.whole`). A query the
  flow asks is told under the heading of where it was asked (`Asked.where`, `Play.Place`).
- A thing the game names that the story does not is stood in for in `:set`, `--set`, a query's arguments and
  answers and an outcome, as in a package's command: `Input.set` and `Input.outcome` take `Arg`s, resolved when the
  input is taken.
- An extern's `one of` or `set of` parameter with a type among its values (`f(one of a, b, int)`) is refused,
  naming the form: two or more parameters are each named.
- Messages: `--set` on a clock and `:wait` on a fact name both forms (`:wait N` in a play, `--wait N` before it
  starts); `--from` with a pool's candidate says it is the pool's to pick; "more choices at once" is placed on the
  first choice's row; a fact an effect the reader refused would have written is not also warned of as one nothing
  sets (`ast.File.unread_writes`).
- The program writes standard output and standard error as streams through ensign's `stdout` and `stderr`, so
  output appended to a file (`>> log`) is appended and the two sharing a file follow each other.
- `Running.StandIn.name`: the name the play knows a thing by, so a package's news can say whom a role holds.
- `walk` fires the story's rules as a game does, so play and walk are held equal on stories with rules.
- `Play.Stop.at` (a `story.At`) replaces `Stop.step`; `Play.Options.steps` is null for the story's own bound.
- The checker's messages say "the game" where they said "the host": `` `x` is not a tag the game knows ``, `the game
  has no item_kind called …`, `past the game's 40`, `the game starts the story at …`, and the rest, as the program's
  help and the manual name it.
- A release's missing id is placed on the line's or the choice's own row, as `riverrun tag --check` places it, not
  over the rows under it, and says what needs one: ``a release needs an id on every line and choice, `^…` at the
  end of its row``.
- A line whose words or effects meet a named error leaves its flow at the line, so the error is placed there.
- `walk` gives the outcomes a line's effects owe (each its type's first value), where it stopped the section.
- `addStory` compiles with the `riverrun` program (`tools/riverrun.zig`, `riverrun compile`), which replaces
  `tools/compile.zig` and its hand-read arguments; its diagnostics take the program's form, with the range's end.
- A key stands once where it is, all its values in its one bracket: a second `[forks …]` on a section, or a
  `[delivery …]` beside `DAD (quietly):`, is refused naming the first. The proof's `wake` writes
  `[rooms front, kitchen, stairs]` for `[rooms] [rooms front, kitchen, stairs]`.
- Every name a story declares is a name: a fact's, a cast entry's id, an extern's and each value of a `one of` or
  `set of` are letters, digits and `_`, and a `one of` lists one value or more; each was taken as written.
- shakedown is pinned at main (ed5a873), whose fuzzer takes the `--build-arg` preflight's fuzz step gives.
- A bounded int starts, and its scope's reset puts it back, at the value in its range nearest 0 (`Value.start`,
  `Decl.start`, `FactDecl.start`), where it started at 0 even when 0 lay outside the range; a key of a bounded fact
  kept per thing reads so until set, and a snapshot leaves out a key that holds it. A fact's value always lies in its
  range. Nothing new is stored: the starting value is worked out from the kind and bounds.
- A chain of `and`, of `or` or of `+` and `-` holds at most 32 links, refused over the chain past that, and braces
  in words nest at most 8 deep, refused at the brace that opens past it (as deep as the string table's templates):
  a row of any length can no longer make the checker or the compiler recurse with it.
- **Breaking:** the compiled format is major 3 (docs/format.md): the terms `add` (25) and `sub` (26), which a
  major 2 reader could not step over. A story compiled before is refused by name and compiled again; snapshots are
  unchanged. A `-=` amount compiles to `0 amount sub`.
- An int's `+=` and `-=` take any int, where they took a number or a constant.
- **Breaking:** the story language is design B (docs/design.md, "The language"), and the reader reads it alone.
  `{ … }` the story asks, `[ … ]` the game is told, `( … )` qualifies, `->` is flow and nothing else:
  - tags are brackets on rows under what they describe, one tag a bracket: `# at 9.5 · heard door` at a line's end
    is `[at 9.5] [heard door]` on a row indented under the line; a section's under its heading, a part's under its
    heading, a cast entry's under the entry;
  - an effect is a bracket: `~ carried += play` is `[carried += play]`. Under a line, a choice or a part's heading
    the brackets first under it are its tags and its effects; anywhere else a row of brackets is a step of
    effects, and a tag there is refused;
  - a line's id is `^k7f3a2` at the end of its row, the tag `id` (`[id k7f3a2]` is refused);
  - a call is `-> name ->` (`->>` is gone), in a flow chosen by a condition too;
  - words chosen by a plural or a gender are `{n as one: … | other: …}` (`{n -> …}` is gone);
  - `extras:` and every list are separated by commas (`·` is gone);
  - `\[`, `\]`, `\^` and `\#` write the marks in words, beside `\{` and `\}`.
  Each mark of the first syntax is refused with the form that replaced it. `ast.Row.tags` and `before_tags` are
  `id` and `before_id`; `ast.Flow` is `{ span, kind }`; `Schema.Place.other` and `Schema.Places.other` are gone,
  since nothing but a line, a choice, a heading and a cast entry has tags.
- `syntax.Span` is a range of bytes, `{ file, start, end }`, not a line and a column. A line and a column are worked
  out when one is printed: `ast.File.place(span)` gives a `syntax.Place`, `{ line, col }`, and `Checker.place` a
  file's path with it. Every diagnostic, the reader's, the checker's and a package's, carries a range.
  `Span.none`, no place in the text, is placed at line 0, column 0.
- `ast.Decl` is `{ span, kind }`, its declarations under `kind` (`version` is the number alone); `ast.Piece` is
  `{ span, kind }`, its kinds under `kind`; `ast.Fact`, `ast.Tag`, `ast.Section` and `ast.Subsection` and the
  other nodes above take a `span`, which a package's `Kind.declare` gives the facts it makes.
- A statement written on a row after a condition (`{ met } Go.`) or a gather (`- (ask) * Run.`) has the row's id
  and the brackets under the row, as a part's one-line candidate has; the condition or the gather has none.
  `ast.Cond.on_row` says a condition and its statement share a row. What reaches the host is unchanged.
- The reader takes a file that begins with a UTF-8 byte-order mark, where it refused its first line.

### Fixed

- Scenes due in one move are each told in turn: one that ended the story with `-> end` dropped the others
  (`Play.stacked`). A key marked `interrupts` (`Schema.Key.interrupts`, tide's `at` and `every`) makes a section one
  the game runs into a flow, so its `<-` draws no warning.
- What the game did before the story starts is told before the first heading: a quest started by `--call` was told
  after the first scene's heading.
- A thing a command, a set or an outcome names is held to the vocabulary's list of its kind (`Play.Options.things`);
  stood in for only where the vocabulary lists none of that kind.
- A narration row may begin with a value: `{name(to)} has the parcel.` (`Checked.value_first`); a sum or a visit count
  there is a condition, as before.
- `:facts` lists every key a fact kept per thing holds, a stand-in's by its name and a package's own (a repeat
  quest's instance) by its kind and number.

- The checker crashed (`reached unreachable code`) on a choice written on a gather's row (`- * Go.`, `- (ask) *
  Run.`): it checks. Choices written together at one depth are one choice point, a gather's row's choice the first
  of them (`- (ask) * Run.` then `* Hide.` offer both); a choice on a condition's row stays that row's. The whole compiler's generator writes such
  rows.
- A line or a choice wider than the game allows is reported on its own row, and a line id used twice on the id
  itself, where both were placed over the statement and every row under it.
- An extern written with two unnamed parameters, `pay(int, int)`, is refused as more than one parameter, each to
  be named, where the reader said the pair was not a type.
- What the compiled format cannot hold is refused where it is written: a name that, joined with the names it is
  written within, passes 256 bytes, more facts, values, scopes, choices or speakers than the format holds. The
  builder's error used to escape the compiler with no place (`NameTooLong` for a 300-letter fact or section name, or
  a long line id that names its alternatives' state). Found by the whole compiler's property.
- A fact, an extern or an enumeration with an empty name (`  : int`, `  (int)`, `one of ,`) was read and checked,
  and the compiler then failed with `EmptyName` and no place. Found by the whole compiler's property.
- Two text tags of one key on one owner were given one line id, and the compiler failed with `DuplicateLineId`
  (now refused by the checker, above). Found by the whole compiler's property, over the proof.
- Resetting a scope that holds a bounded int whose range leaves out 0 trapped (`catch unreachable` on the set of 0);
  it is put back at its starting value, which always fits.
- `join` takes a vocabulary of any size: comparing every pair of a schema's keys ran past the compiler's default
  branch quota at a few dozen keys, and the vocabulary did not compile.
- A flow chosen by a condition with `|` before its `:` (`{ a | b: -> x }`) is refused, where it trapped.
- A list type that goes on under its fact (`set of a, b,` then `c` on the next row) places each name where it is
  written, where the names after the first row were placed by their offset on the first.
