#include "core/Category.h"

#include <cctype>

namespace graphite {

namespace {

// Hues are spread around the wheel so adjacent categories never read as the
// same color, with lightness tuned for contrast on a dark canvas.
constexpr std::array<CategoryInfo, kCategoryCount> kCategories{{
    {Category::General, "general", "General", "Unclassified component", Color::hex(0x8A9099)},
    {Category::Interface, "interface", "Interface", "Screens, UI and user-facing surfaces", Color::hex(0x4C8DFF)},
    {Category::Service, "service", "Service", "APIs, servers and backend endpoints", Color::hex(0x7C6CFF)},
    {Category::Logic, "logic", "Logic", "Core logic, engines and algorithms", Color::hex(0x2CC9B9)},
    {Category::Data, "data", "Data", "Databases, models, storage and caches", Color::hex(0xF2B13C)},
    {Category::AI, "ai", "AI", "Models, agents, prompts and ML", Color::hex(0xC26BFF)},
    {Category::Integration, "integration", "Integration", "Third-party services, SDKs and webhooks", Color::hex(0xFF5FAE)},
    {Category::Security, "security", "Security", "Auth, permissions, secrets and encryption", Color::hex(0xFF5B5B)},
    {Category::Messaging, "messaging", "Messaging", "Queues, events, notifications and realtime", Color::hex(0xFF8A3D)},
    {Category::Infrastructure, "infrastructure", "Infrastructure", "Deploy, CI/CD, cloud and monitoring", Color::hex(0x7FA3C4)},
    {Category::Testing, "testing", "Testing", "Tests, QA, validation and benchmarks", Color::hex(0x3CCF78)},
    {Category::Design, "design", "Design", "Visual design, content, copy and media", Color::hex(0xE6D14A)},
    {Category::Planning, "planning", "Planning", "Research, docs, requirements and milestones", Color::hex(0xB9A88C)},
}};

bool equalsIgnoreCase(std::string_view a, std::string_view b) {
    if (a.size() != b.size()) return false;
    for (std::size_t i = 0; i < a.size(); ++i) {
        if (std::tolower(static_cast<unsigned char>(a[i])) != std::tolower(static_cast<unsigned char>(b[i])))
            return false;
    }
    return true;
}

} // namespace

const CategoryInfo& categoryInfo(Category c) {
    const auto i = static_cast<std::size_t>(c);
    return kCategories[i < kCategoryCount ? i : 0];
}

const std::array<CategoryInfo, kCategoryCount>& allCategories() { return kCategories; }

std::optional<Category> categoryFromKey(std::string_view key) {
    for (const auto& info : kCategories) {
        if (equalsIgnoreCase(info.key, key) || equalsIgnoreCase(info.label, key)) return info.category;
    }
    return std::nullopt;
}

} // namespace graphite
