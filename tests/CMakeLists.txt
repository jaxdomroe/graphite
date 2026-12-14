add_executable(graphite_tests core_tests.cpp)
target_link_libraries(graphite_tests PRIVATE graphite_core)
graphite_warnings(graphite_tests)
add_test(NAME core COMMAND graphite_tests)

add_executable(graphite_document_tests document_tests.cpp)
target_link_libraries(graphite_document_tests PRIVATE graphite_capi)
target_compile_definitions(graphite_document_tests PRIVATE GRAPHITE_TESTS_DIR="${CMAKE_CURRENT_SOURCE_DIR}")
graphite_warnings(graphite_document_tests)
add_test(NAME document COMMAND graphite_document_tests)

# The app tests need the Debug build of GraphiteKit (see src/app).
if(TARGET GraphiteKit AND CMAKE_BUILD_TYPE STREQUAL "Debug")
    add_executable(graphite_app_tests app/main.swift)
    set_target_properties(graphite_app_tests PROPERTIES Swift_LANGUAGE_VERSION 5)
    target_link_libraries(graphite_app_tests PRIVATE GraphiteKit)
    add_test(NAME app COMMAND graphite_app_tests ${PROJECT_SOURCE_DIR}/docs/SHORTCUTS.md)
endif()
