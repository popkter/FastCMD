cmake_minimum_required(VERSION 3.21)

project(poptools_workbench_qt LANGUAGES C CXX)

# Explicit qt6_wrap_cpp avoids AutoMoc libuv issues on hardened Windows hosts.
set(CMAKE_AUTOMOC OFF)
set(CMAKE_C_STANDARD 11)
set(CMAKE_C_STANDARD_REQUIRED ON)
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(Qt6 REQUIRED COMPONENTS Core Gui Widgets Qml Quick QuickControls2)

set(POPTOOLS_FFI_INCLUDE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../crates/poptools-ffi/include")
set(POPTOOLS_FFI_LIB_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../target/release" CACHE PATH "Directory containing poptools_ffi.dll.lib")

# 1. Bundled libvterm (exact native terminal emulator core)
set(LIBVTERM_DIR "${CMAKE_CURRENT_SOURCE_DIR}/terminal/third_party/libvterm")
add_library(poptools_libvterm STATIC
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
target_include_directories(poptools_libvterm
    PUBLIC "${LIBVTERM_DIR}/include"
    PRIVATE "${LIBVTERM_DIR}/src"
)
target_compile_definitions(poptools_libvterm PRIVATE _CRT_SECURE_NO_WARNINGS)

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
    src/controllers/preset_controller.h
    src/controllers/video_preview_controller.h
    src/controllers/floating_launcher_controller.h
    src/platform/window_chrome.h
    src/platform/desktop_backdrop.h
    src/platform/system_tray.h
    src/platform/single_instance.h
)

qt6_wrap_cpp(POPTOOLS_MOC_SOURCES ${QOBJECT_HEADERS})
qt6_wrap_cpp(POPTOOLS_SCRCPY_MOC src/platform/scrcpy_window_host.h)

set(APP_SOURCES
    src/main.cpp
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
    src/controllers/preset_controller.cpp
    src/controllers/video_preview_controller.cpp
    src/controllers/floating_launcher_controller.cpp
    src/platform/window_chrome.cpp
    src/platform/desktop_backdrop.cpp
    src/platform/system_tray.cpp
    src/platform/single_instance.cpp
    src/platform/scrcpy_window_host.cpp
    ${POPTOOLS_SCRCPY_MOC}
    ${POPTOOLS_MOC_SOURCES}
)

if(WIN32)
    list(APPEND APP_SOURCES app.rc)
endif()

add_executable(poptools_workbench WIN32 ${APP_SOURCES})

target_include_directories(poptools_workbench PRIVATE
    "${CMAKE_CURRENT_SOURCE_DIR}/src"
    "${CMAKE_CURRENT_SOURCE_DIR}/terminal"
    "${LIBVTERM_DIR}/include"
    "${POPTOOLS_FFI_INCLUDE_DIR}"
)

target_compile_definitions(poptools_workbench PRIVATE
    POPTOOLS_TERMINAL_LIBRARY
    _CRT_SECURE_NO_WARNINGS
    UNICODE
    _UNICODE
    NOMINMAX
)

if(MSVC)
    target_compile_options(poptools_workbench PRIVATE /utf-8 /W3)
endif()

find_library(POPTOOLS_FFI_LIB
    NAMES poptools_ffi.dll poptools_ffi
    PATHS "${POPTOOLS_FFI_LIB_DIR}"
    NO_DEFAULT_PATH
    REQUIRED
)

target_link_libraries(poptools_workbench PRIVATE
    Qt6::Core
    Qt6::Gui
    Qt6::Widgets
    Qt6::Qml
    Qt6::Quick
    Qt6::QuickControls2
    poptools_libvterm
    "${POPTOOLS_FFI_LIB}"
)

if(WIN32)
    target_link_libraries(poptools_workbench PRIVATE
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
    add_executable(scrcpy_window_host_test
        tests/scrcpy_window_host_test.cpp
        src/platform/scrcpy_window_host.cpp
        ${POPTOOLS_SCRCPY_MOC}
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
