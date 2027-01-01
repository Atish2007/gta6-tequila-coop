cmake_minimum_required(VERSION 3.24)
project(gta6_coop_plugin LANGUAGES CXX)

option(COOP_BUILD_PLUGIN "Build the gta6_coop.asi plugin (needs the ScriptHook VI SDK)" OFF)
set(SHVI_SOURCE_DIR "" CACHE PATH "ScriptHook VI checkout (sdk/include + samples/trainer)")

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

function(coop_warnings tgt)
    if(MSVC)
        target_compile_options(${tgt} PRIVATE /W4 /permissive- /utf-8)
        target_compile_definitions(${tgt} PRIVATE _CRT_SECURE_NO_WARNINGS NOMINMAX WIN32_LEAN_AND_MEAN)
    else()
        target_compile_options(${tgt} PRIVATE -Wall -Wextra -Wpedantic)
    endif()
endfunction()

add_library(coop_fsm STATIC src/fsm.cpp)
target_include_directories(coop_fsm PUBLIC src)
coop_warnings(coop_fsm)

enable_testing()
add_executable(coop_fsm_tests tests/fsm_tests.cpp)
target_link_libraries(coop_fsm_tests PRIVATE coop_fsm)
coop_warnings(coop_fsm_tests)
add_test(NAME fsm COMMAND coop_fsm_tests)

if(COOP_BUILD_PLUGIN)
    if(NOT SHVI_SOURCE_DIR)
        message(FATAL_ERROR "COOP_BUILD_PLUGIN=ON requires -DSHVI_SOURCE_DIR=<scripthook-vi checkout>")
    endif()
    if(NOT EXISTS "${SHVI_SOURCE_DIR}/sdk/include/shvi/shvi.h" OR
       NOT EXISTS "${SHVI_SOURCE_DIR}/samples/trainer/trainer.hpp")
        message(FATAL_ERROR "SHVI_SOURCE_DIR must contain sdk/include/shvi/shvi.h and samples/trainer/trainer.hpp")
    endif()
    add_library(gta6_coop MODULE src/main.cpp src/players.cpp src/input.cpp src/menu.cpp)
    target_link_libraries(gta6_coop PRIVATE coop_fsm)
    target_include_directories(gta6_coop PRIVATE
        "${SHVI_SOURCE_DIR}/sdk/include"
        "${SHVI_SOURCE_DIR}/samples/trainer")
    target_link_libraries(gta6_coop PRIVATE user32)
    set_target_properties(gta6_coop PROPERTIES PREFIX "" SUFFIX ".asi")
    coop_warnings(gta6_coop)
endif()
