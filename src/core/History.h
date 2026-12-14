#pragma once

#include <deque>
#include <optional>
#include <string>

#include "core/Graph.h"

namespace graphite {

// Snapshot-based undo/redo. Graphs are small (hundreds of cards at most), so
// storing whole snapshots is simpler and far more robust than inverse
// operations, and makes every mutation undoable by construction.
class History {
public:
    explicit History(std::size_t limit = 256) : limit_(limit) {}

    // Call *before* mutating, with the graph as it is now. Consecutive calls
    // that share a non-empty `coalesceKey` within `coalesceWindow` seconds
    // merge into one step (typing in a field, nudging with arrow keys).
    void record(const Graph& before, std::string label, std::string coalesceKey = {}, double now = 0.0,
                double coalesceWindow = 1.25);

    bool canUndo() const { return !undo_.empty(); }
    bool canRedo() const { return !redo_.empty(); }
    const std::string& undoLabel() const;
    const std::string& redoLabel() const;

    // Each returns the graph to restore, taking `current` onto the other stack.
    std::optional<Graph> undo(const Graph& current);
    std::optional<Graph> redo(const Graph& current);

    // Ends coalescing so the next record() starts a fresh step.
    void breakCoalescing() { lastKey_.clear(); }
    void clear();

private:
    struct Step {
        Graph graph;
        std::string label;
    };
    std::deque<Step> undo_;
    std::deque<Step> redo_;
    std::size_t limit_;
    std::string lastKey_;
    double lastTime_ = 0.0;
};

} // namespace graphite
