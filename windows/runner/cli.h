#pragma once

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <string>
#include <vector>

constexpr UINT kCliMessage = WM_APP + 44;
void RememberExecutable();
int RunCli(const std::vector<std::string>& args, const std::wstring& sid);
void StartCliServer(HWND window, const std::wstring& sid);
void DispatchCli(flutter::MethodChannel<flutter::EncodableValue>& channel);
std::wstring CurrentSid();
