#pragma once

#include <optional>
#include <string>
#include <vector>

namespace graphite::agent {

// Where the agent runtime lives and the environment it needs.
//
// Apps started from the Dock do not see the PATH the person set up in their
// shell, so tools the agent runs (compilers, package managers, node itself)
// would be missing. The login shell is asked once for its PATH, in the
// background, so the agent sees what a terminal would.
struct Runtime {
    std::string node;              // absolute path to node
    std::string bridge;            // absolute path to bridge.mjs
    std::vector<std::string> env;  // full environment for the bridge, NAME=value
};

// Starts looking up the login shell's PATH on a background thread.
void prefetchShellPath();

// Resolves the runtime. `nodeOverride` comes from settings (may be empty);
// `resourceDir` is the app's bundled resources. Returns an explanation in
// `error` when something is missing.
std::optional<Runtime> resolveRuntime(const std::string& nodeOverride, const std::string& resourceDir,
                                      std::string* error);

} // namespace graphite::agent
