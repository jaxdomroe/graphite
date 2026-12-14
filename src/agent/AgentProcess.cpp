#include "agent/AgentProcess.h"

#include <cerrno>
#include <csignal>
#include <cstring>
#include <fcntl.h>
#include <spawn.h>
#include <sys/wait.h>
#include <unistd.h>

namespace graphite::agent {

namespace {

constexpr std::size_t kMaxLogLines = 200;

bool makePipe(int fds[2]) {
    if (::pipe(fds) != 0) return false;
    ::fcntl(fds[0], F_SETFD, FD_CLOEXEC);
    ::fcntl(fds[1], F_SETFD, FD_CLOEXEC);
    return true;
}

void closeFd(int& fd) {
    if (fd >= 0) ::close(fd);
    fd = -1;
}

} // namespace

AgentProcess::~AgentProcess() { terminate(); }

bool AgentProcess::start(const std::string& executable, const std::vector<std::string>& args,
                         const std::vector<std::string>& env, const std::string& cwd, Wake wake, std::string* error) {
    terminate();
    // Writing to a process that has died must not kill the app.
    ::signal(SIGPIPE, SIG_IGN);

    int in[2], out[2], err[2];
    if (!makePipe(in) || !makePipe(out) || !makePipe(err)) {
        if (error) *error = std::string("Couldn't create pipes: ") + std::strerror(errno);
        return false;
    }

    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, in[0], STDIN_FILENO);
    posix_spawn_file_actions_adddup2(&actions, out[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&actions, err[1], STDERR_FILENO);
    if (!cwd.empty()) posix_spawn_file_actions_addchdir_np(&actions, cwd.c_str());

    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    // Own process group, so everything the agent starts can be stopped together;
    // and no file descriptors leak into the child beyond the three above.
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT);
    posix_spawnattr_setpgroup(&attr, 0);

    std::vector<char*> argv;
    argv.push_back(const_cast<char*>(executable.c_str()));
    for (const auto& a : args) argv.push_back(const_cast<char*>(a.c_str()));
    argv.push_back(nullptr);
    std::vector<char*> envp;
    for (const auto& e : env) envp.push_back(const_cast<char*>(e.c_str()));
    envp.push_back(nullptr);

    pid_t pid = -1;
    const int rc = ::posix_spawn(&pid, executable.c_str(), &actions, &attr, argv.data(), envp.data());
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attr);
    ::close(in[0]);
    ::close(out[1]);
    ::close(err[1]);
    if (rc != 0) {
        ::close(in[1]);
        ::close(out[0]);
        ::close(err[0]);
        if (error) *error = "Couldn't start " + executable + ": " + std::strerror(rc);
        return false;
    }

    pid_ = pid;
    stdin_ = in[1];
    stdout_ = out[0];
    stderr_ = err[0];
    wake_ = std::move(wake);
    {
        std::lock_guard lock(mutex_);
        messages_.clear();
        log_.clear();
    }
    alive_ = true;
    outThread_ = std::thread([this] { readStdout(); });
    errThread_ = std::thread([this] { readStderr(); });
    return true;
}

bool AgentProcess::send(const nlohmann::json& message) {
    if (!alive_ || stdin_ < 0) return false;
    std::string line = message.dump(-1, ' ', false, nlohmann::json::error_handler_t::replace);
    line.push_back('\n');
    const char* p = line.data();
    std::size_t left = line.size();
    while (left > 0) {
        const ssize_t n = ::write(stdin_, p, left);
        if (n < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        p += n;
        left -= static_cast<std::size_t>(n);
    }
    return true;
}

std::vector<nlohmann::json> AgentProcess::drain() {
    std::lock_guard lock(mutex_);
    std::vector<nlohmann::json> out(std::make_move_iterator(messages_.begin()), std::make_move_iterator(messages_.end()));
    messages_.clear();
    return out;
}

std::vector<std::string> AgentProcess::recentLog() const {
    std::lock_guard lock(mutex_);
    return {log_.begin(), log_.end()};
}

void AgentProcess::readStdout() {
    std::string buffer;
    char chunk[16384];
    for (;;) {
        const ssize_t n = ::read(stdout_, chunk, sizeof chunk);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
        buffer.append(chunk, static_cast<std::size_t>(n));
        std::size_t start = 0, nl;
        bool any = false;
        while ((nl = buffer.find('\n', start)) != std::string::npos) {
            std::string_view line(buffer.data() + start, nl - start);
            start = nl + 1;
            if (line.empty()) continue;
            auto parsed = nlohmann::json::parse(line, nullptr, false);
            std::lock_guard lock(mutex_);
            if (parsed.is_object()) {
                messages_.push_back(std::move(parsed));
                any = true;
            } else {
                log_.emplace_back(line);
                if (log_.size() > kMaxLogLines) log_.pop_front();
            }
        }
        buffer.erase(0, start);
        if (any && wake_) wake_();
    }

    int status = 0;
    int code = -1;
    if (pid_ > 0 && ::waitpid(pid_, &status, 0) == pid_) {
        if (WIFEXITED(status)) code = WEXITSTATUS(status);
        else if (WIFSIGNALED(status)) code = 128 + WTERMSIG(status);
    }
    alive_ = false;
    {
        std::lock_guard lock(mutex_);
        messages_.push_back({{"t", "exit"}, {"code", code}});
    }
    if (wake_) wake_();
}

void AgentProcess::readStderr() {
    std::string buffer;
    char chunk[4096];
    for (;;) {
        const ssize_t n = ::read(stderr_, chunk, sizeof chunk);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) break;
        buffer.append(chunk, static_cast<std::size_t>(n));
        std::size_t start = 0, nl;
        std::lock_guard lock(mutex_);
        while ((nl = buffer.find('\n', start)) != std::string::npos) {
            if (nl > start) log_.emplace_back(buffer.substr(start, nl - start));
            if (log_.size() > kMaxLogLines) log_.pop_front();
            start = nl + 1;
        }
        buffer.erase(0, start);
    }
}

void AgentProcess::terminate() {
    if (pid_ > 0) {
        // Closing stdin asks the bridge to stop its run and exit by itself.
        closeFd(stdin_);
        for (int i = 0; i < 30 && alive_; ++i) ::usleep(10000);
        if (alive_) ::kill(-pid_, SIGTERM);
        for (int i = 0; i < 50 && alive_; ++i) ::usleep(10000);
        // Also ends anything the agent left running in its process group,
        // which would otherwise keep the output pipes open.
        ::kill(-pid_, SIGKILL);
    }
    if (outThread_.joinable()) outThread_.join();
    if (errThread_.joinable()) errThread_.join();
    closeFd(stdin_);
    closeFd(stdout_);
    closeFd(stderr_);
    pid_ = -1;
    alive_ = false;
}

} // namespace graphite::agent
