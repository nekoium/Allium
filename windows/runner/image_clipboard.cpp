#include "image_clipboard.h"

namespace {
HGLOBAL MakeDib(int width, int height, const std::vector<uint8_t>& rgba) {
  if (width <= 0 || height <= 0 || rgba.size() > MAXDWORD ||
      rgba.size() != 4ULL * width * height) return nullptr;
  HGLOBAL data = GlobalAlloc(GMEM_MOVEABLE | GMEM_ZEROINIT,
                             sizeof(BITMAPINFOHEADER) + rgba.size());
  if (!data) return nullptr;
  auto* header = static_cast<BITMAPINFOHEADER*>(GlobalLock(data));
  if (!header) {
    GlobalFree(data);
    return nullptr;
  }
  header->biSize = sizeof(*header);
  header->biWidth = width;
  header->biHeight = height;
  header->biPlanes = 1;
  header->biBitCount = 32;
  header->biSizeImage = static_cast<DWORD>(rgba.size());
  // Flutter gives us top-down RGBA. BI_RGB uses bottom-up BGRA.
  auto* out = reinterpret_cast<uint8_t*>(header + 1);
  for (int y = height; y > 0; --y) {
    auto* row = rgba.data() + static_cast<size_t>(y - 1) * width * 4;
    for (int x = 0; x < width; ++x, row += 4) {
      *out++ = row[2];
      *out++ = row[1];
      *out++ = row[0];
      *out++ = row[3];
    }
  }
  GlobalUnlock(data);
  return data;
}
}  // namespace

ImageClipboard::~ImageClipboard() { Cancel(); }

bool ImageClipboard::Begin(int64_t id, DWORD sequence) {
  if (sequence != GetClipboardSequenceNumber()) return false;
  // Reuse our pending reservation. A paste already waiting on it should
  // receive the latest image, and there is no gap to reclaim from a new owner.
  if (owner_ && GetClipboardOwner() == owner_) {
    id_ = id;
    return true;
  }
  Cancel();
  id_ = id;
  pixels_ = std::promise<HGLOBAL>();
  pending_ = pixels_.get_future();
  transferred_ = success_ = false;
  std::promise<HWND> ready;
  auto started = ready.get_future();
  thread_ = std::thread([this, ready = std::move(ready)]() mutable {
    HWND hwnd = CreateWindowExW(0, L"STATIC", nullptr, 0, 0, 0, 0, 0,
                                HWND_MESSAGE, nullptr, nullptr, nullptr);
    if (hwnd) {
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(this));
      SetWindowLongPtrW(hwnd, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(Proc));
    }
    ready.set_value(hwnd);
    if (!hwnd) return;
    MSG msg;
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
      if (msg.message == WM_APP) break;
      DispatchMessageW(&msg);
    }
    // No early paste: persist the DIB before relinquishing the owner window.
    if (pending_.valid() && OpenClipboard(hwnd)) {
      if (GetClipboardOwner() == hwnd) Render();
      if (!CloseClipboard()) success_ = false;
    }
    if (GetClipboardOwner() != hwnd) success_ = false;
    DestroyWindow(hwnd);
  });
  owner_ = started.get();
  bool claimed = false;
  if (owner_ && OpenClipboard(owner_)) {
    if (sequence == GetClipboardSequenceNumber() && EmptyClipboard()) {
      SetClipboardData(CF_DIB, nullptr);  // Delayed success also returns NULL.
      claimed = IsClipboardFormatAvailable(CF_DIB) != FALSE;
    }
    if (!CloseClipboard()) claimed = false;
  }
  if (!claimed) Cancel();
  return claimed;
}

LRESULT CALLBACK ImageClipboard::Proc(HWND hwnd, UINT msg, WPARAM w, LPARAM l) {
  auto* self = reinterpret_cast<ImageClipboard*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (msg == WM_RENDERFORMAT && w == CF_DIB && self) {
    // The requesting process already has the clipboard open.
    self->Render();
    return 0;
  }
  return DefWindowProcW(hwnd, msg, w, l);
}

void ImageClipboard::Render() {
  if (!pending_.valid()) return;
  auto data = pending_.get();
  if (!data || GetClipboardOwner() != owner_) return;
  transferred_ = success_ = SetClipboardData(CF_DIB, data) != nullptr;
}

void ImageClipboard::Stop(HGLOBAL dib) {
  pixels_.set_value(dib);
  if (owner_) PostMessageW(owner_, WM_APP, 0, 0);
  thread_.join();
  if (!transferred_ && dib) GlobalFree(dib);
  owner_ = nullptr;
}

void ImageClipboard::Cancel(int64_t id) {
  if (thread_.joinable() && (!id || id == id_)) Stop(nullptr);
}

bool ImageClipboard::Finish(int64_t id, int width, int height,
                            const std::vector<uint8_t>& rgba) {
  if (!thread_.joinable() || id != id_) return false;
  Stop(MakeDib(width, height, rgba));
  return success_;
}
