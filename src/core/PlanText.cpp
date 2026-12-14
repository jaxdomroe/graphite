#include "core/PlanText.h"

#include <sstream>
#include <unordered_map>
#include <unordered_set>

#include "core/Classifier.h"
#include "core/Layout.h"
#include "core/TextUtil.h"

namespace graphite::plan {

using nlohmann::json;

std::string describe(const Graph& graph, const std::string& title, const std::vector<CardId>* scope) {
    std::unordered_set<CardId> inScope;
    if (scope) inScope.insert(scope->begin(), scope->end());
    else
        for (const auto& c : graph.cards()) inScope.insert(c.id);

    const std::vector<CardId> order = graph.buildOrder(inScope);

    std::ostringstream out;
    out << "Graph \"" << text::oneLine(title.empty() ? "Untitled" : title) << "\": " << order.size()
        << (order.size() == 1 ? " card" : " cards") << " in dependency order. Line format: #id [category] (status) Title\n";
    for (CardId id : order) {
        const Card* c = graph.card(id);
        out << '#' << c->id << " [" << categoryInfo(c->category).key << ']';
        if (c->status != CardStatus::Todo) out << " (" << statusKey(c->status) << ')';
        out << ' ' << text::oneLine(c->title.empty() ? "Untitled card" : c->title) << '\n';
        const auto body = text::trim(c->body);
        if (!body.empty()) {
            std::istringstream lines{std::string(body)};
            std::string line;
            while (std::getline(lines, line)) {
                const auto t = text::trim(line);
                if (!t.empty()) out << "  " << t << '\n';
            }
        }
    }

    std::ostringstream links;
    std::ostringstream external;
    int linkCount = 0;
    for (const auto& e : graph.edges()) {
        const bool fromIn = inScope.contains(e.from), toIn = inScope.contains(e.to);
        if (fromIn && toIn) {
            links << (linkCount++ ? ", " : "") << e.from << '>' << e.to;
            if (!e.label.empty()) links << " \"" << text::oneLine(e.label) << '"';
        } else if (fromIn != toIn) {
            const Card* other = graph.card(fromIn ? e.to : e.from);
            if (other)
                external << "  " << e.from << '>' << e.to << " (#" << other->id << " "
                         << text::oneLine(other->title) << ", outside this scope, " << statusKey(other->status)
                         << ")\n";
        }
    }
    if (linkCount) out << "Links (from>to): " << links.str() << '\n';
    if (!external.str().empty()) out << "Links to other cards:\n" << external.str();
    return out.str();
}

std::optional<Proposal> parseProposal(const json& j, std::string* error) {
    auto fail = [&](const std::string& msg) -> std::optional<Proposal> {
        if (error) *error = msg;
        return std::nullopt;
    };
    if (!j.is_object()) return fail("proposal must be an object");
    const auto cards = j.find("cards");
    if (cards == j.end() || !cards->is_array() || cards->empty()) return fail("proposal needs at least one card");

    Proposal p;
    if (const auto s = j.find("summary"); s != j.end() && s->is_string()) p.summary = s->get<std::string>();

    std::unordered_set<std::string> keys;
    for (const auto& jc : *cards) {
        if (!jc.is_object()) return fail("each card must be an object");
        Proposal::Card c;
        if (const auto k = jc.find("key"); k != jc.end()) c.key = k->is_string() ? k->get<std::string>() : k->dump();
        if (const auto t = jc.find("title"); t != jc.end() && t->is_string()) c.title = t->get<std::string>();
        if (const auto b = jc.find("body"); b != jc.end() && b->is_string()) c.body = b->get<std::string>();
        if (const auto cat = jc.find("category"); cat != jc.end() && cat->is_string())
            c.category = categoryFromKey(cat->get<std::string>());
        if (c.key.empty()) c.key = "card" + std::to_string(p.cards.size() + 1);
        if (!keys.insert(c.key).second) return fail("duplicate card key: " + c.key);
        p.cards.push_back(std::move(c));
    }

    const auto readLinks = [&](const json& arr) {
        for (const auto& jl : arr) {
            Proposal::Link l;
            auto keyOf = [](const json& v) { return v.is_string() ? v.get<std::string>() : v.dump(); };
            if (jl.is_array() && jl.size() >= 2) {
                l.from = keyOf(jl[0]);
                l.to = keyOf(jl[1]);
                if (jl.size() >= 3 && jl[2].is_string()) l.label = jl[2].get<std::string>();
            } else if (jl.is_object() && jl.contains("from") && jl.contains("to")) {
                l.from = keyOf(jl["from"]);
                l.to = keyOf(jl["to"]);
                if (jl.contains("label") && jl["label"].is_string()) l.label = jl["label"].get<std::string>();
            } else {
                continue;
            }
            // Unknown keys are dropped rather than failing the whole proposal.
            if (keys.contains(l.from) && keys.contains(l.to) && l.from != l.to) p.links.push_back(std::move(l));
        }
    };
    if (const auto links = j.find("links"); links != j.end() && links->is_array()) readLinks(*links);
    if (const auto edges = j.find("edges"); edges != j.end() && edges->is_array()) readLinks(*edges);
    return p;
}

Graph toGraph(const Proposal& proposal, Cell origin) {
    Graph g;
    std::unordered_map<std::string, CardId> ids;
    int col = 0;
    for (const auto& pc : proposal.cards) {
        Card& c = g.addCard({col++, 0}, pc.title, pc.body);
        if (pc.category) {
            c.category = *pc.category;
            c.categoryLocked = true; // the agent chose it deliberately
        } else {
            c.category = Classifier::classify(c.title, c.body).category;
        }
        ids[pc.key] = c.id;
    }
    for (const auto& l : proposal.links) g.connect(ids[l.from], ids[l.to], l.label);
    layout::arrange(g);
    // arrange() keeps the original top-left; make it exactly `origin`.
    if (const auto e = g.extent()) {
        const Cell shift = origin - e->min;
        for (auto& c : g.cards()) c.cell = c.cell + shift;
    }
    return g;
}

} // namespace graphite::plan
