#include "core/History.h"

namespace graphite {

namespace {
const std::string kEmpty;
}

void History::record(const Graph& before, std::string label, std::string coalesceKey, double now,
                     double coalesceWindow) {
    const bool coalesce = !coalesceKey.empty() && coalesceKey == lastKey_ && !undo_.empty() &&
                          (now - lastTime_) <= coalesceWindow;
    lastKey_ = std::move(coalesceKey);
    lastTime_ = now;
    redo_.clear();
    if (coalesce) return;

    undo_.push_back({before, std::move(label)});
    while (undo_.size() > limit_) undo_.pop_front();
}

const std::string& History::undoLabel() const { return undo_.empty() ? kEmpty : undo_.back().label; }
const std::string& History::redoLabel() const { return redo_.empty() ? kEmpty : redo_.back().label; }

std::optional<Graph> History::undo(const Graph& current) {
    if (undo_.empty()) return std::nullopt;
    Step step = std::move(undo_.back());
    undo_.pop_back();
    redo_.push_back({current, step.label});
    lastKey_.clear();
    return std::move(step.graph);
}

std::optional<Graph> History::redo(const Graph& current) {
    if (redo_.empty()) return std::nullopt;
    Step step = std::move(redo_.back());
    redo_.pop_back();
    undo_.push_back({current, step.label});
    lastKey_.clear();
    return std::move(step.graph);
}

void History::clear() {
    undo_.clear();
    redo_.clear();
    lastKey_.clear();
}

} // namespace graphite
