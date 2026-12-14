#pragma once

#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#include "core/Category.h"
#include "core/Types.h"

namespace graphite {

// Progress of a card as a build step.
enum class CardStatus : std::uint8_t {
    Todo = 0,
    Active,   // the agent is working on it right now
    Done,
    Blocked,  // the agent could not finish it; see statusNote
};

std::string_view statusKey(CardStatus s);
std::string_view statusLabel(CardStatus s);
std::optional<CardStatus> statusFromKey(std::string_view key);

struct Card {
    CardId id = kNoCard;
    std::string title;
    std::string body;
    Category category = Category::General;
    bool categoryLocked = false;      // true once a person (or the agent) picked it explicitly
    std::optional<Color> customColor; // overrides the category color when set
    Cell cell;                        // the board cell the card occupies
    CardStatus status = CardStatus::Todo;
    std::string statusNote;           // short agent note: what it did, or why it is blocked

    Color color() const { return customColor.value_or(categoryInfo(category).color); }
};

// A directed link: `from` calls / feeds / precedes `to`.
struct Edge {
    EdgeId id = kNoEdge;
    CardId from = kNoCard;
    CardId to = kNoCard;
    std::string label;
};

// The free cell closest to `preferred` that is not in `taken` (a set of
// Cell::key values), never at a negative column or row. Ties go to cells
// below, then to the right, so new cards stack downwards.
Cell nearestFreeCell(Cell preferred, const std::unordered_set<std::uint64_t>& taken);

class Graph {
public:
    // ---- cards ---------------------------------------------------------
    // Adds a card at `cell`. The caller picks a free cell (see freeCellNear);
    // normalize() repairs graphs where two cards share one.
    Card& addCard(Cell cell, std::string title = {}, std::string body = {});
    // Inserts a card that already carries an id (used when pasting/loading).
    Card& insertCard(Card card);
    bool removeCard(CardId id);
    Card* card(CardId id);
    const Card* card(CardId id) const;
    const std::vector<Card>& cards() const { return cards_; }
    std::vector<Card>& cards() { return cards_; }
    bool empty() const { return cards_.empty(); }
    std::size_t cardCount() const { return cards_.size(); }

    // ---- edges ---------------------------------------------------------
    // Returns nullptr for self-links and duplicates.
    Edge* connect(CardId from, CardId to, std::string label = {});
    bool disconnect(CardId from, CardId to);
    bool removeEdge(EdgeId id);
    Edge* edge(EdgeId id);
    const Edge* edge(EdgeId id) const;
    bool hasEdge(CardId from, CardId to) const;
    const std::vector<Edge>& edges() const { return edges_; }
    std::vector<Edge> edgesOf(CardId id) const;
    std::vector<CardId> successors(CardId id) const;
    std::vector<CardId> predecessors(CardId id) const;

    // ---- board ---------------------------------------------------------
    CardId cardAt(Cell cell) const;
    bool occupied(Cell cell) const { return cardAt(cell) != kNoCard; }
    // The block of cells spanned by every card, or by `ids`.
    std::optional<CellRange> extent() const;
    std::optional<CellRange> extent(const std::vector<CardId>& ids) const;

    // The free cell closest to `preferred` (never at a negative column or row).
    // Ties go to cells below, then to the right, so new cards stack downwards.
    Cell freeCellNear(Cell preferred, const std::unordered_set<std::uint64_t>& alsoTaken = {}) const;
    // The first free cell at or below `start` in the same column.
    Cell freeCellBelow(Cell start) const;
    // An offset that places every cell of `shape` on a free cell, as close to
    // `preferred` as possible. Cards in `ignore` do not count as obstacles.
    Cell freeOffsetFor(const std::vector<Cell>& shape, Cell preferred,
                       const std::unordered_set<CardId>& ignore = {}) const;

    // Repairs the board: moves the graph so no card sits at a negative cell,
    // then moves any card that shares a cell with an earlier one to the
    // nearest free cell. Returns true when anything moved.
    bool normalize();

    // Cards in dependency order (sources first). Cycles are broken by
    // falling back to reading order, so every card appears exactly once.
    std::vector<CardId> buildOrder() const;
    std::vector<CardId> buildOrder(const std::unordered_set<CardId>& subset) const;

    CardId peekNextCardId() const { return nextCardId_; }
    void reserveIds(CardId nextCard, EdgeId nextEdge);
    EdgeId peekNextEdgeId() const { return nextEdgeId_; }

    void clear();

private:
    std::vector<Card> cards_;
    std::vector<Edge> edges_;
    CardId nextCardId_ = 1;
    EdgeId nextEdgeId_ = 1;
};

} // namespace graphite
