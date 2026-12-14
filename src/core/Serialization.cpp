#include "core/Serialization.h"

#include <algorithm>
#include <cmath>
#include <fstream>
#include <sstream>
#include <unordered_set>

namespace graphite::serialization {

using nlohmann::json;

namespace {

std::string colorToHex(Color c) {
    char buf[8];
    std::snprintf(buf, sizeof buf, "#%06X", c.toRgbHex());
    return buf;
}

std::optional<Color> colorFromHex(const std::string& s) {
    if (s.size() != 7 || s[0] != '#') return std::nullopt;
    try {
        return Color::hex(static_cast<std::uint32_t>(std::stoul(s.substr(1), nullptr, 16)));
    } catch (...) {
        return std::nullopt;
    }
}

template <typename T>
T valueOr(const json& j, const char* key, T fallback) {
    if (!j.is_object()) return fallback;
    const auto it = j.find(key);
    if (it == j.end() || it->is_null()) return fallback;
    try {
        return it->get<T>();
    } catch (...) {
        return fallback;
    }
}

} // namespace

json cardToJson(const Card& c) {
    json j = {
        {"id", c.id},
        {"title", c.title},
        {"body", c.body},
        {"category", std::string(categoryInfo(c.category).key)},
        {"col", c.cell.col},
        {"row", c.cell.row},
    };
    if (c.categoryLocked) j["categoryLocked"] = true;
    if (c.customColor) j["color"] = colorToHex(*c.customColor);
    if (c.status != CardStatus::Todo) j["status"] = std::string(statusKey(c.status));
    if (!c.statusNote.empty()) j["statusNote"] = c.statusNote;
    return j;
}

Card cardFromJson(const json& j) {
    Card c;
    c.id = valueOr<CardId>(j, "id", kNoCard);
    c.title = valueOr<std::string>(j, "title", "");
    c.body = valueOr<std::string>(j, "body", "");
    c.category = categoryFromKey(valueOr<std::string>(j, "category", "general")).value_or(Category::General);
    c.categoryLocked = valueOr<bool>(j, "categoryLocked", false);
    c.customColor = colorFromHex(valueOr<std::string>(j, "color", ""));
    if (j.contains("col") || j.contains("row")) {
        c.cell = {valueOr<int>(j, "col", 0), valueOr<int>(j, "row", 0)};
    } else {
        // Version 1 stored free positions; snap them to the nearest cell of
        // the old spacing (card plus gaps).
        constexpr float kLegacyPitchX = 368.0f, kLegacyPitchY = 176.0f;
        c.cell = {int(std::lround(valueOr<float>(j, "x", 0.0f) / kLegacyPitchX)),
                  int(std::lround(valueOr<float>(j, "y", 0.0f) / kLegacyPitchY))};
    }
    c.status = statusFromKey(valueOr<std::string>(j, "status", "todo")).value_or(CardStatus::Todo);
    c.statusNote = valueOr<std::string>(j, "statusNote", "");
    return c;
}

json graphToJson(const Graph& g, const std::vector<CardId>* subset) {
    std::unordered_set<CardId> keep;
    if (subset) keep.insert(subset->begin(), subset->end());

    json cards = json::array();
    for (const auto& c : g.cards())
        if (!subset || keep.contains(c.id)) cards.push_back(cardToJson(c));

    json edges = json::array();
    for (const auto& e : g.edges()) {
        if (subset && (!keep.contains(e.from) || !keep.contains(e.to))) continue;
        json je = {{"from", e.from}, {"to", e.to}};
        if (!e.label.empty()) je["label"] = e.label;
        edges.push_back(std::move(je));
    }
    return {{"cards", std::move(cards)}, {"edges", std::move(edges)}};
}

Graph graphFromJson(const json& j) {
    Graph g;
    bool legacy = false;
    if (const auto it = j.find("cards"); it != j.end() && it->is_array()) {
        for (const auto& jc : *it) {
            legacy |= jc.is_object() && !jc.contains("col") && !jc.contains("row");
            g.insertCard(cardFromJson(jc));
        }
    }
    if (legacy) {
        // Converted boards start at the top-left cell.
        if (const auto e = g.extent())
            for (auto& c : g.cards()) c.cell = c.cell - e->min;
    }
    g.normalize();
    if (const auto it = j.find("edges"); it != j.end() && it->is_array())
        for (const auto& je : *it)
            g.connect(valueOr<CardId>(je, "from", kNoCard), valueOr<CardId>(je, "to", kNoCard),
                      valueOr<std::string>(je, "label", ""));
    return g;
}

std::string write(const DocumentFile& doc) {
    json j = {
        {"format", "graphite"},
        {"version", kFormatVersion},
        {"title", doc.title},
        {"graph", graphToJson(doc.graph)},
        {"view", {{"x", doc.view.x}, {"y", doc.view.y}, {"zoom", doc.view.zoom}}},
        {"agent",
         {{"model", doc.agent.model},
          {"effort", doc.agent.effort},
          {"permission", doc.agent.permission},
          {"sessionId", doc.agent.sessionId},
          {"workdir", doc.agent.workdir}}},
    };
    if (!doc.folder.empty()) j["folder"] = doc.folder;
    return j.dump(2);
}

std::optional<DocumentFile> read(const std::string& text, std::string* error) {
    json j = json::parse(text, nullptr, false);
    if (j.is_discarded() || !j.is_object()) {
        if (error) *error = "The file is not valid JSON.";
        return std::nullopt;
    }
    if (valueOr<std::string>(j, "format", "") != "graphite") {
        if (error) *error = "The file is not a Graphite graph.";
        return std::nullopt;
    }
    if (valueOr<int>(j, "version", 0) > kFormatVersion) {
        if (error) *error = "The graph was saved by a newer version of Graphite.";
        return std::nullopt;
    }
    DocumentFile doc;
    doc.title = valueOr<std::string>(j, "title", "");
    doc.folder = valueOr<std::string>(j, "folder", "");
    if (const auto it = j.find("graph"); it != j.end()) doc.graph = graphFromJson(*it);
    if (const auto it = j.find("view"); it != j.end()) {
        if (valueOr<int>(j, "version", 0) >= 2) {
            doc.view.x = std::max(0.0f, valueOr<float>(*it, "x", 0.0f));
            doc.view.y = std::max(0.0f, valueOr<float>(*it, "y", 0.0f));
        }
        doc.view.zoom = std::clamp(valueOr<float>(*it, "zoom", 1.0f), 0.1f, 4.0f);
    }
    if (const auto it = j.find("agent"); it != j.end()) {
        doc.agent.model = valueOr<std::string>(*it, "model", doc.agent.model);
        doc.agent.effort = valueOr<std::string>(*it, "effort", "");
        doc.agent.permission = valueOr<std::string>(*it, "permission", doc.agent.permission);
        doc.agent.sessionId = valueOr<std::string>(*it, "sessionId", "");
        doc.agent.workdir = valueOr<std::string>(*it, "workdir", "");
    }
    return doc;
}

bool writeFile(const std::filesystem::path& path, const DocumentFile& doc, std::string* error) {
    // Write to a sibling temp file and rename, so a crash never leaves a
    // half-written graph behind.
    std::error_code ec;
    std::filesystem::create_directories(path.parent_path(), ec);
    const auto tmp = path.string() + ".tmp";
    {
        std::ofstream out(tmp, std::ios::binary | std::ios::trunc);
        if (!out) {
            if (error) *error = "Could not write to " + path.string();
            return false;
        }
        out << write(doc);
        if (!out.good()) {
            if (error) *error = "Could not write to " + path.string();
            return false;
        }
    }
    std::filesystem::rename(tmp, path, ec);
    if (ec) {
        if (error) *error = ec.message();
        return false;
    }
    return true;
}

std::optional<DocumentFile> readFile(const std::filesystem::path& path, std::string* error) {
    std::ifstream in(path, std::ios::binary);
    if (!in) {
        if (error) *error = "Could not open " + path.string();
        return std::nullopt;
    }
    std::stringstream ss;
    ss << in.rdbuf();
    return read(ss.str(), error);
}

std::string clipboardText(const Graph& g, const std::vector<CardId>& ids) {
    json j = graphToJson(g, &ids);
    j["format"] = kClipboardMarker;
    return j.dump();
}

std::optional<Graph> parseClipboard(const std::string& text) {
    if (text.find(kClipboardMarker) == std::string::npos) return std::nullopt;
    json j = json::parse(text, nullptr, false);
    if (j.is_discarded() || valueOr<std::string>(j, "format", "") != kClipboardMarker) return std::nullopt;
    return graphFromJson(j);
}

} // namespace graphite::serialization
