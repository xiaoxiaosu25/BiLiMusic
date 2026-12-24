# flutter_secure_storage_windows 4.2.2 uses ATL only for CA2W/CW2A conversion.
# Generate a build-only source copy using equivalent Win32 CP_ACP conversion.
# The locked upstream package and WinCred/DPAPI implementation stay unchanged.
if(TARGET flutter_secure_storage_windows_plugin)
  get_target_property(BILIMUSIC_SECURE_SOURCE flutter_secure_storage_windows_plugin SOURCE_DIR)
  file(READ "${BILIMUSIC_SECURE_SOURCE}/../pubspec.yaml" BILIMUSIC_SECURE_PUBSPEC)
  file(READ "${BILIMUSIC_SECURE_SOURCE}/flutter_secure_storage_windows_plugin.cpp" BILIMUSIC_SECURE_CPP)
  if(BILIMUSIC_SECURE_PUBSPEC MATCHES "version: 4\\.2\\.2" AND
     BILIMUSIC_SECURE_CPP MATCHES "#include <atlstr.h>" AND
     NOT BILIMUSIC_SECURE_CPP MATCHES "CString|CAtl|ATL::")
    string(REPLACE "#include <atlstr.h>" "#include \"secure_storage_string_compat.h\"" BILIMUSIC_SECURE_CPP "${BILIMUSIC_SECURE_CPP}")
    string(REPLACE "CA2W" "BiLiAnsiToWide" BILIMUSIC_SECURE_CPP "${BILIMUSIC_SECURE_CPP}")
    string(REPLACE "CW2A" "BiLiWideToAnsi" BILIMUSIC_SECURE_CPP "${BILIMUSIC_SECURE_CPP}")
    set(BILIMUSIC_COMPAT_DIR "${CMAKE_BINARY_DIR}/bilimusic_plugin_compat")
    file(MAKE_DIRECTORY "${BILIMUSIC_COMPAT_DIR}")
    configure_file("${CMAKE_CURRENT_LIST_DIR}/secure_storage_string_compat.h" "${BILIMUSIC_COMPAT_DIR}/secure_storage_string_compat.h" COPYONLY)
    file(WRITE "${BILIMUSIC_COMPAT_DIR}/flutter_secure_storage_windows_plugin.cpp" "${BILIMUSIC_SECURE_CPP}")
    set_property(TARGET flutter_secure_storage_windows_plugin PROPERTY SOURCES
      "${BILIMUSIC_COMPAT_DIR}/flutter_secure_storage_windows_plugin.cpp"
      "${BILIMUSIC_SECURE_SOURCE}/flutter_secure_storage_windows_plugin.h")
    target_include_directories(flutter_secure_storage_windows_plugin PRIVATE "${BILIMUSIC_SECURE_SOURCE}")
  endif()
endif()
