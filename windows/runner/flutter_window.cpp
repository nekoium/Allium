#include "flutter_window.h"

#include <optional>
#include <shellapi.h>
#include <flutter/standard_method_codec.h>
#include "resource.h"

namespace {
constexpr UINT kTrayMessage = WM_USER + 1;
// tray_manager 0.5.2 owns icon 1 on the runner HWND; only modify its balloon.
constexpr UINT kTrayId = 1;

std::wstring BalloonText(const flutter::EncodableMap& args, const char* key,
                         size_t limit) {
  auto it = args.find(flutter::EncodableValue(key));
  if (it == args.end()) return {};
  auto value = std::get_if<std::string>(&it->second);
  if (!value) return {};
  int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value->data(),
      static_cast<int>(value->size()), nullptr, 0);
  if (size <= 0) return {};
  std::wstring text(size, L'\0');
  MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, value->data(),
      static_cast<int>(value->size()), text.data(), size);
  if (text.size() > limit) {
    text.resize(limit);
    if (text.back() >= 0xD800 && text.back() <= 0xDBFF) text.pop_back();
  }
  return text;
}
}

#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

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
    if (call.method_name() == "initNotifications") {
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
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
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
  // Handle our activation and balloon click before tray_manager consumes its message.
  if (message == kAlliumActivateMessage ||
      (message == kTrayMessage && wparam == kTrayId && lparam == NIN_BALLOONUSERCLICK)) {
    ShowWindow(hwnd, IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
    SetForegroundWindow(hwnd);
    if (message == kAlliumActivateMessage && !native_ready_) {
      activation_pending_ = true;
    } else if (native_channel_) {
      const char* reason = message == kAlliumActivateMessage ? "alreadyRunning" :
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
