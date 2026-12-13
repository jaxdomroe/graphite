# The C interface the Swift app is built on.
add_library(graphite_capi STATIC graphite_core.cpp)
target_include_directories(graphite_capi PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}/include)
target_link_libraries(graphite_capi PUBLIC graphite_document)
graphite_warnings(graphite_capi)
