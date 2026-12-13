#pragma once

#include <filesystem>
#include <optional>
#include <string>
#include <vector>

#include <json.hpp>

#include "core/Graph.h"

namespace graphite {

// Where the board was scrolled to, so a graph reopens as it was left.
struct ViewState {
    float x = 0.0f;    // visible top-left corner, in board points
    float y = 0.0f;
    float zoom = 1.0f;
};

// Agent preferences travel with the graph so reopening it resumes the same
// conversation with the same model.
struct AgentSettings {
    std::string model = "claude-opus-5-5";
    std::string effort;              // empty = the agent's own default
    std::string permission = "default";
    std::string sessionId;           // resumable agent conversation, if any
    std::string workdir;             // where the agent runs when there is no folder
};

// Everything stored in a .graphite file.
struct DocumentFile {
    std::string title;
    std::string folder;  // working folder the agent builds in; may be empty
    Graph graph;
    ViewState view;
    AgentSettings agent;
};

namespace serialization {

// Version 2 places cards on board cells; version 1 files (free positions)
// are converted on load.
inline constexpr int kFormatVersion = 2;
inline constexpr const char* kFileExtension = "graphite";
inline constexpr const char* kClipboardMarker = "graphite/cards";

nlohmann::json cardToJson(const Card& c);
Card cardFromJson(const nlohmann::json& j);

// When `subset` is given only those cards, and edges between them, are written.
nlohmann::json graphToJson(const Graph& g, const std::vector<CardId>* subset = nullptr);
Graph graphFromJson(const nlohmann::json& j);

std::string write(const DocumentFile& doc);
std::optional<DocumentFile> read(const std::string& text, std::string* error = nullptr);

bool writeFile(const std::filesystem::path& path, const DocumentFile& doc, std::string* error = nullptr);
std::optional<DocumentFile> readFile(const std::filesystem::path& path, std::string* error = nullptr);

// Clipboard payload for copy/paste of cards.
std::string clipboardText(const Graph& g, const std::vector<CardId>& ids);
std::optional<Graph> parseClipboard(const std::string& text);

} // namespace serialization
} // namespace graphite
