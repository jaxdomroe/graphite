#include "document/Document.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <filesystem>
#include <mutex>
#include <random>
#include <sstream>
#include <unordered_map>
#include <unordered_set>

#include "agent/Environment.h"
#include "core/Classifier.h"
#include "core/Layout.h"
#include "core/TextUtil.h"

namespace graphite {

namespace fs = std::filesystem;

namespace {

double now() {
    using namespace std::chrono;
    return duration<double>(steady_clock::now().time_since_epoch()).count();
}

std::string randomId() {
    static std::mt19937_64 rng{std::random_device{}()};
    static std::mutex mutex;
    std::lock_guard lock(mutex);
    char buf[17];
    std::snprintf(buf, sizeof buf, "%016llx", static_cast<unsigned long long>(rng()));
    return buf;
}

std::uint64_t fnv1a(std::string_view s) {
    std::uint64_t h = 1469598103934665603ull;
    for (char c : s) {
        h ^= static_cast<unsigned char>(c);
        h *= 1099511628211ull;
    }
    return h;
}

// Cells of `g`'s cards relative to their top-left, in card order.
std::vector<Cell> shapeOf(const Graph& g, Cell* origin) {
    const CellRange e = *g.extent();
    if (origin) *origin = e.min;
    std::vector<Cell> shape;
    for (const auto& c : g.cards()) shape.push_back(c.cell - e.min);
    return shape;
}

// Wake callbacks arrive on reader threads while the app may replace them.
std::mutex g_wakeMutex;

} // namespace

std::string workspaceFileName(const std::string& folder) {
    char name[32];
    std::snprintf(name, sizeof name, "%016llx.%s", static_cast<unsigned long long>(fnv1a(folder)),
                  serialization::kFileExtension);
    return name;
}

bool isBlank(const Graph& g) {
    return g.cardCount() <= 1 && g.edges().empty() &&
           std::all_of(g.cards().begin(), g.cards().end(),
                       [](const Card& c) { return c.title.empty() && c.body.empty(); });
}

Document::Document() = default;

Document::~Document() {
    // Stop the agent before the wake target goes away.
    agent_.reset();
}

std::unique_ptr<Document> Document::makeNew(const std::string& title) {
    auto doc = std::make_unique<Document>();
    doc->file.title = title;
    doc->file.graph.addCard({0, 0});
    return doc;
}

std::unique_ptr<Document> Document::load(const std::string& path, std::string* error) {
    auto file = serialization::readFile(path, error);
    if (!file) return nullptr;
    auto doc = std::make_unique<Document>();
    doc->file = std::move(*file);
    return doc;
}

bool Document::save(const std::string& path, std::string* error) {
    if (!serialization::writeFile(path, file, error)) return false;
    dirty = false;
    changed();
    return true;
}

// ---------------------------------------------------------------------------
// Undo
// ---------------------------------------------------------------------------

void Document::edit(const std::string& label, const std::function<void(Graph&)>& fn, const std::string& coalesceKey) {
    history().record(graph(), label, coalesceKey, now());
    fn(graph());
    touch();
}

void Document::touch() {
    if (!reviewing()) dirty = true;
    changed();
}

bool Document::undo() {
    auto g = history().undo(graph());
    if (!g) return false;
    graph() = std::move(*g);
    touch();
    return true;
}

bool Document::redo() {
    auto g = history().redo(graph());
    if (!g) return false;
    graph() = std::move(*g);
    touch();
    return true;
}

// ---------------------------------------------------------------------------
// Editing
// ---------------------------------------------------------------------------

void Document::reclassify(Card& card) {
    if (card.categoryLocked) return;
    card.category = Classifier::classify(card.title, card.body).category;
}

CardId Document::addCard(Cell preferred, const std::string& title) {
    CardId id = kNoCard;
    edit("Add Card", [&](Graph& g) {
        Card& c = g.addCard(g.freeCellNear(preferred), title);
        reclassify(c);
        id = c.id;
    });
    return id;
}

CardId Document::addConnectedCard(CardId from) {
    const Card* src = graph().card(from);
    if (!src) return kNoCard;
    const Cell next{src->cell.col + 1, src->cell.row};
    CardId id = kNoCard;
    edit("Add Connected Card", [&](Graph& g) {
        Card& c = g.addCard(g.freeCellBelow(next));
        id = c.id;
        g.connect(from, id);
    });
    return id;
}

void Document::setTitle(CardId id, const std::string& title) {
    const Card* c = graph().card(id);
    if (!c || c->title == title) return;
    edit("Edit Title", [&](Graph& g) {
        if (Card* card = g.card(id)) {
            card->title = title;
            reclassify(*card);
        }
    }, "title:" + std::to_string(id));
}

void Document::setBody(CardId id, const std::string& body) {
    const Card* c = graph().card(id);
    if (!c || c->body == body) return;
    edit("Edit Notes", [&](Graph& g) {
        if (Card* card = g.card(id)) {
            card->body = body;
            reclassify(*card);
        }
    }, "body:" + std::to_string(id));
}

void Document::setCategory(const std::vector<CardId>& ids, Category category) {
    if (ids.empty()) return;
    edit("Set Category", [&](Graph& g) {
        for (CardId id : ids)
            if (Card* c = g.card(id)) {
                c->category = category;
                c->categoryLocked = true;
            }
    });
}

void Document::setAutoCategory(const std::vector<CardId>& ids) {
    if (ids.empty()) return;
    edit("Automatic Category", [&](Graph& g) {
        for (CardId id : ids)
            if (Card* c = g.card(id)) {
                c->categoryLocked = false;
                reclassify(*c);
            }
    });
}

void Document::setCustomColor(const std::vector<CardId>& ids, std::optional<Color> color) {
    if (ids.empty()) return;
    edit(color ? "Set Color" : "Reset Color", [&](Graph& g) {
        for (CardId id : ids)
            if (Card* c = g.card(id)) c->customColor = color;
    }, color ? "color" : "");
}

void Document::setStatus(const std::vector<CardId>& ids, CardStatus status) {
    if (ids.empty()) return;
    edit("Set Status", [&](Graph& g) {
        for (CardId id : ids)
            if (Card* c = g.card(id)) {
                c->status = status;
                if (status == CardStatus::Todo) c->statusNote.clear();
            }
    });
}

bool Document::moveCards(const std::vector<CardId>& ids, Cell delta, const std::string& coalesceKey) {
    // Try on a copy first so a move that changes nothing leaves no undo step.
    Graph probe = graph();
    if (!layout::move(probe, ids, delta)) return false;
    edit(ids.size() == 1 ? "Move Card" : "Move Cards", [&](Graph& g) { g = std::move(probe); }, coalesceKey);
    return true;
}

void Document::deleteCards(const std::vector<CardId>& ids) {
    if (ids.empty()) return;
    edit(ids.size() == 1 ? "Delete Card" : "Delete Cards", [&](Graph& g) {
        for (CardId id : ids) g.removeCard(id);
    });
}

bool Document::connect(CardId from, CardId to) {
    if (from == to || !graph().card(from) || !graph().card(to) || graph().hasEdge(from, to)) return false;
    edit("Link Cards", [&](Graph& g) { g.connect(from, to); });
    return true;
}

int Document::linkChain(const std::vector<CardId>& ids) {
    int made = 0;
    if (ids.size() < 2) return 0;
    Graph probe = graph();
    for (std::size_t i = 0; i + 1 < ids.size(); ++i)
        if (probe.connect(ids[i], ids[i + 1])) ++made;
    if (made) edit("Link Cards", [&](Graph& g) { g = std::move(probe); });
    return made;
}

int Document::unlinkAmong(const std::vector<CardId>& ids) {
    const std::unordered_set<CardId> set(ids.begin(), ids.end());
    std::vector<EdgeId> doomed;
    for (const auto& e : graph().edges())
        if (set.contains(e.from) && set.contains(e.to)) doomed.push_back(e.id);
    if (doomed.empty()) return 0;
    edit("Unlink Cards", [&](Graph& g) {
        for (EdgeId e : doomed) g.removeEdge(e);
    });
    return static_cast<int>(doomed.size());
}

void Document::removeEdge(EdgeId id) {
    if (!graph().edge(id)) return;
    edit("Delete Link", [&](Graph& g) { g.removeEdge(id); });
}

void Document::reverseEdge(EdgeId id) {
    const Edge* e = graph().edge(id);
    if (!e || graph().hasEdge(e->to, e->from)) return;
    const Edge copy = *e;
    edit("Reverse Link", [&](Graph& g) {
        g.removeEdge(id);
        g.connect(copy.to, copy.from, copy.label);
    });
}

void Document::setEdgeLabel(EdgeId id, const std::string& label) {
    const Edge* e = graph().edge(id);
    if (!e || e->label == label) return;
    edit("Edit Link Label", [&](Graph& g) {
        if (Edge* edge = g.edge(id)) edge->label = label;
    }, "edge:" + std::to_string(id));
}

std::string Document::copy(const std::vector<CardId>& ids) const { return serialization::clipboardText(graph(), ids); }

std::vector<CardId> Document::paste(const std::string& clipboard, std::optional<Cell> at) {
    auto pasted = serialization::parseClipboard(clipboard);
    if (!pasted || pasted->empty()) {
        // Plain text becomes a card: first line is the title, the rest its notes.
        const std::string trimmed(text::trim(clipboard));
        if (trimmed.empty()) return {};
        const auto nl = trimmed.find('\n');
        Graph g;
        Card& c = g.addCard({0, 0}, std::string(text::trim(trimmed.substr(0, std::min<std::size_t>(nl, 200)))));
        if (nl != std::string::npos) c.body = std::string(text::trim(trimmed.substr(nl + 1)));
        pasted = std::move(g);
    }
    Cell source;
    const std::vector<Cell> shape = shapeOf(*pasted, &source);
    const Cell origin = graph().freeOffsetFor(shape, at.value_or(source));

    std::vector<CardId> created;
    edit("Paste", [&](Graph& g) {
        std::unordered_map<CardId, CardId> remap;
        std::size_t i = 0;
        for (const auto& c : pasted->cards()) {
            Card copy = c;
            copy.id = g.peekNextCardId();
            copy.cell = origin + shape[i++];
            copy.status = CardStatus::Todo;
            copy.statusNote.clear();
            if (!copy.categoryLocked) reclassify(copy);
            remap[c.id] = g.insertCard(std::move(copy)).id;
            created.push_back(remap[c.id]);
        }
        for (const auto& e : pasted->edges()) g.connect(remap[e.from], remap[e.to], e.label);
    });
    return created;
}

std::vector<CardId> Document::duplicate(const std::vector<CardId>& ids) {
    if (ids.empty()) return {};
    return paste(copy(ids), std::nullopt);
}

void Document::tidy(const std::vector<CardId>& ids) {
    Graph probe = graph();
    layout::arrange(probe, ids);
    edit("Tidy Up", [&](Graph& g) { g = std::move(probe); });
}

void Document::compact() {
    Graph probe = graph();
    if (!layout::compact(probe)) return;
    edit("Compact", [&](Graph& g) { g = std::move(probe); });
}

void Document::insertColumn(int col) {
    edit("Insert Column", [&](Graph& g) { layout::insertColumn(g, std::max(0, col)); });
}

void Document::insertRow(int row) {
    edit("Insert Row", [&](Graph& g) { layout::insertRow(g, std::max(0, row)); });
}

void Document::resetStatuses() {
    edit("Reset Build Progress", [&](Graph& g) {
        for (auto& c : g.cards()) {
            c.status = CardStatus::Todo;
            c.statusNote.clear();
        }
    });
}

// ---------------------------------------------------------------------------
// Proposals
// ---------------------------------------------------------------------------

void Document::beginReview(ProposalReview review) {
    proposal = std::move(review);
    changed();
}

std::vector<CardId> Document::acceptProposal(bool replace) {
    if (!proposal) return {};
    Graph incoming = std::move(proposal->graph);
    proposal.reset();

    history_.record(file.graph, "Accept Plan", {}, now());
    std::vector<CardId> added;
    if (replace || isBlank(file.graph)) {
        // Keep ids increasing across the replacement so stale references in
        // the agent transcript never point at a different card.
        Graph g;
        g.reserveIds(file.graph.peekNextCardId(), file.graph.peekNextEdgeId());
        std::unordered_map<CardId, CardId> remap;
        for (const auto& c : incoming.cards()) {
            Card copy = c;
            copy.id = g.peekNextCardId();
            remap[c.id] = g.insertCard(std::move(copy)).id;
        }
        for (const auto& e : incoming.edges()) g.connect(remap[e.from], remap[e.to], e.label);
        g.normalize();
        file.graph = std::move(g);
    } else if (!incoming.empty()) {
        // Add beside the existing graph, one empty column apart.
        Cell source;
        const std::vector<Cell> shape = shapeOf(incoming, &source);
        const auto existing = file.graph.extent();
        const Cell preferred = existing ? Cell{existing->max.col + 2, existing->min.row} : Cell{0, 0};
        const Cell origin = file.graph.freeOffsetFor(shape, preferred);
        std::unordered_map<CardId, CardId> remap;
        std::size_t i = 0;
        for (const auto& c : incoming.cards()) {
            Card copy = c;
            copy.id = file.graph.peekNextCardId();
            copy.cell = origin + shape[i++];
            remap[c.id] = file.graph.insertCard(std::move(copy)).id;
            added.push_back(remap[c.id]);
        }
        for (const auto& e : incoming.edges()) file.graph.connect(remap[e.from], remap[e.to], e.label);
    }
    dirty = true;
    changed();
    return added;
}

void Document::declineProposal() {
    if (!proposal) return;
    proposal.reset();
    changed();
}

std::string Document::exportMarkdown(const std::string& title) const {
    const Graph& g = file.graph;
    std::ostringstream md;
    md << "# " << title << "\n\n";
    if (hasFolder()) md << "Folder: `" << file.folder << "`\n\n";
    int step = 1;
    for (CardId id : g.buildOrder()) {
        const Card* c = g.card(id);
        md << "## " << step++ << ". " << (c->title.empty() ? "Untitled" : c->title) << "\n\n";
        md << "*" << categoryInfo(c->category).label << " \xC2\xB7 " << statusLabel(c->status) << "*\n\n";
        if (!text::trim(c->body).empty()) md << text::trim(c->body) << "\n\n";
        const auto deps = g.predecessors(id);
        if (!deps.empty()) {
            md << "Depends on: ";
            for (std::size_t i = 0; i < deps.size(); ++i) {
                const Card* d = g.card(deps[i]);
                md << (i ? ", " : "") << (d->title.empty() ? "Untitled" : d->title);
            }
            md << "\n\n";
        }
    }
    return md.str();
}

// ---------------------------------------------------------------------------
// Agent
// ---------------------------------------------------------------------------

void Document::setWake(std::function<void()> wake) {
    std::lock_guard lock(g_wakeMutex);
    wake_ = std::move(wake);
}

void Document::attachFolder(const std::string& folder) {
    file.folder = folder;
    // A conversation from the scratch directory can't continue in the folder.
    file.agent.sessionId.clear();
    graphSent_ = 0;
    touch();
}

void Document::newAgentSession() {
    if (agentBusy()) return;
    if (agent_) agent_->clear();
    file.agent.sessionId.clear();
    graphSent_ = 0;
    touch();
}

std::string Document::agentWorkdir(const AgentLaunch& launch) {
    if (hasFolder()) return file.folder;
    // Without a folder the agent works in a private scratch directory that
    // stays the same for this graph, so its conversation can be resumed.
    std::error_code ec;
    if (!file.agent.workdir.empty() && fs::is_directory(file.agent.workdir, ec)) return file.agent.workdir;
    const fs::path dir = fs::path(launch.scratchDir) / randomId();
    fs::create_directories(dir, ec);
    file.agent.workdir = dir.string();
    file.agent.sessionId.clear();
    touch();
    return file.agent.workdir;
}

bool Document::runAgent(agent::Mode mode, const std::string& prompt, const std::vector<CardId>& scope,
                        const std::string& title, const AgentLaunch& launch, std::string* error) {
    using agent::Mode;
    if (agentBusy()) {
        if (error) *error = "The agent is already working.";
        return false;
    }
    if ((mode == Mode::Build || mode == Mode::Map) && !hasFolder()) {
        if (error) *error = "Choose a folder for the agent to work in.";
        return false;
    }
    const auto runtime = agent::resolveRuntime(launch.nodePath, launch.resourceDir, error);
    if (!runtime) return false;
    if (!agent_) {
        agent_ = std::make_unique<agent::Session>([this] {
            std::lock_guard lock(g_wakeMutex);
            if (wake_) wake_();
        });
    }

    agent::RunConfig c;
    c.mode = mode;
    c.prompt = prompt;
    c.cwd = agentWorkdir(launch);
    c.hasFolder = hasFolder();
    c.model = file.agent.model;
    c.effort = file.agent.effort;
    c.permission = file.agent.permission;
    c.resume = file.agent.sessionId;
    c.showThinking = launch.showThinking;
    c.scoped = !scope.empty();

    const Graph& g = file.graph;
    const bool blank = isBlank(g);
    switch (mode) {
        case Mode::Build:
            c.graphText = plan::describe(g, title, scope.empty() ? nullptr : &scope);
            c.display = scope.empty() ? std::string("Build the graph")
                                      : "Build " + std::to_string(scope.size()) + (scope.size() == 1 ? " card" : " cards");
            if (!prompt.empty()) c.display += ": " + prompt;
            break;
        case Mode::Plan:
            // Revising: describe the proposal under review, else the graph.
            if (reviewing()) c.graphText = plan::describe(proposal->graph, title);
            else if (!blank) c.graphText = plan::describe(g, title);
            planRequest_ = {prompt, reviewing() ? proposal->replaceOnAccept : true};
            c.display = prompt;
            break;
        case Mode::Map:
            planRequest_ = {"Map of " + fs::path(file.folder).filename().string(), blank};
            c.display = "Map this folder";
            break;
        case Mode::Chat: {
            // Send the graph only when the agent hasn't seen this version of it.
            if (!blank) {
                const std::string text = plan::describe(g, title);
                const std::size_t h = std::hash<std::string>{}(text);
                if (c.resume.empty() || graphSent_ != h) {
                    c.graphText = text;
                    graphSent_ = h;
                }
            }
            planRequest_ = {prompt, false};
            c.display = prompt;
            break;
        }
    }
    if (mode != Mode::Chat && !c.graphText.empty()) graphSent_ = std::hash<std::string>{}(c.graphText);

    if (!agent_->run(c, *runtime, error)) return false;
    changed();
    return true;
}

AgentEvents Document::pollAgent() {
    AgentEvents ev;
    if (!agent_) return ev;
    const std::uint64_t before = agent_->revision();
    agent::Updates u = agent_->poll();
    ev.changed = agent_->revision() != before;

    if (u.sessionId && *u.sessionId != file.agent.sessionId) {
        file.agent.sessionId = *u.sessionId;
        touch();
    }

    for (const auto& st : u.statuses) {
        auto apply = [&](Graph& g) {
            for (CardId id : st.cards) {
                if (Card* c = g.card(id)) {
                    c->status = st.status;
                    c->statusNote = st.status == CardStatus::Blocked || st.status == CardStatus::Done ? st.note : "";
                }
            }
        };
        // Progress always lands on the document graph, never on a proposal.
        if (reviewing()) {
            apply(file.graph);
            touch();
        } else {
            edit("Agent Progress", apply, "agent-progress");
        }
        if (st.status == CardStatus::Active && st.cards.size() == 1 && !reviewing()) ev.follow = st.cards.front();
        ev.changed = true;
    }

    if (u.proposal) {
        const Graph& current = file.graph;
        const auto e = current.extent();
        ProposalReview review;
        review.graph = plan::toGraph(*u.proposal, e ? e->min : Cell{0, 0});
        // Cards that survive a revision keep their progress and color.
        for (auto& c : review.graph.cards()) {
            for (const auto& old : current.cards()) {
                if (!old.title.empty() && text::lower(text::trim(old.title)) == text::lower(text::trim(c.title))) {
                    c.status = old.status;
                    c.statusNote = old.statusNote;
                    c.customColor = old.customColor;
                    break;
                }
            }
        }
        review.summary = u.proposal->summary;
        review.request = planRequest_.request;
        review.replaceOnAccept = planRequest_.replace;
        beginReview(std::move(review));
        ev.proposalArrived = true;
        ev.changed = true;
    }

    if (u.finished) {
        ev.finished = true;
        ev.stopped = u.stopped;
        if (u.stopped) {
            // Work that was interrupted goes back to the queue.
            const bool any = std::any_of(file.graph.cards().begin(), file.graph.cards().end(),
                                         [](const Card& c) { return c.status == CardStatus::Active; });
            if (any) {
                auto reset = [](Graph& g) {
                    for (auto& c : g.cards())
                        if (c.status == CardStatus::Active) c.status = CardStatus::Todo;
                };
                if (reviewing()) {
                    reset(file.graph);
                    touch();
                } else {
                    edit("Agent Progress", reset, "agent-progress");
                }
            }
        }
        // The next agent progress starts a new undo step.
        history_.breakCoalescing();
        ev.changed = true;
    }
    ev.needsAttention = u.needsAttention;
    if (ev.changed) changed();
    return ev;
}

void Document::stopAgent() {
    if (agent_) {
        agent_->stop();
        changed();
    }
}

void Document::answerPermission(bool allow, bool always) {
    if (agent_) {
        agent_->answerPermission(allow, always);
        changed();
    }
}

} // namespace graphite
