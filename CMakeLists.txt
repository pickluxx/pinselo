cmake_minimum_required(VERSION 3.21)

# Müssen vor project() stehen.
set(CMAKE_OSX_ARCHITECTURES "arm64;x86_64" CACHE STRING "Zielarchitekturen")
set(CMAKE_OSX_DEPLOYMENT_TARGET "12.0" CACHE STRING "Minimale macOS-Version")

project(PinseloPlugin VERSION 1.0.0 LANGUAGES CXX)

if(NOT APPLE)
    message(FATAL_ERROR "Dieses Plugin wird nur unter macOS gebaut.")
endif()
if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE Release CACHE STRING "" FORCE)
endif()

set(PHOTOSHOP_SDK_ROOT "" CACHE PATH "Ordner des Adobe Photoshop C++ SDK (enthält pluginsdk/ oder photoshopapi/)")
option(PINSELO_TEST_STUB "Nur für Tests: Ersatz-Header statt Adobe-SDK. Ergebnis läuft NICHT in Photoshop." OFF)

# ---- SDK-Pfade ---------------------------------------------------------------
if(PINSELO_TEST_STUB)
    set(SDK_INCLUDES "${CMAKE_SOURCE_DIR}/tests/sdk_stub")
    set(SDK_REZ_INCLUDES "${CMAKE_SOURCE_DIR}/tests/sdk_stub")
else()
    if(NOT PHOTOSHOP_SDK_ROOT)
        message(FATAL_ERROR "Bitte -DPHOTOSHOP_SDK_ROOT=/pfad/zum/adobe_photoshop_sdk angeben.")
    endif()
    # Je nach SDK-Version liegen die Ordner direkt im Wurzelordner oder unter pluginsdk/.
    set(SDK_BASE "")
    foreach(candidate "${PHOTOSHOP_SDK_ROOT}/pluginsdk" "${PHOTOSHOP_SDK_ROOT}")
        if(EXISTS "${candidate}/photoshopapi/photoshop/PIFilter.h")
            set(SDK_BASE "${candidate}")
            break()
        endif()
    endforeach()
    if(NOT SDK_BASE)
        message(FATAL_ERROR "photoshopapi/photoshop/PIFilter.h nicht gefunden unter: ${PHOTOSHOP_SDK_ROOT}")
    endif()
    set(SDK_INCLUDES
        "${SDK_BASE}/photoshopapi/photoshop"
        "${SDK_BASE}/photoshopapi/pica_sp"
        "${SDK_BASE}/samplecode/common/includes")
    set(SDK_REZ_INCLUDES
        "${SDK_BASE}/photoshopapi/resources"
        "${SDK_BASE}/photoshopapi/photoshop"
        "${SDK_BASE}/samplecode/common/includes")
endif()

# ---- Bundle ------------------------------------------------------------------
add_library(PinseloPlugin MODULE
    plugin/PinseloPlugin.cpp
    plugin/ImageIOBridge.cpp)
target_compile_features(PinseloPlugin PRIVATE cxx_std_17)
target_include_directories(PinseloPlugin PRIVATE plugin)
target_include_directories(PinseloPlugin SYSTEM PRIVATE ${SDK_INCLUDES})
target_compile_definitions(PinseloPlugin PRIVATE __PIMac__=1 Macintosh=1)
target_compile_options(PinseloPlugin PRIVATE -Wall -Wextra -Wno-four-char-constants -Wno-deprecated-declarations)
target_link_libraries(PinseloPlugin PRIVATE
    "-framework CoreFoundation" "-framework CoreGraphics" "-framework ImageIO")
configure_file(plugin/resources/Info.plist.in "${CMAKE_BINARY_DIR}/Info.plist" @ONLY)
set_target_properties(PinseloPlugin PROPERTIES
    BUNDLE TRUE
    BUNDLE_EXTENSION "plugin"
    MACOSX_BUNDLE_INFO_PLIST "${CMAKE_BINARY_DIR}/Info.plist"
    CXX_VISIBILITY_PRESET hidden
    VISIBILITY_INLINES_HIDDEN ON
    XCODE_ATTRIBUTE_CODE_SIGNING_ALLOWED "NO")   # signiert wird unten, nach dem Rez-Schritt

# ---- Rez: PiPL/aete -> PinseloPlugin.rsrc (Data Fork) -------------------------
find_program(REZ_EXECUTABLE Rez HINTS /Library/Developer/CommandLineTools/usr/bin
             /Applications/Xcode.app/Contents/Developer/usr/bin REQUIRED)
execute_process(COMMAND xcrun --sdk macosx --show-sdk-path
    OUTPUT_VARIABLE MACOS_SDK OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)

set(REZ_INCLUDE_FLAGS -i "${CMAKE_SOURCE_DIR}/plugin")
foreach(dir IN LISTS SDK_REZ_INCLUDES)
    list(APPEND REZ_INCLUDE_FLAGS -i "${dir}")
endforeach()
set(RSRC "${CMAKE_BINARY_DIR}/PinseloPlugin.rsrc")
add_custom_command(
    OUTPUT "${RSRC}"
    COMMAND "${REZ_EXECUTABLE}" -useDF -isysroot "${MACOS_SDK}" -F Carbon
            -d __PIMac__=1 -d Macintosh=1 ${REZ_INCLUDE_FLAGS}
            -o "${RSRC}" "${CMAKE_SOURCE_DIR}/plugin/PinseloPlugin.r"
    DEPENDS plugin/PinseloPlugin.r plugin/PluginTerminology.h
    COMMENT "Rez: PinseloPlugin.rsrc"
    VERBATIM)
add_custom_target(PluginResources DEPENDS "${RSRC}")
add_dependencies(PinseloPlugin PluginResources)

# Der Ressourcenname muss dem Namen des ausführbaren Codes entsprechen.
add_custom_command(TARGET PinseloPlugin POST_BUILD
    COMMAND ${CMAKE_COMMAND} -E make_directory "$<TARGET_BUNDLE_CONTENT_DIR:PinseloPlugin>/Resources"
    COMMAND ${CMAKE_COMMAND} -E copy "${RSRC}" "$<TARGET_BUNDLE_CONTENT_DIR:PinseloPlugin>/Resources/PinseloPlugin.rsrc"
    COMMAND ${CMAKE_COMMAND} -E copy "${CMAKE_SOURCE_DIR}/plugin/resources/PkgInfo" "$<TARGET_BUNDLE_CONTENT_DIR:PinseloPlugin>/PkgInfo"
    COMMAND xattr -cr "$<TARGET_BUNDLE_DIR:PinseloPlugin>"
    COMMAND codesign --force --deep --sign - "$<TARGET_BUNDLE_DIR:PinseloPlugin>"
    COMMENT "Ressourcen kopieren und ad hoc signieren"
    VERBATIM)

# ---- Tests (ohne Photoshop) ----------------------------------------------------
if(PINSELO_TEST_STUB)
    add_executable(mock_host tests/mock_host.cpp plugin/ImageIOBridge.cpp)
    target_compile_features(mock_host PRIVATE cxx_std_17)
    target_include_directories(mock_host PRIVATE plugin tests/sdk_stub)
    target_compile_options(mock_host PRIVATE -Wall -Wextra -Wno-four-char-constants)
    target_link_libraries(mock_host PRIVATE
        "-framework CoreFoundation" "-framework CoreGraphics" "-framework ImageIO")
endif()
