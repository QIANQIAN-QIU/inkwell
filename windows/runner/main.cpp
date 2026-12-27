#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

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

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);

  // Win32Window::Create scales the logical size by the monitor DPI.
  // At 150% a 1280x720 window becomes 1920x1080, which is wider than
  // many laptop screens - the toolbar buttons end up off-screen and
  // look like they were never implemented. Clamp it to the work area.
  {
    // GetDpiForSystem is the value Flutter itself uses for logical->physical
    // scaling. GetDeviceCaps(LOGPIXELSX) returns 96 for a per-monitor aware
    // process on some systems, which silently disables the clamp below.
    int dpi = 0;
    if (HMODULE user32 = ::GetModuleHandleW(L"user32.dll")) {
      using GetDpiForSystemFn = UINT(WINAPI*)();
      auto get_dpi = reinterpret_cast<GetDpiForSystemFn>(
          ::GetProcAddress(user32, "GetDpiForSystem"));
      if (get_dpi != nullptr) dpi = static_cast<int>(get_dpi());
    }
    if (dpi <= 0) {
      HDC screen_dc = ::GetDC(nullptr);
      dpi = ::GetDeviceCaps(screen_dc, LOGPIXELSX);
      ::ReleaseDC(nullptr, screen_dc);
    }
    const double scale = dpi > 0 ? dpi / 96.0 : 1.0;

    RECT work{};
    if (::SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0)) {
      const unsigned int max_w =
          static_cast<unsigned int>((work.right - work.left) / scale) - 24;
      const unsigned int max_h =
          static_cast<unsigned int>((work.bottom - work.top) / scale) - 24;
      if (max_w > 480 && size.width > max_w) size.width = max_w;
      if (max_h > 360 && size.height > max_h) size.height = max_h;
      origin.x = static_cast<int>(work.left / scale) + 8;
      origin.y = static_cast<int>(work.top / scale) + 8;
    }
  }

  if (!window.Create(L"\u58A8\u5323 Inkwell", origin, size)) {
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
