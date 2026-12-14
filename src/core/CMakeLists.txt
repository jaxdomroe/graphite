# Core: the document model. Pure C++, no UI or platform dependencies.
add_library(graphite_core STATIC
    Category.cpp
    Classifier.cpp
    Graph.cpp
    History.cpp
    Layout.cpp
    PlanText.cpp
    Serialization.cpp
    TextUtil.cpp)
target_include_directories(graphite_core PUBLIC ${PROJECT_SOURCE_DIR}/src)
target_link_libraries(graphite_core PUBLIC nlohmann_json)
graphite_warnings(graphite_core)
