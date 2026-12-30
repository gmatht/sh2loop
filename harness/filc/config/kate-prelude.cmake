# CMake project hook for a static Fil-C Kate build.
#
# Use with:
#   -DCMAKE_PROJECT_INCLUDE=/home/john/src/sh2loop/harness/filc/config/kate-prelude.cmake
#
# Static Qt and KF6 plugins and qrc objects are not pulled in from static
# archives automatically, so kate-bin must link the needed init objects and
# static libraries directly. Every entry below is added only when the object
# or library exists, and the hook is meant only for a static build. A normal
# shared build keeps the source tree's normal link line.

set(FILC_QT_FILC_ROOT "/home/john/src/qt-filc" CACHE PATH "qt-filc work tree")
set(FILC_QT_BUILD "${FILC_QT_FILC_ROOT}/build" CACHE PATH "static Qt build tree")
set(FILC_QTSVG_BUILD "${FILC_QT_FILC_ROOT}/build-qtsvg" CACHE PATH "QtSvg build tree")
set(FILC_WL_PREFIX "${FILC_QT_FILC_ROOT}/wl-prefix" CACHE PATH "static Wayland/font prefix")
set(FILC_KATE_HELPER_DIR "${FILC_QT_FILC_ROOT}/build-kate/kf6-qrc" CACHE PATH "Kate helper objects")

find_package(Threads REQUIRED)
list(APPEND CMAKE_MODULE_PATH "${FILC_QT_BUILD}/lib/cmake/Qt6")
find_package(Qt6 QUIET)
find_package(Qt6GuiPrivate QUIET)
find_package(Qt6CorePrivate QUIET)
find_package(Qt6Qml QUIET)
find_package(Qt6PrintSupport QUIET)
find_package(KF6Sonnet QUIET)
find_package(KF6Notifications QUIET)

function(filc_kate_import_qpa)
    macro(filc_push_if_exists list_var item)
        if(EXISTS "${item}")
            list(APPEND ${list_var} "${item}")
        endif()
    endmacro()
    set(_filc_pre "")

    # Static Qt platform plugins selected for the Wayland desktop.
    filc_push_if_exists(_filc_pre
        "${FILC_QT_BUILD}/src/plugins/platforms/wayland/CMakeFiles/QWaylandIntegrationPlugin_init.dir/QWaylandIntegrationPlugin_init.cpp.o")
    filc_push_if_exists(_filc_pre
        "${FILC_QT_BUILD}/src/plugins/platforms/wayland/plugins/shellintegration/xdg-shell/CMakeFiles/QWaylandXdgShellIntegrationPlugin_init.dir/QWaylandXdgShellIntegrationPlugin_init.cpp.o")
    filc_push_if_exists(_filc_pre
        "${FILC_QT_BUILD}/src/plugins/platforms/wayland/plugins/decorations/bradient/CMakeFiles/QWaylandBradientDecorationPlugin_init.dir/QWaylandBradientDecorationPlugin_init.cpp.o")
    filc_push_if_exists(_filc_pre "${FILC_QT_BUILD}/plugins/platforms/libqwayland.a")
    filc_push_if_exists(_filc_pre "${FILC_QT_BUILD}/plugins/wayland-shell-integration/libxdg-shell.a")
    filc_push_if_exists(_filc_pre "${FILC_QT_BUILD}/plugins/wayland-decoration-client/libbradient.a")
    filc_push_if_exists(_filc_pre "${FILC_QT_BUILD}/lib/libQt6WaylandClient.a")

    # qrc objects generated inside the Kate build tree.
    file(GLOB _filc_kate_qrc
        "${CMAKE_BINARY_DIR}/apps/lib/CMakeFiles/kateprivate.dir/kateprivate_autogen/*/qrc_kateprivate.cpp.o"
        "${CMAKE_BINARY_DIR}/apps/lib/CMakeFiles/kateprivate.dir/kateprivate_autogen/*/qrc_diagnosticview.cpp.o")
    foreach(_f IN LISTS _filc_kate_qrc)
        filc_push_if_exists(_filc_pre "${_f}")
    endforeach()

    # qrc objects extracted from KF6 static archives by extract-kf6-qrc.sh.
    foreach(_name
            qrc_ktexteditor.cpp.o qrc_script.cpp.o qrc_kxmlgui.cpp.o qrc_hicolor.cpp.o
            qrc_icons.cpp.o qrc_licenses.cpp.o qrc_syntax-data.cpp.o qrc_theme-data.cpp.o)
        filc_push_if_exists(_filc_pre "${FILC_KATE_HELPER_DIR}/${_name}")
    endforeach()

    # Static KIconThemes plugin, prepared by build-kiconengine-plugin.sh.
    if(EXISTS "${FILC_QT_BUILD}/lib/libQt6Core.a")
        filc_push_if_exists(_filc_pre "${FILC_KATE_HELPER_DIR}/KIconEnginePlugin_init.o")
        filc_push_if_exists(_filc_pre "${FILC_KATE_HELPER_DIR}/kiconengineplugin_static.o")
    endif()

    # QtSvg icon engine and image format plugins.
    filc_push_if_exists(_filc_pre
        "${FILC_QTSVG_BUILD}/src/plugins/iconengines/svgiconengine/CMakeFiles/QSvgIconPlugin_init.dir/QSvgIconPlugin_init.cpp.o")
    filc_push_if_exists(_filc_pre "${FILC_QTSVG_BUILD}/plugins/iconengines/libqsvgicon.a")
    filc_push_if_exists(_filc_pre
        "${FILC_QTSVG_BUILD}/src/plugins/imageformats/svg/CMakeFiles/QSvgPlugin_init.dir/QSvgPlugin_init.cpp.o")
    filc_push_if_exists(_filc_pre "${FILC_QTSVG_BUILD}/plugins/imageformats/libqsvg.a")

    # Minimal platform plugin, used by non-desktop smoke runs.
    filc_push_if_exists(_filc_pre
        "${FILC_QT_BUILD}/src/plugins/platforms/minimal/CMakeFiles/QMinimalIntegrationPlugin_init.dir/QMinimalIntegrationPlugin_init.cpp.o")
    filc_push_if_exists(_filc_pre "${FILC_QT_BUILD}/plugins/platforms/libqminimal.a")

    # Static Qt6Gui links libfreetype before libfontconfig; add Freetype and
    # expat to Fontconfig's interface only when those archives exist.
    if(TARGET Fontconfig::Fontconfig)
        foreach(_lib libfreetype.a libexpat.a)
            set(_path "${FILC_WL_PREFIX}/lib/${_lib}")
            if(EXISTS "${_path}")
                set_property(TARGET Fontconfig::Fontconfig APPEND PROPERTY
                    INTERFACE_LINK_LIBRARIES "${_path}")
            endif()
        endforeach()
    endif()

    if(TARGET kate-bin)
        get_target_property(_filc_link_libs kate-bin LINK_LIBRARIES)
        if(NOT _filc_link_libs)
            set(_filc_link_libs "")
        endif()
        set_property(TARGET kate-bin PROPERTY LINK_LIBRARIES
            "${_filc_pre};${_filc_link_libs}")

        set(_filc_wayland_deps "")
        foreach(_name libwayland-cursor.a libwayland-client.a libffi.a
                libxkbcommon.a libfontconfig.a libfreetype.a libexpat.a)
            set(_path "${FILC_WL_PREFIX}/lib/${_name}")
            if(EXISTS "${_path}")
                list(APPEND _filc_wayland_deps "${_path}")
            endif()
        endforeach()
        if(_filc_wayland_deps)
            list(APPEND _filc_wayland_deps "-lm")
            set_property(TARGET kate-bin APPEND PROPERTY LINK_LIBRARIES
                "${_filc_wayland_deps}")
        endif()
    endif()
endfunction()
cmake_language(DEFER CALL filc_kate_import_qpa)
