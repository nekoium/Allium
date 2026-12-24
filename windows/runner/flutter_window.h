#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>
#include <flutter/method_channel.h>
#include <flutter/encodable_value.h>

#include "win32_window.h"
#include "image_clipboard.h"

constexpr UINT kAlliumActivateMessage = WM_APP + 43;

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  FlutterWindow(const flutter::DartProject& project, bool start_hidden);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;
  ImageClipboard image_clipboard_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  void PrepareForOpen();
  bool start_hidden_;
  bool hotkey_registered_ = false;
  bool native_ready_ = false;
  bool activation_pending_ = false;
  bool pairing_balloon_ = false;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> native_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
