# Rawfuse.app: a SwiftUI and Metal front for the rawfuse program, which it carries inside.
if(CMAKE_GENERATOR MATCHES "Makefiles")
    message(FATAL_ERROR "The Mac app is written in Swift, which CMake builds only with -G Ninja or -G Xcode")
endif()
# CMake passes the oldest macOS to support only to the C++ compiler.
if(CMAKE_OSX_DEPLOYMENT_TARGET AND NOT CMAKE_Swift_COMPILER_TARGET)
    set(CMAKE_Swift_COMPILER_TARGET "${CMAKE_SYSTEM_PROCESSOR}-apple-macosx${CMAKE_OSX_DEPLOYMENT_TARGET}")
endif()
enable_language(Swift)
set(CMAKE_Swift_LANGUAGE_VERSION 5)

add_library(rawfuse_bridge STATIC Bridge.cpp)
target_compile_features(rawfuse_bridge PRIVATE cxx_std_17)
target_link_libraries(rawfuse_bridge PRIVATE OpenImageIO::OpenImageIO OpenEXR::OpenEXR)

function(rawfuse_swift target)
    target_compile_options(${target} PRIVATE "SHELL:-import-objc-header ${CMAKE_CURRENT_SOURCE_DIR}/Bridge.h")
    target_link_libraries(${target} PRIVATE rawfuse_bridge)
endfunction()

# All but the start of the app, for the tests too.
set(sources LoadedImage.swift Report.swift FuseSetup.swift Tool.swift Mask.swift ChartGrid.swift ChartMemory.swift Renderer.swift
    Stacks.swift AppModel.swift Canvas.swift ContentView.swift FusePanel.swift InspectPanel.swift MaskPanel.swift ColourPanel.swift)

# Homebrew's libraries run only on the macOS they were built on, or newer.
execute_process(COMMAND sw_vers -productVersion OUTPUT_VARIABLE RAWFUSE_MACOS OUTPUT_STRIP_TRAILING_WHITESPACE)
if(CMAKE_OSX_DEPLOYMENT_TARGET)
    set(RAWFUSE_MACOS ${CMAKE_OSX_DEPLOYMENT_TARGET})
endif()
string(REGEX MATCH "^[0-9]+" RAWFUSE_MACOS "${RAWFUSE_MACOS}")

add_executable(Rawfuse MACOSX_BUNDLE ${sources} App.swift)
target_compile_options(Rawfuse PRIVATE -parse-as-library)
rawfuse_swift(Rawfuse)
set_target_properties(Rawfuse PROPERTIES MACOSX_BUNDLE_INFO_PLIST ${CMAKE_CURRENT_SOURCE_DIR}/Info.plist.in
    RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR})
set_property(TARGET Rawfuse PROPERTY LINK_DEPENDS ${CMAKE_CURRENT_SOURCE_DIR}/Bridge.h)

# Completes the bundle whenever the app, the program inside it or a resource changes.
set(contents "$<TARGET_BUNDLE_CONTENT_DIR:Rawfuse>")
set(resources ${PROJECT_SOURCE_DIR}/tools/colorchecker.py ${CMAKE_CURRENT_SOURCE_DIR}/AppIcon.icns)
add_custom_command(OUTPUT bundle.stamp
    COMMAND ${CMAKE_COMMAND} -E rm -f "${contents}/MacOS/Rawfuse.d"  # Left by the Swift compiler
    COMMAND ${CMAKE_COMMAND} -E make_directory "${contents}/Helpers" "${contents}/Resources"
    COMMAND ${CMAKE_COMMAND} -E copy $<TARGET_FILE:rawfuse> "${contents}/Helpers/rawfuse"
    COMMAND ${CMAKE_COMMAND} -E copy ${resources} "${contents}/Resources"
    COMMAND codesign --force --sign - "${contents}/Helpers/rawfuse"
    COMMAND codesign --force --sign - "$<TARGET_BUNDLE_DIR:Rawfuse>"
    COMMAND ${CMAKE_COMMAND} -E touch bundle.stamp
    DEPENDS Rawfuse rawfuse ${resources} VERBATIM)
add_custom_target(rawfuse_bundle ALL DEPENDS bundle.stamp)
install(DIRECTORY "$<TARGET_BUNDLE_DIR:Rawfuse>" DESTINATION Applications USE_SOURCE_PERMISSIONS)

if(BUILD_TESTING)
    add_executable(rawfuse_mac_tests ${sources} tests/main.swift)
    rawfuse_swift(rawfuse_mac_tests)
    add_test(NAME mac_app COMMAND Python3::Interpreter
        ${CMAKE_CURRENT_SOURCE_DIR}/tests/check.py $<TARGET_FILE:rawfuse_mac_tests> $<TARGET_FILE:rawfuse>)
endif()
