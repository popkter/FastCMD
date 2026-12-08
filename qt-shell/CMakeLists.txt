cmake_minimum_required(VERSION 3.21)

project(fastcmd_qt LANGUAGES C CXX)

# Explicit qt6_wrap_cpp avoids AutoMoc libuv issues on hardened Windows hosts.
set(CMAKE_AUTOMOC OFF)
set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(Qt6 REQUIRED COMPONENTS Core Gui Widgets Qml Quick QuickControls2)

set(FASTCMD_FFI_INCLUDE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../crates/fastcmd-ffi/include")
set(FASTCMD_FFI_LIB_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../target/release" CACHE PATH "Directory containing fastcmd_ffi.dll.lib")

# 1. Bundled libvterm (exact native terminal emulator core)
set(LIBVTERM_DIR "${CMAKE_CURRENT_SOURCE_DIR}/terminal/third_party/libvterm")
add_library(fastcmd_libvterm STATIC
    "${LIBVTERM_DIR}/src/encoding.c"
    "${LIBVTERM_DIR}/src/keyboard.c"
    "${LIBVTERM_DIR}/src/mouse.c"
    "${LIBVTERM_DIR}/src/parser.c"
    "${LIBVTERM_DIR}/src/pen.c"
    "${LIBVTERM_DIR}/src/screen.c"
    "${LIBVTERM_DIR}/src/state.c"
    "${LIBVTERM_DIR}/src/unicode.c"
    "${LIBVTERM_DIR}/src/vterm.c"
)
target_include_directories(fastcmd_libvterm
    PUBLIC "${LIBVTERM_DIR}/include"
    PRIVATE "${LIBVTERM_DIR}/src"
)
target_compile_definitions(fastcmd_libvterm PRIVATE _CRT_SECURE_NO_WARNINGS)

# 2. All QObject headers needing MOC
set(QOBJECT_HEADERS
    src/rust_bridge.h
    terminal/terminalitem.h
    src/controllers/tool_list_model.h
    src/controllers/app_controller.h
    src/controllers/settings_controller.h
    src/controllers/plugin_controller.h
    src/controllers/update_controller.h
    src/controllers/developer_console_controller.h
    src/controllers/android_controller.h
    src/controllers/scrcpy_display_controller.h
    src/controllers/script_editor_controller.h
    src/controllers/preset_controller.h
    src/controllers/video_preview_controller.h
    src/controllers/floating_launcher_controller.h
    src/platform/window_chrome.h
    src/platform/desktop_backdrop.h
    src/platform/system_tray.h
    src/platform/single_instance.h
)

qt6_wrap_cpp(FASTCMD_MOC_SOURCES ${QOBJECT_HEADERS})
qt6_wrap_cpp(FASTCMD_SCRCPY_MOC src/platform/scrcpy_window_host.h)
qt6_wrap_cpp(FASTCMD_MOTION_MOC src/platform/ui_motion_preferences.h)

set(FASTCMD_CONTROLLER_SOURCES
    src/rust_bridge.cpp
    terminal/terminalitem.cpp
    src/controllers/tool_list_model.cpp
    src/controllers/app_controller.cpp
    src/controllers/settings_controller.cpp
    src/controllers/plugin_controller.cpp
    src/controllers/update_controller.cpp
    src/controllers/developer_console_controller.cpp
    src/controllers/android_controller.cpp
    src/controllers/scrcpy_display_controller.cpp
    src/controllers/script_editor_controller.cpp
    src/controllers/preset_controller.cpp
    src/controllers/video_preview_controller.cpp
    src/controllers/floating_launcher_controller.cpp
    src/platform/window_chrome.cpp
    src/platform/desktop_backdrop.cpp
    src/platform/system_tray.cpp
    src/platform/single_instance.cpp
    src/platform/scrcpy_window_host.cpp
    ${FASTCMD_SCRCPY_MOC}
    ${FASTCMD_MOC_SOURCES}
)

set(APP_SOURCES src/main.cpp src/platform/ui_motion_preferences.cpp ${FASTCMD_MOTION_MOC} ${FASTCMD_CONTROLLER_SOURCES})
set(APP_HEADERS "${FASTCMD_FFI_INCLUDE_DIR}/fastcmd_ffi.h")
foreach(_hdr IN LISTS QOBJECT_HEADERS)
    list(APPEND APP_HEADERS "${CMAKE_CURRENT_SOURCE_DIR}/${_hdr}")
endforeach()
list(APPEND APP_HEADERS
    "${CMAKE_CURRENT_SOURCE_DIR}/src/platform/scrcpy_window_host.h"
    "${CMAKE_CURRENT_SOURCE_DIR}/src/platform/ui_motion_preferences.h"
)

# Chinese-locale MSVC emits /showIncludes in CP936 while CMake writes rules.ninja
# in UTF-8, causing Ninja to miss header edits. Track project headers explicitly
# so header layout changes always rebuild main.cpp and every controller cleanly.
set_source_files_properties(${APP_SOURCES} PROPERTIES OBJECT_DEPENDS "${APP_HEADERS}")

if(WIN32)
    list(APPEND APP_SOURCES app.rc)
endif()

add_executable(fastcmd WIN32 ${APP_SOURCES})

target_include_directories(fastcmd PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/src"
    "${CMAKE_CURRENT_SOURCE_DIR}/terminal"
    "${LIBVTERM_DIR}/include"
    "${FASTCMD_FFI_INCLUDE_DIR}"
)

target_compile_definitions(fastcmd PRIVATE
    FASTCMD_TERMINAL_LIBRARY
    _CRT_SECURE_NO_WARNINGS
    UNICODE
    _UNICODE
    NOMINMAX
)

if(MSVC)
    target_compile_options(fastcmd PRIVATE /utf-8 /W3)
endif()

find_library(FASTCMD_FFI_LIB
    NAMES fastcmd_ffi.dll fastcmd_ffi
    PATHS "${FASTCMD_FFI_LIB_DIR}"
    NO_DEFAULT_PATH
    REQUIRED
)

target_link_libraries(fastcmd PRIVATE
    Qt6::Core
    Qt6::Gui
    Qt6::Widgets
    Qt6::Qml
    Qt6::Quick
    Qt6::QuickControls2
    fastcmd_libvterm
    "${FASTCMD_FFI_LIB}"
)

if(WIN32)
    target_link_libraries(fastcmd PRIVATE
        dwmapi
        user32
        shell32
        gdi32
        uxtheme
        ole32
        winmm
    )
endif()

include(CTest)
if(WIN32 AND BUILD_TESTING)
    set(FASTCMD_SCRIPT_EDITOR_MOC ${FASTCMD_MOC_SOURCES})
    list(FILTER FASTCMD_SCRIPT_EDITOR_MOC INCLUDE REGEX "moc_script_editor_controller\\.cpp$")
    add_executable(script_editor_test
        tests/script_editor_test.cpp
        src/controllers/script_editor_controller.cpp
        ${FASTCMD_SCRIPT_EDITOR_MOC}
    )
    target_include_directories(script_editor_test PRIVATE src)
    target_compile_definitions(script_editor_test PRIVATE UNICODE _UNICODE NOMINMAX)
    if(MSVC)
        target_compile_options(script_editor_test PRIVATE /utf-8)
    endif()
    target_link_libraries(script_editor_test PRIVATE Qt6::Core Qt6::Gui Qt6::Qml Qt6::Quick)
    add_test(NAME script_editor_test COMMAND script_editor_test)
    set_tests_properties(script_editor_test PROPERTIES TIMEOUT 30
        ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_FORCE_STDERR_LOGGING=1"
        ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>")
    if(CMAKE_VERSION VERSION_LESS 3.22)
        string(REPLACE ";" "\\;" inherited_path "$ENV{PATH}")
        set_property(TEST script_editor_test APPEND PROPERTY ENVIRONMENT
            "PATH=$<TARGET_FILE_DIR:Qt6::Core>\\;${inherited_path}")
    endif()
endif()

if(WIN32 AND BUILD_TESTING)
    add_executable(scrcpy_window_host_test
        tests/scrcpy_window_host_test.cpp
        src/platform/scrcpy_window_host.cpp
        ${FASTCMD_SCRCPY_MOC}
    )
    target_include_directories(scrcpy_window_host_test PRIVATE src)
    target_compile_definitions(scrcpy_window_host_test PRIVATE UNICODE _UNICODE NOMINMAX)
    if(MSVC)
        target_compile_options(scrcpy_window_host_test PRIVATE /utf-8)
    endif()
    target_link_libraries(scrcpy_window_host_test PRIVATE Qt6::Core Qt6::Gui user32)
    add_test(NAME scrcpy_window_host_test COMMAND scrcpy_window_host_test)
    set_tests_properties(scrcpy_window_host_test PROPERTIES
        TIMEOUT 30 ENVIRONMENT "PATH=$<TARGET_FILE_DIR:Qt6::Core>;QT_QPA_PLATFORM=windows;QT_SCALE_FACTOR=1.5")
endif()

if(WIN32 AND BUILD_TESTING)
    add_executable(controller_parity_test
        tests/controller_parity_test.cpp
        ${FASTCMD_CONTROLLER_SOURCES}
    )
    # Reuse the shell's exact controller compilation and linking contract.
    foreach(prop INCLUDE_DIRECTORIES COMPILE_DEFINITIONS COMPILE_OPTIONS LINK_LIBRARIES)
        get_target_property(value fastcmd ${prop})
        if(value)
            set_target_properties(controller_parity_test PROPERTIES ${prop} "${value}")
        endif()
    endforeach()
    target_compile_definitions(controller_parity_test PRIVATE
        FASTCMD_TEST_RESOURCES="${CMAKE_CURRENT_SOURCE_DIR}/../resources")
    add_test(NAME controller_parity_test COMMAND controller_parity_test)
    set_tests_properties(controller_parity_test PROPERTIES TIMEOUT 240)
    # Preserve PATH for external runtimes, while preferring the configured Qt and Rust DLLs.
    # Offscreen provides a private clipboard and avoids taking desktop focus.
    set_tests_properties(controller_parity_test PROPERTIES
        ENVIRONMENT "QT_QPA_PLATFORM=offscreen;QT_FORCE_STDERR_LOGGING=1"
        ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:$<TARGET_FILE_DIR:Qt6::Core>;PATH=path_list_prepend:${FASTCMD_FFI_LIB_DIR}")
    # ENVIRONMENT_MODIFICATION was introduced in CMake 3.22; keep 3.21 support.
    if(CMAKE_VERSION VERSION_LESS 3.22)
        string(REPLACE ";" "\\;" inherited_path "$ENV{PATH}")
        set_property(TEST controller_parity_test APPEND PROPERTY ENVIRONMENT
            "PATH=${FASTCMD_FFI_LIB_DIR}\\;$<TARGET_FILE_DIR:Qt6::Core>\\;${inherited_path}")
    endif()

    get_target_property(QT_CORE_LOCATION Qt6::Core IMPORTED_LOCATION_RELEASE)
    if(NOT QT_CORE_LOCATION)
        get_target_property(QT_CORE_LOCATION Qt6::Core IMPORTED_LOCATION)
    endif()
    get_filename_component(QT_BIN_DIR "${QT_CORE_LOCATION}" DIRECTORY)
    find_program(QML_TEST_RUNNER NAMES qmltestrunner.exe qmltestrunner
        HINTS "${QT_BIN_DIR}" NO_DEFAULT_PATH)
    if(QML_TEST_RUNNER)
        foreach(test_name tst_terminal_tab_close tst_parity_components tst_theme_tokens)
            add_test(NAME ${test_name} COMMAND "${QML_TEST_RUNNER}"
                -import "${CMAKE_CURRENT_SOURCE_DIR}/tests/imports"
                -input "${CMAKE_CURRENT_SOURCE_DIR}/tests/${test_name}.qml")
            set_tests_properties(${test_name} PROPERTIES TIMEOUT 180
                ENVIRONMENT "QT_QPA_PLATFORM=windows;QT_QUICK_BACKEND=software;QT_QUICK_CONTROLS_STYLE=Basic;QT_FORCE_STDERR_LOGGING=1"
                ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:${QT_BIN_DIR}")
            if(test_name STREQUAL "tst_theme_tokens" OR test_name STREQUAL "tst_terminal_tab_close")
                set_property(TEST ${test_name} APPEND PROPERTY ENVIRONMENT "QML_XHR_ALLOW_FILE_READ=1")
            endif()
            if(CMAKE_VERSION VERSION_LESS 3.22)
                set_property(TEST ${test_name} APPEND PROPERTY ENVIRONMENT
                    "PATH=${QT_BIN_DIR}\\;${inherited_path}")
            endif()
        endforeach()

        foreach(backend d3d11 software)
            set(test_name "tst_glass_rendering_${backend}")
            add_test(NAME ${test_name} COMMAND "${QML_TEST_RUNNER}"
                -input "${CMAKE_CURRENT_SOURCE_DIR}/tests/tst_glass_rendering.qml")
            set_tests_properties(${test_name} PROPERTIES TIMEOUT 30
                ENVIRONMENT "QT_QPA_PLATFORM=windows;QT_QUICK_CONTROLS_STYLE=Basic;QT_FORCE_STDERR_LOGGING=1;QML_XHR_ALLOW_FILE_READ=1"
                ENVIRONMENT_MODIFICATION "PATH=path_list_prepend:${QT_BIN_DIR}")
            if(backend STREQUAL "software")
                set_property(TEST ${test_name} APPEND PROPERTY ENVIRONMENT "QT_QUICK_BACKEND=software")
            else()
                set_property(TEST ${test_name} APPEND PROPERTY ENVIRONMENT "QT_QUICK_BACKEND=;QSG_RHI_BACKEND=d3d11")
            endif()
            if(CMAKE_VERSION VERSION_LESS 3.22)
                set_property(TEST ${test_name} APPEND PROPERTY ENVIRONMENT
                    "PATH=${QT_BIN_DIR}\\;${inherited_path}")
            endif()
        endforeach()
    endif()
endif()
