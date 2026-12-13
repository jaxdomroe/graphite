#pragma once

#include <cstdint>
#include <functional>
#include <optional>
#include <string>
#include <vector>

#include "agent/AgentProcess.h"
#include "agent/Environment.h"
#include "core/Graph.h"
#include "core/PlanText.h"

namespace graphite::agent {

enum class Mode { Chat, Plan, Map, Build };
const char* modeKey(Mode mode);

// One item in the conversation shown in the agent panel.
struct Entry {
    enum class Kind { User, Assistant, Thinking, Tool, Status, Notice, Error, Result };
    Kind kind = Kind::Notice;
    std::string text;
    Mode mode = Mode::Chat; // for user entries

    // Tool calls
    std::string toolId, toolName, label, detail, preview, parent;
    bool done = false;
    bool failed = false;
    float seconds = 0.0f;

    // Status changes the agent made
    std::vector<CardId> cards;
    CardStatus status = CardStatus::Todo;

    // Run results
    bool ok = true;
    double cost = 0.0;
    long long inputTokens = 0, cachedTokens = 0, outputTokens = 0;
    int turns = 0;
    double durationMs = 0.0;

    bool expanded = false; // view state for collapsible entries
};

struct PermissionRequest {
    std::string id, tool, label, summary, detail;
    bool canAlways = false;
};

struct RunConfig {
    Mode mode = Mode::Chat;
    std::string prompt;      // what the person typed (may be empty for a build)
    std::string graphText;   // plan::describe output, empty when not needed
    bool scoped = false;     // building a selection rather than the whole graph
    std::string cwd;
    bool hasFolder = false;
    std::string model, effort, permission, resume;
    bool showThinking = true;
    std::string display;     // how the request reads in the transcript
};

// What a poll produced that the document must apply.
struct Updates {
    struct Status {
        std::vector<CardId> cards;
        CardStatus status = CardStatus::Todo;
        std::string note;
    };
    std::vector<Status> statuses;
    std::optional<Proposal> proposal;
    std::optional<std::string> sessionId;
    bool finished = false;       // a run just ended
    bool stopped = false;        // ...because the person stopped it
    bool needsAttention = false; // a permission question is waiting
};

// The conversation with the agent for one document.
class Session {
public:
    enum class State { Idle, Starting, Running, Stopping };

    explicit Session(std::function<void()> wake);
    ~Session();

    bool run(const RunConfig& config, const Runtime& runtime, std::string* error);
    void stop();
    void answerPermission(bool allow, bool always);
    void clear();
    Updates poll();

    State state() const { return state_; }
    bool busy() const { return state_ != State::Idle; }
    Mode mode() const { return mode_; }
    std::vector<Entry>& entries() { return entries_; }
    const std::vector<Entry>& entries() const { return entries_; }
    const std::optional<PermissionRequest>& permission() const { return permission_; }
    // What the agent is doing right now, for cards being worked on.
    const std::string& activity() const { return activity_; }
    std::uint64_t revision() const { return revision_; }
    double runStarted() const { return runStarted_; }
    std::vector<std::string> recentLog() const { return process_.recentLog(); }

    double totalCost = 0.0;
    long long totalInput = 0, totalOutput = 0;

private:
    void handle(const nlohmann::json& m, Updates& out);
    Entry& push(Entry::Kind kind, std::string text = {});
    Entry* findTool(const std::string& id);

    std::function<void()> wake_;
    AgentProcess process_;
    bool ready_ = false;
    std::optional<nlohmann::json> queued_;
    State state_ = State::Idle;
    Mode mode_ = Mode::Chat;
    bool stopRequested_ = false;
    std::vector<Entry> entries_;
    std::optional<PermissionRequest> permission_;
    std::string activity_;
    std::uint64_t revision_ = 0;
    double runStarted_ = 0.0;
};

} // namespace graphite::agent
