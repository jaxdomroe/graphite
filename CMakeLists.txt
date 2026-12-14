# 3.29 compiles Swift a module at a time (policy CMP0157), which the app needs.
cmake_minimum_required(VERSION 3.29)

# Must precede project() to take effect.
set(CMAKE_OSX_DEPLOYMENT_TARGET "14.0" CACHE STRING "Minimum macOS version")

project(Graphite
    VERSION 0.1.0
    DESCRIPTION "Visual architecture graphs, built by an AI agent"
    LANGUAGES C CXX Swift)

set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)
set(CMAKE_EXPORT_COMPILE_COMMANDS ON)

if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE RelWithDebInfo CACHE STRING "" FORCE)
endif()

option(GRAPHITE_BUILD_TESTS "Build unit tests" ON)

include(cmake/Warnings.cmake)
add_subdirectory(third_party)
add_subdirectory(src/core)
add_subdirectory(src/agent)
add_subdirectory(src/document)
add_subdirectory(src/capi)
if(EXISTS ${PROJECT_SOURCE_DIR}/src/app/CMakeLists.txt)
    add_subdirectory(src/app)
endif()

if(GRAPHITE_BUILD_TESTS)
    enable_testing()
    add_subdirectory(tests)
endif()
