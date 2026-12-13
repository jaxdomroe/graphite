#include "core/Graph.h"

#include <algorithm>
#include <cstdlib>
#include <queue>

namespace graphite {

std::string_view statusKey(CardStatus s) {
    switch (s) {
        case CardStatus::Todo: return "todo";
        case CardStatus::Active: return "active";
        case CardStatus::Done: return "done";
        case CardStatus::Blocked: return "blocked";
    }
    return "todo";
}

std::string_view statusLabel(CardStatus s) {
    switch (s) {
        case CardStatus::Todo: return "To Do";
        case CardStatus::Active: return "In Progress";
        case CardStatus::Done: return "Done";
        case CardStatus::Blocked: return "Blocked";
    }
    return "To Do";
}

std::optional<CardStatus> statusFromKey(std::string_view key) {
    if (key == "todo" || key == "pending") return CardStatus::Todo;
    if (key == "active" || key == "in_progress" || key == "working") return CardStatus::Active;
    if (key == "done" || key == "complete" || key == "completed") return CardStatus::Done;
    if (key == "blocked" || key == "failed" || key == "error") return CardStatus::Blocked;
    return std::nullopt;
}

// ---------------------------------------------------------------------------
// Cards
// ---------------------------------------------------------------------------

Card& Graph::addCard(Cell cell, std::string title, std::string body) {
    Card c;
    c.id = nextCardId_++;
    c.cell = cell;
    c.title = std::move(title);
    c.body = std::move(body);
    cards_.push_back(std::move(c));
    return cards_.back();
}

Card& Graph::insertCard(Card card) {
    if (card.id == kNoCard || this->card(card.id) != nullptr) card.id = nextCardId_;
    nextCardId_ = std::max(nextCardId_, card.id + 1);
    cards_.push_back(std::move(card));
    return cards_.back();
}

bool Graph::removeCard(CardId id) {
    const auto it = std::find_if(cards_.begin(), cards_.end(), [id](const Card& c) { return c.id == id; });
    if (it == cards_.end()) return false;
    cards_.erase(it);
    std::erase_if(edges_, [id](const Edge& e) { return e.from == id || e.to == id; });
    return true;
}

Card* Graph::card(CardId id) {
    for (auto& c : cards_)
        if (c.id == id) return &c;
    return nullptr;
}

const Card* Graph::card(CardId id) const {
    for (const auto& c : cards_)
        if (c.id == id) return &c;
    return nullptr;
}

// ---------------------------------------------------------------------------
// Edges
// ---------------------------------------------------------------------------

Edge* Graph::connect(CardId from, CardId to, std::string label) {
    if (from == to || !card(from) || !card(to) || hasEdge(from, to)) return nullptr;
    Edge e;
    e.id = nextEdgeId_++;
    e.from = from;
    e.to = to;
    e.label = std::move(label);
    edges_.push_back(std::move(e));
    return &edges_.back();
}

bool Graph::disconnect(CardId from, CardId to) {
    const auto before = edges_.size();
    std::erase_if(edges_, [&](const Edge& e) { return e.from == from && e.to == to; });
    return edges_.size() != before;
}

bool Graph::removeEdge(EdgeId id) {
    const auto before = edges_.size();
    std::erase_if(edges_, [id](const Edge& e) { return e.id == id; });
    return edges_.size() != before;
}

Edge* Graph::edge(EdgeId id) {
    for (auto& e : edges_)
        if (e.id == id) return &e;
    return nullptr;
}

const Edge* Graph::edge(EdgeId id) const {
    for (const auto& e : edges_)
        if (e.id == id) return &e;
    return nullptr;
}

bool Graph::hasEdge(CardId from, CardId to) const {
    return std::any_of(edges_.begin(), edges_.end(), [&](const Edge& e) { return e.from == from && e.to == to; });
}

std::vector<Edge> Graph::edgesOf(CardId id) const {
    std::vector<Edge> out;
    for (const auto& e : edges_)
        if (e.from == id || e.to == id) out.push_back(e);
    return out;
}

std::vector<CardId> Graph::successors(CardId id) const {
    std::vector<CardId> out;
    for (const auto& e : edges_)
        if (e.from == id) out.push_back(e.to);
    return out;
}

std::vector<CardId> Graph::predecessors(CardId id) const {
    std::vector<CardId> out;
    for (const auto& e : edges_)
        if (e.to == id) out.push_back(e.from);
    return out;
}

// ---------------------------------------------------------------------------
// Board
// ---------------------------------------------------------------------------

namespace {

// Offsets within a generous radius, nearest first. Ties prefer cells below,
// then to the right, so new cards stack downwards and grow rightwards.
const std::vector<Cell>& searchOrder() {
    static const std::vector<Cell> order = [] {
        constexpr int kRadius = 48;
        std::vector<Cell> v;
        v.reserve((2 * kRadius + 1) * (2 * kRadius + 1));
        for (int dr = -kRadius; dr <= kRadius; ++dr)
            for (int dc = -kRadius; dc <= kRadius; ++dc) v.push_back({dc, dr});
        std::stable_sort(v.begin(), v.end(), [](Cell a, Cell b) {
            const int da = a.col * a.col + a.row * a.row, db = b.col * b.col + b.row * b.row;
            if (da != db) return da < db;
            if ((a.row < 0) != (b.row < 0)) return a.row >= 0;
            if ((a.col < 0) != (b.col < 0)) return a.col >= 0;
            if (std::abs(a.row) != std::abs(b.row)) return std::abs(a.row) > std::abs(b.row);
            return false;
        });
        return v;
    }();
    return order;
}

bool onBoard(Cell c) { return c.col >= 0 && c.row >= 0; }

} // namespace

CardId Graph::cardAt(Cell cell) const {
    for (const auto& c : cards_)
        if (c.cell == cell) return c.id;
    return kNoCard;
}

std::optional<CellRange> Graph::extent() const {
    if (cards_.empty()) return std::nullopt;
    CellRange r{cards_.front().cell, cards_.front().cell};
    for (const auto& c : cards_) r.include(c.cell);
    return r;
}

std::optional<CellRange> Graph::extent(const std::vector<CardId>& ids) const {
    std::optional<CellRange> r;
    for (CardId id : ids) {
        if (const Card* c = card(id)) {
            if (r) r->include(c->cell);
            else r = CellRange{c->cell, c->cell};
        }
    }
    return r;
}

Cell nearestFreeCell(Cell preferred, const std::unordered_set<std::uint64_t>& taken) {
    preferred = {std::max(0, preferred.col), std::max(0, preferred.row)};
    for (Cell offset : searchOrder()) {
        const Cell c = preferred + offset;
        if (onBoard(c) && !taken.contains(c.key())) return c;
    }
    // Only reachable on a board with thousands of cards around `preferred`.
    Cell c = preferred;
    while (taken.contains(c.key())) ++c.col;
    return c;
}

Cell Graph::freeCellNear(Cell preferred, const std::unordered_set<std::uint64_t>& alsoTaken) const {
    std::unordered_set<std::uint64_t> taken = alsoTaken;
    for (const auto& c : cards_) taken.insert(c.cell.key());
    return nearestFreeCell(preferred, taken);
}

Cell Graph::freeCellBelow(Cell start) const {
    Cell c{std::max(0, start.col), std::max(0, start.row)};
    while (occupied(c)) ++c.row;
    return c;
}

Cell Graph::freeOffsetFor(const std::vector<Cell>& shape, Cell preferred,
                          const std::unordered_set<CardId>& ignore) const {
    std::unordered_set<std::uint64_t> taken;
    for (const auto& c : cards_)
        if (!ignore.contains(c.id)) taken.insert(c.cell.key());
    preferred = {std::max(0, preferred.col), std::max(0, preferred.row)};
    for (Cell offset : searchOrder()) {
        const Cell origin = preferred + offset;
        const bool fits = std::all_of(shape.begin(), shape.end(), [&](Cell s) {
            const Cell c = origin + s;
            return onBoard(c) && !taken.contains(c.key());
        });
        if (fits) return origin;
    }
    const auto e = extent();
    return {e ? e->max.col + 2 : 0, 0};
}

bool Graph::normalize() {
    if (cards_.empty()) return false;
    bool moved = false;
    const CellRange e = *extent();
    const Cell shift{std::max(0, -e.min.col), std::max(0, -e.min.row)};
    if (shift.col != 0 || shift.row != 0) {
        for (auto& c : cards_) c.cell = c.cell + shift;
        moved = true;
    }
    // Every cell a card claims, so a displaced card never lands on a later one.
    std::unordered_set<std::uint64_t> claimed;
    for (const auto& c : cards_) claimed.insert(c.cell.key());
    std::unordered_set<std::uint64_t> settled;
    for (auto& c : cards_) {
        if (!settled.contains(c.cell.key())) {
            settled.insert(c.cell.key());
            continue;
        }
        for (Cell offset : searchOrder()) {
            const Cell cell = c.cell + offset;
            if (onBoard(cell) && !claimed.contains(cell.key())) {
                c.cell = cell;
                break;
            }
        }
        claimed.insert(c.cell.key());
        settled.insert(c.cell.key());
        moved = true;
    }
    return moved;
}

std::vector<CardId> Graph::buildOrder() const {
    std::unordered_set<CardId> all;
    for (const auto& c : cards_) all.insert(c.id);
    return buildOrder(all);
}

std::vector<CardId> Graph::buildOrder(const std::unordered_set<CardId>& subset) const {
    // Kahn's algorithm with a reading-ordered ready set: among cards whose
    // dependencies are satisfied, read left-to-right, top-to-bottom.
    std::unordered_map<CardId, int> indegree;
    std::unordered_map<CardId, std::vector<CardId>> out;
    std::unordered_map<CardId, Cell> cellOf;
    for (const auto& c : cards_) {
        if (!subset.contains(c.id)) continue;
        indegree[c.id] = 0;
        cellOf[c.id] = c.cell;
    }
    for (const auto& e : edges_) {
        if (!indegree.contains(e.from) || !indegree.contains(e.to)) continue;
        out[e.from].push_back(e.to);
        ++indegree[e.to];
    }

    auto later = [&](CardId a, CardId b) {
        const Cell ca = cellOf[a], cb = cellOf[b];
        if (ca != cb) return cb.before(ca);
        return a > b;
    };
    std::priority_queue<CardId, std::vector<CardId>, decltype(later)> ready(later);
    for (const auto& [id, deg] : indegree)
        if (deg == 0) ready.push(id);

    std::vector<CardId> order;
    order.reserve(indegree.size());
    std::unordered_set<CardId> emitted;
    while (order.size() < indegree.size()) {
        if (ready.empty()) {
            // A cycle: release the earliest remaining card to keep going.
            CardId pick = kNoCard;
            for (const auto& [id, deg] : indegree) {
                if (emitted.contains(id)) continue;
                if (pick == kNoCard || later(pick, id)) pick = id;
            }
            indegree[pick] = 0;
            ready.push(pick);
        }
        const CardId id = ready.top();
        ready.pop();
        if (emitted.contains(id)) continue;
        emitted.insert(id);
        order.push_back(id);
        for (CardId next : out[id]) {
            if (emitted.contains(next)) continue;
            if (--indegree[next] == 0) ready.push(next);
        }
    }
    return order;
}

void Graph::reserveIds(CardId nextCard, EdgeId nextEdge) {
    nextCardId_ = std::max(nextCardId_, nextCard);
    nextEdgeId_ = std::max(nextEdgeId_, nextEdge);
}

void Graph::clear() {
    cards_.clear();
    edges_.clear();
}

} // namespace graphite
