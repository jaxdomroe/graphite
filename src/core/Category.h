#pragma once

#include <array>
#include <optional>
#include <string_view>

#include "core/Types.h"

namespace graphite {

// The functional role of a card. Drives its color and tells the agent what
// kind of component it is looking at. Deliberately broad so that graphs for
// non-software projects (a film, a product launch, a course) classify well.
enum class Category : std::uint8_t {
    General = 0,
    Interface,      // screens, UI components, frontends, user-facing surfaces
    Service,        // APIs, servers, endpoints, backends, controllers
    Logic,          // core domain logic, engines, algorithms, state machines
    Data,           // databases, schemas, models, storage, caches
    AI,             // models, agents, prompts, embeddings, ML pipelines
    Integration,    // third-party services, SDKs, webhooks, payments
    Security,       // auth, permissions, secrets, encryption, compliance
    Messaging,      // queues, events, notifications, email, realtime
    Infrastructure, // deploy, CI/CD, cloud, containers, monitoring
    Testing,        // tests, QA, validation, benchmarks
    Design,         // visual design, content, copy, branding, media
    Planning,       // research, docs, milestones, requirements, decisions
    Count
};

inline constexpr std::size_t kCategoryCount = static_cast<std::size_t>(Category::Count);

struct CategoryInfo {
    Category category;
    std::string_view key;      // stable identifier used in files and agent tools
    std::string_view label;    // human-readable name
    std::string_view summary;  // one-line description, shown in pickers
    Color color;               // accent color on dark backgrounds
};

const CategoryInfo& categoryInfo(Category c);
const std::array<CategoryInfo, kCategoryCount>& allCategories();
std::optional<Category> categoryFromKey(std::string_view key);

} // namespace graphite
