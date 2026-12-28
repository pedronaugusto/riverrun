/* riverrun: a compiled story told over its facts, from C.
 *
 * A story is one handle. riverrun_open makes it from what `riverrun compile`
 * wrote, riverrun_close ends it, and everything between belongs to it.
 *
 * Memory. What a function hands out is the story's, valid until the time said
 * beside it, and is never freed by the caller. What a function is given is the
 * caller's, and is copied before the function returns; the functions given to
 * riverrun_open, and each `user` handed back to them, are the caller's to keep
 * until riverrun_close has returned. Texts are UTF-8 with a length and no
 * ending zero.
 *
 * Failure. A function that can fail returns a riverrun_status, RIVERRUN_OK
 * (0) for none, and then leaves what it was to fill as it was. None stops the
 * program.
 *
 * Threads. A story is one thread's at a time. Two stories share nothing.
 *
 * Calling back. While the story asks a query, its facts may be read; while it
 * has an action performed, they may be set too. Any other call into it then
 * is RIVERRUN_BUSY, and riverrun_close does nothing. A plural's or a gender's
 * function is asked as a query is.
 *
 * What cannot be checked, and is the caller's to keep: that a pointer has as
 * many bytes, or items, as the length beside it says; that a story is one
 * riverrun_open gave and riverrun_close has not ended; that the allocator's two
 * functions call nothing here; and that nothing is read past the time it is
 * valid for.
 */
#ifndef RIVERRUN_H
#define RIVERRUN_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* The boundary's version, which riverrun_options begins with. */
#define RIVERRUN_ABI 1u

/* No such thing, where a number is a fact's or a kind. */
#define RIVERRUN_NONE 0xffffffffu

/* The flow a call's context names when no flow made it: a rule's. */
#define RIVERRUN_NO_FLOW 0xffu

/* The most flows a story tells at once, numbered from 0. */
#define RIVERRUN_FLOWS 16u

typedef struct riverrun_story riverrun_story;

typedef int32_t riverrun_status;
enum {
    RIVERRUN_OK = 0,
    /* The caller. */
    RIVERRUN_OUT_OF_MEMORY = 1,
    RIVERRUN_BAD_ARGUMENT = 2,   /* a null, or a number past the last */
    RIVERRUN_ABI_MISMATCH = 3,   /* the header is another version's */
    RIVERRUN_NOT_FOUND = 4,      /* no section, scope, fact or item of that name */
    RIVERRUN_BUSY = 5,           /* called from a query or an action */
    /* The story's bytes, when it is opened. */
    RIVERRUN_BAD_STORY = 10,     /* no compiled story, or a damaged one */
    RIVERRUN_STORY_VERSION = 11, /* compiled by another version of the format */
    RIVERRUN_BAD_WORDS = 12,     /* a table of words that is damaged, or does not fit the story */
    RIVERRUN_UNBOUND = 13,       /* a query or an action nothing answers */
    RIVERRUN_MISMATCHED = 14,    /* one bound with another signature than the story's */
    RIVERRUN_UNKNOWN_THING = 15, /* a thing the story names and the host does not know */
    /* A flow. */
    RIVERRUN_NOT_STARTED = 20,
    RIVERRUN_CALL_TOO_DEEP = 21,
    RIVERRUN_AWAITING_CHOICE = 22,
    RIVERRUN_AWAITING_OUTCOME = 23,
    RIVERRUN_NO_CHOICE = 24,
    RIVERRUN_NO_SUCH_CHOICE = 25,
    RIVERRUN_CHOICE_CLOSED = 26,
    RIVERRUN_NO_OUTCOME = 27,
    RIVERRUN_TOO_MANY_OUTCOMES = 28,
    RIVERRUN_NO_PROGRESS = 29,   /* a loop that says nothing */
    /* What the story works out. */
    RIVERRUN_QUERY_FAILED = 40,  /* the host answered with a failure, or could not be understood */
    RIVERRUN_NO_BUILTINS = 41,   /* a condition of a package's, which is told from Zig */
    RIVERRUN_NO_KEY = 42,        /* a fact kept per thing, written for no thing */
    RIVERRUN_OVERFLOW = 43,      /* a sum past 64 bits */
    RIVERRUN_NO_FIXED_POINT = 44, /* rules that never stop firing */
    /* A fact set. */
    RIVERRUN_WRONG_KIND = 60,
    RIVERRUN_ITEM_OUT_OF_RANGE = 61,
    RIVERRUN_TEXT_TOO_LONG = 62,
    RIVERRUN_NOT_UTF8 = 63,
    RIVERRUN_WRONG_KEY = 64,     /* a fact kept per thing with no key, or another with one */
    RIVERRUN_TOO_MANY_KEYS = 65,
    RIVERRUN_OUT_OF_BOUNDS = 66,
    /* A save read back. */
    RIVERRUN_BAD_SAVE = 80,
    RIVERRUN_SAVE_VERSION = 81,
    RIVERRUN_WRONG_SCOPE = 82
};

typedef struct riverrun_text {
    const char *ptr; /* may be NULL where len is 0 */
    size_t len;
} riverrun_text;

typedef struct riverrun_bytes {
    const uint8_t *ptr;
    size_t len;
} riverrun_bytes;

/* Memory for the story. `allocate` gives `size` bytes, never 0, at a multiple
 * of `alignment`, a power of two, or NULL; `release` is given back what it
 * gave, with the same size and alignment. */
typedef struct riverrun_allocator {
    void *user;
    void *(*allocate)(void *user, size_t size, size_t alignment);
    void (*release)(void *user, void *ptr, size_t size, size_t alignment);
} riverrun_allocator;

/* What a fact, a query's answer or an argument is. */
enum {
    RIVERRUN_BOOLEAN = 0, /* as.boolean: 0 or not */
    RIVERRUN_INT = 1,     /* as.integer */
    RIVERRUN_ONE_OF = 2,  /* as.item: its place among the values declared */
    RIVERRUN_SET_OF = 3,  /* as.items: bit i % 64 of items[i / 64] for value i */
    RIVERRUN_TEXT = 4,    /* as.text */
    RIVERRUN_REF = 5      /* as.ref: the host's number for a thing, 0 for none */
};

typedef struct riverrun_value {
    uint32_t kind;
    union {
        uint32_t boolean;
        int64_t integer;
        uint32_t item;
        uint64_t items[4];
        riverrun_text text;
        uint64_t ref;
    } as;
} riverrun_value;

/* Whose facts a call is about, and where it was asked. */
typedef struct riverrun_context {
    uint32_t flow;          /* or RIVERRUN_NO_FLOW */
    uint32_t owners_len;
    const uint64_t *owners; /* what riverrun_set_owner gave each scope, by the scope's number */
} riverrun_context;

/* A query's answer, or an action performed. `answer` is to be filled where one
 * is declared; a text in it is read once the function has returned, so it is
 * not one kept on its stack. Anything but RIVERRUN_OK is a failure, which the
 * step that asked returns as RIVERRUN_QUERY_FAILED. */
typedef riverrun_status (*riverrun_call)(void *user, const riverrun_context *context, const riverrun_value *args, size_t args_len, riverrun_value *answer);

/* A query or an action of the story's `extern:`, by its name, with the kinds
 * it takes and gives. One the story does not declare is left alone. */
typedef struct riverrun_extern {
    riverrun_text name;
    const uint32_t *params;
    size_t params_len;
    uint32_t returns; /* RIVERRUN_NONE for an action with no outcome */
    riverrun_call call;
    void *user;
} riverrun_extern;

/* The plural category of a number in a language. */
enum {
    RIVERRUN_OTHER = 0,
    RIVERRUN_ZERO = 1,
    RIVERRUN_ONE = 2,
    RIVERRUN_TWO = 3,
    RIVERRUN_FEW = 4,
    RIVERRUN_MANY = 5
};

/* The gender a language gives a thing; RIVERRUN_OTHER for none. */
enum {
    RIVERRUN_MASCULINE = 6,
    RIVERRUN_FEMININE = 7,
    RIVERRUN_NEUTER = 8
};

/* What riverrun_open is given. Zero what is not used. */
typedef struct riverrun_options {
    uint32_t abi; /* RIVERRUN_ABI */
    riverrun_bytes graph;
    riverrun_bytes words;
    riverrun_allocator allocator;
    const riverrun_extern *externs;
    size_t externs_len;
    /* What the four below are given. */
    void *user;
    /* The host's number for a thing the story names, asked once for each when the story is opened; 0 for one it does
     * not know. NULL for a host with no things. */
    uint64_t (*resolve)(void *user, riverrun_text kind, riverrun_text id);
    /* A number's category in a language, `pt-BR`. NULL for English's: RIVERRUN_ONE for 1, RIVERRUN_OTHER else. */
    uint32_t (*plural)(void *user, riverrun_text locale, int64_t n);
    /* A thing's gender. NULL for RIVERRUN_OTHER always. */
    uint32_t (*gender)(void *user, uint64_t ref);
    /* Told each query and action not bound as the story declares it, and each thing not known, before riverrun_open
     * fails. NULL to be told the status alone. */
    void (*problem)(void *user, riverrun_status why, riverrun_text name);
    /* What the story's shuffles and draws come from. */
    int64_t seed;
} riverrun_options;

/* `[key value, value]` on a line, a choice or a section. */
typedef struct riverrun_tag {
    riverrun_text key;
    const riverrun_text *values;
    size_t values_len;
} riverrun_tag;

/* `[key value]these words[/key]` in a line: the bytes of its text from `start` to `end`, the same for one place. */
typedef struct riverrun_mark {
    riverrun_text key;
    const riverrun_text *values;
    size_t values_len;
    size_t start;
    size_t end;
} riverrun_mark;

typedef struct riverrun_choice {
    uint64_t id;
    riverrun_text text;
    const riverrun_mark *marks;
    size_t marks_len;
    const riverrun_tag *tags;
    size_t tags_len;
    uint32_t open; /* 0 for one shown and not to be taken */
} riverrun_choice;

/* What an effect does. */
enum {
    RIVERRUN_SET = 0,    /* `fact` is set to `value` */
    RIVERRUN_ADD = 1,    /* the set `fact` gains the item `value` */
    RIVERRUN_REMOVE = 2, /* the set `fact` loses the item `value` */
    RIVERRUN_CHANGE = 3, /* the int `fact` moves by `value` */
    RIVERRUN_CALL = 4    /* `action` is performed */
};

typedef struct riverrun_effect {
    uint32_t kind;
    uint32_t fact; /* RIVERRUN_NONE for a call with no outcome; the fact that keeps it for one with */
    uint32_t keyed; /* not 0 where the fact is kept per thing, for `key` */
    uint64_t key;
    riverrun_value value;
    riverrun_text action;
    const riverrun_value *args;
    size_t args_len;
} riverrun_effect;

/* What a flow has next. */
enum {
    RIVERRUN_END = 0,
    RIVERRUN_LINE = 1,
    RIVERRUN_CHOICES = 2,
    RIVERRUN_EFFECTS = 3,
    RIVERRUN_ACTION = 4 /* one effect, whose outcome the flow waits for */
};

/* A step. What its kind does not use is zero. Valid until the next call, for its flow, of riverrun_next,
 * riverrun_start, riverrun_stop or riverrun_held, whatever that returns, or of riverrun_load_flows. */
typedef struct riverrun_step {
    uint32_t kind;
    /* A line: its number and the id it was written with, where it is written, who speaks and what is said. */
    uint64_t id;
    riverrun_text id_text;
    riverrun_text section;
    riverrun_text part;    /* empty outside one */
    riverrun_text speaker; /* the cast's id for them, empty for an extra and for narration */
    riverrun_text name;    /* what the player is shown for them, empty for narration alone */
    riverrun_text text;
    const riverrun_mark *marks;
    size_t marks_len;
    const riverrun_tag *tags;
    size_t tags_len;
    const riverrun_choice *choices;
    size_t choices_len;
    /* A line's, an effects step's, or the one action. */
    const riverrun_effect *effects;
    size_t effects_len;
} riverrun_step;

/* What a save could not keep as it was, in a story changed since. */
typedef struct riverrun_report {
    uint32_t same_story; /* not 0 where the story has not changed */
    uint32_t dropped;    /* facts, or a pool's lines, gone from the story */
    uint32_t added;      /* facts the save had no value for */
    uint32_t lost;       /* values their fact no longer has, or flows ended for want of their step */
    uint32_t clamped;    /* ints held at the nearer of their bounds */
    uint32_t moved;      /* steps found where they are now */
    uint32_t released;   /* lines in hand that are gone */
} riverrun_report;

/* The version this library serves, for a program that loads it. */
uint32_t riverrun_abi(void);

/* A status in a few words, `the flow was not started`: ends in a zero, and is always valid. */
const char *riverrun_status_text(riverrun_status status);

/* A story from what `riverrun compile` wrote, its facts as they start. On failure *out is NULL. */
riverrun_status riverrun_open(const riverrun_options *options, riverrun_story **out);

/* Ends it, and all it handed out. Nothing is done for NULL, or for a story that is asking the host something. */
void riverrun_close(riverrun_story *story);

/* Another table of words for the same story: a translation. Lines after this are said in it. */
riverrun_status riverrun_words(riverrun_story *story, riverrun_bytes words);

/* ---- Telling ---- */

/* Begins `flow` at a section, `market` or `market.stall`, ending what it was telling. */
riverrun_status riverrun_start(riverrun_story *story, uint32_t flow, riverrun_text section);

/* What the flow has next. What the step before asked and riverrun_apply was not called for is let go: it is never
 * done. A failure leaves the flow where it was, but for RIVERRUN_OUT_OF_MEMORY, which may come once the step is taken:
 * riverrun_held then gives the line, riverrun_offer_again the choices, and riverrun_apply does what was asked. */
riverrun_status riverrun_next(riverrun_story *story, uint32_t flow, riverrun_step *out);

/* The line the flow holds, handed over again as it was worded, and in the words now in use: after riverrun_load_flows
 * or riverrun_words. RIVERRUN_END in out->kind where it holds none. After a load, riverrun_apply does what the line
 * asks: a host that had applied it before it saved does not call it. */
riverrun_status riverrun_held(riverrun_story *story, uint32_t flow, riverrun_step *out);

/* Does what the flow's last step asks, in order: sets its facts, performs its actions and gives their outcomes. Once
 * for a step, the second call doing nothing; one that fails is taken up from the effect it failed at by the next. */
riverrun_status riverrun_apply(riverrun_story *story, uint32_t flow);

riverrun_status riverrun_choose(riverrun_story *story, uint32_t flow, size_t choice);
/* The choices again as the facts now hold them, with the flow's next step. */
riverrun_status riverrun_offer_again(riverrun_story *story, uint32_t flow);
/* The outcome of an action the host performed itself. */
riverrun_status riverrun_outcome(riverrun_story *story, uint32_t flow, const riverrun_value *value);
/* A section run now, the flow going on after it from where it was. */
riverrun_status riverrun_interrupt(riverrun_story *story, uint32_t flow, riverrun_text section);
riverrun_status riverrun_stop(riverrun_story *story, uint32_t flow);

/* Where the flow goes on from, and after a failure where it was met: its section, and its part where it is in one,
 * both empty where the flow is at none. Always valid. */
riverrun_status riverrun_where(riverrun_story *story, uint32_t flow, riverrun_text *section, riverrun_text *part);

/* A section's tags, valid until the next call of this function. */
riverrun_status riverrun_section_tags(riverrun_story *story, riverrun_text section, const riverrun_tag **tags, size_t *tags_len);

/* Fires the story's rules until none does, applying what each asks: after facts were set. An effect that fails keeps
 * no other from being applied, and is told once the round is over: a rule fires once. */
riverrun_status riverrun_settle(riverrun_story *story);

/* ---- Facts ---- */

/* The numbers a story knows its facts and scopes by, which are its own until it is compiled again. */
riverrun_status riverrun_fact(const riverrun_story *story, riverrun_text name, uint32_t *out);
riverrun_status riverrun_scope(const riverrun_story *story, riverrun_text name, uint32_t *out);

/* A value's place among those a fact lists, and its name by its place, which is always valid. */
riverrun_status riverrun_item(const riverrun_story *story, uint32_t fact, riverrun_text name, uint32_t *out);
riverrun_status riverrun_item_name(const riverrun_story *story, uint32_t fact, uint32_t item, riverrun_text *out);

/* A text in the value is valid until the fact is set again, by any call that sets facts or by a save loaded. */
riverrun_status riverrun_get(const riverrun_story *story, uint32_t fact, riverrun_value *out);
riverrun_status riverrun_set(riverrun_story *story, uint32_t fact, const riverrun_value *value);

/* A fact kept per thing, for one of them: the host's number for it, or an item's place. */
riverrun_status riverrun_get_key(const riverrun_story *story, uint32_t fact, uint64_t key, riverrun_value *out);
riverrun_status riverrun_set_key(riverrun_story *story, uint32_t fact, uint64_t key, const riverrun_value *value);

/* Whose facts a scope holds, a player's or a region's, which every call's context says. */
riverrun_status riverrun_set_owner(riverrun_story *story, uint32_t scope, uint64_t owner);

/* ---- Saves ---- */

/* A scope's facts as bytes, and where every flow is; the scope `story` is riverrun's own, what was seen and chosen, and
 * is saved with the rest. Valid until the next save or load. */
riverrun_status riverrun_save_facts(riverrun_story *story, uint32_t scope, riverrun_bytes *out);
riverrun_status riverrun_save_flows(riverrun_story *story, riverrun_bytes *out);

/* Read back, the facts first; one that fails changes nothing. `report` may be NULL. */
riverrun_status riverrun_load_facts(riverrun_story *story, uint32_t scope, riverrun_bytes save, riverrun_report *report);
riverrun_status riverrun_load_flows(riverrun_story *story, riverrun_bytes save, riverrun_report *report);

/* Once every scope is loaded: the story's own changes to a save of an earlier version, applied. */
riverrun_status riverrun_migrate(riverrun_story *story);

#ifdef __cplusplus
}
#endif

#endif
