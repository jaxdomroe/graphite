#include "graphite_core.h"

#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#include "agent/Environment.h"
#include "core/Classifier.h"
#include "document/Document.h"

using namespace graphite;

struct GRDocument {
    std::unique_ptr<Document> doc;
    std::string scratch; // backing store for strings built on request
};

namespace {

char *dup(const std::string &s) {
    char *p = static_cast<char *>(std::malloc(s.size() + 1));
    if (p) std::memcpy(p, s.c_str(), s.size() + 1);
    return p;
}

void setError(char **error, const std::string &message) {
    if (error) *error = dup(message);
}

std::string str(const char *s) { return s ? std::string(s) : std::string(); }

std::vector<CardId> idList(const uint32_t *ids, size_t count) {
    return ids && count ? std::vector<CardId>(ids, ids + count) : std::vector<CardId>{};
}

size_t writeIds(const std::vector<CardId> &ids, uint32_t *out, size_t capacity) {
    if (out)
        for (size_t i = 0; i < ids.size() && i < capacity; ++i) out[i] = ids[i];
    return ids.size();
}

GRCard toC(const Card &c) {
    GRCard r{};
    r.id = c.id;
    r.title = c.title.c_str();
    r.body = c.body.c_str();
    r.category = static_cast<uint8_t>(c.category);
    r.categoryLocked = c.categoryLocked;
    r.hasColor = c.customColor.has_value();
    r.color = c.customColor ? c.customColor->toRgbHex() : 0;
    r.cell = {c.cell.col, c.cell.row};
    r.status = static_cast<uint8_t>(c.status);
    r.statusNote = c.statusNote.c_str();
    return r;
}

GREdge toC(const Edge &e) { return {e.id, e.from, e.to, e.label.c_str()}; }

const CategoryInfo *category(size_t index) {
    return index < kCategoryCount ? &allCategories()[index] : nullptr;
}

} // namespace

extern "C" {

void gr_free(void *p) { std::free(p); }

// ---- categories ---------------------------------------------------------------

size_t gr_category_count(void) { return kCategoryCount; }
const char *gr_category_key(size_t i) { return category(i) ? category(i)->key.data() : ""; }
const char *gr_category_label(size_t i) { return category(i) ? category(i)->label.data() : ""; }
const char *gr_category_summary(size_t i) { return category(i) ? category(i)->summary.data() : ""; }
uint32_t gr_category_color(size_t i) { return category(i) ? category(i)->color.toRgbHex() : 0x888888; }

uint8_t gr_classify(const char *title, const char *body) {
    return static_cast<uint8_t>(Classifier::classify(str(title), str(body)).category);
}

// ---- documents ----------------------------------------------------------------

GRDocument *gr_document_new(const char *title) { return new GRDocument{Document::makeNew(str(title)), {}}; }

GRDocument *gr_document_open(const char *path, char **error) {
    std::string message;
    auto doc = Document::load(str(path), &message);
    if (!doc) {
        setError(error, message);
        return nullptr;
    }
    return new GRDocument{std::move(doc), {}};
}

void gr_document_free(GRDocument *doc) { delete doc; }

bool gr_document_save(GRDocument *d, const char *path, char **error) {
    std::string message;
    if (d->doc->save(str(path), &message)) return true;
    setError(error, message);
    return false;
}

uint64_t gr_document_revision(const GRDocument *d) { return d->doc->revision(); }
bool gr_document_dirty(const GRDocument *d) { return d->doc->dirty; }
void gr_document_set_dirty(GRDocument *d, bool dirty) { d->doc->dirty = dirty; }
bool gr_document_is_blank(const GRDocument *d) { return isBlank(d->doc->file.graph); }

const char *gr_document_title(const GRDocument *d) { return d->doc->file.title.c_str(); }
void gr_document_set_title(GRDocument *d, const char *title) {
    if (d->doc->file.title == str(title)) return;
    d->doc->file.title = str(title);
    d->doc->touch();
}
const char *gr_document_folder(const GRDocument *d) { return d->doc->file.folder.c_str(); }
void gr_document_attach_folder(GRDocument *d, const char *folder) { d->doc->attachFolder(str(folder)); }

void gr_document_view(const GRDocument *d, float *x, float *y, float *zoom) {
    const ViewState &v = d->doc->file.view;
    if (x) *x = v.x;
    if (y) *y = v.y;
    if (zoom) *zoom = v.zoom;
}

void gr_document_set_view(GRDocument *d, float x, float y, float zoom) {
    // Where the view rests is not an edit: it is saved along with the next one.
    d->doc->file.view = {x, y, zoom};
}

const char *gr_document_agent_model(const GRDocument *d) { return d->doc->file.agent.model.c_str(); }
const char *gr_document_agent_effort(const GRDocument *d) { return d->doc->file.agent.effort.c_str(); }
const char *gr_document_agent_permission(const GRDocument *d) { return d->doc->file.agent.permission.c_str(); }
const char *gr_document_agent_session(const GRDocument *d) { return d->doc->file.agent.sessionId.c_str(); }

void gr_document_set_agent(GRDocument *d, const char *model, const char *effort, const char *permission) {
    AgentSettings &a = d->doc->file.agent;
    if (a.model == str(model) && a.effort == str(effort) && a.permission == str(permission)) return;
    a.model = str(model);
    a.effort = str(effort);
    a.permission = str(permission);
    d->doc->touch();
}

char *gr_document_export_markdown(const GRDocument *d, const char *title) {
    return dup(d->doc->exportMarkdown(str(title)));
}

char *gr_workspace_file_name(const char *folder) { return dup(workspaceFileName(str(folder))); }

// ---- graph ----------------------------------------------------------------------

size_t gr_card_count(const GRDocument *d) { return d->doc->graph().cardCount(); }
GRCard gr_card_at(const GRDocument *d, size_t i) { return toC(d->doc->graph().cards().at(i)); }

bool gr_card_by_id(const GRDocument *d, uint32_t id, GRCard *out) {
    const Card *c = d->doc->graph().card(id);
    if (!c) return false;
    if (out) *out = toC(*c);
    return true;
}

size_t gr_edge_count(const GRDocument *d) { return d->doc->graph().edges().size(); }
GREdge gr_edge_at(const GRDocument *d, size_t i) { return toC(d->doc->graph().edges().at(i)); }

size_t gr_build_order(const GRDocument *d, uint32_t *ids, size_t capacity) {
    return writeIds(d->doc->graph().buildOrder(), ids, capacity);
}

size_t gr_document_card_count(const GRDocument *d) { return d->doc->file.graph.cardCount(); }
GRCard gr_document_card_at(const GRDocument *d, size_t i) { return toC(d->doc->file.graph.cards().at(i)); }
size_t gr_document_edge_count(const GRDocument *d) { return d->doc->file.graph.edges().size(); }
GREdge gr_document_edge_at(const GRDocument *d, size_t i) { return toC(d->doc->file.graph.edges().at(i)); }

// ---- editing ----------------------------------------------------------------------

uint32_t gr_add_card(GRDocument *d, GRCell preferred, const char *title) {
    return d->doc->addCard({preferred.col, preferred.row}, str(title));
}
uint32_t gr_add_connected_card(GRDocument *d, uint32_t from) { return d->doc->addConnectedCard(from); }
void gr_set_card_title(GRDocument *d, uint32_t id, const char *title) { d->doc->setTitle(id, str(title)); }
void gr_set_card_body(GRDocument *d, uint32_t id, const char *body) { d->doc->setBody(id, str(body)); }

void gr_set_category(GRDocument *d, const uint32_t *ids, size_t count, uint8_t cat) {
    if (cat >= kCategoryCount) return;
    d->doc->setCategory(idList(ids, count), static_cast<Category>(cat));
}
void gr_set_auto_category(GRDocument *d, const uint32_t *ids, size_t count) {
    d->doc->setAutoCategory(idList(ids, count));
}
void gr_set_color(GRDocument *d, const uint32_t *ids, size_t count, bool hasColor, uint32_t color) {
    d->doc->setCustomColor(idList(ids, count), hasColor ? std::optional<Color>(Color::hex(color)) : std::nullopt);
}
void gr_set_status(GRDocument *d, const uint32_t *ids, size_t count, uint8_t status) {
    if (status > GRStatusBlocked) return;
    d->doc->setStatus(idList(ids, count), static_cast<CardStatus>(status));
}
bool gr_move_cards(GRDocument *d, const uint32_t *ids, size_t count, GRCell delta, const char *coalesce) {
    return d->doc->moveCards(idList(ids, count), {delta.col, delta.row}, str(coalesce));
}
void gr_delete_cards(GRDocument *d, const uint32_t *ids, size_t count) { d->doc->deleteCards(idList(ids, count)); }
bool gr_connect(GRDocument *d, uint32_t from, uint32_t to) { return d->doc->connect(from, to); }
int gr_link_chain(GRDocument *d, const uint32_t *ids, size_t count) { return d->doc->linkChain(idList(ids, count)); }
int gr_unlink_among(GRDocument *d, const uint32_t *ids, size_t count) {
    return d->doc->unlinkAmong(idList(ids, count));
}
void gr_delete_edge(GRDocument *d, uint32_t id) { d->doc->removeEdge(id); }
void gr_reverse_edge(GRDocument *d, uint32_t id) { d->doc->reverseEdge(id); }
void gr_set_edge_label(GRDocument *d, uint32_t id, const char *label) { d->doc->setEdgeLabel(id, str(label)); }

char *gr_copy(const GRDocument *d, const uint32_t *ids, size_t count) { return dup(d->doc->copy(idList(ids, count))); }

size_t gr_paste(GRDocument *d, const char *text, const GRCell *at, uint32_t *out, size_t capacity) {
    std::optional<Cell> where;
    if (at) where = Cell{at->col, at->row};
    return writeIds(d->doc->paste(str(text), where), out, capacity);
}

size_t gr_duplicate(GRDocument *d, const uint32_t *ids, size_t count, uint32_t *out, size_t capacity) {
    return writeIds(d->doc->duplicate(idList(ids, count)), out, capacity);
}

void gr_tidy(GRDocument *d, const uint32_t *ids, size_t count) { d->doc->tidy(idList(ids, count)); }
void gr_compact(GRDocument *d) { d->doc->compact(); }
void gr_insert_column(GRDocument *d, int32_t col) { d->doc->insertColumn(col); }
void gr_insert_row(GRDocument *d, int32_t row) { d->doc->insertRow(row); }
void gr_reset_statuses(GRDocument *d) { d->doc->resetStatuses(); }
void gr_break_coalescing(GRDocument *d) { d->doc->breakCoalescing(); }

bool gr_can_undo(GRDocument *d) { return d->doc->canUndo(); }
bool gr_can_redo(GRDocument *d) { return d->doc->canRedo(); }
const char *gr_undo_label(GRDocument *d) { return d->doc->history().undoLabel().c_str(); }
const char *gr_redo_label(GRDocument *d) { return d->doc->history().redoLabel().c_str(); }
bool gr_undo(GRDocument *d) { return d->doc->undo(); }
bool gr_redo(GRDocument *d) { return d->doc->redo(); }

// ---- review -------------------------------------------------------------------------

bool gr_reviewing(const GRDocument *d) { return d->doc->reviewing(); }
const char *gr_review_summary(const GRDocument *d) {
    return d->doc->proposal ? d->doc->proposal->summary.c_str() : "";
}
const char *gr_review_request(const GRDocument *d) {
    return d->doc->proposal ? d->doc->proposal->request.c_str() : "";
}
bool gr_review_replaces(const GRDocument *d) { return d->doc->proposal && d->doc->proposal->replaceOnAccept; }

size_t gr_accept_proposal(GRDocument *d, bool replace, uint32_t *added, size_t capacity) {
    return writeIds(d->doc->acceptProposal(replace), added, capacity);
}
void gr_decline_proposal(GRDocument *d) { d->doc->declineProposal(); }

// ---- agent ----------------------------------------------------------------------------

void gr_agent_set_wake(GRDocument *d, GRWakeFn fn, void *context) {
    if (fn) d->doc->setWake([fn, context] { fn(context); });
    else d->doc->setWake({});
}

void gr_agent_prefetch_environment(void) { agent::prefetchShellPath(); }

bool gr_agent_run(GRDocument *d, uint8_t mode, const char *prompt, const uint32_t *scope, size_t scopeCount,
                  const char *title, const GRAgentLaunch *launch, char **error) {
    if (mode > GRModeBuild || !launch) {
        setError(error, "Invalid request.");
        return false;
    }
    AgentLaunch l;
    l.nodePath = str(launch->nodePath);
    l.resourceDir = str(launch->resourceDir);
    l.scratchDir = str(launch->scratchDir);
    l.showThinking = launch->showThinking;
    std::string message;
    if (d->doc->runAgent(static_cast<agent::Mode>(mode), str(prompt), idList(scope, scopeCount), str(title), l,
                         &message))
        return true;
    setError(error, message);
    return false;
}

GRAgentEvents gr_agent_poll(GRDocument *d) {
    const AgentEvents e = d->doc->pollAgent();
    return {e.changed, e.proposalArrived, e.finished, e.stopped, e.needsAttention, e.follow};
}

void gr_agent_stop(GRDocument *d) { d->doc->stopAgent(); }
void gr_agent_answer(GRDocument *d, bool allow, bool always) { d->doc->answerPermission(allow, always); }
void gr_agent_new_session(GRDocument *d) { d->doc->newAgentSession(); }

uint8_t gr_agent_state(const GRDocument *d) {
    return d->doc->agent() ? static_cast<uint8_t>(d->doc->agent()->state()) : GRAgentIdle;
}
uint8_t gr_agent_mode(const GRDocument *d) {
    return d->doc->agent() ? static_cast<uint8_t>(d->doc->agent()->mode()) : GRModeChat;
}
const char *gr_agent_activity(const GRDocument *d) { return d->doc->agent() ? d->doc->agent()->activity().c_str() : ""; }
uint64_t gr_agent_revision(const GRDocument *d) { return d->doc->agent() ? d->doc->agent()->revision() : 0; }
double gr_agent_total_cost(const GRDocument *d) { return d->doc->agent() ? d->doc->agent()->totalCost : 0.0; }
size_t gr_agent_entry_count(const GRDocument *d) { return d->doc->agent() ? d->doc->agent()->entries().size() : 0; }

GREntry gr_agent_entry(const GRDocument *d, size_t index) {
    const agent::Entry &e = d->doc->agent()->entries().at(index);
    GREntry r{};
    r.kind = static_cast<uint8_t>(e.kind);
    r.mode = static_cast<uint8_t>(e.mode);
    r.text = e.text.c_str();
    r.toolId = e.toolId.c_str();
    r.toolName = e.toolName.c_str();
    r.label = e.label.c_str();
    r.detail = e.detail.c_str();
    r.preview = e.preview.c_str();
    r.parent = e.parent.c_str();
    r.done = e.done;
    r.failed = e.failed;
    r.seconds = e.seconds;
    r.cards = e.cards.empty() ? nullptr : e.cards.data();
    r.cardCount = e.cards.size();
    r.status = static_cast<uint8_t>(e.status);
    r.ok = e.ok;
    r.cost = e.cost;
    r.inputTokens = e.inputTokens;
    r.cachedTokens = e.cachedTokens;
    r.outputTokens = e.outputTokens;
    r.turns = e.turns;
    r.durationMs = e.durationMs;
    return r;
}

bool gr_agent_permission(const GRDocument *d, GRPermission *out) {
    if (!d->doc->agent() || !d->doc->agent()->permission()) return false;
    const agent::PermissionRequest &p = *d->doc->agent()->permission();
    if (out) *out = {p.id.c_str(), p.tool.c_str(), p.label.c_str(), p.summary.c_str(), p.detail.c_str(), p.canAlways};
    return true;
}

char *gr_agent_log(const GRDocument *d) {
    std::string all;
    if (d->doc->agent())
        for (const auto &line : d->doc->agent()->recentLog()) all += line + "\n";
    return dup(all);
}

} // extern "C"
