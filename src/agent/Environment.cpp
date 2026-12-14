#include "agent/Environment.h"

#include <algorithm>
#include <array>
#include <chrono>
#include <cstdlib>
#include <filesystem>
#include <future>
#include <mutex>
#include <sstream>

#include <cstring>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>

extern char** environ;

namespace graphite::agent {

namespace fs = std::filesystem;

namespace {

constexpr const char* kMarker = "__GRAPHITE_PATH__";

// Runs `shell -ilc 'printf ...'` and returns its PATH, or empty on failure.
std::string queryShellPath() {
    const char* shellEnv = std::getenv("SHELL");
    const std::string shell = shellEnv && *shellEnv ? shellEnv : "/bin/zsh";
    const std::string script = std::string("printf '") + kMarker + "%s' \"$PATH\"";

    int out[2];
    if (::pipe(out) != 0) return {};
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_adddup2(&actions, out[1], STDOUT_FILENO);
    posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, "/dev/null", O_WRONLY, 0);
    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT);
    posix_spawnattr_setpgroup(&attr, 0);

    const char* argv[] = {shell.c_str(), "-ilc", script.c_str(), nullptr};
    pid_t pid = -1;
    const int rc = ::posix_spawn(&pid, shell.c_str(), &actions, &attr, const_cast<char**>(argv), environ);
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attr);
    ::close(out[1]);
    if (rc != 0) {
        ::close(out[0]);
        return {};
    }

    // Shell startup files can be slow or interactive; give up after a few seconds.
    std::string output;
    const auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(4);
    for (;;) {
        const auto left = std::chrono::duration_cast<std::chrono::milliseconds>(deadline - std::chrono::steady_clock::now());
        if (left.count() <= 0) break;
        pollfd p{out[0], POLLIN, 0};
        if (::poll(&p, 1, static_cast<int>(left.count())) <= 0) break;
        char buf[4096];
        const ssize_t n = ::read(out[0], buf, sizeof buf);
        if (n <= 0) break;
        output.append(buf, static_cast<std::size_t>(n));
    }
    ::close(out[0]);
    ::kill(-pid, SIGKILL);
    int status = 0;
    ::waitpid(pid, &status, 0);

    const auto at = output.rfind(kMarker);
    if (at == std::string::npos) return {};
    std::string path = output.substr(at + std::strlen(kMarker));
    while (!path.empty() && (path.back() == '\n' || path.back() == '\r')) path.pop_back();
    return path;
}

std::once_flag g_once;
std::shared_future<std::string> g_shellPath;

std::string shellPath() {
    prefetchShellPath();
    if (g_shellPath.wait_for(std::chrono::seconds(5)) != std::future_status::ready) return {};
    return g_shellPath.get();
}

bool isExecutable(const fs::path& p) {
    std::error_code ec;
    return fs::is_regular_file(p, ec) && ::access(p.c_str(), X_OK) == 0;
}

std::vector<std::string> split(const std::string& s, char sep) {
    std::vector<std::string> parts;
    std::stringstream ss(s);
    std::string item;
    while (std::getline(ss, item, sep))
        if (!item.empty()) parts.push_back(item);
    return parts;
}

// Compares "v20.11.1"-style directory names numerically.
bool versionLess(const std::string& a, const std::string& b) {
    auto nums = [](const std::string& v) {
        std::array<int, 3> n{};
        std::sscanf(v.c_str(), "v%d.%d.%d", &n[0], &n[1], &n[2]);
        return n;
    };
    return nums(a) < nums(b);
}

std::optional<std::string> findNode(const std::string& override, const std::string& path) {
    if (!override.empty()) {
        if (isExecutable(override)) return override;
        return std::nullopt;
    }
    if (const char* env = std::getenv("GRAPHITE_NODE"); env && isExecutable(env)) return std::string(env);
    for (const auto& dir : split(path, ':')) {
        const fs::path candidate = fs::path(dir) / "node";
        if (isExecutable(candidate)) return candidate.string();
    }
    // Version managers and common install locations, newest first.
    if (const char* home = std::getenv("HOME")) {
        const fs::path nvm = fs::path(home) / ".nvm/versions/node";
        std::error_code ec;
        std::vector<std::string> versions;
        for (const auto& e : fs::directory_iterator(nvm, ec)) versions.push_back(e.path().filename().string());
        std::sort(versions.begin(), versions.end(), versionLess);
        for (auto it = versions.rbegin(); it != versions.rend(); ++it) {
            const fs::path candidate = nvm / *it / "bin/node";
            if (isExecutable(candidate)) return candidate.string();
        }
        for (const char* rel : {".volta/bin/node", ".local/share/fnm/aliases/default/bin/node", ".asdf/shims/node"}) {
            const fs::path candidate = fs::path(home) / rel;
            if (isExecutable(candidate)) return candidate.string();
        }
    }
    for (const char* p : {"/opt/homebrew/bin/node", "/usr/local/bin/node"})
        if (isExecutable(p)) return std::string(p);
    return std::nullopt;
}

std::optional<std::string> findBridge(const std::string& resourceDir) {
    std::vector<fs::path> candidates{fs::path(resourceDir) / "agent-bridge/bridge.mjs"};
#ifdef GRAPHITE_SOURCE_DIR
    // A resource folder named in the environment is used alone, so a scripted
    // run with a stand-in bridge can never reach the real one.
    if (!std::getenv("GRAPHITE_RESOURCE_DIR"))
        candidates.push_back(fs::path(GRAPHITE_SOURCE_DIR) / "agent-bridge/bridge.mjs");
#endif
    for (const auto& c : candidates) {
        std::error_code ec;
        if (fs::is_regular_file(c, ec)) {
            // The bridge needs its packages installed next to it.
            if (fs::is_directory(c.parent_path() / "node_modules/@anthropic-ai/claude-agent-sdk", ec))
                return fs::canonical(c, ec).string();
        }
    }
    return std::nullopt;
}

} // namespace

void prefetchShellPath() {
    std::call_once(g_once, [] { g_shellPath = std::async(std::launch::async, queryShellPath).share(); });
}

std::optional<Runtime> resolveRuntime(const std::string& nodeOverride, const std::string& resourceDir,
                                      std::string* error) {
    std::string path = shellPath();
    if (path.empty()) {
        const char* inherited = std::getenv("PATH");
        path = inherited ? inherited : "/usr/bin:/bin:/usr/sbin:/sbin";
    }

    const auto node = findNode(nodeOverride, path);
    if (!node) {
        if (error)
            *error = nodeOverride.empty()
                         ? "Node.js 20 or later is needed to run the agent. Install it, or set its location in Settings."
                         : "The Node.js path in Settings doesn't point to a program: " + nodeOverride;
        return std::nullopt;
    }
    const auto bridge = findBridge(resourceDir);
    if (!bridge) {
        if (error) *error = "The agent runtime is missing or not installed. Run 'npm install' in agent-bridge.";
        return std::nullopt;
    }

    Runtime rt;
    rt.node = *node;
    rt.bridge = *bridge;
    // Make sure the node that runs the bridge is also first on PATH for the agent.
    const std::string nodeDir = fs::path(*node).parent_path().string();
    const std::string fullPath = nodeDir + ":" + path;
    bool hasPath = false;
    for (char** e = environ; e && *e; ++e) {
        std::string entry = *e;
        if (entry.rfind("PATH=", 0) == 0) {
            entry = "PATH=" + fullPath;
            hasPath = true;
        }
        rt.env.push_back(std::move(entry));
    }
    if (!hasPath) rt.env.push_back("PATH=" + fullPath);
    return rt;
}

} // namespace graphite::agent
