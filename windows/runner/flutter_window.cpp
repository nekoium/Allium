#include "flutter_window.h"
#include "cli.h"

#include <optional>
#include <shellapi.h>
#include <shlobj.h>
#include <flutter/standard_method_codec.h>
#include "floating_window.h"
#include "resource.h"
#include "utils.h"

namespace {
constexpr UINT kTrayMessage = WM_USER + 1;
// tray_manager 0.5.2 owns icon 1 on the runner HWND.
constexpr UINT kTrayId = 1;
constexpr UINT kTrayOpen = 1;
constexpr UINT kTrayExit = 2;
constexpr int kToggleHotkey = 0xA11;
constexpr UINT kToggleModifiers = MOD_CONTROL | MOD_ALT;
constexpr wchar_t kToggleKey = L'Q';
constexpr wchar_t kRunKey[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kApprovedKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\StartupApproved\\Run";
constexpr wchar_t kStartupName[] = L"Allium";

using allium::WindowRequest;

std::wstring ToggleShortcut() {
  std::wstring shortcut;
  if constexpr (kToggleModifiers & MOD_CONTROL) shortcut += L"Ctrl+";
  if constexpr (kToggleModifiers & MOD_ALT) shortcut += L"Alt+";
  if constexpr (kToggleModifiers & MOD_SHIFT) shortcut += L"Shift+";
  if constexpr (kToggleModifiers & MOD_WIN) shortcut += L"Win+";
  shortcut += kToggleKey;
  return shortcut;
}

UINT ShowTrayMenu(HWND window, bool hotkey_registered) {
  POINT point{};
  if (!GetCursorPos(&point)) return 0;
  HMENU menu = CreatePopupMenu();
  if (!menu) return 0;
  std::wstring open = L"Allium";
  if (hotkey_registered) open += L"\t" + ToggleShortcut();
  AppendMenuW(menu, MF_STRING, kTrayOpen, open.c_str());
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kTrayExit, L"Exit");

  // Windows dismisses notification-area menus when their foreground owner loses focus.
  SetForegroundWindow(window);
  const UINT action = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON,
      point.x, point.y, 0, window, nullptr);
  // Let Windows finish switching tasks before another notification-area menu opens.
  PostMessageW(window, WM_NULL, 0, 0);
  DestroyMenu(menu);
  if (!action && GetForegroundWindow() == window) {
    NOTIFYICONDATAW icon{};
    icon.cbSize = sizeof(icon);
    icon.hWnd = window;
    icon.uID = kTrayId;
    Shell_NotifyIconW(NIM_SETFOCUS, &icon);
  }
  return action;
}

std::wstring Wide(const std::string& value) {
  const int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(),
      static_cast<int>(value.size()), nullptr, 0);
  if (size <= 0) return {};
  std::wstring text(size, L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value.data(),
      static_cast<int>(value.size()), text.data(), size);
  return text;
}

LSTATUS SetStartup(bool enabled) {
  if (!enabled) {
    const auto status = RegDeleteKeyValueW(HKEY_CURRENT_USER, kRunKey, kStartupName);
    return status == ERROR_FILE_NOT_FOUND ? ERROR_SUCCESS : status;
  }
  std::wstring path(32768, L'\0');
  const auto size = GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
  if (!size || size >= path.size()) return GetLastError();
  path.resize(size);
  const auto command = L"\"" + path + L"\" --startup";
  HKEY run = nullptr;
  const auto opened = RegCreateKeyExW(HKEY_CURRENT_USER, kRunKey, 0, nullptr,
      REG_OPTION_NON_VOLATILE, KEY_SET_VALUE, nullptr, &run, nullptr);
  if (opened != ERROR_SUCCESS) return opened;
  const auto status = RegSetValueExW(run, kStartupName, 0, REG_SZ,
      reinterpret_cast<const BYTE*>(command.c_str()),
      static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t)));
  RegCloseKey(run);
  return status;
}

bool StartupBlocked() {
  // Match Myosotis: StartupApproved is undocumented; only interpret its known disabled record.
  DWORD record[3]{};
  DWORD size = sizeof(record);
  return RegGetValueW(HKEY_CURRENT_USER, kApprovedKey, kStartupName,
      RRF_RT_REG_BINARY, nullptr, record, &size) == ERROR_SUCCESS &&
      size == sizeof(record) && record[0] == 3;
}

flutter::EncodableList DropPaths(HDROP drop) {
  flutter::EncodableList paths;
  if (!drop) return paths;
  const UINT count = DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count; ++i) {
    const auto length = DragQueryFileW(drop, i, nullptr, 0);
    std::wstring path(length + 1, L'\0');
    if (DragQueryFileW(drop, i, path.data(), length + 1)) {
      paths.emplace_back(Utf8FromUtf16(path.c_str()));
    }
  }
  return paths;
}

bool CopyText(HWND window, const std::wstring& text, DWORD sequence) {
  if (text.empty() || text.find(L'\0') != std::wstring::npos) return false;
  const size_t bytes = (text.size() + 1) * sizeof(wchar_t);
  HGLOBAL data = GlobalAlloc(GMEM_MOVEABLE, bytes);
  if (!data) return false;
  auto* buffer = GlobalLock(data);
  bool copied = false;
  if (buffer) {
    memcpy(buffer, text.c_str(), bytes);
    GlobalUnlock(data);
    if (OpenClipboard(window)) {
      if (sequence == GetClipboardSequenceNumber() && EmptyClipboard() &&
          SetClipboardData(CF_UNICODETEXT, data)) {
        data = nullptr;
        copied = true;
      }
      if (!CloseClipboard()) copied = false;
    }
  }
  if (data) GlobalFree(data);
  return copied;
}

bool CopyFileDrop(HWND window, const std::wstring& path, DWORD sequence) {
  if (path.empty() || path.find(L'\0') != std::wstring::npos) return false;
  const DWORD attributes = GetFileAttributesW(path.c_str());
  if (attributes == INVALID_FILE_ATTRIBUTES || (attributes & FILE_ATTRIBUTE_DIRECTORY)) return false;
  HGLOBAL files = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT,
      sizeof(DROPFILES) + (path.size() + 2) * sizeof(wchar_t));
  HGLOBAL effect = GlobalAlloc(GMEM_MOVEABLE, sizeof(DWORD));
  if (!files || !effect) {
    if (files) GlobalFree(files);
    if (effect) GlobalFree(effect);
    return false;
  }
  auto* drop = static_cast<DROPFILES*>(GlobalLock(files));
  auto* operation = static_cast<DWORD*>(GlobalLock(effect));
  bool copied = false;
  if (drop && operation) {
    drop->pFiles = sizeof(DROPFILES);
    drop->fWide = TRUE;
    path.copy(reinterpret_cast<wchar_t*>(drop + 1), path.size());
    *operation = DROPEFFECT_COPY;
  }
  if (drop) GlobalUnlock(files);
  if (operation) GlobalUnlock(effect);
  const auto preferred = RegisterClipboardFormatW(CFSTR_PREFERREDDROPEFFECT);
  if (drop && operation && preferred && OpenClipboard(window)) {
    if (sequence == GetClipboardSequenceNumber() && EmptyClipboard() &&
        SetClipboardData(CF_HDROP, files)) {
      files = nullptr;  // The clipboard now owns this handle.
      copied = true;   // CF_HDROP alone also defaults to a copy.
      if (SetClipboardData(preferred, effect)) effect = nullptr;
    }
    if (!CloseClipboard()) copied = false;
  }
  if (files) GlobalFree(files);
  if (effect) GlobalFree(effect);
  return copied;
}

std::wstring BalloonText(const flutter::EncodableMap& args, const char* key,
                         size_t limit) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return {};
  auto value = std::get_if<std::string>(&it->second);
  if (!value) return {};
  auto text = Wide(*value);
  if (text.size() > limit) {
    text.resize(limit);
    if (text.back() >= 0xD800 && text.back() <= 0xDBFF) text.pop_back();
  }
  return text;
}
}

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project, bool start_hidden)
    : project_(project), start_hidden_(start_hidden) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  native_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      flutter_controller_->engine()->messenger(), "dev.nekoium.allium/files",
      &flutter::StandardMethodCodec::GetInstance());
  native_channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "showFloatingWindow") {
      PrepareForOpen();
      UpdateFloatingWindow(GetHandle(), WindowRequest::Show);
      result->Success();
    } else if (call.method_name() == "toggleFloatingWindow") {
      PrepareForOpen();
      UpdateFloatingWindow(GetHandle(), WindowRequest::Toggle);
      result->Success();
    } else if (call.method_name() == "hideIfExternal") {
      UpdateFloatingWindow(GetHandle(), WindowRequest::Blur);
      result->Success();
    } else if (call.method_name() == "registerHotkey") {
      if (!hotkey_registered_) {
        hotkey_registered_ = RegisterHotKey(GetHandle(), kToggleHotkey,
            kToggleModifiers | MOD_NOREPEAT, kToggleKey);
      }
      if (hotkey_registered_) result->Success();
      else result->Error("hotkey", Utf8FromUtf16(ToggleShortcut().c_str()) + " is unavailable");
    } else if (call.method_name() == "availableBytes") {
      const auto* path = call.arguments() ? std::get_if<std::string>(call.arguments()) : nullptr;
      ULARGE_INTEGER free_bytes{};
      if (path && GetDiskFreeSpaceExW(Wide(*path).c_str(), &free_bytes, nullptr, nullptr)) {
        result->Success(flutter::EncodableValue(static_cast<int64_t>(free_bytes.QuadPart)));
      } else {
        result->Success();
      }
    } else if (call.method_name() == "clipboardFiles") {
      flutter::EncodableList paths;
      if (IsClipboardFormatAvailable(CF_HDROP)) {
        if (!OpenClipboard(GetHandle())) {
          result->Error("clipboard", "Cannot read files from the clipboard");
          return;
        }
        paths = DropPaths(static_cast<HDROP>(GetClipboardData(CF_HDROP)));
        CloseClipboard();
      }
      result->Success(flutter::EncodableValue(paths));
    } else if (call.method_name() == "cancelImage" && call.arguments()) {
      image_clipboard_.Cancel(call.arguments()->LongValue());
      result->Success();
    } else if (call.method_name() == "copyFile" || call.method_name() == "copyText" ||
               call.method_name() == "beginImage" || call.method_name() == "finishImage") {
      const auto* args = call.arguments() ? std::get_if<flutter::EncodableList>(call.arguments()) : nullptr;
      bool ok = false;
      if (args && args->size() == 2 && (call.method_name() == "copyFile" || call.method_name() == "copyText")) {
        auto* value = std::get_if<std::string>(&args->at(1));
        const auto sequence = static_cast<DWORD>(args->at(0).LongValue());
        ok = value && (call.method_name() == "copyFile"
            ? CopyFileDrop(GetHandle(), Wide(*value), sequence)
            : CopyText(GetHandle(), Wide(*value), sequence));
        if (ok) image_clipboard_.Cancel();
      } else if (args && args->size() == 2 && call.method_name() == "beginImage") {
        ok = image_clipboard_.Begin(args->at(0).LongValue(), static_cast<DWORD>(args->at(1).LongValue()));
      } else if (args && args->size() == 4 && call.method_name() == "finishImage") {
        auto* bytes = std::get_if<std::vector<uint8_t>>(&args->at(3));
        ok = bytes && image_clipboard_.Finish(args->at(0).LongValue(),
            std::get<int>(args->at(1)), std::get<int>(args->at(2)), *bytes);
      }
      if (ok) result->Success();
      else result->Error("clipboard", "Cannot copy to the clipboard");
    } else if (call.method_name() == "openDownload" || call.method_name() == "openSettings") {
      const bool folder = call.method_name() == "openDownload";
      const auto* arg = call.arguments() ? std::get_if<std::string>(call.arguments()) : nullptr;
      const std::wstring target = folder && arg ? Wide(*arg) : L"ms-settings:startupapps";
      if (reinterpret_cast<INT_PTR>(ShellExecuteW(GetHandle(), L"open", target.c_str(),
                                                nullptr, nullptr, SW_SHOWNORMAL)) > 32) {
        result->Success();
      } else {
        result->Error(folder ? "open" : "settings", "Cannot open destination");
      }
    } else if (call.method_name() == "getStartup") {
      const auto status = RegGetValueW(HKEY_CURRENT_USER, kRunKey, kStartupName,
          RRF_RT_REG_SZ, nullptr, nullptr, nullptr);
      if (status != ERROR_SUCCESS && status != ERROR_FILE_NOT_FOUND) {
        result->Error("startup", "Cannot read startup registration", flutter::EncodableValue(static_cast<int>(status)));
      } else {
        const bool enabled = status == ERROR_SUCCESS;
        result->Success(flutter::EncodableValue(flutter::EncodableMap{
            {flutter::EncodableValue("enabled"), flutter::EncodableValue(enabled)},
            {flutter::EncodableValue("blocked"), flutter::EncodableValue(enabled && StartupBlocked())},
        }));
      }
    } else if (call.method_name() == "setStartup") {
      const auto* enabled = call.arguments() ? std::get_if<bool>(call.arguments()) : nullptr;
      const auto status = enabled ? SetStartup(*enabled) : ERROR_INVALID_PARAMETER;
      if (status == ERROR_SUCCESS) result->Success();
      else result->Error("startup", "Cannot change startup registration", flutter::EncodableValue(static_cast<int>(status)));
    } else if (call.method_name() == "initNotifications") {
      if (!native_ready_) StartCliServer(GetHandle(), CurrentSid());
      native_ready_ = true;
      result->Success();
      if (activation_pending_) PostMessageW(GetHandle(), kAlliumActivateMessage, 0, 0);
    } else if (call.method_name() == "notify" || call.method_name() == "notifyPairing") {
      const bool pairing = call.method_name() == "notifyPairing";
      if (pairing_balloon_ && !pairing) { result->Success(); return; }
      const auto* args = call.arguments() ? std::get_if<flutter::EncodableMap>(call.arguments()) : nullptr;
      if (!args) { result->Error("notification", "Missing notification content"); return; }
      NOTIFYICONDATAW data{};
      data.cbSize = sizeof(data);
      data.hWnd = GetHandle();
      data.uID = kTrayId;
      data.uFlags = NIF_INFO;
      const auto title = BalloonText(*args, "title", 63);
      const auto body = BalloonText(*args, "body", 255);
      wcscpy_s(data.szInfoTitle, title.c_str());
      wcscpy_s(data.szInfo, body.c_str());
      data.dwInfoFlags = NIIF_INFO | NIIF_RESPECT_QUIET_TIME;
      if (Shell_NotifyIconW(NIM_MODIFY, &data)) {
        pairing_balloon_ = pairing;
        result->Success();
      } else {
        result->Error("notification", "Cannot display notification");
      }
    } else if (call.method_name() == "clearPairingNotification") {
      if (pairing_balloon_) {
        NOTIFYICONDATAW data{};
        data.cbSize = sizeof(data); data.hWnd = GetHandle();
        data.uID = kTrayId; data.uFlags = NIF_INFO;
        Shell_NotifyIconW(NIM_MODIFY, &data);
        pairing_balloon_ = false;
      }
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
  // Flutter requests SetFocus on its own child as the first routes mount.
  // A hidden parent alone does not prevent this from taking foreground.
  HWND view = flutter_controller_->view()->GetNativeWindow();
  if (start_hidden_) EnableWindow(view, FALSE);
  SetChildContent(view);
  DragAcceptFiles(GetHandle(), TRUE);

  if (!start_hidden_) {
    flutter_controller_->engine()->SetNextFrameCallback([this]() { Show(); });
  }

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::PrepareForOpen() {
  if (!start_hidden_) return;
  start_hidden_ = false;
  HWND view = flutter_controller_->view()->GetNativeWindow();
  EnableWindow(view, TRUE);
  if (GetActiveWindow() == GetHandle()) SetFocus(view);
}

void FlutterWindow::OnDestroy() {
  if (GetHandle()) {
    if (hotkey_registered_) UnregisterHotKey(GetHandle(), kToggleHotkey);
    hotkey_registered_ = false;
    DragAcceptFiles(GetHandle(), FALSE);
  }
  native_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (message == kCliMessage && native_channel_) {
    DispatchCli(*native_channel_);
    return 0;
  }
  if (message == WM_DESTROY && hotkey_registered_) {
    UnregisterHotKey(hwnd, kToggleHotkey);
    hotkey_registered_ = false;
  }
  if (message == WM_HOTKEY && wparam == kToggleHotkey && native_channel_) {
    native_channel_->InvokeMethod("toggleWindow", nullptr);
    return 0;
  }
  if (message == WM_DROPFILES) {
    const auto drop = reinterpret_cast<HDROP>(wparam);
    const auto paths = DropPaths(drop);
    DragFinish(drop);
    if (native_channel_ && !paths.empty()) {
      native_channel_->InvokeMethod("droppedFiles", std::make_unique<flutter::EncodableValue>(paths));
    }
    return 0;
  }
  // Legacy tray callbacks deliver WM_RBUTTONUP for keyboard context activation, too.
  if (message == kTrayMessage && wparam == kTrayId &&
      (lparam == WM_RBUTTONUP || lparam == WM_CONTEXTMENU)) {
    switch (ShowTrayMenu(hwnd, hotkey_registered_)) {
      case kTrayOpen:
        if (native_channel_) native_channel_->InvokeMethod("showWindow", nullptr);
        break;
      case kTrayExit:
        PostQuitMessage(0);
        break;
    }
    return 0;
  }
  // Handle our activation and balloon click before tray_manager consumes its message.
  if (message == kAlliumActivateMessage ||
      (message == kTrayMessage && wparam == kTrayId && lparam == NIN_BALLOONUSERCLICK)) {
    // On the first explicit open, let Dart finish deferred window setup
    // before showing. Later activations restore synchronously as before.
    if (!start_hidden_) UpdateFloatingWindow(hwnd, WindowRequest::Show);
    if (message == kAlliumActivateMessage && !native_ready_) {
      activation_pending_ = true;
    } else if (native_channel_) {
      if (start_hidden_) native_channel_->InvokeMethod("showWindow", nullptr);
      const char* reason = message == kAlliumActivateMessage ? "open" :
          (pairing_balloon_ ? "pairing" : "open");
      activation_pending_ = false;
      native_channel_->InvokeMethod("activated",
          std::make_unique<flutter::EncodableValue>(reason));
    }
    return 0;
  }
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
