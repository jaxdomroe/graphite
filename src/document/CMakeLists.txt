# Document: an open graph with undo, proposal review and its agent
# conversation. No UI or platform dependencies.
add_library(graphite_document STATIC Document.cpp)
target_include_directories(graphite_document PUBLIC ${PROJECT_SOURCE_DIR}/src)
target_link_libraries(graphite_document PUBLIC graphite_core graphite_agent)
graphite_warnings(graphite_document)
