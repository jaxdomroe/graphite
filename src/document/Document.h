#pragma once

#include <cstdint>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "agent/AgentSession.h"
#include "core/History.h"
#include "core/Serialization.h"

namespace graphite {

// A graph the agent proposed, shown in place of the document graph until it
// is accepted or declined. It is fully editable while under review.
struct ProposalReview {
    Graph graph;
    std::string summary;
    std::string request;     // what the person asked for
    History history;
    bool replaceOnAccept = true;
};

// Where the agent runs from. Filled in by the app.
struct AgentLaunch {
    std::string nodePath;    // empty: discover automatically
    std::string resourceDir; // the app's bundled resources
    std::string scratchDir;  // parent of private working directories for graphs without a folder
    bool showThinking = true;
};

// What one poll of the agent changed.
struct AgentEvents {
    bool changed = false;        // the transcript, state or graph changed
    bool proposalArrived = false;
    bool finished = false;       // a run just ended
    bool stopped = false;        // ...because the person stopped it
    bool needsAttention = false; // a permission question is waiting
    CardId follow = kNoCard;     // the card the agent just started working on
};

// One open graph: its file contents, undo history, proposal under review and
// agent conversation. Pure model: no UI, no platform services.
class Document {
public:
    Document();
    ~Document();
    Document(const Document&) = delete;
    Document& operator=(const Document&) = delete;

    // A fresh graph holding one empty card, as every new graph starts.
    static std::unique_ptr<Document> makeNew(const std::string& title = {});
    static std::unique_ptr<Document> load(const std::string& path, std::string* error);
    bool save(const std::string& path, std::string* error);

    DocumentFile file;
    bool dirty = false;
    std::optional<ProposalReview> proposal;

    // Increases with every change to the document, its review or its agent.
    std::uint64_t revision() const { return revision_; }

    // The graph being edited: the proposal while one is under review.
    Graph& graph() { return proposal ? proposal->graph : file.graph; }
    const Graph& graph() const { return proposal ? proposal->graph : file.graph; }
    History& history() { return proposal ? proposal->history : history_; }
    bool reviewing() const { return proposal.has_value(); }

    // Records an undo step, applies `fn` to the active graph and marks the
    // document edited. Steps sharing a `coalesceKey` merge while typing.
    void edit(const std::string& label, const std::function<void(Graph&)>& fn, const std::string& coalesceKey = {});
    // Marks the document edited without an undo step (agent progress, settings).
    void touch();
    // Ends coalescing, so the next edit starts a fresh undo step.
    void breakCoalescing() { history().breakCoalescing(); }

    bool canUndo() { return history().canUndo(); }
    bool canRedo() { return history().canRedo(); }
    bool undo();
    bool redo();

    // ---- editing -----------------------------------------------------------
    CardId addCard(Cell preferred, const std::string& title = {});
    // Adds a card linked from `from`, in the next column; siblings stack below.
    CardId addConnectedCard(CardId from);
    void setTitle(CardId id, const std::string& title);
    void setBody(CardId id, const std::string& body);
    void setCategory(const std::vector<CardId>& ids, Category category);
    void setAutoCategory(const std::vector<CardId>& ids);
    void setCustomColor(const std::vector<CardId>& ids, std::optional<Color> color);
    void setStatus(const std::vector<CardId>& ids, CardStatus status);
    bool moveCards(const std::vector<CardId>& ids, Cell delta, const std::string& coalesceKey = {});
    void deleteCards(const std::vector<CardId>& ids);
    bool connect(CardId from, CardId to);
    // Connects cards in order: a→b→c. Returns the number of links created.
    int linkChain(const std::vector<CardId>& ids);
    int unlinkAmong(const std::vector<CardId>& ids);
    void removeEdge(EdgeId id);
    void reverseEdge(EdgeId id);
    void setEdgeLabel(EdgeId id, const std::string& label);
    std::string copy(const std::vector<CardId>& ids) const;
    // Pastes cards (or plain text as one card) at the nearest free place to
    // `at`, or beside where they were copied from. Returns the new cards.
    std::vector<CardId> paste(const std::string& clipboard, std::optional<Cell> at);
    std::vector<CardId> duplicate(const std::vector<CardId>& ids);
    void tidy(const std::vector<CardId>& ids);
    void compact();
    void insertColumn(int col);
    void insertRow(int row);
    void resetStatuses();

    // ---- proposals ---------------------------------------------------------
    void beginReview(ProposalReview review);
    // Returns the cards added to the document.
    std::vector<CardId> acceptProposal(bool replace);
    void declineProposal();

    // The graph as a Markdown build plan.
    std::string exportMarkdown(const std::string& title) const;

    // ---- agent -------------------------------------------------------------
    agent::Session* agent() { return agent_.get(); }
    const agent::Session* agent() const { return agent_.get(); }
    bool agentBusy() const { return agent_ && agent_->busy(); }
    // Called from agent reader threads whenever output is waiting.
    void setWake(std::function<void()> wake);
    // Starts a run. Building and mapping need a folder: check hasFolder() first.
    bool runAgent(agent::Mode mode, const std::string& prompt, const std::vector<CardId>& scope,
                  const std::string& title, const AgentLaunch& launch, std::string* error);
    AgentEvents pollAgent();
    void stopAgent();
    void answerPermission(bool allow, bool always);
    // Forgets the conversation: the next run starts a new session.
    void newAgentSession();

    bool hasFolder() const { return !file.folder.empty(); }
    // Points the agent at a folder. Its conversation can't move with it.
    void attachFolder(const std::string& folder);

private:
    void reclassify(Card& card);
    void changed() { ++revision_; }
    std::string agentWorkdir(const AgentLaunch& launch);

    History history_;
    std::uint64_t revision_ = 1;
    std::unique_ptr<agent::Session> agent_;
    std::function<void()> wake_;
    struct PlanRequest {
        std::string request;
        bool replace = true;
    };
    PlanRequest planRequest_;
    std::size_t graphSent_ = 0; // hash of the graph text the agent last saw
};

// The file name, inside the app's workspace store, of the graph that belongs
// to `folder`. Graphs for folders never live inside the folder itself.
std::string workspaceFileName(const std::string& folder);

// True for a graph that holds nothing worth keeping: at most one empty card.
bool isBlank(const Graph& graph);

} // namespace graphite
