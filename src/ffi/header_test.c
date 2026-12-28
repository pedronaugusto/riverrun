/* riverrun.h as a C program uses it: what it says of every struct and number,
 * for header_test.zig to hold to the exports, and `tools/testdata/toll.river`
 * told through every function it declares. No C library is linked. */
#include "riverrun.h"

typedef struct row {
    const char *name;
    int64_t value;
} row;

#define SIZE(T) { #T, (int64_t)sizeof(T) }
#define FIELD(T, f) { #T "." #f, (int64_t)offsetof(T, f) }
#define NUMBER(n) { #n, (int64_t)(n) }

static const row rows[] = {
    SIZE(riverrun_text), FIELD(riverrun_text, ptr), FIELD(riverrun_text, len),
    SIZE(riverrun_bytes), FIELD(riverrun_bytes, ptr), FIELD(riverrun_bytes, len),
    SIZE(riverrun_allocator), FIELD(riverrun_allocator, user), FIELD(riverrun_allocator, allocate),
    FIELD(riverrun_allocator, release),
    SIZE(riverrun_value), FIELD(riverrun_value, kind), FIELD(riverrun_value, as),
    SIZE(riverrun_context), FIELD(riverrun_context, flow), FIELD(riverrun_context, owners_len),
    FIELD(riverrun_context, owners),
    SIZE(riverrun_extern), FIELD(riverrun_extern, name), FIELD(riverrun_extern, params),
    FIELD(riverrun_extern, params_len), FIELD(riverrun_extern, returns), FIELD(riverrun_extern, call),
    FIELD(riverrun_extern, user),
    SIZE(riverrun_options), FIELD(riverrun_options, abi), FIELD(riverrun_options, graph),
    FIELD(riverrun_options, words), FIELD(riverrun_options, allocator), FIELD(riverrun_options, externs),
    FIELD(riverrun_options, externs_len), FIELD(riverrun_options, user), FIELD(riverrun_options, resolve),
    FIELD(riverrun_options, plural), FIELD(riverrun_options, gender), FIELD(riverrun_options, problem),
    FIELD(riverrun_options, seed),
    SIZE(riverrun_tag), FIELD(riverrun_tag, key), FIELD(riverrun_tag, values), FIELD(riverrun_tag, values_len),
    SIZE(riverrun_mark), FIELD(riverrun_mark, key), FIELD(riverrun_mark, values), FIELD(riverrun_mark, values_len),
    FIELD(riverrun_mark, start), FIELD(riverrun_mark, end),
    SIZE(riverrun_choice), FIELD(riverrun_choice, id), FIELD(riverrun_choice, text), FIELD(riverrun_choice, marks),
    FIELD(riverrun_choice, marks_len), FIELD(riverrun_choice, tags), FIELD(riverrun_choice, tags_len),
    FIELD(riverrun_choice, open),
    SIZE(riverrun_effect), FIELD(riverrun_effect, kind), FIELD(riverrun_effect, fact), FIELD(riverrun_effect, keyed),
    FIELD(riverrun_effect, key), FIELD(riverrun_effect, value), FIELD(riverrun_effect, action),
    FIELD(riverrun_effect, args), FIELD(riverrun_effect, args_len),
    SIZE(riverrun_step), FIELD(riverrun_step, kind), FIELD(riverrun_step, id), FIELD(riverrun_step, id_text),
    FIELD(riverrun_step, section), FIELD(riverrun_step, part), FIELD(riverrun_step, speaker),
    FIELD(riverrun_step, name), FIELD(riverrun_step, text), FIELD(riverrun_step, marks),
    FIELD(riverrun_step, marks_len), FIELD(riverrun_step, tags), FIELD(riverrun_step, tags_len),
    FIELD(riverrun_step, choices), FIELD(riverrun_step, choices_len), FIELD(riverrun_step, effects),
    FIELD(riverrun_step, effects_len),
    SIZE(riverrun_report), FIELD(riverrun_report, same_story), FIELD(riverrun_report, dropped),
    FIELD(riverrun_report, added), FIELD(riverrun_report, lost), FIELD(riverrun_report, clamped),
    FIELD(riverrun_report, moved), FIELD(riverrun_report, released),
    NUMBER(RIVERRUN_ABI), NUMBER(RIVERRUN_NONE), NUMBER(RIVERRUN_NO_FLOW), NUMBER(RIVERRUN_FLOWS),
    NUMBER(RIVERRUN_OK), NUMBER(RIVERRUN_OUT_OF_MEMORY), NUMBER(RIVERRUN_BAD_ARGUMENT),
    NUMBER(RIVERRUN_ABI_MISMATCH), NUMBER(RIVERRUN_NOT_FOUND), NUMBER(RIVERRUN_BUSY), NUMBER(RIVERRUN_BAD_STORY),
    NUMBER(RIVERRUN_STORY_VERSION), NUMBER(RIVERRUN_BAD_WORDS), NUMBER(RIVERRUN_UNBOUND), NUMBER(RIVERRUN_MISMATCHED),
    NUMBER(RIVERRUN_UNKNOWN_THING), NUMBER(RIVERRUN_NOT_STARTED), NUMBER(RIVERRUN_CALL_TOO_DEEP),
    NUMBER(RIVERRUN_AWAITING_CHOICE), NUMBER(RIVERRUN_AWAITING_OUTCOME), NUMBER(RIVERRUN_NO_CHOICE),
    NUMBER(RIVERRUN_NO_SUCH_CHOICE), NUMBER(RIVERRUN_CHOICE_CLOSED), NUMBER(RIVERRUN_NO_OUTCOME),
    NUMBER(RIVERRUN_TOO_MANY_OUTCOMES), NUMBER(RIVERRUN_NO_PROGRESS), NUMBER(RIVERRUN_QUERY_FAILED),
    NUMBER(RIVERRUN_NO_BUILTINS), NUMBER(RIVERRUN_NO_KEY), NUMBER(RIVERRUN_OVERFLOW), NUMBER(RIVERRUN_NO_FIXED_POINT),
    NUMBER(RIVERRUN_WRONG_KIND), NUMBER(RIVERRUN_ITEM_OUT_OF_RANGE), NUMBER(RIVERRUN_TEXT_TOO_LONG),
    NUMBER(RIVERRUN_NOT_UTF8), NUMBER(RIVERRUN_WRONG_KEY), NUMBER(RIVERRUN_TOO_MANY_KEYS),
    NUMBER(RIVERRUN_OUT_OF_BOUNDS), NUMBER(RIVERRUN_BAD_SAVE), NUMBER(RIVERRUN_SAVE_VERSION),
    NUMBER(RIVERRUN_WRONG_SCOPE),
    NUMBER(RIVERRUN_BOOLEAN), NUMBER(RIVERRUN_INT), NUMBER(RIVERRUN_ONE_OF), NUMBER(RIVERRUN_SET_OF),
    NUMBER(RIVERRUN_TEXT), NUMBER(RIVERRUN_REF),
    NUMBER(RIVERRUN_OTHER), NUMBER(RIVERRUN_ZERO), NUMBER(RIVERRUN_ONE), NUMBER(RIVERRUN_TWO), NUMBER(RIVERRUN_FEW),
    NUMBER(RIVERRUN_MANY), NUMBER(RIVERRUN_MASCULINE), NUMBER(RIVERRUN_FEMININE), NUMBER(RIVERRUN_NEUTER),
    NUMBER(RIVERRUN_SET), NUMBER(RIVERRUN_ADD), NUMBER(RIVERRUN_REMOVE), NUMBER(RIVERRUN_CHANGE), NUMBER(RIVERRUN_CALL),
    NUMBER(RIVERRUN_END), NUMBER(RIVERRUN_LINE), NUMBER(RIVERRUN_CHOICES), NUMBER(RIVERRUN_EFFECTS),
    NUMBER(RIVERRUN_ACTION),
};

size_t riverrun_test_rows(const row **out) {
    *out = rows;
    return sizeof(rows) / sizeof(rows[0]);
}

/* ---- A story told ---- */

typedef struct game {
    riverrun_story *story;
    int asked;
    int paid;
    int rung;
    int busy;
    int problems;
} game;

static size_t length(const char *s) {
    size_t n = 0;
    while (s[n]) n++;
    return n;
}

static riverrun_text text(const char *s) {
    riverrun_text t;
    t.ptr = s;
    t.len = length(s);
    return t;
}

static int is(riverrun_text t, const char *s) {
    size_t i;
    if (t.len != length(s)) return 0;
    for (i = 0; i < t.len; i++)
        if (t.ptr[i] != s[i]) return 0;
    return 1;
}

static riverrun_status owes(void *user, const riverrun_context *cx, const riverrun_value *args, size_t args_len, riverrun_value *answer) {
    game *g = user;
    uint32_t coins;
    riverrun_value v;
    g->asked++;
    if (args_len != 1 || args[0].kind != RIVERRUN_INT || args[0].as.integer != 3 || cx->flow != 2) return RIVERRUN_BAD_ARGUMENT;
    /* its facts may be read, and nothing else */
    if (riverrun_fact(g->story, text("coins"), &coins)) return RIVERRUN_BAD_ARGUMENT;
    if (riverrun_get(g->story, coins, &v)) return RIVERRUN_BAD_ARGUMENT;
    if (riverrun_set(g->story, coins, &v) == RIVERRUN_BUSY && riverrun_stop(g->story, 2) == RIVERRUN_BUSY) g->busy++;
    riverrun_close(g->story);
    answer->kind = RIVERRUN_BOOLEAN;
    answer->as.boolean = v.as.integer < 3;
    return RIVERRUN_OK;
}

static riverrun_status pay(void *user, const riverrun_context *cx, const riverrun_value *args, size_t args_len, riverrun_value *answer) {
    game *g = user;
    uint32_t coins;
    riverrun_value v;
    if (args_len != 1 || cx->owners_len != 32) return RIVERRUN_BAD_ARGUMENT;
    if (riverrun_fact(g->story, text("coins"), &coins) || riverrun_get(g->story, coins, &v)) return RIVERRUN_BAD_ARGUMENT;
    v.as.integer -= args[0].as.integer;
    if (riverrun_set(g->story, coins, &v)) return RIVERRUN_BAD_ARGUMENT;
    if (riverrun_apply(g->story, 2) == RIVERRUN_BUSY) g->busy++;
    g->paid++;
    answer->kind = RIVERRUN_BOOLEAN;
    answer->as.boolean = 1;
    return RIVERRUN_OK;
}

static riverrun_status ring(void *user, const riverrun_context *cx, const riverrun_value *args, size_t args_len, riverrun_value *answer) {
    game *g = user;
    (void)cx;
    (void)answer;
    if (args_len != 1 || args[0].kind != RIVERRUN_TEXT || !is(args[0].as.text, "Otto")) return RIVERRUN_BAD_ARGUMENT;
    g->rung++;
    return RIVERRUN_OK;
}

static void problem(void *user, riverrun_status why, riverrun_text name) {
    game *g = user;
    if ((why == RIVERRUN_UNBOUND && is(name, "ring")) || (why == RIVERRUN_MISMATCHED && is(name, "pay"))) g->problems++;
}

/* The line a promise was not kept at. */
#define CHECK(c) do { if (!(c)) return __LINE__; } while (0)
/* A call that must not fail, or fails for want of memory, which ends the telling with that. */
#define DO(c) do { riverrun_status s_ = (c); if (s_ == RIVERRUN_OUT_OF_MEMORY) return -1; if (s_) return __LINE__; } while (0)

static int facts(riverrun_story *s) {
    uint32_t coins, weather, item, scope;
    riverrun_value v;
    riverrun_text name;
    CHECK(riverrun_fact(s, text("no_such"), &coins) == RIVERRUN_NOT_FOUND);
    DO(riverrun_fact(s, text("coins"), &coins));
    v.kind = RIVERRUN_INT;
    v.as.integer = 10;
    CHECK(riverrun_set(s, coins, &v) == RIVERRUN_OUT_OF_BOUNDS);
    v.as.integer = 4;
    DO(riverrun_set(s, coins, &v));
    CHECK(riverrun_set_key(s, coins, 1, &v) == RIVERRUN_WRONG_KEY);
    CHECK(riverrun_get_key(s, coins, 1, &v) == RIVERRUN_WRONG_KEY);
    CHECK(riverrun_get(s, RIVERRUN_NONE, &v) == RIVERRUN_BAD_ARGUMENT);
    v.kind = RIVERRUN_BOOLEAN;
    CHECK(riverrun_set(s, coins, &v) == RIVERRUN_WRONG_KIND);
    v.kind = 77;
    CHECK(riverrun_set(s, coins, &v) == RIVERRUN_BAD_ARGUMENT);
    DO(riverrun_fact(s, text("weather"), &weather));
    DO(riverrun_item(s, weather, text("fog"), &item));
    DO(riverrun_item_name(s, weather, item, &name));
    CHECK(is(name, "fog") && riverrun_item_name(s, weather, 2, &name) == RIVERRUN_BAD_ARGUMENT);
    v.kind = RIVERRUN_ONE_OF;
    v.as.item = item;
    DO(riverrun_set(s, weather, &v));
    DO(riverrun_fact(s, text("name"), &item));
    v.kind = RIVERRUN_TEXT;
    v.as.text = text("Otto");
    DO(riverrun_set(s, item, &v));
    DO(riverrun_scope(s, text("world"), &scope));
    DO(riverrun_set_owner(s, scope, 9));
    CHECK(riverrun_set_owner(s, 99, 9) == RIVERRUN_BAD_ARGUMENT);
    return 0;
}

static int telling(game *g) {
    riverrun_story *s = g->story;
    riverrun_step step, again;
    riverrun_text section, part;
    const riverrun_tag *tags;
    size_t n;
    uint32_t fact;
    riverrun_value v;
    CHECK(riverrun_next(s, 2, &step) == RIVERRUN_NOT_STARTED);
    CHECK(riverrun_start(s, 2, text("nowhere")) == RIVERRUN_NOT_FOUND);
    CHECK(riverrun_start(s, RIVERRUN_FLOWS, text("landing")) == RIVERRUN_BAD_ARGUMENT);
    DO(riverrun_section_tags(s, text("landing"), &tags, &n));
    CHECK(n == 1 && is(tags[0].key, "mood") && tags[0].values_len == 1 && is(tags[0].values[0], "quiet"));
    DO(riverrun_start(s, 2, text("landing")));
    DO(riverrun_where(s, 2, &section, &part));
    CHECK(is(section, "landing") && part.len == 0);

    DO(riverrun_next(s, 2, &step));
    CHECK(step.kind == RIVERRUN_LINE && is(step.text, "Evening, Otto. The river is up."));
    CHECK(is(step.id_text, "k1") && is(step.section, "landing") && is(step.speaker, "ada") && is(step.name, "Ada"));
    CHECK(step.marks_len == 1 && is(step.marks[0].key, "wave") && is(step.marks[0].values[0], "2"));
    CHECK(step.marks[0].start == 19 && step.marks[0].end == 24); /* `river` in `Evening, Otto. The river is up.` */
    /* a line's id is the first of its tags */
    CHECK(step.tags_len == 2 && is(step.tags[0].key, "id") && is(step.tags[0].values[0], "k1"));
    CHECK(is(step.tags[1].key, "mood") && is(step.tags[1].values[0], "tired"));
    CHECK(step.effects_len == 1 && step.effects[0].kind == RIVERRUN_CHANGE && step.effects[0].value.as.integer == 1);
    DO(riverrun_held(s, 2, &again));
    CHECK(again.id == step.id && is(again.text, "Evening, Otto. The river is up."));
    DO(riverrun_apply(s, 2));
    DO(riverrun_apply(s, 2));
    DO(riverrun_fact(s, text("crossings"), &fact));
    DO(riverrun_get(s, fact, &v));
    CHECK(v.as.integer == 1);

    DO(riverrun_next(s, 2, &step));
    CHECK(step.kind == RIVERRUN_CHOICES && step.choices_len == 2 && g->asked == 1 && g->busy == 1);
    CHECK(is(step.choices[0].text, "Pay 4.") && step.choices[0].open && !step.choices[1].open);
    CHECK(riverrun_next(s, 2, &step) == RIVERRUN_AWAITING_CHOICE);
    CHECK(riverrun_choose(s, 2, 1) == RIVERRUN_CHOICE_CLOSED && riverrun_choose(s, 2, 2) == RIVERRUN_NO_SUCH_CHOICE);
    DO(riverrun_offer_again(s, 2));
    DO(riverrun_next(s, 2, &step));
    DO(riverrun_choose(s, 2, 0));

    DO(riverrun_next(s, 2, &step));
    CHECK(step.kind == RIVERRUN_ACTION && step.effects_len == 1 && is(step.effects[0].action, "pay"));
    CHECK(step.effects[0].args_len == 1 && step.effects[0].args[0].as.integer == 2 && step.effects[0].fact != RIVERRUN_NONE);
    CHECK(riverrun_next(s, 2, &again) == RIVERRUN_AWAITING_OUTCOME);
    DO(riverrun_apply(s, 2));
    CHECK(g->paid == 1 && g->busy == 3);
    CHECK(riverrun_outcome(s, 2, &v) == RIVERRUN_NO_OUTCOME);
    DO(riverrun_next(s, 2, &step));
    CHECK(step.kind == RIVERRUN_LINE && is(step.text, "Mind the step.") && step.marks_len == 0);
    return 0;
}

/* From the line in hand: saved, taken up in another story, and told to its end. */
static int loading(game *g, riverrun_story *into) {
    riverrun_bytes save;
    riverrun_report report;
    riverrun_step step;
    riverrun_value v;
    uint32_t scopes[2], fact;
    int i;
    DO(riverrun_scope(g->story, text("story"), &scopes[0]));
    DO(riverrun_scope(g->story, text("world"), &scopes[1]));
    for (i = 0; i < 2; i++) {
        DO(riverrun_save_facts(g->story, scopes[i], &save));
        DO(riverrun_load_facts(into, scopes[i], save, &report));
        CHECK(report.same_story && report.dropped == 0 && report.lost == 0);
    }
    CHECK(riverrun_load_facts(into, scopes[0], save, NULL) == RIVERRUN_WRONG_SCOPE);
    DO(riverrun_save_flows(g->story, &save));
    save.len--;
    CHECK(riverrun_load_flows(into, save, &report) == RIVERRUN_BAD_SAVE);
    save.len++;
    DO(riverrun_load_flows(into, save, &report));
    CHECK(report.same_story && report.lost == 0);
    DO(riverrun_migrate(into));
    g->story = into;
    DO(riverrun_held(into, 2, &step));
    CHECK(step.kind == RIVERRUN_LINE && is(step.text, "Mind the step."));
    DO(riverrun_next(into, 2, &step));
    CHECK(step.kind == RIVERRUN_EFFECTS && step.effects_len == 2);
    CHECK(step.effects[0].kind == RIVERRUN_CALL && step.effects[0].fact == RIVERRUN_NONE && step.effects[1].kind == RIVERRUN_ADD);
    DO(riverrun_apply(into, 2));
    CHECK(g->rung == 1);
    DO(riverrun_fact(into, text("carrying"), &fact));
    DO(riverrun_get(into, fact, &v));
    CHECK(v.kind == RIVERRUN_SET_OF && v.as.items[0] == 1);
    DO(riverrun_settle(into));
    DO(riverrun_fact(into, text("crossings"), &fact));
    DO(riverrun_get(into, fact, &v));
    CHECK(v.as.integer == 11);
    DO(riverrun_next(into, 2, &step));
    CHECK(step.kind == RIVERRUN_LINE && is(step.text, "Fog.") && step.speaker.len == 0 && step.name.len == 0);
    DO(riverrun_interrupt(into, 2, text("far_bank")));
    DO(riverrun_next(into, 2, &step));
    CHECK(step.kind == RIVERRUN_LINE && is(step.section, "far_bank"));
    DO(riverrun_next(into, 2, &step));
    CHECK(step.kind == RIVERRUN_END);
    DO(riverrun_stop(into, 2));
    return 0;
}

static int refusals(riverrun_options options, game *g) {
    riverrun_story *s = g->story;
    riverrun_extern two[2];
    two[0] = options.externs[0];
    two[1] = options.externs[1];
    two[1].params_len = 0;
    options.abi = RIVERRUN_ABI + 1;
    CHECK(riverrun_open(&options, &s) == RIVERRUN_ABI_MISMATCH && s == NULL);
    options.abi = RIVERRUN_ABI;
    options.graph.len--;
    CHECK(riverrun_open(&options, &s) != RIVERRUN_OK && s == NULL);
    options.graph.len++;
    options.externs = two;
    options.externs_len = 2;
    {
        riverrun_status status = riverrun_open(&options, &s);
        if (status == RIVERRUN_OUT_OF_MEMORY) return -1;
        CHECK(status == RIVERRUN_MISMATCHED && s == NULL && g->problems == 2);
    }
    CHECK(riverrun_open(NULL, &s) == RIVERRUN_BAD_ARGUMENT && riverrun_open(&options, NULL) == RIVERRUN_BAD_ARGUMENT);
    CHECK(riverrun_next(NULL, 0, NULL) == RIVERRUN_BAD_ARGUMENT);
    riverrun_close(NULL);
    return 0;
}

/* 0, -1 where memory ran out, or the line of the first promise not kept. */
int riverrun_test_play(riverrun_bytes graph, riverrun_bytes words, riverrun_allocator allocator) {
    static const uint32_t one_int[] = { RIVERRUN_INT };
    static const uint32_t one_text[] = { RIVERRUN_TEXT };
    game g = { 0 };
    riverrun_options options = { 0 };
    riverrun_extern externs[3]; /* every field is given below */
    riverrun_story *first = NULL, *second = NULL;
    riverrun_status opened;
    int at;
    if (riverrun_abi() != RIVERRUN_ABI || riverrun_status_text(RIVERRUN_BUSY)[0] == 0) return __LINE__;
    externs[0].name = text("owes");
    externs[0].params = one_int;
    externs[0].params_len = 1;
    externs[0].returns = RIVERRUN_BOOLEAN;
    externs[0].call = owes;
    externs[1].name = text("pay");
    externs[1].params = one_int;
    externs[1].params_len = 1;
    externs[1].returns = RIVERRUN_BOOLEAN;
    externs[1].call = pay;
    externs[2].name = text("ring");
    externs[2].params = one_text;
    externs[2].params_len = 1;
    externs[2].returns = RIVERRUN_NONE;
    externs[2].call = ring;
    externs[0].user = externs[1].user = externs[2].user = &g;
    options.abi = RIVERRUN_ABI;
    options.graph = graph;
    options.words = words;
    options.allocator = allocator;
    options.externs = externs;
    options.externs_len = 3;
    options.user = &g;
    options.problem = problem;
    options.seed = 7;
    opened = riverrun_open(&options, &first);
    if (opened) return opened == RIVERRUN_OUT_OF_MEMORY ? -1 : __LINE__;
    opened = riverrun_open(&options, &second);
    if (opened) {
        riverrun_close(first);
        return opened == RIVERRUN_OUT_OF_MEMORY ? -1 : __LINE__;
    }
    g.story = first;
    at = facts(first);
    if (!at) at = telling(&g);
    if (!at && riverrun_words(first, graph) != RIVERRUN_BAD_WORDS) at = __LINE__;
    if (!at) at = loading(&g, second);
    if (!at) {
        riverrun_status status = riverrun_words(second, words);
        if (status) at = status == RIVERRUN_OUT_OF_MEMORY ? -1 : __LINE__;
    }
    if (!at) at = refusals(options, &g);
    riverrun_close(first);
    riverrun_close(second);
    return at;
}
