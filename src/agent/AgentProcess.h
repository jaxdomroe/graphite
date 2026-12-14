#pragma once

#include <atomic>
#include <deque>
#include <functional>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include <json.hpp>

namespace graphite::agent {

// A child process speaking JSON lines over stdin/stdout. Output is read on
// background threads and queued; the UI thread drains it once per frame.
class AgentProcess {
public:
    using Wake = std::function<void()>;

    AgentProcess() = default;
    ~AgentProcess();
    AgentProcess(const AgentProcess&) = delete;
    AgentProcess& operator=(const AgentProcess&) = delete;

    // `env` entries are "NAME=value". `wake` is called from reader threads
    // whenever new output is queued.
    bool start(const std::string& executable, const std::vector<std::string>& args,
               const std::vector<std::string>& env, const std::string& cwd, Wake wake, std::string* error);
    bool running() const { return alive_.load(); }
    bool send(const nlohmann::json& message);

    // Messages received since the last call. A process that exits produces a
    // final {"t":"exit","code":N} message.
    std::vector<nlohmann::json> drain();
    // Recent diagnostic output (stderr), newest last.
    std::vector<std::string> recentLog() const;

    // Closes stdin, then terminates the process group if it lingers.
    void terminate();

private:
    void readStdout();
    void readStderr();

    pid_t pid_ = -1;
    int stdin_ = -1;
    int stdout_ = -1;
    int stderr_ = -1;
    std::thread outThread_;
    std::thread errThread_;
    std::atomic<bool> alive_{false};
    Wake wake_;

    mutable std::mutex mutex_;
    std::deque<nlohmann::json> messages_;
    std::deque<std::string> log_;
};

} // namespace graphite::agent
