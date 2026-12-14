# The macOS app: a Swift front end over the C interface to the core.

file(GLOB_RECURSE GRAPHITE_KIT_SOURCES CONFIGURE_DEPENDS ${CMAKE_CURRENT_SOURCE_DIR}/Kit/*.swift)

# Everything but the entry point, so tests can link it.
add_library(GraphiteKit STATIC ${GRAPHITE_KIT_SOURCES})
set_target_properties(GraphiteKit PROPERTIES
    Swift_MODULE_NAME GraphiteKit
    Swift_LANGUAGE_VERSION 5
)
target_link_libraries(GraphiteKit PUBLIC graphite_capi)
# Debug builds let the app tests reach internal code through @testable import.
target_compile_options(GraphiteKit PRIVATE $<$<AND:$<COMPILE_LANGUAGE:Swift>,$<CONFIG:Debug>>:-enable-testing>)

# The executable is linked on its own and then copied into the bundle, so the
# linker's side files (debug symbols) stay out of the app.
add_executable(graphite_app Main/main.c)
set_target_properties(graphite_app PROPERTIES
    OUTPUT_NAME Graphite
    RUNTIME_OUTPUT_DIRECTORY ${CMAKE_CURRENT_BINARY_DIR}/bin
)
target_link_libraries(graphite_app PRIVATE GraphiteKit)

set(MACOSX_BUNDLE_EXECUTABLE_NAME Graphite)
set(MACOSX_BUNDLE_GUI_IDENTIFIER app.graphite.Graphite)
set(MACOSX_BUNDLE_SHORT_VERSION_STRING ${PROJECT_VERSION})
set(MACOSX_BUNDLE_BUNDLE_VERSION ${PROJECT_VERSION})
set(MACOSX_BUNDLE_COPYRIGHT "Graphite")
configure_file(${PROJECT_SOURCE_DIR}/resources/macos/Info.plist.in ${CMAKE_CURRENT_BINARY_DIR}/Info.plist)

set(GRAPHITE_APP ${CMAKE_CURRENT_BINARY_DIR}/Graphite.app)
set(GRAPHITE_ICON ${PROJECT_SOURCE_DIR}/resources/macos/Graphite.icns)
add_custom_command(
    OUTPUT ${GRAPHITE_APP}/Contents/MacOS/Graphite
    COMMAND ${CMAKE_COMMAND} -E make_directory ${GRAPHITE_APP}/Contents/MacOS ${GRAPHITE_APP}/Contents/Resources
    COMMAND ${CMAKE_COMMAND} -E copy $<TARGET_FILE:graphite_app> ${GRAPHITE_APP}/Contents/MacOS/Graphite
    COMMAND ${CMAKE_COMMAND} -E copy ${CMAKE_CURRENT_BINARY_DIR}/Info.plist ${GRAPHITE_APP}/Contents/Info.plist
    COMMAND ${CMAKE_COMMAND} -E copy ${GRAPHITE_ICON} ${GRAPHITE_APP}/Contents/Resources/Graphite.icns
    COMMAND /usr/bin/codesign --force --sign - ${GRAPHITE_APP}
    DEPENDS graphite_app ${CMAKE_CURRENT_BINARY_DIR}/Info.plist ${GRAPHITE_ICON}
    COMMENT "Assembling Graphite.app"
    VERBATIM
)
add_custom_target(Graphite ALL DEPENDS ${GRAPHITE_APP}/Contents/MacOS/Graphite)
