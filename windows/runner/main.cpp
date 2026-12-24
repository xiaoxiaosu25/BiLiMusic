#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <algorithm>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");
  // Impeller's GLES path can omit clipped images and glyphs from Windows
  // frame captures. Use the Skia renderer on this host.
  project.set_impeller_switch(flutter::ImpellerSwitch::Disabled);

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();
  const bool scripted_capture =
      std::find(command_line_arguments.begin(), command_line_arguments.end(),
                "--ui-check") != command_line_arguments.end() &&
      std::any_of(command_line_arguments.begin(), command_line_arguments.end(),
                  [](const auto& argument) {
                    return argument.rfind("--screenshots=", 0) == 0;
                  });

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project, scripted_capture);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1360, 900);
  if (!window.Create(L"BiLiMusic", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
