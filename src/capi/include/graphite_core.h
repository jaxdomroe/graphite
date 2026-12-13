// C interface to the Graphite core, used by the app's Swift front end.
//
// Conventions
// - Every function must be called on one thread (the app's main thread),
//   except where noted.
// - `const char*` results point into the document and stay valid until the
//   next call that changes that document. Copy them right away.
// - `char*` results are owned by the caller: release them with gr_free.
// - Card and link ids are stable for the life of a card or link.

#ifndef GRAPHITE_CORE_H
#define GRAPHITE_CORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct GRDocument GRDocument;

typedef struct {
    int32_t col;
    int32_t row;
} GRCell;

typedef enum {
    GRStatusTodo = 0,
    GRStatusActive = 1,
    GRStatusDone = 2,
    GRStatusBlocked = 3,
} GRStatus;

typedef struct {
    uint32_t id;
    const char *title;
    const char *body;
    uint8_t category;     // index into gr_category_*
    bool categoryLocked;  // picked by a person or the agent, not classified
    bool hasColor;
    uint32_t color;       // 0xRRGGBB, when hasColor
    GRCell cell;
    uint8_t status;       // GRStatus
    const char *statusNote;
} GRCard;

typedef struct {
    uint32_t id;
    uint32_t from;
    uint32_t to;
    const char *label;
} GREdge;

void gr_free(void *p);

// ---- categories --------------------------------------------------------------

size_t gr_category_count(void);
const char *gr_category_key(size_t index);
const char *gr_category_label(size_t index);
const char *gr_category_summary(size_t index);
uint32_t gr_category_color(size_t index); // 0xRRGGBB
// Classifies text the way cards are classified. Safe on any thread.
uint8_t gr_classify(const char *title, const char *body);

// ---- documents ---------------------------------------------------------------

// A new graph with one empty card.
GRDocument *gr_document_new(const char *title);
// Reads a .graphite file. On failure returns NULL and sets *error. Safe on any thread.
GRDocument *gr_document_open(const char *path, char **error);
void gr_document_free(GRDocument *doc);
bool gr_document_save(GRDocument *doc, const char *path, char **error);

uint64_t gr_document_revision(const GRDocument *doc);
bool gr_document_dirty(const GRDocument *doc);
void gr_document_set_dirty(GRDocument *doc, bool dirty);
bool gr_document_is_blank(const GRDocument *doc);

const char *gr_document_title(const GRDocument *doc);
void gr_document_set_title(GRDocument *doc, const char *title);
const char *gr_document_folder(const GRDocument *doc);
void gr_document_attach_folder(GRDocument *doc, const char *folder);

void gr_document_view(const GRDocument *doc, float *x, float *y, float *zoom);
void gr_document_set_view(GRDocument *doc, float x, float y, float zoom);

const char *gr_document_agent_model(const GRDocument *doc);
const char *gr_document_agent_effort(const GRDocument *doc);
const char *gr_document_agent_permission(const GRDocument *doc);
const char *gr_document_agent_session(const GRDocument *doc);
void gr_document_set_agent(GRDocument *doc, const char *model, const char *effort, const char *permission);

char *gr_document_export_markdown(const GRDocument *doc, const char *title);
// The file name for the graph of `folder` in the app's workspace store.
char *gr_workspace_file_name(const char *folder);

// ---- the graph being edited (the proposal while one is under review) -------

size_t gr_card_count(const GRDocument *doc);
GRCard gr_card_at(const GRDocument *doc, size_t index);
bool gr_card_by_id(const GRDocument *doc, uint32_t id, GRCard *out);
size_t gr_edge_count(const GRDocument *doc);
GREdge gr_edge_at(const GRDocument *doc, size_t index);
// Writes up to `capacity` ids in build order; returns how many there are.
size_t gr_build_order(const GRDocument *doc, uint32_t *ids, size_t capacity);

// The saved graph, ignoring any proposal under review.
size_t gr_document_card_count(const GRDocument *doc);
GRCard gr_document_card_at(const GRDocument *doc, size_t index);
size_t gr_document_edge_count(const GRDocument *doc);
GREdge gr_document_edge_at(const GRDocument *doc, size_t index);

// ---- editing (each is one undo step) -----------------------------------------

uint32_t gr_add_card(GRDocument *doc, GRCell preferred, const char *title);
uint32_t gr_add_connected_card(GRDocument *doc, uint32_t from);
void gr_set_card_title(GRDocument *doc, uint32_t id, const char *title);
void gr_set_card_body(GRDocument *doc, uint32_t id, const char *body);
void gr_set_category(GRDocument *doc, const uint32_t *ids, size_t count, uint8_t category);
void gr_set_auto_category(GRDocument *doc, const uint32_t *ids, size_t count);
void gr_set_color(GRDocument *doc, const uint32_t *ids, size_t count, bool hasColor, uint32_t color);
void gr_set_status(GRDocument *doc, const uint32_t *ids, size_t count, uint8_t status);
// `coalesce`, when not empty, merges consecutive moves into one undo step.
bool gr_move_cards(GRDocument *doc, const uint32_t *ids, size_t count, GRCell delta, const char *coalesce);
void gr_delete_cards(GRDocument *doc, const uint32_t *ids, size_t count);
bool gr_connect(GRDocument *doc, uint32_t from, uint32_t to);
int gr_link_chain(GRDocument *doc, const uint32_t *ids, size_t count);
int gr_unlink_among(GRDocument *doc, const uint32_t *ids, size_t count);
void gr_delete_edge(GRDocument *doc, uint32_t id);
void gr_reverse_edge(GRDocument *doc, uint32_t id);
void gr_set_edge_label(GRDocument *doc, uint32_t id, const char *label);
char *gr_copy(const GRDocument *doc, const uint32_t *ids, size_t count);
// Pastes at `at` (or beside the source when NULL). Writes up to `capacity`
// new ids to `out`; returns how many cards were pasted.
size_t gr_paste(GRDocument *doc, const char *text, const GRCell *at, uint32_t *out, size_t capacity);
size_t gr_duplicate(GRDocument *doc, const uint32_t *ids, size_t count, uint32_t *out, size_t capacity);
void gr_tidy(GRDocument *doc, const uint32_t *ids, size_t count);
void gr_compact(GRDocument *doc);
void gr_insert_column(GRDocument *doc, int32_t col);
void gr_insert_row(GRDocument *doc, int32_t row);
void gr_reset_statuses(GRDocument *doc);
void gr_break_coalescing(GRDocument *doc);

bool gr_can_undo(GRDocument *doc);
bool gr_can_redo(GRDocument *doc);
const char *gr_undo_label(GRDocument *doc);
const char *gr_redo_label(GRDocument *doc);
bool gr_undo(GRDocument *doc);
bool gr_redo(GRDocument *doc);

// ---- proposal review ----------------------------------------------------------

bool gr_reviewing(const GRDocument *doc);
const char *gr_review_summary(const GRDocument *doc);
const char *gr_review_request(const GRDocument *doc);
bool gr_review_replaces(const GRDocument *doc);
// Returns how many cards were added beside the graph (0 when replacing).
size_t gr_accept_proposal(GRDocument *doc, bool replace, uint32_t *added, size_t capacity);
void gr_decline_proposal(GRDocument *doc);

// ---- agent ---------------------------------------------------------------------

typedef enum { GRModeChat = 0, GRModePlan = 1, GRModeMap = 2, GRModeBuild = 3 } GRAgentMode;
typedef enum { GRAgentIdle = 0, GRAgentStarting = 1, GRAgentRunning = 2, GRAgentStopping = 3 } GRAgentState;

typedef enum {
    GREntryUser = 0,
    GREntryAssistant,
    GREntryThinking,
    GREntryTool,
    GREntryStatus,
    GREntryNotice,
    GREntryError,
    GREntryResult,
} GREntryKind;

typedef struct {
    uint8_t kind; // GREntryKind
    uint8_t mode; // GRAgentMode, for user entries
    const char *text;
    // tool calls
    const char *toolId;
    const char *toolName;
    const char *label;
    const char *detail;
    const char *preview;
    const char *parent;
    bool done;
    bool failed;
    float seconds;
    // status changes
    const uint32_t *cards;
    size_t cardCount;
    uint8_t status;
    // run results
    bool ok;
    double cost;
    int64_t inputTokens;
    int64_t cachedTokens;
    int64_t outputTokens;
    int32_t turns;
    double durationMs;
} GREntry;

typedef struct {
    const char *id;
    const char *tool;
    const char *label;
    const char *summary;
    const char *detail;
    bool canAlways;
} GRPermission;

typedef struct {
    bool changed;
    bool proposalArrived;
    bool finished;
    bool stopped;
    bool needsAttention;
    uint32_t follow; // card the agent just started on, or 0
} GRAgentEvents;

typedef struct {
    const char *nodePath;    // may be NULL or empty: discover automatically
    const char *resourceDir; // the app bundle's Resources
    const char *scratchDir;  // where graphs without a folder get a working directory
    bool showThinking;
} GRAgentLaunch;

// Called on a background thread whenever agent output is waiting; the app
// should then call gr_agent_poll on the main thread.
typedef void (*GRWakeFn)(void *context);
void gr_agent_set_wake(GRDocument *doc, GRWakeFn fn, void *context);

// Looks up the login shell's PATH in the background so the first run is fast.
void gr_agent_prefetch_environment(void);

// `scope` limits a build to those cards (NULL/0 builds the whole graph).
// Building and mapping need a folder (gr_document_attach_folder).
bool gr_agent_run(GRDocument *doc, uint8_t mode, const char *prompt, const uint32_t *scope, size_t scopeCount,
                  const char *title, const GRAgentLaunch *launch, char **error);
GRAgentEvents gr_agent_poll(GRDocument *doc);
void gr_agent_stop(GRDocument *doc);
void gr_agent_answer(GRDocument *doc, bool allow, bool always);
void gr_agent_new_session(GRDocument *doc);

uint8_t gr_agent_state(const GRDocument *doc);
uint8_t gr_agent_mode(const GRDocument *doc);
const char *gr_agent_activity(const GRDocument *doc);
uint64_t gr_agent_revision(const GRDocument *doc);
double gr_agent_total_cost(const GRDocument *doc);
size_t gr_agent_entry_count(const GRDocument *doc);
GREntry gr_agent_entry(const GRDocument *doc, size_t index);
bool gr_agent_permission(const GRDocument *doc, GRPermission *out);
// Recent diagnostic output from the agent runtime, newline separated.
char *gr_agent_log(const GRDocument *doc);

#ifdef __cplusplus
}
#endif

#endif
