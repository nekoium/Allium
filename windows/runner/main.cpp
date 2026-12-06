#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <sddl.h>

#include <algorithm>
#include <string>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

namespace {
struct NativeHandle {
  HANDLE value = nullptr;
  ~NativeHandle() { if (value) CloseHandle(value); }
};

std::wstring InstanceName() {
  NativeHandle token;
  if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &token.value)) return {};
  DWORD size = 0;
  GetTokenInformation(token.value, TokenUser, nullptr, 0, &size);
  std::vector<BYTE> buffer(size);
  if (!GetTokenInformation(token.value, TokenUser, buffer.data(), size, &size)) return {};
  LPWSTR sid = nullptr;
  if (!ConvertSidToStringSidW(reinterpret_cast<TOKEN_USER*>(buffer.data())->User.Sid, &sid)) return {};
  std::wstring name = L"Local\\Allium.";
  name += sid;
  LocalFree(sid);
  return name;
}

void CALLBACK ActivatePrimary(PVOID context, BOOLEAN) {
  PostMessageW(static_cast<HWND>(context), kAlliumActivateMessage, 0, 0);
}
}

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  auto arguments = GetCommandLineArguments();
  const bool start_hidden = std::find(arguments.begin(), arguments.end(),
                                      "--startup") != arguments.end();
  const auto name = InstanceName();
  if (name.empty()) return EXIT_FAILURE;
  // Create the event first so activation also survives primary startup races.
  NativeHandle activation{CreateEventW(nullptr, FALSE, FALSE, (name + L".activate").c_str())};
  if (!activation.value) return EXIT_FAILURE;
  NativeHandle mutex{CreateMutexW(nullptr, TRUE, (name + L".mutex").c_str())};
  const auto mutex_error = GetLastError();
  if (!mutex.value) return EXIT_FAILURE;
  if (mutex_error == ERROR_ALREADY_EXISTS) {
    if (start_hidden) return EXIT_SUCCESS;
    HWND primary = FindWindowW(L"ALLIUM_RUNNER_WIN32_WINDOW", nullptr);
    if (primary) {
      DWORD process = 0;
      GetWindowThreadProcessId(primary, &process);
      AllowSetForegroundWindow(process);
    }
    SetEvent(activation.value);
    return EXIT_SUCCESS;
  }
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(arguments));

  FlutterWindow window(project, start_hidden);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"allium", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);
  HANDLE activation_wait = nullptr;
  if (!RegisterWaitForSingleObject(&activation_wait, activation.value,
      ActivatePrimary, window.GetHandle(), INFINITE, WT_EXECUTEDEFAULT)) {
    return EXIT_FAILURE;
  }

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  UnregisterWaitEx(activation_wait, INVALID_HANDLE_VALUE);
  ReleaseMutex(mutex.value);
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
