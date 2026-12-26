cmake_minimum_required(VERSION 3.20)
project(MouseGestures LANGUAGES CXX OBJCXX)

add_executable(MouseGestures main.mm gestures.cpp gestures.h)
set_target_properties(MouseGestures PROPERTIES CXX_STANDARD 17 OBJCXX_STANDARD 17)
target_compile_options(MouseGestures PRIVATE "$<$<COMPILE_LANGUAGE:OBJCXX>:-fobjc-arc>")
target_link_libraries(MouseGestures PRIVATE "-framework AppKit" "-framework CoreImage")
