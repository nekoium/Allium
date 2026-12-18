// From a VS developer shell: cl /std:c++17 /W4 /WX /EHsc test\floating_window_test.cpp
// Shadow the Win32 calls in the production helper. No desktop, HWND creation,
// input registration or Flutter engine is needed.
#include <windows.h>

namespace allium {
HWND__ inbox{}, other{}, dialog{};
HWND foreground = &other;
bool visible = false, minimized = false, enabled = true;
int last_show = -1;
int focuses = 0;

constexpr auto GetForegroundWindow = [] { return foreground; };
constexpr auto IsWindowEnabled = [](HWND) { return enabled; };
constexpr auto IsWindowVisible = [](HWND) { return visible; };
constexpr auto IsIconic = [](HWND) { return minimized; };
constexpr auto GetAncestor = [](HWND window, UINT flag) {
  return window == &dialog && flag == GA_ROOTOWNER ? &inbox : window;
};
constexpr auto ShowWindow = [](HWND, int command) {
  last_show = command;
  visible = command != SW_HIDE;
  if (command == SW_RESTORE) minimized = false;
  if (!visible) foreground = &other;
};
constexpr auto SetForegroundWindow = [](HWND window) {
  ++focuses;
  foreground = window;
};
}  // namespace allium

#include "../windows/runner/floating_window.h"

#define CHECK(condition) if (!(condition)) return __LINE__

int main() {
  using namespace allium;
  auto request = [](WindowRequest action) { UpdateFloatingWindow(&inbox, action); };
  request(WindowRequest::Show);
  CHECK(visible && foreground == &inbox && focuses == 1);
  foreground = &other;
  request(WindowRequest::Blur);
  CHECK(!visible && last_show == SW_HIDE);
  request(WindowRequest::Toggle);
  CHECK(visible && foreground == &inbox && focuses == 2);

  // Shortcut beats blur; late and duplicate blur events must be harmless.
  foreground = &other;
  request(WindowRequest::Toggle);
  request(WindowRequest::Blur);
  request(WindowRequest::Blur);
  CHECK(visible && foreground == &inbox && focuses == 3);
  request(WindowRequest::Toggle);
  CHECK(!visible);
  request(WindowRequest::Toggle);
  CHECK(visible && foreground == &inbox && focuses == 4);
  minimized = true;
  request(WindowRequest::Toggle);
  CHECK(visible && !minimized && last_show == SW_RESTORE && focuses == 5);

  foreground = &dialog;
  request(WindowRequest::Blur);
  request(WindowRequest::Toggle);
  CHECK(visible && foreground == &dialog && focuses == 5);
  enabled = false;
  foreground = nullptr;
  request(WindowRequest::Blur);
  CHECK(visible);
  enabled = true;
  request(WindowRequest::Blur);
  CHECK(!visible);
  return 0;
}
