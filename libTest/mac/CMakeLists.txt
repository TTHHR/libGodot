cmake_minimum_required(VERSION 3.28)
project(libTestMac C CXX OBJC OBJCXX)

set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_OBJC_STANDARD 11)

# macOS 上没有系统 GLES,ANGLE(已静态链入 libgodot dylib)负责 EGL/GLES -> Metal。
# demo 只用头文件:EGL 头来自 thirdparty/angle,EGL/GL 符号在链接时由 libgodot dylib 导出解析,
# 全程只存在一份 ANGLE,避免 objc 类重复定义(ANGLESwapCGLLayer duplicate class)。
set(ANGLE_DIR ${CMAKE_CURRENT_SOURCE_DIR}/../../thirdparty/angle/include)
set(GODOT_LIB_PATH ${CMAKE_CURRENT_SOURCE_DIR}/../../bin/libgodot.embedded.template_debug.dev.arm64.dylib)

include_directories(
    ../../platform/embedded/
    ../linux/imgui
    ${ANGLE_DIR}
    ../../thirdparty/glad
)

add_executable(libTestMac
        main.mm
        ../linux/imgui/imgui.cpp
        ../linux/imgui/imgui_draw.cpp
        ../linux/imgui/imgui_tables.cpp
        ../linux/imgui/imgui_widgets.cpp
        ../linux/imgui/imgui_impl_opengl3.cpp
        ../linux/imgui/imgui_impl_glfw.cpp
)

target_link_libraries(libTestMac
    "-framework Cocoa"
    "-framework Metal"
    "-framework IOSurface"
    "-framework QuartzCore"
    "-framework CoreFoundation"
    "-framework CoreGraphics"
    "-framework IOKit"
    "-framework Foundation"
    "-framework AppKit"
)

find_package(PkgConfig REQUIRED)
pkg_check_modules(GLFW REQUIRED glfw3)
target_include_directories(libTestMac PRIVATE ${GLFW_INCLUDE_DIRS})
target_link_directories(libTestMac PRIVATE ${GLFW_LIBRARY_DIRS})
target_link_libraries(libTestMac ${GLFW_LIBRARIES})

add_library(godot-lib SHARED IMPORTED)
set_target_properties(godot-lib PROPERTIES IMPORTED_LOCATION ${GODOT_LIB_PATH})
set_target_properties(libTestMac PROPERTIES BUILD_RPATH ${CMAKE_CURRENT_SOURCE_DIR}/../../bin)
target_link_libraries(libTestMac godot-lib)

# libgodot dylib 的 install name 是相对路径 bin/...,链接后改写为 @rpath 引用
add_custom_command(TARGET libTestMac POST_BUILD
    COMMAND install_name_tool -change
        bin/libgodot.embedded.template_debug.dev.arm64.dylib
        @rpath/libgodot.embedded.template_debug.dev.arm64.dylib
        $<TARGET_FILE:libTestMac>
)
