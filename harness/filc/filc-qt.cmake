# Fil-C CMake toolchain for the Qt 6.10.2 port.
#
# Use with:
#   -DCMAKE_TOOLCHAIN_FILE=/home/john/src/sh2loop/harness/filc/filc-qt.cmake
#   -DQT_HOST_PATH=/home/john/src/qt32/qtbase/build
#
# CMAKE_SYSTEM_NAME makes CMake treat this as a cross build so Qt uses host
# tools (moc, rcc, qmake) from QT_HOST_PATH and builds only target libraries
# with fil++/filcc.

set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR x86_64)

set(FILC_ROOT "/home/john/filc-0.687-linux-x86_64" CACHE PATH
    "Fil-C installation root")
set(CMAKE_C_COMPILER "${FILC_ROOT}/build/bin/filcc")
set(CMAKE_CXX_COMPILER "${FILC_ROOT}/build/bin/fil++")
set(CMAKE_ASM_COMPILER "${FILC_ROOT}/build/bin/filcc")

# Fil-C provides its own headers and libraries through its driver, and the
# host tools/programs are normal x64 tools.
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY BOTH)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE BOTH)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE BOTH)
