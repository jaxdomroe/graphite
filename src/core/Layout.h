#pragma once

#include <vector>

#include "core/Graph.h"

namespace graphite::layout {

// Arranges cards on the board by dependency depth: each column holds one
// layer of the build order, rows are ordered to reduce crossings, and a card
// shares a row with its first prerequisite where possible so chains read as
// straight lines. Unconnected groups are stacked beneath each other with an
// empty row between them, and loose cards are gathered into a block below.
// When `ids` is empty every card is arranged; otherwise only those cards
// move, keeping their top-left cell, and any other card in the way is moved
// to the nearest free cell.
void arrange(Graph& graph, const std::vector<CardId>& ids = {});

// Removes empty columns and rows and moves the board to the top-left cell.
// Returns true when anything moved.
bool compact(Graph& graph);

// Shifts every card at column `col` (or row `row`) and beyond by one.
void insertColumn(Graph& graph, int col);
void insertRow(Graph& graph, int row);

// Moves cards by whole cells. The move is clamped to the board. Cards in the
// way take the cells the moved cards left (so moving one card onto another
// swaps them); any that do not fit there go to the nearest free cell.
// Returns true when anything moved.
bool move(Graph& graph, const std::vector<CardId>& ids, Cell delta);

} // namespace graphite::layout
