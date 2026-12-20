# On-device language model (llama.cpp), used to read bank SMS.
# Built from source; nothing here can reach the network: the HTTPS/download
# parts of llama.cpp are switched off and the app has no INTERNET permission.
cmake_minimum_required(VERSION 3.22.1)
project(katgaya_llm C CXX)

set(CMAKE_C_STANDARD 11)
set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

if(NOT ANDROID_ABI STREQUAL "arm64-v8a")
    message(FATAL_ERROR "The model engine is built for arm64-v8a only (got ${ANDROID_ABI})")
endif()

if(NOT LLAMA_DIR)
    message(FATAL_ERROR "Set LLAMA_DIR to the llama.cpp source folder (gradle property katgaya.llamaDir)")
endif()

set(BUILD_SHARED_LIBS   OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_COMMON  OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TESTS   OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_TOOLS   OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_EXAMPLES OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_SERVER  OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_APP     OFF CACHE BOOL "" FORCE)
set(LLAMA_BUILD_UI      OFF CACHE BOOL "" FORCE)
set(LLAMA_CONNECT       OFF CACHE BOOL "" FORCE)
set(LLAMA_OPENSSL       OFF CACHE BOOL "" FORCE)
set(LLAMA_SUBPROCESS    OFF CACHE BOOL "" FORCE)
set(LLAMA_ALL_WARNINGS  OFF CACHE BOOL "" FORCE)
set(GGML_NATIVE         OFF CACHE BOOL "" FORCE)
set(GGML_OPENMP         OFF CACHE BOOL "" FORCE)
set(GGML_BACKEND_DL     OFF CACHE BOOL "" FORCE)
# Moto g84 (Dimensity 7030 / Cortex-A78 + A55): dot-product and fp16 math.
set(GGML_CPU_ARM_ARCH "armv8.2-a+dotprod+fp16" CACHE STRING "" FORCE)

add_subdirectory(${LLAMA_DIR} llama-build)

add_library(katgaya_llm SHARED katgaya_llm.cpp)
target_link_libraries(katgaya_llm llama log)
target_link_options(katgaya_llm PRIVATE "-Wl,-z,max-page-size=16384")
