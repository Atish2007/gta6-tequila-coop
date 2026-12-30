cmake_minimum_required(VERSION 3.24)
project(gta6_coop_plugin LANGUAGES CXX)

# Step 1 of docs/PLUGIN-V1-SPEC.md: the lifecycle FSM and its tests. The .asi
# target is added in step 2 once main.cpp/players.cpp exist and the SDK is wired.
option(COOP_BUILD_PLUGIN "Build the .asi plugin (needs the ScriptHook VI SDK)" OFF)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

add_library(coop_fsm STATIC src/fsm.cpp)
target_include_directories(coop_fsm PUBLIC src)
if(MSVC)
    target_compile_options(coop_fsm PRIVATE /W4 /permissive- /utf-8)
    target_compile_definitions(coop_fsm PRIVATE _CRT_SECURE_NO_WARNINGS NOMINMAX WIN32_LEAN_AND_MEAN)
else()
    target_compile_options(coop_fsm PRIVATE -Wall -Wextra -Wpedantic)
endif()

enable_testing()
add_executable(coop_fsm_tests tests/fsm_tests.cpp)
target_link_libraries(coop_fsm_tests PRIVATE coop_fsm)
if(MSVC)
    target_compile_options(coop_fsm_tests PRIVATE /W4 /permissive- /utf-8)
    target_compile_definitions(coop_fsm_tests PRIVATE _CRT_SECURE_NO_WARNINGS)
else()
    target_compile_options(coop_fsm_tests PRIVATE -Wall -Wextra -Wpedantic)
endif()
add_test(NAME fsm COMMAND coop_fsm_tests)

if(COOP_BUILD_PLUGIN)
    message(FATAL_ERROR "COOP_BUILD_PLUGIN is step 2; main.cpp does not exist yet.")
endif()
