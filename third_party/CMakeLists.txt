# Vendored dependencies. Kept as plain targets so the app builds offline and
# reproducibly.

add_library(nlohmann_json INTERFACE)
target_include_directories(nlohmann_json SYSTEM INTERFACE ${CMAKE_CURRENT_SOURCE_DIR}/json)
