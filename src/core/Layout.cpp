#include "core/Layout.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <limits>
#include <map>
#include <set>
#include <unordered_map>
#include <unordered_set>

namespace graphite::layout {

namespace {

// Union-find over card ids, used to split the selection into components.
struct Components {
    std::unordered_map<CardId, CardId> parent;
    CardId find(CardId x) {
        while (parent[x] != x) x = parent[x] = parent[parent[x]];
        return x;
    }
    void unite(CardId a, CardId b) { parent[find(a)] = find(b); }
};

struct Placement {
    std::unordered_map<CardId, Cell> cell; // relative to the component's top-left
    int cols = 0;
    int rows = 0;
};

Placement arrangeComponent(const Graph& graph, const std::vector<CardId>& ids) {
    const std::unordered_set<CardId> subset(ids.begin(), ids.end());
    const std::vector<CardId> order = graph.buildOrder(subset);
    std::unordered_map<CardId, std::size_t> orderIndex;
    for (std::size_t i = 0; i < order.size(); ++i) orderIndex[order[i]] = i;

    // Edges that point backwards in the build order close a cycle; they are
    // ignored for ranking so depth stays bounded.
    auto forwardPreds = [&](CardId id) {
        std::vector<CardId> v;
        for (CardId p : graph.predecessors(id))
            if (subset.contains(p) && orderIndex[p] < orderIndex[id]) v.push_back(p);
        return v;
    };
    auto forwardSuccs = [&](CardId id) {
        std::vector<CardId> v;
        for (CardId s : graph.successors(id))
            if (subset.contains(s) && orderIndex[s] > orderIndex[id]) v.push_back(s);
        return v;
    };

    // Longest-path ranking.
    std::unordered_map<CardId, int> rank;
    for (CardId id : order) rank[id] = 0;
    for (CardId id : order)
        for (CardId pred : forwardPreds(id)) rank[id] = std::max(rank[id], rank[pred] + 1);
    // Pull sources rightwards next to their first consumer so a lone input
    // does not sit several columns away from where it is used.
    for (auto it = order.rbegin(); it != order.rend(); ++it) {
        const CardId id = *it;
        if (!forwardPreds(id).empty()) continue;
        int minSucc = -1;
        for (CardId succ : forwardSuccs(id)) minSucc = minSucc < 0 ? rank[succ] : std::min(minSucc, rank[succ]);
        if (minSucc > 0) rank[id] = std::max(rank[id], minSucc - 1);
    }

    int maxRank = 0;
    for (const auto& [id, r] : rank) maxRank = std::max(maxRank, r);
    std::vector<std::vector<CardId>> layers(static_cast<std::size_t>(maxRank) + 1);
    for (CardId id : order) layers[static_cast<std::size_t>(rank[id])].push_back(id);

    // Initial in-layer order: the current rows, so re-arranging respects how
    // the person had roughly ordered things.
    for (auto& layer : layers) {
        std::stable_sort(layer.begin(), layer.end(), [&](CardId a, CardId b) {
            const Cell ca = graph.card(a)->cell, cb = graph.card(b)->cell;
            return ca.row != cb.row ? ca.row < cb.row : ca.col < cb.col;
        });
    }

    // Barycenter sweeps to reduce crossings.
    std::unordered_map<CardId, float> slot;
    for (auto& layer : layers)
        for (std::size_t i = 0; i < layer.size(); ++i) slot[layer[i]] = float(i) - float(layer.size() - 1) * 0.5f;
    auto sweep = [&](bool down) {
        const int n = static_cast<int>(layers.size());
        for (int step = 1; step < n; ++step) {
            const int li = down ? step : n - 1 - step;
            auto& layer = layers[static_cast<std::size_t>(li)];
            std::unordered_map<CardId, float> bary;
            for (CardId id : layer) {
                const auto neighbors = down ? graph.predecessors(id) : graph.successors(id);
                float sum = 0.0f;
                int count = 0;
                for (CardId nb : neighbors) {
                    if (!rank.contains(nb) || rank[nb] != (down ? li - 1 : li + 1)) continue;
                    sum += slot[nb];
                    ++count;
                }
                bary[id] = count ? sum / float(count) : slot[id];
            }
            std::stable_sort(layer.begin(), layer.end(), [&](CardId a, CardId b) { return bary[a] < bary[b]; });
            for (std::size_t i = 0; i < layer.size(); ++i) slot[layer[i]] = float(i) - float(layer.size() - 1) * 0.5f;
        }
    };
    for (int pass = 0; pass < 6; ++pass) sweep(pass % 2 == 0);

    // Rows: each card aims for the rows of its prerequisites, keeping the
    // in-layer order, so a chain stays on one row.
    std::unordered_map<CardId, int> row;
    for (const auto& layer : layers) {
        int prev = -1;
        for (CardId id : layer) {
            float sum = 0.0f;
            int count = 0;
            for (CardId p : forwardPreds(id)) {
                if (!row.contains(p)) continue;
                sum += float(row[p]);
                ++count;
            }
            const int desired = count ? int(std::lround(sum / float(count))) : prev + 1;
            row[id] = std::max(prev + 1, desired);
            prev = row[id];
        }
    }
    // Sources move to the middle of what they feed, where there is room.
    for (auto li = layers.size(); li-- > 0;) {
        auto& layer = layers[li];
        for (std::size_t i = 0; i < layer.size(); ++i) {
            const CardId id = layer[i];
            if (!forwardPreds(id).empty()) continue;
            const auto succs = forwardSuccs(id);
            if (succs.empty()) continue;
            float sum = 0.0f;
            for (CardId s : succs) sum += float(row[s]);
            const int desired = int(std::floor(sum / float(succs.size())));
            const int lo = i == 0 ? 0 : row[layer[i - 1]] + 1;
            const int hi = i + 1 < layer.size() ? row[layer[i + 1]] - 1 : std::numeric_limits<int>::max();
            if (lo <= hi) row[id] = std::clamp(desired, lo, hi);
        }
    }

    int minRow = std::numeric_limits<int>::max();
    for (const auto& [id, r] : row) minRow = std::min(minRow, r);
    Placement p;
    for (std::size_t li = 0; li < layers.size(); ++li) {
        for (CardId id : layers[li]) {
            const Cell c{static_cast<int>(li), row[id] - minRow};
            p.cell[id] = c;
            p.rows = std::max(p.rows, c.row + 1);
        }
    }
    p.cols = static_cast<int>(layers.size());
    return p;
}

} // namespace

void arrange(Graph& graph, const std::vector<CardId>& requested) {
    std::vector<CardId> ids = requested;
    if (ids.empty())
        for (const auto& c : graph.cards()) ids.push_back(c.id);
    std::erase_if(ids, [&](CardId id) { return graph.card(id) == nullptr; });
    if (ids.empty()) return;

    const Cell origin = graph.extent(ids)->min;

    Components uf;
    for (CardId id : ids) uf.parent[id] = id;
    for (const auto& e : graph.edges())
        if (uf.parent.contains(e.from) && uf.parent.contains(e.to)) uf.unite(e.from, e.to);

    std::map<CardId, std::vector<CardId>> groups;
    for (CardId id : ids) groups[uf.find(id)].push_back(id);
    std::vector<std::vector<CardId>> comps;
    for (auto& [root, members] : groups) comps.push_back(std::move(members));
    // Largest groups first; loose single cards last.
    std::stable_sort(comps.begin(), comps.end(), [](const auto& a, const auto& b) {
        if (a.size() == 1 && b.size() != 1) return false;
        if (b.size() == 1 && a.size() != 1) return true;
        return a.size() > b.size();
    });

    std::unordered_map<CardId, Cell> placed;
    std::vector<CardId> singles;
    int top = 0;
    int widest = 0;
    for (const auto& comp : comps) {
        if (comp.size() == 1) {
            singles.push_back(comp.front());
            continue;
        }
        const Placement p = arrangeComponent(graph, comp);
        for (const auto& [id, rel] : p.cell) placed[id] = origin + Cell{rel.col, top + rel.row};
        top += p.rows + 1;
        widest = std::max(widest, p.cols);
    }
    if (!singles.empty()) {
        // Loose cards keep their reading order and fill a compact block.
        std::stable_sort(singles.begin(), singles.end(), [&](CardId a, CardId b) {
            return graph.card(a)->cell.before(graph.card(b)->cell);
        });
        const int perRow = widest > 0 ? widest
                                      : std::max(1, int(std::ceil(std::sqrt(double(singles.size())))));
        for (std::size_t i = 0; i < singles.size(); ++i) {
            const int col = static_cast<int>(i % static_cast<std::size_t>(perRow));
            const int r = static_cast<int>(i / static_cast<std::size_t>(perRow));
            placed[singles[i]] = origin + Cell{col, top + r};
        }
    }

    std::unordered_set<std::uint64_t> claimed;
    for (const auto& [id, cell] : placed) {
        graph.card(id)->cell = cell;
        claimed.insert(cell.key());
    }
    // Cards that were not arranged step out of the way.
    for (auto& c : graph.cards()) {
        if (placed.contains(c.id) || !claimed.contains(c.cell.key())) continue;
        std::unordered_set<std::uint64_t> others = claimed;
        for (const auto& o : graph.cards())
            if (o.id != c.id) others.insert(o.cell.key());
        c.cell = nearestFreeCell(c.cell, others);
        claimed.insert(c.cell.key());
    }
}

bool compact(Graph& graph) {
    if (graph.empty()) return false;
    std::set<int> cols, rows;
    for (const auto& c : graph.cards()) {
        cols.insert(c.cell.col);
        rows.insert(c.cell.row);
    }
    std::unordered_map<int, int> colMap, rowMap;
    int i = 0;
    for (int c : cols) colMap[c] = i++;
    i = 0;
    for (int r : rows) rowMap[r] = i++;
    bool moved = false;
    for (auto& c : graph.cards()) {
        const Cell next{colMap[c.cell.col], rowMap[c.cell.row]};
        moved |= next != c.cell;
        c.cell = next;
    }
    return moved;
}

void insertColumn(Graph& graph, int col) {
    for (auto& c : graph.cards())
        if (c.cell.col >= col) ++c.cell.col;
}

void insertRow(Graph& graph, int row) {
    for (auto& c : graph.cards())
        if (c.cell.row >= row) ++c.cell.row;
}

bool move(Graph& graph, const std::vector<CardId>& requested, Cell delta) {
    std::vector<CardId> ids;
    for (CardId id : requested)
        if (graph.card(id) && std::find(ids.begin(), ids.end(), id) == ids.end()) ids.push_back(id);
    if (ids.empty()) return false;
    // Clamp so nothing leaves the board.
    const CellRange e = *graph.extent(ids);
    delta.col = std::max(delta.col, -e.min.col);
    delta.row = std::max(delta.row, -e.min.row);
    if (delta.col == 0 && delta.row == 0) return false;

    const std::unordered_set<CardId> moving(ids.begin(), ids.end());
    std::unordered_set<std::uint64_t> targets;
    std::vector<Cell> origins;
    for (CardId id : ids) {
        const Cell from = graph.card(id)->cell;
        origins.push_back(from);
        targets.insert((from + delta).key());
    }
    // Cells the move frees up, for the cards it displaces.
    std::vector<Cell> vacated;
    for (Cell c : origins)
        if (!targets.contains(c.key())) vacated.push_back(c);

    std::vector<Card*> displaced;
    for (auto& c : graph.cards())
        if (!moving.contains(c.id) && targets.contains(c.cell.key())) displaced.push_back(&c);

    for (CardId id : ids) graph.card(id)->cell = graph.card(id)->cell + delta;

    std::unordered_set<std::uint64_t> taken;
    for (const auto& c : graph.cards())
        if (std::find(displaced.begin(), displaced.end(), &c) == displaced.end()) taken.insert(c.cell.key());
    for (Card* d : displaced) {
        auto best = vacated.end();
        int bestDist = std::numeric_limits<int>::max();
        for (auto it = vacated.begin(); it != vacated.end(); ++it) {
            const int dist = std::abs(it->col - d->cell.col) + std::abs(it->row - d->cell.row);
            if (dist < bestDist) {
                bestDist = dist;
                best = it;
            }
        }
        if (best != vacated.end()) {
            d->cell = *best;
            vacated.erase(best);
        } else {
            d->cell = nearestFreeCell(d->cell, taken);
        }
        taken.insert(d->cell.key());
    }
    return true;
}

} // namespace graphite::layout
