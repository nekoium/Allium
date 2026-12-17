#pragma once

#include <windows.h>
#include <future>
#include <thread>
#include <vector>

// Only the platform thread calls Begin/Finish. A separate message pump lets
// WM_RENDERFORMAT wait for Flutter without blocking the method channel.
class ImageClipboard {
 public:
  ~ImageClipboard();
  bool Begin(int64_t id, DWORD sequence);
  bool Finish(int64_t id, int width, int height, const std::vector<uint8_t>& rgba);
  void Cancel(int64_t id = 0);

 private:
  static LRESULT CALLBACK Proc(HWND hwnd, UINT msg, WPARAM w, LPARAM l);
  void Render();
  void Stop(HGLOBAL dib);

  int64_t id_ = 0;
  std::thread thread_;
  std::promise<HGLOBAL> pixels_;
  HWND owner_ = nullptr;
  std::future<HGLOBAL> pending_;
  bool transferred_ = false;
  bool success_ = false;
};
