#include "agent/AgentSession.h"

#include <chrono>
#include <filesystem>

#include "core/TextUtil.h"

namespace graphite::agent {

namespace {

double now() {
    using namespace std::chrono;
    return duration<double>(steady_clock::now().time_since_epoch()).count();
}

template <typename T>
T get(const nlohmann::json& j, const char* key, T fallback) {
    auto it = j.find(key);
    if (it == j.end() || it->is_null()) return fallback;
    try {
        return it->get<T>();
    } catch (...) {
        return fallback;
    }
}

} // namespace

const char* modeKey(Mode mode) {
    switch (mode) {
        case Mode::Build: return "build";
        case Mode::Plan: return "plan";
        case Mode::Map: return "map";
        case Mode::Chat: return "chat";
    }
    return "chat";
}

Session::Session(std::function<void()> wake) : wake_(std::move(wake)) {}

Session::~Session() { process_.terminate(); }

Entry& Session::push(Entry::Kind kind, std::string text) {
    Entry e;
    e.kind = kind;
    e.text = std::move(text);
    entries_.push_back(std::move(e));
    ++revision_;
    return entries_.back();
}

Entry* Session::findTool(const std::string& id) {
    for (auto it = entries_.rbegin(); it != entries_.rend(); ++it)
        if (it->kind == Entry::Kind::Tool && it->toolId == id) return &*it;
    return nullptr;
}

bool Session::run(const RunConfig& config, const Runtime& runtime, std::string* error) {
    if (busy()) {
        if (error) *error = "The agent is already working.";
        return false;
    }
    if (!process_.running()) {
        ready_ = false;
        const std::string dir = std::filesystem::path(runtime.bridge).parent_path().string();
        if (!process_.start(runtime.node, {runtime.bridge}, runtime.env, dir, wake_, error)) return false;
    }

    nlohmann::json command = {
        {"t", "run"},
        {"mode", modeKey(config.mode)},
        {"prompt", config.prompt},
        {"cwd", config.cwd},
        {"hasFolder", config.hasFolder},
        {"scope", config.scoped},
        {"permission", config.permission},
        {"showThinking", config.showThinking},
    };
    if (!config.graphText.empty()) command["graph"] = config.graphText;
    if (!config.model.empty()) command["model"] = config.model;
    if (!config.effort.empty()) command["effort"] = config.effort;
    if (!config.resume.empty()) command["resume"] = config.resume;

    Entry& user = push(Entry::Kind::User, config.display.empty() ? config.prompt : config.display);
    user.mode = config.mode;
    mode_ = config.mode;
    state_ = State::Starting;
    stopRequested_ = false;
    activity_.clear();
    runStarted_ = now();

    if (ready_) process_.send(command);
    else queued_ = std::move(command);
    return true;
}

void Session::stop() {
    if (!busy()) return;
    stopRequested_ = true;
    if (state_ == State::Starting && !ready_) {
        // Nothing has started yet: drop the queued run.
        queued_.reset();
        state_ = State::Idle;
        push(Entry::Kind::Notice, "Stopped");
        return;
    }
    state_ = State::Stopping;
    permission_.reset();
    process_.send({{"t", "stop"}});
    ++revision_;
}

void Session::answerPermission(bool allow, bool always) {
    if (!permission_) return;
    process_.send({{"t", "permission"}, {"id", permission_->id}, {"allow", allow}, {"always", always}});
    if (!allow) push(Entry::Kind::Notice, "Declined: " + permission_->label + " " + permission_->summary);
    permission_.reset();
    ++revision_;
}

void Session::clear() {
    entries_.clear();
    totalCost = 0.0;
    totalInput = totalOutput = 0;
    ++revision_;
}

Updates Session::poll() {
    Updates out;
    for (const auto& m : process_.drain()) handle(m, out);
    return out;
}

void Session::handle(const nlohmann::json& m, Updates& out) {
    const std::string t = get<std::string>(m, "t", "");
    ++revision_;

    if (t == "ready") {
        ready_ = true;
        if (queued_) {
            process_.send(*queued_);
            queued_.reset();
        }
    } else if (t == "started") {
        if (state_ == State::Starting) state_ = State::Running;
    } else if (t == "session") {
        out.sessionId = get<std::string>(m, "sessionId", "");
    } else if (t == "block") {
        const std::string kind = get<std::string>(m, "kind", "");
        push(kind == "thinking" ? Entry::Kind::Thinking : Entry::Kind::Assistant);
    } else if (t == "text" || t == "thinking") {
        const auto kind = t == "text" ? Entry::Kind::Assistant : Entry::Kind::Thinking;
        if (entries_.empty() || entries_.back().kind != kind) push(kind);
        entries_.back().text += get<std::string>(m, "delta", "");
    } else if (t == "tool") {
        const std::string name = get<std::string>(m, "name", "");
        Entry e;
        e.kind = Entry::Kind::Tool;
        e.toolId = get<std::string>(m, "id", "");
        e.toolName = name;
        e.label = get<std::string>(m, "label", name);
        e.detail = get<std::string>(m, "detail", "");
        e.parent = get<std::string>(m, "parent", "");
        // The app's own tools show up as status lines and proposals instead.
        if (name.rfind("mcp__graphite__", 0) != 0) {
            activity_ = text::trim(e.label + " " + e.detail);
            entries_.push_back(std::move(e));
        }
    } else if (t == "tool_done") {
        if (Entry* e = findTool(get<std::string>(m, "id", ""))) {
            e->done = true;
            e->failed = get<bool>(m, "error", false);
            e->preview = get<std::string>(m, "preview", "");
        }
    } else if (t == "tool_progress") {
        if (Entry* e = findTool(get<std::string>(m, "id", ""))) e->seconds = get<float>(m, "seconds", 0.0f);
    } else if (t == "card_status") {
        Updates::Status s;
        for (const auto& c : m.value("cards", nlohmann::json::array()))
            if (c.is_number_integer() && c.get<long long>() > 0) s.cards.push_back(static_cast<CardId>(c.get<long long>()));
        s.status = statusFromKey(get<std::string>(m, "status", "todo")).value_or(CardStatus::Todo);
        s.note = get<std::string>(m, "note", "");
        if (!s.cards.empty()) {
            Entry& e = push(Entry::Kind::Status, s.note);
            e.cards = s.cards;
            e.status = s.status;
            out.statuses.push_back(std::move(s));
        }
    } else if (t == "proposal") {
        std::string error;
        if (auto p = plan::parseProposal(m.value("proposal", nlohmann::json::object()), &error)) {
            push(Entry::Kind::Notice, "Proposed a graph with " + std::to_string(p->cards.size()) + " cards");
            out.proposal = std::move(*p);
        } else {
            push(Entry::Kind::Error, "The proposed graph couldn't be read: " + error);
        }
    } else if (t == "permission") {
        PermissionRequest p;
        p.id = get<std::string>(m, "id", "");
        p.tool = get<std::string>(m, "tool", "");
        p.label = get<std::string>(m, "label", p.tool);
        p.summary = get<std::string>(m, "summary", "");
        p.detail = get<std::string>(m, "detail", "");
        p.canAlways = get<bool>(m, "canAlways", false);
        permission_ = std::move(p);
        out.needsAttention = true;
    } else if (t == "permission_cancelled") {
        if (permission_ && permission_->id == get<std::string>(m, "id", "")) permission_.reset();
    } else if (t == "result") {
        Entry& e = push(Entry::Kind::Result);
        e.ok = get<bool>(m, "ok", false);
        e.text = get<std::string>(m, "subtype", "");
        e.cost = get<double>(m, "cost", 0.0);
        e.inputTokens = get<long long>(m, "inputTokens", 0);
        e.cachedTokens = get<long long>(m, "cachedTokens", 0);
        e.outputTokens = get<long long>(m, "outputTokens", 0);
        e.turns = get<int>(m, "turns", 0);
        e.durationMs = get<double>(m, "durationMs", 0.0);
        if (stopRequested_) e.text = "stopped";
        for (const auto& err : m.value("errors", nlohmann::json::array()))
            if (err.is_string() && !stopRequested_) push(Entry::Kind::Error, err.get<std::string>());
        totalCost += e.cost;
        totalInput += e.inputTokens;
        totalOutput += e.outputTokens;
        if (auto id = get<std::string>(m, "sessionId", ""); !id.empty()) out.sessionId = id;
    } else if (t == "error") {
        if (!stopRequested_) push(Entry::Kind::Error, get<std::string>(m, "message", "Unknown error"));
    } else if (t == "idle") {
        state_ = State::Idle;
        permission_.reset();
        activity_.clear();
        out.finished = true;
        out.stopped = stopRequested_;
        if (stopRequested_) push(Entry::Kind::Notice, "Stopped");
        stopRequested_ = false;
    } else if (t == "exit") {
        const bool wasBusy = busy();
        ready_ = false;
        queued_.reset();
        state_ = State::Idle;
        permission_.reset();
        activity_.clear();
        if (wasBusy) {
            std::string message = "The agent stopped unexpectedly.";
            const auto log = process_.recentLog();
            if (!log.empty()) message += "\n" + log.back();
            push(Entry::Kind::Error, message);
            out.finished = true;
        }
    }
}

} // namespace graphite::agent
