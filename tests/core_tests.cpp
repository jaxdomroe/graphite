// Unit tests for the core model. Self-contained: no test framework needed.

#include <cstdio>
#include <set>
#include <functional>
#include <string>
#include <vector>

#include "core/Classifier.h"
#include "core/Graph.h"
#include "core/History.h"
#include "core/Layout.h"
#include "core/PlanText.h"
#include "core/Serialization.h"
#include "core/TextUtil.h"

using namespace graphite;

namespace {

int g_failures = 0;
int g_checks = 0;

#define CHECK(cond)                                                                    \
    do {                                                                               \
        ++g_checks;                                                                    \
        if (!(cond)) {                                                                 \
            ++g_failures;                                                              \
            std::fprintf(stderr, "  FAILED %s:%d  %s\n", __FILE__, __LINE__, #cond);   \
        }                                                                              \
    } while (0)

struct TestCase {
    const char* name;
    std::function<void()> fn;
};
std::vector<TestCase>& registry() {
    static std::vector<TestCase> r;
    return r;
}
struct Register {
    Register(const char* name, std::function<void()> fn) { registry().push_back({name, std::move(fn)}); }
};
#define TEST(name)                                     \
    static void name();                                \
    static Register name##_reg(#name, name);           \
    static void name()

Category classify(const char* title, const char* body = "") { return Classifier::classify(title, body).category; }

} // namespace

// ---------------------------------------------------------------------------
// Graph
// ---------------------------------------------------------------------------

TEST(graph_connect_rejects_self_links_and_duplicates) {
    Graph g;
    const CardId a = g.addCard({0, 0}, "A").id;
    const CardId b = g.addCard({1, 0}, "B").id;
    CHECK(g.connect(a, b) != nullptr);
    CHECK(g.connect(a, b) == nullptr);
    CHECK(g.connect(a, a) == nullptr);
    CHECK(g.connect(b, a) != nullptr); // reverse direction is a different link
    CHECK(g.edges().size() == 2);
}

TEST(graph_remove_card_drops_its_edges) {
    Graph g;
    const CardId a = g.addCard({0, 0}).id;
    const CardId b = g.addCard({1, 0}).id;
    const CardId c = g.addCard({2, 0}).id;
    g.connect(a, b);
    g.connect(b, c);
    CHECK(g.removeCard(b));
    CHECK(g.edges().empty());
    CHECK(g.cardCount() == 2);
}

TEST(graph_build_order_respects_dependencies) {
    Graph g;
    const CardId ui = g.addCard({2, 0}, "UI").id;
    const CardId api = g.addCard({1, 0}, "API").id;
    const CardId db = g.addCard({0, 0}, "DB").id;
    g.connect(db, api);
    g.connect(api, ui);
    const auto order = g.buildOrder();
    CHECK(order.size() == 3);
    CHECK(order[0] == db && order[1] == api && order[2] == ui);
}

TEST(graph_build_order_survives_cycles) {
    Graph g;
    const CardId a = g.addCard({0, 0}).id;
    const CardId b = g.addCard({1, 0}).id;
    const CardId c = g.addCard({2, 0}).id;
    g.connect(a, b);
    g.connect(b, c);
    g.connect(c, a);
    const auto order = g.buildOrder();
    CHECK(order.size() == 3);
    CHECK(order[0] == a);
}

TEST(graph_card_at_finds_the_cell) {
    Graph g;
    const CardId a = g.addCard({0, 0}).id;
    const CardId b = g.addCard({2, 1}).id;
    CHECK(g.cardAt({0, 0}) == a);
    CHECK(g.cardAt({2, 1}) == b);
    CHECK(g.cardAt({1, 1}) == kNoCard);
    const auto e = g.extent();
    CHECK(e && e->min == Cell(0, 0) && e->max == Cell(2, 1));
}

TEST(graph_free_cell_prefers_below_then_right) {
    Graph g;
    g.addCard({0, 0});
    CHECK(g.freeCellNear({0, 0}) == Cell(0, 1));
    g.addCard({0, 1});
    g.addCard({0, 2});
    CHECK(g.freeCellBelow({0, 0}) == Cell(0, 3));
    // Never off the board.
    const Cell c = g.freeCellNear({-3, -3});
    CHECK(c.col >= 0 && c.row >= 0 && !g.occupied(c));
}

TEST(graph_free_offset_fits_a_whole_shape) {
    Graph g;
    g.addCard({0, 0});
    g.addCard({1, 0});
    const std::vector<Cell> shape = {{0, 0}, {1, 0}};
    const Cell at = g.freeOffsetFor(shape, {0, 0});
    for (Cell s : shape) CHECK(!g.occupied(at + s));
    CHECK(at == Cell(0, 1));
}

TEST(graph_normalize_resolves_collisions) {
    Graph g;
    g.addCard({-1, 2});
    g.addCard({-1, 2});
    g.addCard({0, 0});
    CHECK(g.normalize());
    std::set<std::uint64_t> cells;
    for (const auto& c : g.cards()) {
        CHECK(c.cell.col >= 0 && c.cell.row >= 0);
        cells.insert(c.cell.key());
    }
    CHECK(cells.size() == 3);
    CHECK(!g.normalize());
}

// ---------------------------------------------------------------------------
// History
// ---------------------------------------------------------------------------

TEST(history_undo_redo_roundtrip) {
    Graph g;
    History h;
    h.record(g, "Add Card");
    g.addCard({0, 0}, "One");
    h.record(g, "Add Card");
    g.addCard({1, 0}, "Two");

    auto restored = h.undo(g);
    CHECK(restored && restored->cardCount() == 1);
    g = *restored;
    restored = h.redo(g);
    CHECK(restored && restored->cardCount() == 2);
    g = *restored;
    CHECK(h.canUndo() && !h.canRedo());
}

TEST(history_coalesces_typing) {
    Graph g;
    const CardId id = g.addCard({0, 0}).id;
    History h;
    for (int i = 0; i < 5; ++i) {
        h.record(g, "Edit Title", "title:1", 1.0 + i * 0.2);
        g.card(id)->title += 'x';
    }
    auto restored = h.undo(g);
    CHECK(restored && restored->card(id)->title.empty());
    CHECK(!h.canUndo());
}

// ---------------------------------------------------------------------------
// Classifier
// ---------------------------------------------------------------------------

TEST(classifier_tokenizes_identifiers) {
    const auto t = Classifier::tokenize("userAuthService HTTPServer snake_case");
    CHECK(t.size() == 7);
    CHECK(t[0] == "user" && t[1] == "auth" && t[2] == "service");
    CHECK(t[3] == "http" && t[4] == "server");
}

TEST(classifier_recognizes_common_components) {
    CHECK(classify("Login Screen") == Category::Interface);
    CHECK(classify("REST API", "Express endpoints for orders") == Category::Service);
    CHECK(classify("Postgres Schema", "tables and migrations") == Category::Data);
    CHECK(classify("JWT Authentication") == Category::Security);
    CHECK(classify("Stripe Payments", "webhook handling") == Category::Integration);
    CHECK(classify("Email Notifications") == Category::Messaging);
    CHECK(classify("Docker Deployment", "CI/CD pipeline to AWS") == Category::Infrastructure);
    CHECK(classify("Unit Tests") == Category::Testing);
    CHECK(classify("Integration Tests", "end to end coverage") == Category::Testing);
    CHECK(classify("RAG Pipeline", "embeddings in a vector store, LLM answers") == Category::AI);
    CHECK(classify("Brand Identity", "logo, color palette and typography") == Category::Design);
    CHECK(classify("Market Research", "competitor analysis and user interviews") == Category::Planning);
    CHECK(classify("Physics Engine", "collision solver") == Category::Logic);
}

TEST(classifier_falls_back_to_general) {
    CHECK(classify("") == Category::General);
    CHECK(classify("Thing") == Category::General);
}

// ---------------------------------------------------------------------------
// Serialization
// ---------------------------------------------------------------------------

TEST(serialization_roundtrip) {
    DocumentFile doc;
    doc.title = "Shop";
    doc.folder = "/tmp/shop";
    Card& added = doc.graph.addCard({0, 0}, "Checkout", "Line one\nLine two \"quoted\"");
    added.category = Category::Interface;
    added.categoryLocked = true;
    added.customColor = Color::hex(0x123456);
    added.status = CardStatus::Done;
    const Card a = added; // copy: the next addCard may reallocate
    const CardId b = doc.graph.addCard({1, 0}, "Orders API").id;
    doc.graph.connect(a.id, b, "calls");
    doc.view = {5, 6, 1.5f};
    doc.agent.sessionId = "abc";

    std::string error;
    const auto back = serialization::read(serialization::write(doc), &error);
    CHECK(back.has_value());
    if (!back) return;
    CHECK(back->title == "Shop" && back->folder == "/tmp/shop");
    CHECK(back->graph.cardCount() == 2 && back->graph.edges().size() == 1);
    const Card* ra = back->graph.card(a.id);
    CHECK(ra && ra->body == a.body && ra->category == Category::Interface && ra->categoryLocked);
    CHECK(ra && ra->customColor && ra->customColor->toRgbHex() == 0x123456);
    CHECK(ra && ra->status == CardStatus::Done);
    CHECK(back->graph.edges()[0].label == "calls");
    CHECK(back->view.zoom == 1.5f && back->view.x == 5 && back->agent.sessionId == "abc");
    CHECK(ra && ra->cell == Cell(0, 0) && back->graph.card(b)->cell == Cell(1, 0));
    // New cards must not reuse loaded ids.
    Graph g = back->graph;
    CHECK(g.addCard({0, 0}).id > b);
}

TEST(serialization_rejects_foreign_files) {
    std::string error;
    CHECK(!serialization::read("{\"hello\":1}", &error));
    CHECK(!error.empty());
    CHECK(!serialization::read("not json"));
}

TEST(clipboard_keeps_only_internal_edges) {
    Graph g;
    const CardId a = g.addCard({0, 0}, "A").id;
    const CardId b = g.addCard({1, 0}, "B").id;
    const CardId c = g.addCard({2, 0}, "C").id;
    g.connect(a, b);
    g.connect(b, c);
    const auto pasted = serialization::parseClipboard(serialization::clipboardText(g, {a, b}));
    CHECK(pasted && pasted->cardCount() == 2 && pasted->edges().size() == 1);
    CHECK(!serialization::parseClipboard("plain text"));
}

// ---------------------------------------------------------------------------
// Plan text and proposals
// ---------------------------------------------------------------------------

TEST(plan_describe_is_compact_and_ordered) {
    Graph g;
    const CardId ui = g.addCard({2, 0}, "Storefront", "Product grid\n\nCart drawer").id;
    const CardId api = g.addCard({1, 0}, "Catalog API").id;
    g.card(api)->category = Category::Service;
    g.connect(api, ui);
    const std::string text = plan::describe(g, "Shop");
    CHECK(text.find("#2 [service] Catalog API") != std::string::npos);
    CHECK(text.find("  Product grid\n  Cart drawer") != std::string::npos);
    CHECK(text.find("Links (from>to): 2>1") != std::string::npos);
    CHECK(text.find("#2") < text.find("#1 "));
}

TEST(plan_parse_proposal_and_build_graph) {
    const auto j = nlohmann::json::parse(R"({
        "summary": "Two tier app",
        "cards": [
            {"key": "db", "title": "Database", "body": "Postgres", "category": "data"},
            {"key": "api", "title": "API Server", "body": "REST endpoints"},
            {"key": "web", "title": "Web App", "category": "interface"}
        ],
        "links": [["db", "api"], ["api", "web", "fetches"], ["web", "missing"]]
    })");
    std::string error;
    const auto p = plan::parseProposal(j, &error);
    CHECK(p.has_value());
    if (!p) return;
    CHECK(p->cards.size() == 3 && p->links.size() == 2);
    const Graph g = plan::toGraph(*p, {2, 3});
    CHECK(g.cardCount() == 3 && g.edges().size() == 2);
    const auto e = g.extent();
    CHECK(e && e->min == Cell(2, 3));
    // Layered left to right: db, then api, then web.
    const Card* db = nullptr;
    const Card* web = nullptr;
    for (const auto& c : g.cards()) {
        if (c.title == "Database") db = &c;
        if (c.title == "Web App") web = &c;
    }
    CHECK(db && web && db->cell.col < web->cell.col);
    // A straight chain stays on one row.
    CHECK(db && web && db->cell.row == web->cell.row);
    CHECK(db && db->categoryLocked);
}

TEST(layout_puts_every_card_in_its_own_cell) {
    Graph g;
    std::vector<CardId> ids;
    for (int i = 0; i < 6; ++i) ids.push_back(g.addCard({0, i}).id);
    g.connect(ids[0], ids[1]);
    g.connect(ids[0], ids[2]);
    g.connect(ids[1], ids[3]);
    layout::arrange(g);
    std::set<std::uint64_t> cells;
    for (const auto& c : g.cards()) cells.insert(c.cell.key());
    CHECK(cells.size() == g.cardCount());
    // Columns follow dependency depth.
    CHECK(g.card(ids[0])->cell.col < g.card(ids[1])->cell.col);
    CHECK(g.card(ids[1])->cell.col < g.card(ids[3])->cell.col);
    // The board starts where the arranged cards started.
    CHECK(g.extent()->min == Cell(0, 0));
}

TEST(layout_subset_pushes_others_aside) {
    Graph g;
    const CardId a = g.addCard({0, 0}).id;
    const CardId b = g.addCard({0, 1}).id;
    const CardId other = g.addCard({1, 0}).id;
    g.connect(a, b);
    layout::arrange(g, {a, b});
    CHECK(g.card(b)->cell == Cell(1, 0));
    CHECK(g.card(other)->cell != Cell(1, 0));
    CHECK(!g.normalize());
}

TEST(layout_move_swaps_and_clamps) {
    Graph g;
    const CardId a = g.addCard({0, 0}).id;
    const CardId b = g.addCard({1, 0}).id;
    CHECK(layout::move(g, {a}, {1, 0}));
    CHECK(g.card(a)->cell == Cell(1, 0) && g.card(b)->cell == Cell(0, 0));
    // Clamped at the board edge: nothing to do.
    CHECK(!layout::move(g, {b}, {-1, 0}));
    CHECK(layout::move(g, {a, b}, {-5, 2}));
    CHECK(g.card(b)->cell == Cell(0, 2) && g.card(a)->cell == Cell(1, 2));
}

TEST(layout_compact_and_insert) {
    Graph g;
    const CardId a = g.addCard({2, 1}).id;
    const CardId b = g.addCard({5, 1}).id;
    const CardId c = g.addCard({5, 4}).id;
    CHECK(layout::compact(g));
    CHECK(g.card(a)->cell == Cell(0, 0) && g.card(b)->cell == Cell(1, 0) && g.card(c)->cell == Cell(1, 1));
    layout::insertColumn(g, 1);
    CHECK(g.card(a)->cell == Cell(0, 0) && g.card(b)->cell == Cell(2, 0));
    layout::insertRow(g, 0);
    CHECK(g.card(a)->cell == Cell(0, 1) && g.card(c)->cell == Cell(2, 2));
}

TEST(serialization_converts_version_1_positions) {
    const std::string v1 = R"({"format":"graphite","version":1,"title":"Old","graph":{
        "cards":[{"id":1,"title":"A","x":-132,"y":-68},{"id":2,"title":"B","x":236,"y":-68},
                 {"id":3,"title":"C","x":240,"y":-60}],
        "edges":[{"from":1,"to":2}]},"view":{"x":300,"y":200,"zoom":1}})";
    std::string error;
    const auto doc = serialization::read(v1, &error);
    CHECK(doc.has_value());
    if (!doc) return;
    CHECK(doc->graph.card(1)->cell == Cell(0, 0));
    CHECK(doc->graph.card(2)->cell == Cell(1, 0));
    // Two cards that snapped to one cell are pulled apart.
    CHECK(doc->graph.card(3)->cell != Cell(1, 0));
    CHECK(doc->view.x == 0 && doc->view.y == 0);
}

// ---------------------------------------------------------------------------
// Text
// ---------------------------------------------------------------------------

TEST(text_truncate_respects_utf8) {
    const std::string s = "h\xC3\xA9llo w\xC3\xB6rld"; // héllo wörld
    const std::string t = text::truncate(s, 6);
    CHECK(t.size() <= 9);
    CHECK(text::utf8Length(t) <= 6);
    CHECK(text::collapseWhitespace("  a \n\n b  ") == "a b");
    CHECK(text::containsIgnoreCase("Auth Service", "SERV"));
}

int main() {
    std::setvbuf(stdout, nullptr, _IONBF, 0);
    for (const auto& t : registry()) {
        const int before = g_failures;
        t.fn();
        std::printf("%s %s\n", g_failures == before ? "  ok  " : " FAIL ", t.name);
    }
    std::printf("\n%d checks, %d failed\n", g_checks, g_failures);
    return g_failures == 0 ? 0 : 1;
}
