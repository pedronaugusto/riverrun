# riverrun's design

riverrun runs stories written in `.river` files: what is said, by whom, on what condition, what a choice changes and
where the story goes next. A host engine reaches it through Zig, or through C. This page is the
design it is built to; what is built is marked so.

## What it owns

riverrun owns **story**: content, flow, facts and tags. It owns no time, rendering, input, file at run time or
mechanic, and it knows no host's words: no scope, tag or fact name is built in. A host's mechanics (timed listening,
a day of slots, rooms by hours) and its presentation are its own. The two meet through **tags**, which riverrun
carries and a host's schema types. *Protects:* one narrative system for every engine, and no engine's ideas inside
it.

## The language

A `.river` file is plain UTF-8 a writer reads top to bottom, indented by spaces. Words stand bare; what is for the
game falls into three delimiters, each with one meaning: `{ … }` the story asks, `[ … ]` the game is told, `( … )`
qualifies what stands before it. `->` is flow and nothing else, and the structure is Ink's weave on indentation.

```river
cast:
  mum   "Mum"
  dad   "Dad"     Frank, her father
facts (player):
  carried: set of play, gave, hands
facts (life):
  spot: one of stairs, piano, door, landing   (game)

== hide_1969
  [listen] [count 20]
MUM: You could still play, Frank. ^k7f3a2
  [at 9.5] [heard piano, door, landing]
  [carried += play]
DAD (quietly): Who'd listen? ^m2c9qd
  [at 12.5] [heard piano]
-> kitchen_1985

== kitchen_1985
DAD: Go.
- (ask)
* Who'll run the shop?
  DAD: I ran it before you could walk.
  -> ask
* { carried has play } You could still play, Dad.
  [known play]
  DAD: Who'd listen?
  -> ask
* Pick up the case.
  -> fork_1985
```

### Rows

A file is rows. A row's words are what follows its indentation, up to its comment; a row is one of these, by how
its words begin:

- **a declaration** at indentation zero: `version:`, `cast:`, `extras:`, `facts:` or `facts (scope):`, `const:`,
  `extern:`, and `module name` on the first row;
- **a heading:** `== name` a section, `= name` a part of one;
- **a row of brackets,** words that begin with `[`: direction for the game (below);
- **a statement:** a line, a choice (`*`, `+`), a gather (`-`), a condition (`{ … }`, `{ else }`) or a flow (`->`,
  `<-`).

Indentation is spaces. What is indented under a row, deeper than it, belongs to it. The rows under one row stand at
one indentation, the first's, as a section's own do; a row at none that is open is an error. `//` after a space, or at the
start of the words, begins a comment, which runs to the row's end; inside a bracket's quotes it is words. A row's
line ending is LF or CRLF. A control character in a row (a carriage return on its own, a NUL, any C0 or C1 control
but a tab, or DEL) is an error over that byte; the row is kept as it is written.

### Declarations

Seen by every file of the story:

- `cast:` ids with a display name in quotes, a note on who they are as the rest of the row, and tags in brackets on
  rows indented under the entry. Nothing marks where the note begins, since the quotes end the name: a note after a
  dash (`— the merchant`, the first form) is an error naming the form without it.
  ```
  cast:
    marta  "Marta"  the merchant
      [gender feminine]
  ```
  `extras:` people who speak once and need no name, separated by commas: `extras: a student, the youngest`. A
  speaker that is neither is an error. A cast entry takes tags, never effects.
- `facts (scope):` typed facts in a scope the host names; `(game)` marks a fact only the host writes,
  `(clock)` an int it only advances, and `(moment)` what happened (a lever pulled, a shot heard), held until rules
  and quests have seen it and never saved, then back where it starts ("Facts"). Only they read a moment;
  `happened(m)` asks whether one happened at all, its value aside: whether it holds other than where it starts. So a
  `one of` moment lists first the value that means nothing happened (`pulled: one of nothing, a, b, c`).
- `ref of kind` is a type for one of the host's things (a person, an item kind, a place), named in the story by
  its stable id (`wolf_pelt`) and checked against the host's manifest.
- **A fact kept per thing,** `opinion(person): int` or `mood(one of calm, angry): bool`, holds a value for each
  thing of a kind, or each value of an enumeration: read `opinion(marta) < 0`, written `[opinion(wife) -= 50]`,
  its key a thing's id, a ref fact or a value. It is stored sparsely, a value only for the keys set, each with its
  own stamp, so a rule reading `killed(hank)` wakes when hank's value moves and no other's. It is never a clock, a
  moment or text.
- `const:` fixed points every run shares (`dies_at = "ten past nine"`).
- `conditions:` a condition with a name, written as a heading's is, `can_cross  when { coins >= fare and not flooded }`,
  and read by it wherever a condition stands (`{ can_cross } Get in.`, `when { can_cross and dark }`) or true or false
  does. **It is worked out at each reading** and keeps nothing: it is the words in its braces, written once. So a rule
  that reads one wakes when a fact inside it changes, and a condition that can never hold says so wherever it is read.
  It is the story's and not a section's: it names facts as its module sees them, and `seen` in it counts a section,
  never a label or a part. What only rules and quests can read (a moment, `since_changed`), and a query that does not
  declare what it reads, may stand in one; who reads it is then held to what holds for those words. A condition made of
  others nests at most 16 deep and comes to at most 1024 terms, and one that comes back to itself is an error
  where it does. *Protects:* a question asked in twenty places, which a writer then changes in nineteen.
- `extern:` the host's vocabulary. `name(params) -> type` is a **query**, pure and callable anywhere; `name(params)`
  is an **action**, run when its line is reached; `name(params) -> type (action)` is an action with an **outcome**
  the host decides (a roll, a check, a fight). Parameters may be named (`kind: ref of item_kind, n: int`), and two
  or more are: a `one of` or `set of` keeps the commas after it as its own, so a type among its values
  (`f(one of a, b, int)`) is an error naming the form, never a value read silently; a
  query declares the stamp of what it reads, keyed by its parameters, `(reads stock(kind))`, so whatever
  evaluates it can be woken when that changes.
- A list, of a type's values, an extern's parameters, a stamp's keys or `extras:`, is separated by commas.
- **Modules.** A file may begin `module name`; what it declares is `name.x` to other modules, and an unqualified
  name resolves in its own module first, then the root; in a section whose kind declares names within it, the
  section's own come before both. *Protects:* hundreds of files and many writers without clashes.
- **A story's version,** `version: 3`, which migration rules count from.

### Sections and parts

`== name`, with nested `= name`. A section may have a kind in parentheses after its name: `(pool)`, `(pool N)`,
`(rules)`, or a kind a package registers with the compiler, such as a quest package's `(quest)`. Its tags stand
in brackets on rows indented under its heading:

```
== the_stranger (quest)
  [title "Who was he?"] [scope player]
facts (player):
  asked: set of margaret, tom, danny

= noticed      when { met }
  [stage] [active spawn_stranger]
  A man nobody knows stood at the foot of the coffin. ^q1a9
```

Under its heading a section may declare facts of its own, `facts:` or `facts (scope):`, named within it: `asked`
inside, `the_stranger.asked` to the rest of the story. Among them `(role)` marks one of the things the section is
about, given to it when it starts (a quest's stranger), which the story reads and never sets. A registered kind
may keep its sections per thing (`Kind.per`: a quest that runs many times, one instance a thing): every fact such a
section declares within it is kept per that kind of thing, and read and written inside it for the one it is
evaluated for, so `asked` there is this instance's, and `bounty.asked(lead)` names another's.

A part's body is indented under its heading. A part may be written on one row, `= ruth  when { kept has ruth }  She
sat up with whoever was ill.`, and then what is indented under that row belongs to its statement.

### Lines

`SPEAKER: text`, or narration with no speaker. A speaker is capitals, digits, `_` and spaces before `:`, and may
carry a **delivery** in parentheses, the screenwriter's parenthetical: `DAD (quietly): I'd do it again.` The
line's text is exactly what follows `:`, never assembled from pieces at run time; it holds:

- `{fact}`, a value;
- `{ condition: these words | those words }`, words chosen by a condition;
- `{seq: a | b | c}`, `{cycle: …}`, `{once: …}` and `{shuffle: …}`, alternatives, each keeping its own state in the
  `story` scope (a shuffle needs more than a count), moved on when its words are said: one inside words not chosen,
  or in a choice not offered, stays where it is;
- `{pelts as one: a pelt | other: {pelts} pelts}`, words chosen by a number's plural category, and
  `{marta as feminine: she | other: they}` by a gender: a cast member's, from its `[gender …]` tag, or a thing's,
  which the host answers. The labels are CLDR's (`zero`, `one`, `two`, `few`, `many`, `other`) or the genders
  (`masculine`, `feminine`, `neuter`, `other`), each language's string table labels its own, and `other`, which
  every language falls back to, is required.

- `[wave]these words[/wave]` and `[pause 0.5/]`, what the game is told about some of the words ("Marks", below).

Braces nest at most 8 deep in a line's words, as the string table's templates do. `\{`, `\}`, `\[`, `\]`, `\^` and
`\#` write the mark itself, so a bracket the player reads is written `\[`, words that end in `^word` are written
`\^word`, and a `#` alone among words is written `\#`.

**A line's id** is `^` and the id at the end of its row, after one space or more: `MUM: You could still play,
Frank. ^k7f3a2`. Letters, digits, `_` and `-`. It is riverrun's reserved `id` tag, which `riverrun tag` writes and
nobody types; a choice takes one the same way. An id anywhere else is an error.

**The delivery** fills one tag of the line: of the key the host's `Options.delivery` names, typed by the host's
schema like any key. A closed list (`(laughing)`, `(whisper)`) is checked, so a typo fails the build, and the game
animates or voices it; a key typed as text puts the words (`(laughing manically)`) in the string table beside the
line, for actors, captioners and translators. The words in the parentheses are the tag's one value, commas and all.
A delivery where the host names no key is an error.

### Brackets: what the game is told

`[ … ]` holds one thing for the game: a **tag** or an **effect**. Brackets stand on rows of their own, several to a
row, and a row of brackets holds brackets and nothing else (a comment aside). Among a line's words a bracket is a
**mark**, below.

- **a tag,** `[key]` or `[key value, value]`: a key and its values, separated by commas. A quoted value is words,
  and holds `,`, `]` and `//` as words: `[line "the scholarship · the city"]`.
- **an effect:** `[fact = value]`, `[set += item]`, `[set -= item]`, `[int += n]` and `[int -= n]` (any int: a
  number, a constant, a fact, a query's answer or a sum of them, `[trust += favour]`: approval, bonds, reputation),
  `[action(args)]` and `[fact = action(args)]`. In brackets `=`, `+=` and `-=` tell; in braces `=` asks. `=` means
  "equals" in both, and the delimiter says whether it is asked or told. The left of `=`, `+=` and `-=` is the one
  fact the effect writes, never a sum: `[a + b = 3]` is an error saying so.

What a bracket is, the reader decides by its form: a name followed by `(`, or by `=`, `+=` or `-=`, is an effect;
any other name is a tag's key. So `[cutscene x]` is a tag and `[cutscene(x)]` an action. The host's vocabulary
declares each name one or the other, never both: an extern action whose name is a key of the host's schema, or of
a registered kind's, is an error at the extern; a tag whose key is an action's name, and an effect that calls a
key's name, are errors naming the form that was meant.

**Whose a bracket is.** The rows of brackets indented directly under a row, before anything else under it, belong
to that row:

- under a **section's heading,** its tags. An effect there is an error: a section's effects are steps, written at
  its level.
- under a **part's heading,** its tags, and its effects are the part's first step (a rule's body is its effects).
- under a **line,** its tags, and its effects, which happen when the host delivers the line: a host that does not
  deliver it does not apply them, so a memory overheard in hide and seek is carried only if the line is heard.
  A line whose words come out empty when it is reached (a `{once: …}` used up, words chosen by a condition, a
  plural or a gender with none) is not delivered: the game is never handed a line with nothing to say, and its tags
  and effects go with it, unapplied. The checker warns where a line that can say nothing carries effects, so no
  effect is lost unseen; a `{once: …}` alone on a line with none under it is how a story says a thing once.
  Nothing but brackets stands under a line. A statement written on the row of a condition or a gather
  (`{ met } Go.`, `- In the morning.`) is the row's, and the brackets under the row are its.
- under a **choice,** its tags, and its effects, which are its first step once it is chosen.
- under a **cast entry,** its tags; an effect there is an error.

Anywhere else, at a section's level, inside a condition's block, under a choice after a line, a row of brackets
is an **effects step,** its effects in order, and a tag there is an error: indent it under the line, the choice or
the heading it describes. Nothing is indented under a row of brackets.

```river
== courier_day12
  [at day 12 evening] [courier]
[cutscene(courier_at_the_gate)]
A COURIER: Letter for you. Signed L. There's a fee on it, mind.
* Pay the fee.
  [paid = pay_fee(5)]
  { paid }
    A COURIER: Pleasure doing business.
    [give(letter_from_l)]
    [letter = carried]
```

`id` is riverrun's: a line's id, written `^id`, never `[id …]`; so are `gender` on a cast entry, `weight` on a
pool's candidate and `migrate` on a rule. Every other key is the host's or a package's, typed by its schema; a key
the schema marks `leads` carries the flow on into the host's mechanic; a value it types as text (a quest's
`[title "…"]`) is words a player reads, which go into the string table under an id made of where the tag stands,
so a translation carries them and a typo fixed keeps them; and a value it leaves to a judge is held to the story by
the package that defines the key (`[every week]` names one of a calendar's units).

### Marks: what the game is told about some of the words

A bracket among a line's or a choice's words tells the game something about those words alone: `ADA: The [wave 2]whole
river[/wave] moved.[pause 0.5/]`. It is a tag that has a place in the words. `[key]` or `[key value, value]` opens a
mark and `[/key]` ends it; `[key value/]` stands at one point and marks no words. The game is handed the line clean,
`The whole river moved.`, and beside it each mark: its key, its values, and where it starts and ends in those words,
in bytes, worked out after every value and branch is written, so a mark around `{name}` is as long as the name.

- **The same form as a tag, and the same schema.** A mark's key is one the vocabulary declares for `words`
  (`.on = .{ .words = true }`), typed as any key is, so `[wvae]` fails the check with its place. A name followed by
  `=` or `(` is an effect, which stands on a row of its own, and the reader says so. A mark's values are taken as
  written, never worked out: `{` in one is a brace.
- **Marks may nest and may overlap:** `[/key]` ends the mark of that key opened last, whatever else is open. A game
  that wants a tree refuses the overlap itself; the runtime gives positions, which hold either.
- **Every run of words ends what it opens.** A mark opened in a branch, `{met: [b]Ada[/b] | She}`, ends in it, and one
  opened outside a branch ends outside it: so whatever is chosen, what the game is handed is whole. A mark never
  ended, and an end of nothing opened, are errors at the bracket. *Protects:* a voice, a colour or a sound that would
  run on past its words in the one branch nobody tested.
- **Values are never read for marks.** What a player typed into `{name}` is words, brackets and all.
- **A row that begins with a bracket** is a row of brackets while it holds brackets alone, none of them a `[/key]` or
  a `[key/]`. With words after it, or with one of those, it is narration that begins with a mark. `\[` and `\]` are
  the marks themselves.
- **Translations** carry the marks, since only the translator knows which words of theirs the wave is on. Held to the
  story, a translation may move them, and use one twice; one the line has not is an error, one left out a warning.
- **Marks take no width,** and a line of marks and no words says nothing: a pause between two lines is a tag's or an
  effect's, and the check says so.

At most 16 are open at once.

Built: all of it.

### Choices, gathers and conditions

- **Choices:** `*` is offered once, `+` stays; `{ condition }` before the text gates one. A gated choice is still
  returned, marked closed, so a host can show it locked. A gather `-` joins the branches; `- (label)` names it. A mark
  needs no space after it, `*Run.`; a `-` before a word is that word's, `-5 degrees`, and a gather's has a space or
  its `(` after it. Nesting is by indentation alone. Choices written together at one depth are one choice point, the
  first of them on a gather's row or not: `- (ask) * Run.` and then `* Hide.` offer Run and Hide together, and the
  gather's mark says only where the flow rejoins (`-> ask` comes back to the point). A choice on a condition's row
  (`{ met } * Wave.`) is that row's, gated by it as one point of its own.
- **Conditions:** `{ condition } line` for one line; `{ condition }` above an indented block, with `{ else }` after
  it. Inline conditions are for words, blocks for whole lines. Braces at a row's start holding a value a line can
  say, a name or a query's answer that is words, a number or a value of a list (not a visit count, which a
  condition reads as seen), begin a line of narration that says it first: `{name(to)} has the parcel.` So do several
  of them, `{first} {last} came in.`, each spaced as it is written. A sum there is a condition, as written.
- **Expressions:** `=` and `!=` between two values of one type (not sets), `<`, `<=`, `>`, `>=` on ints, `+` and `-`
  between them (below), `has` and `hasnt` on sets, `and`, `or`, `not`, queries, `seen(name)`, the visits of a section,
  part or label (an int; true when above zero), `how_many(set)`, the values a set holds, `{ how_many(clues) >= 3 }`,
  and in rules `since_changed(fact, clock)`. No multiplication, division
  or loops: the host computes, through its queries.

### Counting: `+` and `-`

A story counts and compares its own state with integer addition and subtraction: `{ coins >= fee + tip }`,
`{ day >= promised_on + tolerance }`, `[trust += favour]`, `DAD: That's {owed - paid} you still owe me.` A number
the writer wants named is a constant or a fact, so `promised_on + tolerance` rather than `promised_on + 3`.

- **Between ints:** int facts (a bounded one, a clock, one kept per thing read for a key), int constants, numbers,
  the answers of queries that return an int, `seen(name)`, `how_many(set)`, `since_changed(…)` and a package's int builtins. Anything
  else beside `+` or `-` is an error naming what it is.
- **Where an int stands:** either side of a comparison in a condition, `{ … }`; the right of an effect, `[fact = …]`,
  `[int += …]`, `[int -= …]`; a value a line says, `{owed - paid}`, or chooses its words by, `{owed - paid as one: …
  | other: …}`; an argument of a query that takes an int. A sum is never a condition on its own, never a
  constant (a constant is a value written), and never the fact an effect writes.
- **How it binds:** tighter than the comparisons, left to right: `a - b + c >= d` is `((a - b) + c) >= d`. Parentheses
  group, as they group conditions: `a - (b + c)`. A chain holds at most 32 links, as a chain of `and` or `or` does. A
  number may be written negative, `-3`; a `-` before a name is an error, which `0 - x` writes.
- **What stays the game's:** `*`, `/` and `%` are errors that name the boundary: a formula (a rate, a scaling, a
  percentage, a price with its discount) is the game's, asked for by name through a query in `extern:`. So is
  anything that loops: the story's flow already loops, through `-> ask`, sticky choices, rules and calls.
- **Exact:** an int is 64 bits, and a sum or a difference that leaves them is a named error at run time,
  `Overflow`, never a wrap. A change, `+=` or `-=`, that would carry a bounded fact past its range stops at the
  nearer end, and a set, `=`, past it is refused, whatever the value is written as. A sum is worked out from the
  facts each time it is read and kept nowhere but in the fact an effect writes, so saves and replays hold what they
  held.
- **What the checker proves:** each int expression's least and most. A number and a constant are themselves; a
  bounded fact is its bounds, which it holds from the start; any other int is anything 64 bits hold;
  a sum adds its sides' least and most, a difference takes the other side's most from its least and its least from
  its most. A comparison whose sides cannot meet is decided: `{ a + b > 300 }` with `a` and `b` from 0 to 100 can
  never hold, so a choice gated on it is reported as never offered. A sum that lies wholly past 64 bits is an
  error, since it always overflows; one made of bounded facts, constants and numbers is proved never to. Where an
  int is unbounded the checker decides less, and it never decides wrongly.

### Flow

`-> name` jumps (a section, a part or a label), `-> name ->` calls it and comes back to the row after, `<-`
returns, `-> end` ends, and `{ condition: -> a | -> b }` goes one way or the other, each way a jump, a call or a
return.

### Pools and rules

- **Pools:** a `(pool)` section's candidates are parts with `when { condition }`. riverrun picks the most specific
  candidate that holds (the most comparisons joined by `and`), the least recently seen among equals, with a seed
  that lives in the facts. `(pool N)` gives up to N. A candidate may carry `[weight n]`, riverrun's own: a pool
  where any does draws among its most specific matching candidates by weight (1 for one with none), from the seed
  and the turn, recency set aside, so "the merchant mentions the rumour three times in ten" is the writer's and a
  replay draws the same.
- **Rules:** a `(rules)` section's parts are rules, each `= name when { condition }` with its effects in brackets
  under it and nothing else. A rule fires when its condition becomes true: false when last evaluated, true now; it
  does not fire again until its condition has been false and become true again. Each time a rules section is
  evaluated it fires at most one rule, the first in the order written whose condition just became true; the others
  that became true with it wait to become true again. Nothing goes to a rules section and nothing reaches it by
  flow: what its rules read reaches it. A puzzle with an order, honor that drifts back, a reaction to a crime, a
  threshold a faction acts on: rules over facts, and a state machine is an enumeration fact and the rules that move
  it. A rule tagged `[migrate n]` is a migration: it runs once, when a save from a version before `n` is first
  restored under a story of version `n` or later, for a change of meaning healing cannot derive (two facts merged,
  a scale rescaled); it needs no condition, and is never watched.
  `since_changed(fact, clock)` reads how far a `(clock)` fact has moved since `fact` last changed, and
  `happened(moment)` whether a moment happened, in rules and in what a package watches; a condition reading a fact
  kept per thing by a key written as a constant is filed under that key alone; a query a watched condition asks
  (a rule's, a quest's stage's) must declare its stamp, so the condition wakes when its answer may change, while
  one asked in words or effects is asked when they are said.

### One way to write each thing

The reader reads this syntax and no other. Where it costs nothing, a mark of riverrun's earlier syntax is an error
that names the form that replaced it: `~ x` (write `[x]`), `# key` after a line's words (write `[key]` under the
line, or `\#` for the mark), `->> x` (write `-> x ->`), `{n -> one: …}` (write `{n as one: …}`), `·` between tags
or names (a bracket each, or commas), `[id x]` (write `^x` at the line's end).

### The grammar

The rows above, as the reader reads them. `NL` ends a row and `IND` is its indentation, in spaces: what is indented
deeper under a row belongs to it. The manual's reference card shows this grammar, held to it by its test step.

```text
file        = [ "module" name NL ] { row }
row         = IND ( declaration | heading | brackets | statement ) [ " ^" id ] [ comment ] NL
comment     = "//" { any }                     ; at the start of the words, or after a space

declaration = "version:" int
            | "cast:" NL { IND name quoted [ words ] NL { IND brackets NL } }
            | "extras:" words { "," words }
            | "facts" [ "(" name ")" ] ":" NL { IND fact NL }
            | "const:" NL { IND name "=" ( int | quoted | "true" | "false" ) NL }
            | "conditions:" NL { IND name "when" "{" expr "}" NL }
            | "extern:" NL { IND extern NL }
fact        = name [ "(" ( name | "one of" list ) ")" ] ":" type { "(game)" | "(clock)" | "(moment)" | "(role)" }
type        = "bool" | "int" [ "from" int "to" int ] | "text" | "one of" list | "set of" list | "ref of" name
list        = name { "," name }
extern      = name "(" [ params ] ")" [ "->" type ] [ "(action)" ] [ "(reads" name [ "(" list ")" ] ")" ]
params      = type | name ":" type { "," name ":" type }

heading     = "==" name [ "(" ( "pool" [ int ] | "rules" | name ) ")" ]
            | "=" name [ "when" "{" expr "}" ] [ statement ]
brackets    = "[" bracket "]" { "[" bracket "]" }
bracket     = name [ value { "," value } ]                    ; a tag
            | place [ "(" expr ")" ] ( "=" | "+=" | "-=" ) expr  ; an effect on a fact
            | place "(" [ expr { "," expr } ] ")"             ; an action
value       = word { word } | quoted
place       = name [ "." name ]                               ; what a module or a section declares, `harbour.met`

statement   = line | flow
            | ( "*" | "+" ) [ "{" expr "}" ] words
            | "-" [ "(" name ")" ] [ statement ]
            | "{" expr "}" [ statement ] | "{ else }"
line        = [ SPEAKER [ " (" words ")" ] ": " ] words
flow        = "->" ( place | "end" ) [ "->" ] | "<-"
            | "{" expr ":" flow "|" flow "}"
words       = { text | escape | mark | "{" expr "}" | "{" expr ":" words "|" words "}"
              | "{" ( "seq" | "cycle" | "once" | "shuffle" ) ":" words { "|" words } "}"
              | "{" expr "as" label ":" words { "|" label ":" words } "}" }
mark        = "[" name [ value { "," value } ] [ "/" ] "]" | "[/" name "]"   ; each ended in the words it opened in
label       = "zero" | "one" | "two" | "few" | "many" | "masculine" | "feminine" | "neuter" | "other"
escape      = "\{" | "\}" | "\[" | "\]" | "\^" | "\#"

expr        = or
or          = and { "or" and }
and         = not { "and" not }
not         = "not" not | rel
rel         = sum [ ( "=" | "!=" | "<" | "<=" | ">" | ">=" | "has" | "hasnt" ) sum ]
sum         = atom { ( "+" | "-" ) atom }
atom        = place [ "(" [ expr { "," expr } ] ")" ] | int | quoted | "true" | "false" | "(" expr ")"
```

Built: the reader and the checker, all of the above.

## Conversations

A conversation with several speakers needs no construct of its own:

- **Interjections** are calls into a pool: `-> barks ->` after a line, whose candidates are conditioned on who is
  present (a `(game)` fact). A pool where nothing holds says nothing.
- **Interruptions** are the host's: it calls a section into a running flow, which says it and returns to the line
  after the one being delivered, with `<-`, or ends with `-> end`. A key the vocabulary marks `interrupts` (tide's
  `at` and `every`) says the game runs the section so: the checker takes `<-` there as going back to a caller.
- **Flows:** several cursors over the same facts, for conversations held at once.
- **Checks with outcomes:** `[persuaded = persuade(margaret, 12)]` stops the flow at an action; the host decides the
  outcome, sets the fact, and the story branches on it. riverrun never rolls.

## Facts

- **Where a value starts.** A fact always holds a value of its type, from the start: before anything sets it, after
  a reset of its scope, and for every key of one kept per thing until that key is set. A `bool` starts false, an
  `int` 0, a bounded int at the value in its range nearest 0, a `one of` at its first listed value, a set empty,
  text with no words, a `ref` with no thing; a query's answer the game has not given is its type's first value the
  same way. There is no hidden "none": `{ rain = none }` is refused unless `none` is a value of the list, and a
  writer who wants "not yet" lists a value for it first (`rain: one of unknown, pouring, easing`). *Protects:* what
  the story reads is always a value a writer wrote.
- **Bounded ints,** `honor: int from -100 to 100`: a fact's value always lies in its range. It starts, and a reset
  of its scope puts it back, at the value in the range nearest 0 (0 where 0 is in it, 5 for `int from 5 to 10`, the
  upper bound of a range wholly below 0), as does every key of one kept per thing until that key is set; a change
  stops at the nearer end; a set past the bounds is refused (by the checker where every value the expression can
  have lies past them, by the store at run time); and a save restored under tighter bounds holds its value at the
  nearer end and reports it. Honor, karma, approval, reputation.
- **Types:** `bool`, `int`, `one of …`, `set of …`, text (only for names the player types), and `ref of kind`,
  the host's handle for one of its things. A story names things by stable text ids, resolved to handles once at
  load, never to 0, which is no thing; a snapshot saves a named thing by its id (`run.RefLookup`), so a host may
  renumber its handles, and any other ref by its handle, which must then be lasting.
- **Scopes** are named by the story and stored by the host; riverrun keeps them apart. A game that replays lives
  might save `life` per life and keep `player` across them; riverrun knows neither name.
- **The reserved scope `story`** holds what riverrun itself counts: visits, alternatives, pools' memory and the seed.
  The host saves it like any other.
- **An interface:** riverrun reads and writes facts by id and type through a store the host gives it. The default
  store is in memory; an engine can back facts with its own world state, so they save, replicate and journal as its
  other state does.
- **A change notifies only what reads it:** a subscriber names facts and learns which changed. A store marks each
  change, a fact kept per thing with its key, in a log of its latest marks, so what reads many facts follows the
  marks rather than asking each one, and asks every stamp only once it has fallen behind the log. A quest system
  stands on this.
- **A snapshot** of a scope is versioned bytes with the story's hash. Restored under another version, facts are
  matched by name and the dropped and new ones are reported; a readable JSON form goes through strand. A fact a
  restore gives back is marked as changed, so what reads it is told, and `since_changed` goes on from the clock value
  the save kept for it in the `story` scope, which a host restores with the others. A store of the host's own says
  which facts a restore gave back, `Changes.putBack`.

## The compiler

It runs at build time. A game's build calls `riverrun.addStory(b, dep, .{ .files, .vocabulary, .packages,
.release })`, `dep` being riverrun asked by `riverrun.building(b)` (below), and imports the module it returns,
which embeds the graph and the string table. The vocabulary is a Zig file of the host's: `pub const options` (its
tag schema, its widths and things), `pub const packages`, each package's `riverrun.Package` (its kinds, the tags it
adds anywhere, its check and its compile pass), and `pub const passes` for the host's own. `riverrun.join` joins
each package in after the host's, and two kinds of one name or one key twice where both may stand fail to compile,
so nothing a package adds shadows another silently. It is Zig, not data, because a registered kind carries
functions; the compiler is built for the machine doing the building, with the vocabulary compiled in, as the
`riverrun` program ("The program", below), and prints every diagnostic as `riverrun check` does.

1. **Read** each file: a hand-written recursive-descent parser into a tree that keeps every byte (each row's
   indentation, words, id, comment, spaces and line ending, so the tree prints the file back byte for byte), every
   node and diagnostic carrying the range of bytes it is about; the compiler, the checker and the tools read that
   one tree. What it cannot read it says once and keeps as a hole ("A story half written", below). A fuzz target for each parser, and properties that the tree prints back and its ranges nest.
2. **Resolve** against one index of every file's declarations: speakers, facts, constants, externs, sections, labels
   and modules.
3. **Check**, reporting every error, not the first:
   - types;
   - every section reachable from where the host starts the story (its `entries`) and from every section of a
     registered kind, which its package runs and no vocabulary lists, a section a tag names counting as an edge;
   - no path that runs off a scene without `-> end`, a return, a jump or a tag that leads on, each way that runs off
     reported at its last row and naming the scene or the part, one error to a row;
   - what the flow reaches, as the runtime reaches it: past a choice point where every choice there can be used up
     or closed (a `*` whose body leads back to the point, a choice whose condition the checker cannot show always
     holds), as the runtime goes past choices when none is open; "nothing reaches this" only where that cannot
     happen, as behind a `+` always open. A way past choices all used up by the scene's own flows coming back can
     run off its end; one past choices the game's facts close, or used up only by way of another section or a
     caller, is not counted so, since whether that happens is the game's to say. Choice points are read as
     compiled ("Choices, gathers and conditions").
     A property holds the two together: over generated stories, no row a play reaches is one the checker said
     nothing reaches;
   - narration that reads like a line (its first words the id, name or words of a speaker its module sees, then a
     colon: `Ada: …`, `ADA:No space`) is a warning naming the form a line takes;
   - no choice whose condition can never hold, where that is decidable: from constants, enumerations, and the
     least and most of ints ("Counting");
   - `(game)` facts never set by the story, and a story fact nothing sets (an effect whose value could not be read
     sets its fact still, so the refusal is said once);
   - tags against the host's schema, so a typo fails with a file and a line;
   - text width against the host's limit, measured by xenoglyph;
   - line ids unique; a release build refuses a line without one.
4. **Emit** the compiled format, and a JSON dump through strand for tools.

The compiler enters every declaration in an index first (facts, types, externs, the cast, visit counts, sections),
then compiles each file's sections against it alone, then runs each package's pass, then links: the builder writes
the graph, reads it back and validates it, and writes the string table for its hash. A file's steps depend only on
the index and its own tree, so a cache keyed by both can keep a file's steps between builds; that cache is not built
yet, and every build compiles every file. Facts declared without a scope are kept in riverrun's scope `default`.
**Line ids:** `riverrun tag` writes an id, `^id`, at the end of every line that has none ("The program", below);
a development build derives missing ones (`~` and a hash of the section with its module, the part, the position, the
speaker and the words). **The format's limits** (a name, with the names it is written within, of at most 256 bytes; so
many facts, values, choices) are the compiler's to meet, and it reports one where the declaration or statement that
meets it is written, never as an error with no place.
*Protects:* translations, recorded voices and model characters keyed on a line and surviving a typo fix.

Built: all of it, `addStory` included.

### A story half written

An editor asks what is wrong at every keystroke, of a text that at most keystrokes is half a word. Three things have
to hold: a mistake hides no other, a mistake is said once and not again as what follows from it, and the answer
comes at once.

**The tree has holes.** What the reader cannot read it reports and keeps, as a hole in the smallest thing it is part
of, and reads on:

- an expression keeps what stands before the mistake (`{ coins > }` still asks for `coins`) and has a hole for the
  rest, a call not closed being all hole; one that was whole before the mistake (`{ coins x }`) is kept in the hole,
  and what it names is checked. The checker finds no type in a hole and says nothing of it;
- a line's words go on past a stray `}` or a `[` not closed, and stop only at a `{` not closed, since what it holds
  cannot be told from what follows it;
- a row that is no statement keeps the rows under it, and they are checked where they stand. After it nothing is said
  of a way that runs off or of a row nothing reaches, since the row may have been the way; one with a `->` in it may
  have led anywhere, so while it stands nothing in the story is called unreached;
- a heading whose name is not one heads its section all the same: its rows are checked, and nothing goes to it. One
  whose kind is not one is a section of a kind not known: its rows are checked, and nothing is said of its shape.

**A refused declaration is a name known.** Its name is kept without what it declares, and nothing is said where it is
used: a fact whose type is half typed is one mistake, not one at every line that reads it, and so is one with no `:`
yet, by the name its row begins with. An id at the end of a row that was refused is not told as misplaced. A flow to
a name so kept goes somewhere unknown, so nothing is then called unreached.

**What is said once:** one problem to an expression, a bracket and a declaration, the first in it. Everything else is
said for every one there is. A story with a hole is never compiled.

**One page is read again, and the story checked again.** `Manuscript.edit` takes a page's new text, reads that page
alone, keeps every other page's tree, and drops what the last check found; `check` then checks the whole story, since
a name changed on one page is used on any. Both are linear in what they read. There is no finer cache: what a
declaration touches is known only by looking at every use of it, which is what checking is.

`river.syntax.parse` alone gives one file's own mistakes, for a text with no story around it.

Built: all of it. It is a call a program makes; an editor's own side, a language server or a plugin, is not here.

## The program

`riverrun` is what a writer runs, or an AI writing for one: `riverrun check`, `riverrun tag`, `riverrun play`,
`riverrun translate`, `riverrun page`, `riverrun graph`, `riverrun count` and `riverrun compile`, its arguments read by
ensign. A vocabulary is Zig, since a package's
kinds, judges, checks and passes are functions, so no program can read one when it starts: the game's build makes the program with its vocabulary and
its packages compiled in, `riverrun.addProgram(b, dep, .{ .vocabulary, .packages })`, and that program is the one
`addStory` compiles the story with. `addStory` hands it back, `Story.program`, with `Story.check`, a step that runs
`riverrun check` over the story's files; a game installs the program, or hangs the step on one of its own, so a
writer checks the story without building the game:

```zig sketch
const story = riverrun.addStory(b, river, .{ .files = …, .vocabulary = b.path("src/vocabulary.zig"), .packages = … });
b.installArtifact(story.program); // zig-out/bin/riverrun check story/*.river
b.step("story", "Check the story without building the game").dependOn(&story.check.step);
```

So `riverrun check` checks exactly what the game's build does: one vocabulary, the game's, in one program, with the
same reader, checker, packages' checks and compile passes; there is no second description of the vocabulary, a file
of names beside the Zig, to fall out of step with it. *Protects:* a story that checks builds.

- **`riverrun check [--release] FILE…`** reads the files as one story (names one file uses from another are found
  across them), checks it and compiles it in memory, writing nothing: a package's compile pass can refuse a story
  too, and what the build refuses `check` must. `--release` checks as a release build: every line and choice
  needs its id.
- **`riverrun tag [--check] FILE…`** writes ` ^id` at the end of every line and choice that has none, before its
  comment, through the tree that keeps every byte, and prints the name of each file it changed. Every other byte
  is as it was, an id once written never changes, every new id is new to all the files given, and a second run
  changes nothing. A file the reader refuses is reported and nothing is written: an id goes only where the reader
  reads a line. `--check` changes nothing and reports each line and choice without an id, for a release's CI.
- **`riverrun play [--from SECTION] [--set FACT=VALUE…] [--wait N…] [--call COMMAND…] [--script PATH] [--input INPUT…] FILE…`**
  checks the story as `check` does, compiles it in memory, and plays it as the game would, the writer in the
  game's place ("Playing", below): in the terminal, or from a script of inputs, writing a transcript.
- **`riverrun page --player PATH --to PATH [--title TEXT] [--style PATH] [--translation PATH] [--from SECTION] [--set FACT=VALUE…] [--wait N…] [--call COMMAND…] FILE…`**
  checks the story as `check` does and writes it as one HTML file a reader plays in a browser ("A page", below); what
  it starts from is given as to `play`.
- **`riverrun graph [--as dot|mermaid] FILE…`** and **`riverrun count FILE…`** check the story as `check` does and
  print how its sections lead to one another, and how much is said ("The graph, and the counts").
- **`riverrun compile --graph PATH --words PATH [--release] FILE…`** is what `addStory` runs: `check`, then the
  graph and the string table written, the diagnostics to standard error.
- **`riverrun translate --to PATH [--locale TAG] FILE…`** writes a language's file, or brings it up to date
  ("Translations", below); `check` and `compile` take each file with `--translation`, and `play` tells the story in one.

**Diagnostics**, one to a line, in one form for every command, which a person reads, an editor jumps to and an AI
parses:

```
story/kitchen.river:12:5-12:9: error: `MUMM` is not a speaker: speakers come from `cast:` and `extras:`
```

the path as it was given; where the range starts and where it ends, each `line:column` from 1, columns counting
bytes, the end just past the range's last byte (so `12:5-12:5` is a place to insert at); `error` or `warning`; the
message. What is about a whole file has its path alone (`story/x.river: error: there is no such file`), and what is
about no file, the host's vocabulary, the program's name (`riverrun: error: …`). `check` and `tag` print to
standard output, and nothing when nothing is wrong; `compile`, run inside a build, to standard error. The exit
status is 0 when there is no error (warnings allowed), 1 when there is one (or a line without an id under
`tag --check`, or a file that cannot be read or written), and 2 when the command line is mistaken, which ensign
answers with the usage.

**An id** is `^` and six characters, a letter then five letters or digits, lowercase, from Crockford's base 32
(no `i`, `l`, `o` or `u`): `^k7f3a2`. It is what translations, recorded voices and saves key on, and once written
it is the line's for good, through any edit of its words, a move to another section, a rename. So it says nothing
about where its line is (an id that named its section would lie after a move); it reads aloud and types back
without a 1 taken for an l or a 0 for an o; it is one name on a file system that ignores case, as a voice file is
named by its id; and no spreadsheet reads it as a number. `tag` makes it without a clock or chance: a hash of the
line's section, part, place among its section's lines and choices, and words, hashed again until it is unused in
the story's files, so the same files in the same order always get the same ids. There are 22 × 32⁵ of them, about
7.4 × 10⁸; a two-hour story of 5,000 lines holds a few in a hundred thousand.

**What the documentation shows, checked.** A package's documentation shows stories that `addCheck` checks in its
tests, each a whole story under `docs/examples/` (the manual's under `docs/manual/stories/`), and `addExcerptsTest`
holds every ` ```river ` block of its Markdown, and every story indented under a Zig file's `//!` comment, to rows of
one of those, so an example a writer copies is text that checks. What the program prints is shown the same way: a
` ```console ` block is a run, `$ riverrun …` and everything it printed, which `addShownRuns` runs in the test step
and holds to a file beside the story byte for byte, and `addExcerptsTest` holds the block to; a
` ```river refused ` block is rows of a story such a run of `riverrun check` refuses; and a story shown before and
after `riverrun tag` is held to what `tag` writes. The manual's index says how its chapters are written to this.

**Its logic is `riverrun-tools`** (`riverrun.tools(dep)`), the model every tool shows: `Manuscript`, a story's files
read to their trees with every diagnostic, checked and compiled as the build does; `report`, the form above; `tag`,
the ids (`missing`, `give`); `walk`, a compiled story loaded as a game loads it and told a bounded number of steps,
its rules fired as a game fires them;
`trial`, a story put through all of it, as the whole compiler's property does; `page`, a story and its player in one
file; `excerpts`; and `Play`,
`transcript` and `script`, a story played. The program parses its command line, reads and writes files and the
terminal, and nothing else: the editor to come holds a `Manuscript`, plays it with the same `Play`, and calls the
same functions.

### Playing

A writer cannot see a story run without a game, and an AI writing one needs to run it without a terminal. `riverrun
play` plays it as its game would, with the writer, or the AI, in the game's place.

**One session, four fronts.** `Play` (in `riverrun-tools`) is the story played: the runtime's own session over the
story loaded as a game loads it (`walk.Loaded`), its rules fired over the facts (`react.Rules`), and each package's
runtime run beside it, as in the game. It gives, in order, what a game is given (`next`): a section's heading as
the flow comes to it; a line with its speaker, delivery, tags and effects; an effects step; the choices on offer,
closed ones marked; an action whose outcome the game decides; each query the story asked and what it was
answered; a rule that fired; what a package's runtime did (a quest's stage reached with its journal line, a
schedule come due); the end; or a run-time error. It takes what a game gives back (`give`): a choice, an outcome,
a fact set, a query's answer, a clock moved, a call into a package. The terminal prints it and reads the player's rows; a script gives
the rows up front and the transcript is written; a page draws it for a reader ("A page", below); the editor's play
button will draw the same events and give the same inputs. There is no second runtime: `Play` drives `run.Session` as `walk` does, `walk` fires the story's rules
as a game does (settled when the story starts and after every change, a rule's outcomes given once the rules
settle), and a property holds that the two tell the same for the same choices, rules and all. *Protects:* what a
writer plays is what the game tells.

**The game's side.** What the game *keeps*, its `(game)` facts, its queries' answers and its clocks, is the
player's to set; it stands until changed, and it is shown wherever the story reads it: a query asked is told with
its answer, the type's first value until the player sets one (`? lived(go) = false (not set)`). What the game
*decides at a moment*, a choice or an action's outcome, is waited for: the terminal asks the player then, a script
gives its next row, the editor shows the question. One model for every front, and it is the runtime's own: a
query is pure and asked any time, so it reads state the player keeps; an action's outcome stops the flow until it
is given, so it is asked. Asking a query's answer each time it is evaluated would ask the same question over and
over in conditions, rules and quests, and could not be asked mid-evaluation at all; a default never shown would
steer the story unseen. *Protects:* a played story never stops on what a game would know, and never hides what it
assumed.

**How the game would run it.** The play starts where the game starts the story (the vocabulary's first entry, or
the first section nothing leads to), or at `--from SECTION`, with what the game has set when it starts (`--set`,
`--wait`). A line's effects are applied when the line is delivered: once the next thing is asked for, after the
line was shown, so a rule its effect wakes fires after it. A section that runs out, or ends, with a tag the
vocabulary marks `leads` naming a section goes on there, as the game's mechanic would: the section the flow ended in
(`Session.endedIn`), which for one whose last step is a call is where it called. A package's runtime is
started over the loaded story and stepped whenever the facts change; a clock it keeps is moved by it, and a
section it says came due is told into the flow as an interruption, as a game tells a scene that comes up; scenes due
in one move are told in turn, each when the one before goes back, and one that ends the story leaves the rest to be
told, each anew. What the game did before the story starts (`--set`, `--wait`, `--call`), and what that and the
facts the story starts with set off (a quest started, a rule fired), is told before the story's first heading; a
scene it made due comes up as the story starts, before its first row, and the start goes on when it goes back. A
thing a command, a set or an outcome names is held to the vocabulary's list where the vocabulary lists that kind
(`check.Options.things`, as the checker holds the story), and stood in for where it does not. Nothing
is random and nothing reads the time, so a play is its inputs: going back one input is playing again from the
start with the inputs but the last (`back`).

**What a package offers.** A package's `riverrun.Package` carries `running` (`riverrun.Running`): `start` over the
loaded story and its facts (null when the story has nothing of the package's), `step` after the facts changed,
`advance` for a clock it keeps, `bump` for a query's answer set, `builtins` for its builtins, each saying what it
did as news (`what`, `name`, a player's words, the effects the game would apply and where each is written, a section
come due). cairn's quests and tide's time are run so; a vocabulary that lists the package plays it with nothing
more.

**Whatever a game can do to a story, a play can.** The game reaches a story two ways, and the play takes both as
inputs. What it does through riverrun's own runtime, a fact set, a query answered, a clock moved, a choice, an
outcome, is the play's own input (`:set`, `:wait`, a number, a value). What it does through a package is the
package's to offer: its `commands`, each a name (`start`), what it applies to in the story being played (a quest by
name), its parameters typed as an extern's are (a thing of a kind, a number, a value of a list), and words for
`:help`. The list is data, made over the story when the package starts, so `:help` prints it, a script's row is
read against it and refused in words where it does not fit (``there is no quest `nope` to :start: bounty,
the_stranger``; ``:start bounty takes target=PERSON: `target` is missing``), and the editor draws a control from it.
A command is an input like any other: kept with the inputs, so `:back`, `:restart` and a script give it again, and
told as the row typed. **A thing the game names that the story does not is the game's,** wherever the game reaches
the story: a command's parameter, a fact or a key `:set` and `--set` write, a query's argument or answer, an
outcome. Each names the story's thing of that name, else one of the game's that the play stands in for under that
name, made when the input is taken (so `--set 'name(hilde) = "Hilde"'` and `--call 'start delivery giver=hilde'`
name one hilde, in either order); a thing of another kind is refused. A name mistyped is then a new thing of the
game's, which the transcript shows by its name. The package refuses what does not fit the
story as it stands (a quest that runs once, started twice), before anything changed. riverrun knows commands and
nothing of quests: cairn offers `:start QUEST ROLE=THING…` and `:bind QUEST ROLE=THING…`, the game's `start` and
`bind`. No package's command takes a name of the play's own, or another's: `join` refuses it. A `(clock)` fact is
riverrun's, so moving one is the play's `:wait` whoever keeps it; a package that keeps the clock moves it
(`advance`), as the game calls the package to move it. A move past what an int holds is refused by the play itself, in
the same words for every clock, before a package is asked. What the game does by mechanics of its own, which no call
of riverrun's or a package's carries (a pool a tag names drawn, a `[day]`'s sticky choices offered again), is the
game's and does not run in play. *Protects:* an AI writing a story can try, from a script, everything the game will do
to it.

**In the terminal** a line reads as a line, `SPEAKER (delivery): words`; what the game is told stands in brackets
under it, as the story writes it; choices are numbered; colour only when the output is a terminal. A writer types
a choice's number, an outcome when one is asked, or one of a few commands, each there because trying a scene
needs it and no other way gives it: `:facts [FACT…]` (the facts not at the value they start at, or those named),
`:set FACT = VALUE` (a fact, `+=` and `-=` to add or take, `FACT(KEY)` for a fact kept per thing, or
`QUERY(ARGS) = VALUE` for what a query answers from now on: the game's state, which a scene tried alone needs),
`:wait N [CLOCK]` (time passing, the one way a clock moves), `:back` and `:restart` (try the other way), `:quit`,
`:help`, and the packages' commands (`:start bounty target=wolf`), which `:help` lists with what each applies to in
the story. A fact set, or a command taken, while choices wait offers them again as they now hold.

**From a script** every input is given up front, one row each, exactly as typed (`--script PATH`, `--input` for
each, or standard input when it is not a terminal), what the game did before the story starts given as options
(`--set`, `--wait`, `--call 'start bounty target=wolf'`), and the play is written as a transcript to standard
output:

```
> 4
DAD: Go on. Go.
22:31. The bus stop is four minutes away.
== fork_1985
  [fork] [seam]
? lived(go) = false (not set)
? lived(stay) = false (not set)
* 1 Get on
  [side go] [picture fork_go] [line the scholarship · the city · whoever she'd be]
* 2 Stay
  [side stay] [picture fork_stay] [line her father · the shop · whoever she already is]
> 2
[life = stay]
== day_1998
  [day] [slots morning, noon, afternoon, evening] [then day_end_1998]
```

Each row says what it is by how it begins: `==` a section the flow came to (`=` a part), its tags indented under
it, told where the place changes and only there, so a reader always knows where the flow is and no heading is told
twice in a row: `== section` and then `= part` where the flow comes into a part from elsewhere (a play started at
`section.part` among them, and coming back from a call), `= part` alone where it comes to a part of the section it
is in; `NAME (delivery): words` a line, words alone narration (`\` before narration that begins with one of these
marks), ` ^id` at its end where it has one; `[…]` rows indented under a line or a choice its tags and then its
effects (a value in quotes only where it holds a comma, a bracket, a quote or `//`), at the margin effects
reached on their own (actions among them, `[give(letter)]`); `* N` a choice, `* N (closed)` one that cannot be
taken; `? query(args) = value` a query and its answer, `(not set)` where the player set none, and `? action(args)
-> kind` an outcome waited for, and once given, `[fact = value]` at the margin, the outcome written into its fact;
`!` what fired or happened (`! rule section.rule`, `! reached the_stranger.noticed`
with the journal's words under it, `! due ramen`); `> row` an input as given; `-> end` the end; and a run-time error
in the diagnostics' one form, placed where what met it is written (`story/kitchen.river:12:9-12:21: error: a sum,
or a change, passed what an int holds (64 bits) (Overflow)`). Each row comes after what caused it: a query a line's
words or a condition asks is told before the row it decides, under the heading of the place it was asked (a
condition in a section that then says nothing, before the flow goes on elsewhere, is told under that section's
heading, not the next), and one a package asks while it works out what
happened is told under that news, as part of it (`! reached the_stranger.named`, its journal line, then
`  ? name(stranger) = "Tom"`). The
same script, start and story always give the same transcript: it holds no handle, address or time. It is what a
test pins and what an AI reads back. The exit status says how it ended: 0 the story came to its end; 3 it waits
for an input the script did not give (said on standard error); 4 it stopped on a run-time error; 1 the story does
not check, or a row could not be taken (`script.play:4:1-4:2: error: there is no choice 5: 3 are offered`, or
`riverrun: error: the input `5`: …` for an `--input`); 2 the command line is mistaken.

**Every run-time error has its place.** Every effect, condition and value is written on some row of some file, and
the compiler keeps where (`compile.Where`: each step, choice, effect and term of the graph). The runtime says what of
the story a named error was met at (`story.At`): the effect being worked out or applied, the terms of the condition
or value being evaluated, the choice, or else the step the flow is at (`run.Session.metAt`, `react.Rules.metAt`, a
package's `Told.stopAt`); a host that applies effects places one by `Session.toldEffects`, a rule's `written`, a
package's news' `written`. So an error is placed at the effect that raised it, the Nth of a run, under a line, in a
rule, or in a quest's stage, and at the condition of a rule or a stage, never at the line that woke it; the editor
places it by the same data. What has no row says what it is about instead: a package that cannot load its block,
rules and packages that kept setting each other off for 64 rounds (placed at the first rule still firing, the rest
named), a quest that reached two endings at once (named).

**Bounded.** A play stops, named, rather than run on: a stretch without waiting for the player longer than the
story has steps, and 10,000 more (`Endless`), and every bound the runtime names. A story that never comes back to a
step is never stopped, however long a kinetic stretch; one that goes round is stopped at the step it goes on from,
with the sections it keeps coming back to (``it keeps coming back to `a`, `b` (Endless)``). There is no option:
going round 10,000 times without the player is never what a writer means, and a story that only goes on is never
stopped, so a knob would only move the place a loop is reported.

Built: all of it. Not built: saving a play session, the editor's front.

### A page

A story is shown to someone who has neither the game nor the program: one HTML file, opened from a disk or a site,
with nothing fetched from anywhere.

**One truth.** The page plays the story with `Play`, the one `riverrun play` drives, compiled to WebAssembly with the
game's vocabulary and its packages in it. So the rules fire, a quest reaches its stages, what leads on leads on, a
line's plural is chosen and a shuffle shuffles as they do in the program, and there is no second runtime to fall out
of step. The page's own script draws what `Play` tells and hands back what the reader answers, as the rows a player
types (`2`, `true`, `:back`), and knows nothing else of stories.

**What it costs who does not want one: nothing.** The WebAssembly is made by the build and only when a page is asked
for: `addPlayer` compiles it, from riverrun and the packages asked for by `riverrun.inPage(b)`, and `addPage` runs
`riverrun page`, which puts the player, the compiled story and its words into the file. The program carries no
player, so it says where one is to be given: `riverrun page --player PATH`.

```zig sketch
const player = riverrun.addPlayer(b, b.dependency("riverrun", riverrun.inPage(b)), .{ .vocabulary = …, .packages = … });
const page = riverrun.addPage(b, story.program, player, &.{b.path("story/main.river")}, .{ .title = "The ferry" });
b.getInstallStep().dependOn(&b.addInstallFile(page, "ferry.html").step);
```

**The game's side** is as in `play`: a query is answered with what `--set` says or else its type's first value, a
clock moves by `--wait`, and an action's outcome is asked of the reader. What the page shows is what a player of the
game would be shown, the lines, the choices, a journal's words, and not what the game is told; the tags and the marks
stand in the page as attributes (`data-tag-picture` on a line, and on `<main>` for the section's; `data-mark-wave` on
the marked words), so a stylesheet given with `--style` can draw them.

**A story cannot run script in the page.** Its graph, its words and its start are in the file as base64, which holds
no markup; what is told is put in the page as text, never as markup; the title is escaped. The page's policy
(`Content-Security-Policy`) allows the one script and the one stylesheet in it, by their hashes, and no request at
all, so nothing is fetched even were it asked for.

**Played by keyboard and by a screen reader.** A choice is a button in a numbered list, reached by Tab and taken by
Enter, Space or its number. When it is taken, the focus goes to the first of the new lines, so a screen reader reads
on from there, and a keyboard is not left where a button was. A closed choice is a disabled button. The story's
language is the page's, and the page's own few words (Back, Start again, The end), which are English, say that they
are. It follows the reader's colours, light or dark, and works at any width.

**Kept.** A telling is its seed and its inputs, so that is what the page keeps, in the browser's own storage under the
story's hash, and it plays them again when it is opened: a story compiled again begins anew. Going back is `Play`'s.
Each new telling draws a new seed, so a shuffle is not the same for every reader; `Play.Options.seed` is where it
goes.

Built.

### The graph, and the counts

A writer asks two things of a story that no line of it says: how its scenes hang together, and how much of it there
is, since words are what an actor and a translator are paid by.

**Data first.** `river.graph.of` makes one `Graph` of a checked story, and everything drawn or printed is made from it:

- a node for each section, and for each part of a scene, with its kind, whether the story starts there, where it is
  written and what is said in it. A pool's candidates are the pool's own to pick, a rule is no place, and a registered
  kind's parts are its package's, so none of them is a node;
- an edge for each `->` and `-> name ->` as written, with its place, the words of the choice it is under, and whether a
  condition stands before it; for a tag that names a section; and from a scene with no body of its own to the part it
  opens with. An edge to the end has no node. A flow to a label stays where it is, and `<-` goes back to whoever
  called, so neither is an edge;
- the counts, lines, choices and words, of each node, of each speaker with narration first, and of the whole.

**A word is counted as it is written.** Each branch of words that vary is counted once, as a translator meets it and
an actor reads it, not as often as it may be said; a value is a word; a tag, a mark and an effect are none. What is a
word is Unicode's to say (UAX #29), so a language that writes no spaces is counted too, an ideograph a word.

**Text second.** `riverrun graph` writes the graph for Graphviz (`--as dot`) or for Mermaid (`--as mermaid`, what it
writes unasked, since a page on a forge draws it), and `riverrun count` the counts as a table. A call's line is
broken, a tag's says `(tag)`, a flow a condition stands before says `(if)`, and a section of rules, to which nothing
goes, is left out. A name or a choice's words can hold anything, and each form's own escapes keep them words. A story with an error is not
drawn: `check` says what is wrong first.

The graph is of the story as written and not of what can happen in it: an edge is there whether or not its condition
ever holds. What the checker proves of the same edges (nothing leads here, this never ends) it says itself.

Built.

## Translations

A translation is a string table for the same graph, and a game swaps one in as it swaps nothing else. What a
translator and an actor hold is a text file a language, `po/fr.po`, which `riverrun translate` writes and brings up
to date, and which `check` and `addStory` hold to the story as they hold the story to the game.

**A line is known by its id, and a sentence by its words.** The two known answers each lack one half. A tool that
knows a string by its words (gettext's `msgid` alone) loses the translation when a comma moves, and gives one
translation to two lines that read the same and mean two things. A tool that knows it by an id alone keeps the
translation and cannot say that the sentence it was made from is gone. riverrun has the ids already, `^k7f3a2`, which
`riverrun tag` writes and nobody types, so an entry is found by its id through any edit or move; and each entry
keeps the words it was made from, so a line reworded since is told as that, with the words it had. A writer does
nothing by hand for either.

**The file is gettext's PO,** which every translator's tool opens, and it holds what is needed with nothing left over:

```
#. Dad [delivery quietly]
#. {0}: dies_at
#: story/kitchen.river:12
#, fuzzy
#| msgid "Frank died at {0}."
msgctxt "k7f3a2"
msgid "Frank died, at {0}."
msgstr "Frank est mort à {0}."
```

`#.` says who speaks and how, and what each place holds as the writer wrote it: an actor's script is the same file.
`msgctxt` is the line's id; `msgid` its template, the words with a numbered place for each value and each choice of
words; `msgstr` the same in the language, its places moved, left out or used twice as the language needs, a plural's
branches labelled with its own categories. `#, fuzzy` with `#|` is PO's own way to say that the words were made for
an older line. gettext's plural entries are refused: a line's plural is in its template, where it can stand beside
another. Every line of the string table is an entry: lines, choices, speakers' names and notes, and a tag's words.

- **`riverrun translate --to po/fr.po [--locale fr] FILE…`** writes the file, or brings it up to date: a new line comes
  with no words; one reworded keeps its words, marked older, with the line they were made for, and loses the mark if
  the line is put back; one gone from the story is kept at the end as PO keeps what is obsolete (`#~`), and comes
  back with its line. A translator's own notes (`#`) and flags stay. The same story and file always give the same
  bytes. A line needs its id, so a story with one untagged is refused, as a release refuses it.
- **What the check tells,** each at its place: a line with no words, at the entry, or at the line where the file has
  none; words made for an older line, whether marked or found by comparing; a place the line has not, a branch or a
  category wrong, a brace not closed; words wider than the game's box; an entry of no line; and a PO file that is
  not one. In a development build what is only unfinished (no words, older words) is a warning, and the story's own
  words stand in where there are none; a release refuses it. What the runtime could not tell is an error in both.
- **`addStory`** takes `translations`, each a name and its file, and its module has `translations`, the tables by name.
  A session's words are the table it was given: a game that changes language gives another (`Session.words`), and a
  line in hand is worded again in it (`held`).

*Protects:* a translation that a typo fixed, a scene moved or a line reworded never loses, and never hides.

Built: all of it.

## The compiled format

**Graph data**, not bytecode: sections as nodes, lines, choices, gathers and pool candidates as their entries, jumps
and calls as edges, and conditions and effects as small postfix arrays over fact, constant and extern ids. Arrays of
structs of plain integers, little-endian, with a header carrying the version and the story's hash. The **string
table** is a file of its own keyed by line id, so a translation replaces it whole without touching the graph. It
holds each line whole, as a template with numbered places for its values and chosen words (`{0}`, `{1:a|b}`), so a
translator can reorder a sentence. Externs carry an action flag, since an action may return an outcome. A
reader validates every index before use and never trusts the bytes. `docs/format.md` specifies it, so another
engine's runtime can read it without this library.

Why a graph and not a bytecode VM: a player reads a line for seconds, so speed decides nothing. A graph is what tools
draw, so the compiled story is the graph they read rather than one rebuilt from instructions; a save names a section
and a line id, which survive edits, where an instruction offset moves with any edit; and reachability and dead ends
are exact over fixed node kinds. The cost is expressiveness: riverrun has no functions, loops or text assembled at
run time, and procedural text comes from the host's queries.

### What packages add

A package is one `riverrun.Package` in a vocabulary's `packages`, and one mechanism: functions of its own that
riverrun calls at fixed points of its work, with its own state, each reporting through riverrun's diagnostics. It
registers kinds of section (`(quest)`), each with a tag schema its sections are held to before the host's, and
builtins their conditions may call (`since(stage, fact) -> int`), whose arguments name things of the story, never
values. The compiled story carries each builtin call for the package to answer, and a
named, versioned **block** the package owns beside the graph. A query's stamp and a `(clock)` fact are carried too,
so a package can wake a condition only when what it reads moves.

A kind's sections may bring facts into the story (`Kind.declare`): read from the section's own text, and the
story's where a section draws on others (a quest on the shared rules it inherits), before any name is resolved, each is a `facts (scope):` entry as the reader would have made it (`check.Declared`), entered in
the index after the story's own declarations, so it is typed, scoped, read by conditions, compiled and saved in
snapshots like any other, and a name declared twice is reported with both places. A calendar keeps `weekday` and
`slot`, which the story then reads and never declares; a quest's stages are declared within it, `the_stranger.named`
to the rest of the story and `named` inside the quest, so two quests' stages never meet, and a stage that would hide
a name the story declares is refused.

A key's value may be judged rather than typed (`Schema.Value.judge`), the key a kind's or one a package adds
anywhere: the package is handed each such tag where it stands (its section and part, its place and the tags beside
it) with the checker, and reports what is wrong where the value is written (`Tag.at`, each value's place), as
`.values_of` and `.section` are riverrun's own judgements. An instant of a calendar, a schedule's unit, a reference to a quest's stage: what a word or a fixed
list cannot say. A tag whose count is wrong is reported for that and never judged.

A package reports through riverrun's diagnostics, never beside them. Its checks are a pass of the checker's
(`check.Options.passes`), run inside `check.run` once riverrun's are done, over the checked story: what no schema can
type (a calendar that does not hold together, a quest that can get stuck) is reported with `Checker.err` where it is
written, and printed `file:line:col` as riverrun's own. Its compile pass reports the same way (`Compiler.err`), and
the story is refused; a pass that fails without saying why is reported by its name. *Protects:* no check a tool must
remember to run, and no build that fails without a place.

**A package's build.** A package with a compiler side offers it in its `build.zig` as `pub fn compiler(dep:
*std.Build.Dependency) ?*std.Build.Module`: the module of that instance of the package, made on the first ask and
kept in the instance, on the riverrun its own build depends on; null until lazy dependencies are fetched, as
`riverrun.compiler(dep)` is. Its build asks riverrun, and every other dependency, with `.{ .target, .optimize }`
and nothing more. A story's build asks riverrun and each such package by `riverrun.building(b)`, the machine doing
the building at ReleaseSafe, and hands each compiler side to `addStory` by the name its vocabulary imports:

```zig sketch
const river = b.dependency("riverrun", riverrun.building(b));
const tide_side = tide.compiler(b.dependency("tide", riverrun.building(b))) orelse return;
const story = riverrun.addStory(b, river, .{ .files = &.{b.path("episodes/ep1/story.river")},
    .vocabulary = b.path("src/vocabulary.zig"), .packages = &.{.{ .name = "tide-compiler", .module = tide_side }} });
exe.root_module.addImport("story", story.module);
exe.root_module.addImport("tide", b.dependency("tide", .{ .target = target, .optimize = optimize }).module("tide"));
```

Zig keeps one instance of a package for one set of arguments, so asked alike they are one: the compiler, the
vocabulary and every package's compiler side hold one riverrun, and the game, its runtime side and each package's
runtime hold another, for the game's target. Two in one compilation would be two kinds of every type, so `addStory`
refuses, by its name, a package whose compiler side stands on another riverrun. A package that builds on packages
(a game's package on tide and cairn) asks them by the same arguments from its own `compiler`, and gets the same instances.
*Protects:* one riverrun in each program by construction, and packages any engine's build can register.

## The runtime

A small data-oriented Zig **executor** walks the graph. There is no virtual machine.

```
Story.init(bytes, options) · Strings.init(bytes, options)
Host.bind(gpa, story, user, impls, problems) · resolveStory(gpa, story, resolver, problems)
Session.init(gpa, story, strings, store, host, options)
start(flow, section) · next(flow) → line | choices | effects | action | end · held(flow) → line
choose(flow, i) · outcome(flow, value) · interrupt(flow, section) · offerAgain(flow) · stop(flow)
metAt(flow) → what an error was met at · toldEffects(flow) → where the step's effects are written
endedIn(flow) → the section it ended in · interruptions(flow) → how many it has yet to go back from
saveCursors() → bytes · restoreCursors(bytes) → report      (facts: snapshot and restore per scope)
```

- **`next` walks until it has something for the host**: branches, gathers, jumps, calls and pools are walked
  through. A line comes with its own effects, and says where it is written: its section, and its part where it is in
  one, however the flow came to it, so a host that chooses a mechanic by a section's tags needs no index of its own;
  choices come open or closed, a once-only choice gone after it is taken, and when none is open the flow goes past
  them; an effects step on its own comes as `effects`; a line whose words come out empty is walked past, never
  handed over, its effects with it.
- **The host is bound by name at load.** The story's externs carry names and signatures; a Zig host binds a struct
  of functions, reflected by field name into a table indexed by extern id, and a host in another language binds a
  function pointer and its data per name through `Binder`. Every extern must be bound with its signature, or the
  bind fails naming what is unbound or mismatched; at run time a call is an array index.
- **Calls carry their context:** the flow that asked, whose facts each scope holds (`setOwner`: a player, a
  region), so a query on a server knows whose inventory it counts, and the thing a section kept per thing is
  evaluated for (a quest's instance). An evaluation may be given its section's roles, which its terms then read. An emitted action carries the same context.
- **Things the host owns are resolved once.** A story names them by stable text ids of a kind (`wolf_pelt`, a
  `ref of item_kind`); the host resolves each to its own 64-bit handle at load, refusing an id it does not know, and
  the evaluator only ever sees handles.
- **Effects are emitted, never applied.** The host applies them: at once, or as commands at its own tick boundary,
  so its journal, replay, undo and network authority cover the story too. The executor writes only its own
  bookkeeping, in the reserved `story` scope: visits, alternatives, pools' memory and the turn.
- **Effects handed over together happen in the order written:** each one's values are worked out over what those
  before it leave (`facts.Ahead`, a store over the host's), so `[a = 1] [b = a]` sets both, in a row, under a line
  or a rule, and among the rules of one round. A query among them is asked of the game as it is before any is
  applied, and an outcome a line's effects ask for is not known to those after it.
- **Conditions are a formula evaluator,** a tight loop over a postfix array: it cannot loop, branch the story or call
  what the host did not declare.
- **Queries** may be evaluated at any time; **actions** only when their step is reached, and nothing looks ahead. An
  action with an outcome is handed over on its own (`action`, which the bound host can `perform`), and its flow
  waits until the host gives `outcome`,
  which the session writes into the result fact. Actions with outcomes in a line's effects hold the flow the same way,
  in order.
- **Pools** give the most specific candidates that hold, then the least recently given, then an order the seed and
  the turn decide, so equals take turns; `(pool N)` gives N, one after another.
- **A section runs out** when a step has no next: a call or an interruption goes back to where it began, a pool to
  its next candidate; with nothing to go back to, the flow ends. `<-` runs a section out at once.
- **Interruptions** run a section as a call and come back to the step after the one being delivered, or to the
  choices being offered, which are offered again.
- **Cursors are saved by name:** each step by its section, its place in that section and its line id. Restored under
  a recompiled story, a step that moved is found by its line id and one that is gone ends its flow, as the report
  says. A step with no line id (effects, a condition, a call) is saved by the way to it from the line or choice it
  comes after, or from its section's start, and found by that way: gone where a step on it is of another kind, unless
  it comes straight after that line, when the flow goes on with whatever comes straight after it now.
- **A flow is saved at any step the host is shown,** a line in its hand among them. The line `next` last handed over
  is held by its flow until the next step, a start, a stop or an interruption, and saved with the cursors with what
  its slots held. Restored, the flow holds it again: `held` hands it over again, worded as it was, its effects worked
  out from the facts restored, and `next` goes on after it as it would have. So a host saves where its player is, a
  line half typed or a count's next line waiting, and going back resumes there rather than at the line before. Why
  `held` and not `next` handing it again: `next` keeps one meaning, the step after the one in hand, so a host that
  saved after acting on its line never sees it twice, and one that holds a line asks for it. Why the slots and not
  the words or the facts: saying a line moves its alternatives on, and the host's writes since (the line's own
  effects among them) would word it otherwise, while the slots reword it in any translation. Only an outcome owed
  refuses a save.
- **A language's rules are the host's:** the plural category of a number in the string table's locale, and a
  thing's gender, given as `Language` in a session's options; without them plurals are English's and every thing's
  gender is `other`. riverrun ships no CLDR tables: a host brings its locales' plural rules.
- **Deterministic:** no clock, no I/O, no randomness outside the seed in `story`. Each flow keeps one arena, reset at
  every step, so a step allocates nothing once the arena has grown; what a step hands over is valid until that
  flow's next step.
- **Every bound is a named error:** call depth 64 (calls, interruptions and pools together), choices at a point 32,
  candidates given at once 8, outcomes owed by one step 8, facts 65,535, flows 16, a sum or a difference past what
  64 bits hold (`Overflow`), and a step walking 100,000 nodes without saying anything (`NoProgress`, a loop of
  jumps). The session says what of the story each was met at (`metAt`, a `story.At`: an effect, a condition's or a
  value's terms, a choice, a step), which the compiler's `Where` turns into the place it is written.

Built.

## Reach

- **The core is Zig,** with the caller's allocator and no globals, I/O or clock; it builds freestanding, so it runs
  in WebAssembly as well as in a game.
- **A C boundary,** `src/ffi/riverrun.h` and a library ("From C"), to reach C and C++, Rust, C#, GDExtension, Unreal
  and Swift.
- **The `riverrun` program:** `check`, `tag`, `play` and `compile` ("The program").
- **A story reloaded as it is written** is the host's: it watches its files, compiles them with `riverrun-compiler`,
  and restores the facts and the cursors it saved under the new story.

Built.

### From C

Another engine links a library and includes one header, written by hand. What it reaches is the runtime: a story
compiled at build time, told over facts that riverrun keeps. The compiler stays a program an engine's build runs,
`riverrun compile`.

- **One handle, one owner.** `riverrun_open` takes the compiled story, its words, the queries and actions the host
  answers and an allocator, and gives a `riverrun_story`: the graph, the facts, the flows and the rules together.
  Everything it hands out (a line's words, a save's bytes) is the story's, and the header says of each until when it
  is valid; everything it is given is the host's, and is copied before the call returns. So nothing is ever freed
  across the boundary but the story itself, with `riverrun_close`. *Protects:* the question C asks of every pointer,
  answered once.
- **The host's allocator,** two functions, `allocate` and `release`, each told the size and the alignment. There is no
  default: the library links no C library, so it runs where there is none.
- **A failure is a value.** Every function that can fail returns a `riverrun_status`, one for each named error, zero
  for none, and what it was to fill is left as it was. What the host passes is checked: a null where bytes are
  promised, a flow, a fact or an item past the last, a value of the wrong kind. What cannot be checked is a handle
  that was closed, or never opened, and a pointer to fewer bytes than its length says.
- **The version is shaken on first.** The options begin with `RIVERRUN_ABI`, the number the header was written for, and
  a library that serves another refuses them before it reads any more. Any change to a struct, a value or a
  function's meaning changes the number; a library serves one.
- **The queries and the actions are bound when the story is opened,** each by its name with the kinds it takes and
  gives, as `Binder` binds them for Zig: one the story declares and nothing answers, or answers with another
  signature, is refused then, each told to `problem`, and never met in play.
- **While a query is asked, the story may only be read,** and while an action is performed its facts may be set too;
  any other call into the same story then is `RIVERRUN_BUSY`. A query is asked in the middle of a step, which a second
  step would pull from under it. A story is one thread's at a time; two stories share nothing.
- **Effects are handed out, and applied when the host says.** A step carries its effects, and `riverrun_apply` does
  what the last step of a flow asks: its facts are set, and its actions performed through what they are bound to, their
  outcomes given. A host that applies them itself, a journal's or a server's, reads them from the step and never calls
  it, and gives an outcome with `riverrun_outcome`. `riverrun_settle` runs the story's rules until none fires, their
  effects applied in the same way.
- **The facts are riverrun's,** in the default store: a host reads and sets each by a number it looks up once by name,
  and saves and loads each scope, and the flows, as bytes. A store of the host's own, and what a package adds at run
  time (a quest's stages, a calendar's day), are reached from Zig: a section of a kind a package registers can be
  told, and a condition that calls a package's builtin fails with `RIVERRUN_NO_BUILTINS`.

The library is the package's own artifact, `riverrun`, static or dynamic (`-Dlinkage`): `zig build` leaves it and the
header in `zig-out`, for any target Zig builds for, and a Zig build that links it takes it with
`dep.artifact("riverrun")`. A game that takes the module alone never compiles it.

The header and the exports are held to each other by a test: a C file that includes the header is compiled by Zig's C
compiler into the test, where it says the size of every struct and the place of every field, checked against the
Zig ones; and tells a story through every function it declares, memory running out at each place it can.

Built.

## Reacting to facts

What happens when facts change, rather than when a flow is told, is the `react` layer's.

- **`Watch` evaluates a condition only when what it reads may have changed.** A condition is filed under every
  fact it reads, under the stamp of every query it asks (by the query's keyed arguments where they are constants in
  the condition, else by the stamp's family), and, where a comparison reads a `(clock)` fact, a `since_changed` or a
  builtin whose answer moves with a clock (`Builtin.moves`, cairn's `since` over a day) once, added or subtracted
  among anything else, under the clock's value where that comparison can next flip, in a heap per clock:
  `hour >= arrived + 3` waits for `hour` to reach `arrived + 3`, and is filed anew each time it is evaluated, so
  when `arrived` changes it waits for the new value. A comparison that reads two clocks, or one clock twice, is
  filed under each clock and wakes when either moves. A condition may be watched for a thing
  (`this`, a quest's instance) and given roles, constants to it, so `alive(giver)` is filed under its giver's key
  alone; one removed is taken out of all it was filed under, and its id is the next one's. A step takes what
  changed (the store's stamps, the stamps the host bumped, the clocks' moves) and evaluates what was filed there,
  in the order the conditions were added, each once: a clock ticking wakes only the comparisons whose moment came,
  and one moving back, a restored moment, wakes every comparison with it.
- **A moment is over once every condition that reads it has seen it:** at the end of the step that evaluated the last
  of them, each moment goes back to its initial value, so what read it falls at the next step and can rise again at
  the next moment. With a budget, moments wait for those left, however much else is marked meanwhile.
- **Every watch over a store sees a moment once.** A story's rules and a package's quests each keep a `Watch` over the
  same facts, and neither knows of the other: each joins the store's `Changes` as a reader that says how far it has
  read (`Changes.join`), and the last to see a moment puts it back where it starts. To a watch that has seen it the
  moment is over at the end of that step, though the store holds it on for another: its conditions, and what its
  client does about them, read the facts through `view`, where it is. So what a rule or a quest does never hangs on
  which was stepped first, or how often. A moment set again to another value is one none has seen; set again to the
  value it still holds, it is the same one. A watch made while a moment is on sees it; one let go is waited for no
  more, and one kept and never stepped keeps every moment on, so a host steps each watch it has, or lets it go.
  *Protects:* a host that runs both has nothing to hand between them, and nothing to forget.
- **A step reports what it evaluated and what each holds now;** a client keeps what each held before, as rules keep
  it in the facts, so the report survives a save. Nothing allocates in a step once the conditions are added; a
  budget evaluates that many and leaves the rest first in line, so every marked condition has its turn and a budget
  changes when, never what: a rules section with one rule evaluated has all of its marked rules evaluated in that
  step, past the budget where it must, so which of them fires is what it would have been.
- **`Rules` fires a story's rules sections over a `Watch`.** What each rule last held is kept in the reserved scope
  (`rule.<section>.<rule>`), so a restored save fires nothing twice; a rule true when the story first starts fires
  at the first step. A step is one round and returns the rules that fired with their effects, emitted. One that fails
  (a query the game could not answer, a sum past an int) has fired nothing and kept nothing, and the next fires what
  it would have. The host applies them and steps again, and `settle` does the rounds for a host that applies at
  once, bounded by a named error, `NoFixedPoint`, after 64.
- **A step in two halves** is for a client of a `Watch` with work of its own that may fail: `evaluate`, then `finish`
  once that work is done, or `again` to give the step up with nothing lost. `more` says whether the budget stopped the
  last `evaluate` with a condition left, for a client that acts only once every one was seen, and `evaluateToo` takes
  one the budget left into the step, for a client that acts on some of them together.
- **A package's own conditions** (cairn's quests) are added to a `Watch` for the thing each is evaluated for, with
  its roles and the facts its builtins read, and given the package's meaning on top: one evaluator for every
  reaction.

```
Watch.init(gpa, story, store, host, owners, options) · add(terms, user, for) → cond · remove(cond)
bump(family, keyed) · step() → evaluated · holds(cond) · markAll()
evaluate() → evaluated · evaluateToo(cond) · more() · finish() · again() · view() → store
Rules.init(gpa, story, store, host, owners, options) · step() → fired · settle(user, apply) → rounds
start() · migrate() → fired
```

- **Migrations:** the version a save was taken under is a fact of the reserved scope. `start` marks a new game of
  the story's version; `migrate`, after a restore, fires each migration to a version past the save's and no later
  than the story's, in order, whose condition holds, then marks the save of the story's version, so each runs once.
  Each is worked out over what those before it leave, so a save several versions behind ends where one migrated at
  every version would.

Built.

## The code, by layer

Each layer is a folder beside its root file, and imports only those before it:

```
syntax    files → a syntax tree that keeps every byte, with ranges, and back       built
saved     saved bytes, read and written, a count held to the bytes left        needs nothing · built
facts     types, scopes, the store interface, the default store, snapshots     saved · built
story     the compiled format: builder, writer, validated reader               facts · built
check     resolve and check the tree against a host's schema → a checked story  syntax, story, facts · built
graph     how a checked story's sections lead to one another, and its counts    syntax, check · built
compile   a checked story → the format, file by file, then linked              syntax, check, story, facts · built
translate a language's PO file, written, brought up to date and held to a story  compile, check, story · built
json      a compiled story and a scope's facts as JSON, on strand              story, facts · built
run       the executor over the format and a store                             story, facts, saved · built
react     conditions watched as facts change, and rules fired over them        run, story, facts · built
ffi       the C boundary: a header and the library behind it                   react, run, story, facts · built
tools     the model every tool shows, and the program on ensign                 all · built
```

The layers are three modules. `riverrun`, the runtime, is `saved`, `facts`, `story`, `run` and `react` on std and aegis
alone; `riverrun-compiler` is `syntax`, `check`, `graph`, `compile`, `translate` and `json`, standing on the runtime and
adding xenoglyph (for widths and words) and strand (for JSON), both lazy dependencies. A game that only tells stories
imports `riverrun` and never fetches the compiler's dependencies; its build runs the compiler through `addStory`, and a
tool asks for it with `riverrun.compiler(dep)`. `riverrun-tools` is `tools`, on the compiler and the runtime
(`riverrun.tools(dep)`), and the program, `tools/riverrun.zig`, is its front, adding ensign, lazily, for its command
line. `ffi` is no module: it is the root of the C library, on the runtime alone, compiled where that is asked for.
*Protects:* a small runtime, and compile-time work that stays at build time.

## Napkin math

- **A two-hour story** is about 50,000 words: some 5,000 lines in 600 sections, about 800 KB compiled, half of it
  the string table (the proof's 30 KB of source is about 65 KB). A step reads a few entries.
- **A snapshot** is facts plus visits, a few kilobytes.

## Decided from the proof

`src/syntax/testdata/proof/` is a whole game's story, about 490 lines, written before the code to test the language.
Writing it decided:

- **A day of slots reads as story.** Each act is a sticky choice offered until it is kept, with tags the host's
  mechanic reads; no data file beside the story.
- **Pools carry a night of rooms.** A table of rooms by hours by what was kept became 30 candidates, and specificity
  settles "this line if she came, that one if not" with no chains of `else`.
- **A tag can name a section**, typed so by the host's schema, and counts as an edge.
- **Changing which life is played is the host's:** it is an action, not a fact the story sets.
