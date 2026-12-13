add_executable(graphite_tests core_tests.cpp)
target_link_libraries(graphite_tests PRIVATE graphite_core)
graphite_warnings(graphite_tests)
add_test(NAME core COMMAND graphite_tests)
