#pragma once

#include <windows.h>

namespace allium {

enum class WindowRequest { Show, Toggle, Blur };

// WM_NCACTIVATE (window_manager's blur) may arrive after another activation.
// Decide and act on the UI thread without yielding to a channel round trip.
inline void UpdateFloatingWindow(HWND window, WindowRequest request) {
  const HWND active = GetForegroundWindow();
  if (!IsWindowEnabled(window) ||
      (active && active != window && GetAncestor(active, GA_ROOTOWNER) == window)) {
    return;
  }
  const bool is_visible = IsWindowVisible(window) != FALSE;
  if (request == WindowRequest::Blur) {
    if (is_visible && active != window) ShowWindow(window, SW_HIDE);
    return;
  }
  const bool is_minimized = IsIconic(window) != FALSE;
  if (request == WindowRequest::Toggle && is_visible && !is_minimized &&
      active == window) {
    ShowWindow(window, SW_HIDE);
    return;
  }
  ShowWindow(window, is_minimized ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(window);
}

}  // namespace allium
