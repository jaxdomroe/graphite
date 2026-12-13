// Tests for the document layer through the C interface the app uses,
// including agent runs against a scripted stand-in for the agent bridge.

#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <functional>
#include <string>
#include <thread>
#include <unistd.h>
#include <vector>

#include "graphite_core.h"

namespace fs = std::filesystem;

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

struct Test {
    const char* name;
    std::function<void(const fs::path&)> fn;
};

fs::path freshDir(const std::string& name) {
    const fs::path dir = fs::temp_directory_path() / ("graphite-doc-" + std::to_string(getpid())) / name;
    fs::remove_all(dir);
    fs::create_directories(dir);
    return dir;
}

std::string take(char* s) {
    std::string out = s ? s : "";
    gr_free(s);
    return out;
}

GRCard card(GRDocument* d, uint32_t id) {
    GRCard c{};
    gr_card_by_id(d, id, &c);
    return c;
}

bool sameCell(GRCell a, GRCell b) { return a.col == b.col && a.row == b.row; }

// Resources with the scripted bridge in place of the real one.
fs::path fakeResources(const fs::path& dir) {
    const fs::path res = dir / "Resources";
    fs::create_directories(res / "agent-bridge/node_modules/@anthropic-ai/claude-agent-sdk");
    fs::copy_file(GRAPHITE_TESTS_DIR "/fake_bridge.mjs", res / "agent-bridge/bridge.mjs");
    return res;
}

bool waitFor(GRDocument* d, const std::function<bool()>& done, double seconds = 20.0) {
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::duration<double>(seconds);
    while (std::chrono::steady_clock::now() < deadline) {
        gr_agent_poll(d);
        if (done()) return true;
        std::this_thread::sleep_for(std::chrono::milliseconds(10));
    }
    return false;
}

bool idle(GRDocument* d) { return gr_agent_state(d) == GRAgentIdle; }

const std::vector<Test>& tests() {
    static const std::vector<Test> all = {
        {"new_graph_starts_with_one_empty_card",
         [](const fs::path&) {
             GRDocument* d = gr_document_new("");
             CHECK(gr_card_count(d) == 1);
             const GRCard c = gr_card_at(d, 0);
             CHECK(std::strlen(c.title) == 0 && sameCell(c.cell, {0, 0}));
             CHECK(gr_document_is_blank(d));
             CHECK(!gr_document_dirty(d));
             gr_document_free(d);
         }},
        {"edits_are_undoable_and_typing_coalesces",
         [](const fs::path&) {
             GRDocument* d = gr_document_new("");
             const uint32_t a = gr_card_at(d, 0).id;
             const uint64_t before = gr_document_revision(d);
             gr_set_card_title(d, a, "D");
             gr_set_card_title(d, a, "Da");
             gr_set_card_title(d, a, "Database");
             CHECK(gr_document_revision(d) > before);
             CHECK(gr_document_dirty(d));
             CHECK(card(d, a).category == 4); // classified as data
             CHECK(std::string(gr_undo_label(d)) == "Edit Title");
             CHECK(gr_undo(d));
             CHECK(std::strlen(card(d, a).title) == 0);
             CHECK(!gr_can_undo(d));
             CHECK(gr_redo(d));
             CHECK(std::string(card(d, a).title) == "Database");
             gr_document_free(d);
         }},
        {"connected_cards_stack_in_the_next_column",
         [](const fs::path&) {
             GRDocument* d = gr_document_new("");
             const uint32_t a = gr_card_at(d, 0).id;
             const uint32_t b = gr_add_connected_card(d, a);
             const uint32_t c = gr_add_connected_card(d, a);
             CHECK(sameCell(card(d, b).cell, {1, 0}));
             CHECK(sameCell(card(d, c).cell, {1, 1}));
             CHECK(gr_edge_count(d) == 2);
             // A new card at a taken cell goes to the nearest free one.
             const uint32_t e = gr_add_card(d, {0, 0}, "Extra");
             CHECK(sameCell(card(d, e).cell, {0, 1}));
             gr_document_free(d);
         }},
        {"moving_onto_a_card_swaps_them",
         [](const fs::path&) {
             GRDocument* d = gr_document_new("");
             const uint32_t a = gr_card_at(d, 0).id;
             const uint32_t b = gr_add_connected_card(d, a);
             const uint32_t ids[] = {a};
             CHECK(gr_move_cards(d, ids, 1, {1, 0}, ""));
             CHECK(sameCell(card(d, a).cell, {1, 0}) && sameCell(card(d, b).cell, {0, 0}));
             CHECK(!gr_move_cards(d, ids, 1, {0, -1}, "")); // already on the top row
             CHECK(gr_undo(d));
             CHECK(sameCell(card(d, a).cell, {0, 0}));
             gr_document_free(d);
         }},
        {"copy_paste_and_duplicate_find_free_cells",
         [](const fs::path&) {
             GRDocument* d = gr_document_new("");
             const uint32_t a = gr_card_at(d, 0).id;
             gr_set_card_title(d, a, "Login API");
             const uint32_t b = gr_add_connected_card(d, a);
             const uint32_t ids[] = {a, b};
             const std::string clip = take(gr_copy(d, ids, 2));
             uint32_t out[8];
             CHECK(gr_paste(d, clip.c_str(), nullptr, out, 8) == 2);
             CHECK(gr_card_count(d) == 4 && gr_edge_count(d) == 2);
             for (size_t i = 0; i < gr_card_count(d); ++i)
                 for (size_t j = i + 1; j < gr_card_count(d); ++j)
                     CHECK(!sameCell(gr_card_at(d, i).cell, gr_card_at(d, j).cell));
             const GRCell at{5, 5};
             CHECK(gr_paste(d, "Plain title\nAnd notes", &at, out, 8) == 1);
             CHECK(std::string(card(d, out[0]).title) == "Plain title");
             CHECK(std::string(card(d, out[0]).body) == "And notes");
             CHECK(sameCell(card(d, out[0]).cell, at));
             CHECK(gr_duplicate(d, ids, 2, out, 8) == 2);
             CHECK(gr_card_count(d) == 7);
             gr_document_free(d);
         }},
        {"tidy_compact_and_insert",
         [](const fs::path&) {
             GRDocument* d = gr_document_new("");
             const uint32_t a = gr_card_at(d, 0).id;
             const uint32_t far = gr_add_card(d, {6, 4}, "");
             gr_connect(d, a, far);
             gr_tidy(d, nullptr, 0);
             CHECK(sameCell(card(d, far).cell, {1, 0}));
             gr_insert_column(d, 1);
             CHECK(sameCell(card(d, far).cell, {2, 0}));
             gr_compact(d);
             CHECK(sameCell(card(d, far).cell, {1, 0}));
             gr_document_free(d);
         }},
        {"save_and_open_round_trip",
         [](const fs::path& dir) {
             GRDocument* d = gr_document_new("Plan");
             gr_set_card_title(d, gr_card_at(d, 0).id, "Remember me");
             gr_document_set_view(d, 120, 40, 0.75f);
             const std::string path = (dir / "plan.graphite").string();
             char* error = nullptr;
             CHECK(gr_document_save(d, path.c_str(), &error));
             CHECK(!gr_document_dirty(d));
             gr_document_free(d);
             GRDocument* back = gr_document_open(path.c_str(), &error);
             CHECK(back != nullptr);
             if (!back) return;
             CHECK(std::string(gr_document_title(back)) == "Plan");
             CHECK(std::string(gr_card_at(back, 0).title) == "Remember me");
             float x = 0, y = 0, zoom = 0;
             gr_document_view(back, &x, &y, &zoom);
             CHECK(x == 120 && y == 40 && zoom == 0.75f);
             gr_document_free(back);
             CHECK(gr_document_open((dir / "missing.graphite").c_str(), &error) == nullptr);
             CHECK(take(error).find("Could not open") != std::string::npos);
         }},
        {"workspace_names_are_stable",
         [](const fs::path&) {
             const std::string a = take(gr_workspace_file_name("/Users/me/project"));
             CHECK(a == take(gr_workspace_file_name("/Users/me/project")));
             CHECK(a != take(gr_workspace_file_name("/Users/me/other")));
             CHECK(a.size() == 16 + std::strlen(".graphite"));
         }},
    };
    return all;
}

// ---- agent flows against the scripted bridge ---------------------------------

struct AgentFixture {
    fs::path dir, res, scratch;
    GRAgentLaunch launch{};
    std::string resStr, scratchStr;

    explicit AgentFixture(const fs::path& d) : dir(d), res(fakeResources(d)), scratch(d / "Scratch") {
        resStr = res.string();
        scratchStr = scratch.string();
        launch.resourceDir = resStr.c_str();
        launch.scratchDir = scratchStr.c_str();
        launch.showThinking = true;
    }
};

const std::vector<Test>& agentTests() {
    static const std::vector<Test> all = {
        {"agent_build_marks_cards_done",
         [](const fs::path& dir) {
             AgentFixture f(dir);
             GRDocument* d = gr_document_new("");
             const fs::path folder = dir / "proj";
             fs::create_directories(folder);
             gr_document_attach_folder(d, folder.c_str());
             const uint32_t a = gr_card_at(d, 0).id;
             gr_set_card_title(d, a, "Database schema");
             const uint32_t b = gr_add_connected_card(d, a);
             gr_set_card_title(d, b, "REST endpoints");
             gr_break_coalescing(d);
             char* error = nullptr;
             CHECK(gr_agent_run(d, GRModeBuild, "", nullptr, 0, "Test", &f.launch, &error));
             CHECK(waitFor(d, [&] { return idle(d) && card(d, b).status == GRStatusDone; }));
             CHECK(card(d, a).status == GRStatusDone);
             CHECK(std::string(gr_document_agent_session(d)) == "fake-session");
             int tools = 0, results = 0, statuses = 0;
             for (size_t i = 0; i < gr_agent_entry_count(d); ++i) {
                 const GREntry e = gr_agent_entry(d, i);
                 tools += e.kind == GREntryTool;
                 results += e.kind == GREntryResult;
                 statuses += e.kind == GREntryStatus;
             }
             CHECK(tools == 2 && results == 1 && statuses == 4);
             // The build's progress undoes as one step.
             CHECK(std::string(gr_undo_label(d)) == "Agent Progress");
             gr_undo(d);
             CHECK(card(d, a).status == GRStatusTodo && card(d, b).status == GRStatusTodo);
             gr_document_free(d);
         }},
        {"agent_build_needs_a_folder",
         [](const fs::path& dir) {
             AgentFixture f(dir);
             GRDocument* d = gr_document_new("");
             char* error = nullptr;
             CHECK(!gr_agent_run(d, GRModeBuild, "", nullptr, 0, "Test", &f.launch, &error));
             CHECK(take(error).find("folder") != std::string::npos);
             gr_document_free(d);
         }},
        {"agent_plan_review_then_accept",
         [](const fs::path& dir) {
             AgentFixture f(dir);
             GRDocument* d = gr_document_new("");
             char* error = nullptr;
             CHECK(gr_agent_run(d, GRModePlan, "A login system", nullptr, 0, "Test", &f.launch, &error));
             CHECK(waitFor(d, [&] { return gr_reviewing(d) && idle(d); }));
             CHECK(gr_card_count(d) == 3);          // the proposal is shown
             CHECK(gr_document_card_count(d) == 1); // the document is untouched
             CHECK(std::string(gr_review_summary(d)) == "A small plan.");
             CHECK(std::string(gr_agent_entry(d, 0).text) == "A login system");
             CHECK(gr_accept_proposal(d, true, nullptr, 0) == 0);
             CHECK(!gr_reviewing(d));
             CHECK(gr_card_count(d) == 3 && gr_edge_count(d) == 2);
             bool data = false;
             for (size_t i = 0; i < gr_card_count(d); ++i) {
                 const GRCard c = gr_card_at(d, i);
                 data |= std::string(c.title) == "User database" && c.category == 4;
             }
             CHECK(data);
             CHECK(gr_undo(d));
             CHECK(gr_card_count(d) == 1);
             gr_document_free(d);
         }},
        {"agent_plan_added_beside_the_graph",
         [](const fs::path& dir) {
             AgentFixture f(dir);
             GRDocument* d = gr_document_new("");
             gr_set_card_title(d, gr_card_at(d, 0).id, "Existing");
             char* error = nullptr;
             CHECK(gr_agent_run(d, GRModeChat, "plan more", nullptr, 0, "Test", &f.launch, &error));
             CHECK(waitFor(d, [&] { return idle(d); }));
             // A chat that produced no proposal leaves the graph alone.
             CHECK(!gr_reviewing(d) && gr_card_count(d) == 1);
             CHECK(gr_agent_run(d, GRModePlan, "more", nullptr, 0, "Test", &f.launch, &error));
             CHECK(waitFor(d, [&] { return gr_reviewing(d) && idle(d); }));
             uint32_t added[8];
             CHECK(gr_accept_proposal(d, false, added, 8) == 3);
             CHECK(gr_card_count(d) == 4);
             CHECK(card(d, added[0]).cell.col >= 2);
             gr_document_free(d);
         }},
        {"agent_permission_round_trip",
         [](const fs::path& dir) {
             AgentFixture f(dir);
             GRDocument* d = gr_document_new("");
             char* error = nullptr;
             CHECK(gr_agent_run(d, GRModeChat, "ask permission", nullptr, 0, "Test", &f.launch, &error));
             GRPermission p{};
             CHECK(waitFor(d, [&] { return gr_agent_permission(d, &p); }));
             CHECK(std::string(p.detail) == "ls -la" && p.canAlways);
             gr_agent_answer(d, true, false);
             CHECK(waitFor(d, [&] { return idle(d); }));
             std::string said;
             for (size_t i = 0; i < gr_agent_entry_count(d); ++i) {
                 const GREntry e = gr_agent_entry(d, i);
                 if (e.kind == GREntryAssistant) said += e.text;
             }
             CHECK(said.find("Allowed.") != std::string::npos);
             // Graphs without a folder get a private working directory.
             CHECK(fs::is_directory(f.scratch) && !fs::is_empty(f.scratch));
             gr_document_free(d);
         }},
    };
    return all;
}

} // namespace

int main() {
    std::setvbuf(stdout, nullptr, _IONBF, 0);
    gr_agent_prefetch_environment();
    int failed = 0;
    auto runAll = [&](const std::vector<Test>& list) {
        for (const Test& t : list) {
            const int before = g_failures;
            t.fn(freshDir(t.name));
            const bool ok = g_failures == before;
            failed += ok ? 0 : 1;
            std::printf("%s %s\n", ok ? "  ok  " : " FAIL ", t.name);
        }
    };
    runAll(tests());
    runAll(agentTests());
    fs::remove_all(fs::temp_directory_path() / ("graphite-doc-" + std::to_string(getpid())));
    std::printf("\n%zu document tests, %d checks, %d failed\n", tests().size() + agentTests().size(), g_checks,
                g_failures);
    return failed == 0 ? 0 : 1;
}
