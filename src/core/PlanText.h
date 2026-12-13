#pragma once

#include <optional>
#include <string>
#include <vector>

#include <json.hpp>

#include "core/Graph.h"

namespace graphite {

// A graph proposed by the agent, before it becomes part of a document.
struct Proposal {
    struct Card {
        std::string key;
        std::string title;
        std::string body;
        std::optional<Category> category;
    };
    struct Link {
        std::string from;
        std::string to;
        std::string label;
    };
    std::string summary;
    std::vector<Card> cards;
    std::vector<Link> links;
};

namespace plan {

// Renders a graph as compact text for an agent prompt. Cards are listed in
// dependency order, one header line each with the body indented beneath, and
// links on a single line: dense for the model, cheap in tokens, and readable
// by a person reviewing the transcript. `scope`, when given, limits the
// cards described (links to cards outside the scope are summarized).
std::string describe(const Graph& graph, const std::string& title, const std::vector<CardId>* scope = nullptr);

// Validates the agent's propose_graph payload.
std::optional<Proposal> parseProposal(const nlohmann::json& j, std::string* error = nullptr);

// Materializes a proposal: classifies cards that came without a category and
// arranges the result on the board with its top-left card at `origin`.
Graph toGraph(const Proposal& proposal, Cell origin = {});

} // namespace plan
} // namespace graphite
