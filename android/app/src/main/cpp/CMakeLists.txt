cmake_minimum_required(VERSION 3.22.1)
project(foxmemory_jni LANGUAGES CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

set(LLAMA_SRC_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../../build/llama_cpp_build/llama.cpp")
set(WHISPER_SRC_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../../../../build/whisper_cpp_build/whisper.cpp")
set(JNILIBS_DIR "${CMAKE_CURRENT_SOURCE_DIR}/../jniLibs/arm64-v8a")

if(EXISTS "${JNILIBS_DIR}/libllama.so" AND EXISTS "${LLAMA_SRC_DIR}/include/llama.h")
    add_library(llama_prebuilt SHARED IMPORTED)
    set_target_properties(llama_prebuilt PROPERTIES IMPORTED_LOCATION "${JNILIBS_DIR}/libllama.so")

    add_library(foxmemory_llama_jni SHARED llama_jni.cpp)
    target_include_directories(foxmemory_llama_jni PRIVATE
        "${LLAMA_SRC_DIR}/include"
        "${LLAMA_SRC_DIR}/ggml/include"
    )
    target_link_libraries(foxmemory_llama_jni llama_prebuilt log android)
endif()

if(EXISTS "${JNILIBS_DIR}/libwhisper.so" AND EXISTS "${WHISPER_SRC_DIR}/include/whisper.h")
    add_library(whisper_prebuilt SHARED IMPORTED)
    set_target_properties(whisper_prebuilt PROPERTIES IMPORTED_LOCATION "${JNILIBS_DIR}/libwhisper.so")

    add_library(foxmemory_whisper_jni SHARED whisper_jni.cpp)
    target_include_directories(foxmemory_whisper_jni PRIVATE
        "${WHISPER_SRC_DIR}/include"
        "${WHISPER_SRC_DIR}/ggml/include"
    )
    target_link_libraries(foxmemory_whisper_jni whisper_prebuilt log android)
endif()
