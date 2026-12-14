add_library(graphite_agent STATIC
    AgentProcess.cpp
    AgentSession.cpp
    Environment.cpp
)
target_include_directories(graphite_agent PUBLIC ${PROJECT_SOURCE_DIR}/src)
target_link_libraries(graphite_agent PUBLIC graphite_core nlohmann_json)
# Debug builds can find the bridge in the source tree. Other builds leave the
# path out, so a shipped binary carries no trace of the machine it was built on.
target_compile_definitions(graphite_agent PRIVATE $<$<CONFIG:Debug>:GRAPHITE_SOURCE_DIR="${PROJECT_SOURCE_DIR}">)
graphite_warnings(graphite_agent)
