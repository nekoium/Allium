#include "cli.h"

#include <flutter/method_result_functions.h>
#include <sddl.h>

#include <algorithm>
#include <future>
#include <mutex>
#include <thread>

#include "utils.h"

namespace {
using Value = flutter::EncodableValue;
struct Handle {
  HANDLE h;
  ~Handle() { if (h && h != INVALID_HANDLE_VALUE) CloseHandle(h); }
};

std::wstring UserSid(HANDLE process) {
  Handle token{};
  if (!OpenProcessToken(process, TOKEN_QUERY, &token.h)) return {};
  DWORD size = 0;
  GetTokenInformation(token.h, TokenUser, nullptr, 0, &size);
  std::vector<BYTE> data(size);
  if (!GetTokenInformation(token.h, TokenUser, data.data(), size, &size)) return {};
  LPWSTR text = nullptr;
  if (!ConvertSidToStringSidW(reinterpret_cast<TOKEN_USER*>(data.data())->User.Sid, &text)) return {};
  std::wstring sid(text);
  LocalFree(text);
  return sid;
}

std::wstring Pipe(const std::wstring& sid) {
  DWORD session;
  if (!ProcessIdToSessionId(GetCurrentProcessId(), &session)) return {};
  return L"\\\\.\\pipe\\Allium.cli.1." + std::to_wstring(session) + L"." + sid;
}

std::wstring Executable() {
  std::wstring path(32768, L'\0');
  auto n = GetModuleFileNameW(nullptr, path.data(), static_cast<DWORD>(path.size()));
  if (!n || n >= path.size()) return {};
  path.resize(n);
  return path;
}

bool StartHidden() {
  auto path = Executable();
  if (path.empty()) return false;
  auto command = L"\"" + path + L"\" --startup";
  STARTUPINFOW startup{};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION child{};
  if (!CreateProcessW(path.c_str(), command.data(), nullptr, nullptr, FALSE,
                      DETACHED_PROCESS, nullptr, nullptr, &startup, &child)) return false;
  CloseHandle(child.hThread);
  CloseHandle(child.hProcess);
  return true;
}

bool Write(HANDLE file, const std::string& bytes) {
  for (size_t i = 0; i < bytes.size();) {
    DWORD n;
    const auto count = static_cast<DWORD>((std::min<size_t>)(bytes.size() - i, 65536));
    if (!WriteFile(file, bytes.data() + i, count, &n, nullptr) || !n) return false;
    i += n;
  }
  return true;
}

int Print(int code, std::string text) {
  text += '\n';
  const auto stream = code ? STD_ERROR_HANDLE : STD_OUTPUT_HANDLE;
  HANDLE out = GetStdHandle(stream);
  if (!out || out == INVALID_HANDLE_VALUE) {
    AttachConsole(ATTACH_PARENT_PROCESS);
    out = GetStdHandle(stream);
  }
  DWORD mode;
  if (GetConsoleMode(out, &mode)) {
    int length = MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, nullptr, 0);
    std::wstring wide(length, L'\0');
    MultiByteToWideChar(CP_UTF8, 0, text.c_str(), -1, wide.data(), length);
    DWORD written;
    if (!WriteConsoleW(out, wide.data(), length - 1, &written, nullptr)) return 5;
  } else if (!Write(out, text)) return 5;
  return code;
}

struct Request {
  flutter::EncodableList arguments;
  std::promise<std::string> reply;
};
// A window message carries no pointers or caller-controlled parameters.
std::mutex lock;
std::shared_ptr<Request> pending;

void Serve(HWND window, const std::wstring& sid) {
  const auto acl = L"D:P(A;;GA;;;" + sid + L")";
  SECURITY_ATTRIBUTES sa{sizeof(sa), nullptr, FALSE};
  if (!ConvertStringSecurityDescriptorToSecurityDescriptorW(
          acl.c_str(), SDDL_REVISION_1, &sa.lpSecurityDescriptor, nullptr)) return;
  Handle pipe{CreateNamedPipeW(Pipe(sid).c_str(),
      PIPE_ACCESS_DUPLEX | FILE_FLAG_FIRST_PIPE_INSTANCE,
      PIPE_TYPE_MESSAGE | PIPE_READMODE_MESSAGE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS,
      1, 65536, 65536, 0, &sa)};
  LocalFree(sa.lpSecurityDescriptor);
  if (pipe.h == INVALID_HANDLE_VALUE) return;
  // One message contains only the caller's cwd and Windows argv (at most
  // 32767 UTF-16 units each). File contents never traverse the control pipe.
  std::string buffer(2 * 32768 * 3, '\0');
  while (ConnectNamedPipe(pipe.h, nullptr) || GetLastError() == ERROR_PIPE_CONNECTED) {
    DWORD n;
    if (ReadFile(pipe.h, buffer.data(), static_cast<DWORD>(buffer.size()), &n, nullptr) &&
        n && buffer[n-1] == '\0') {
      auto request = std::make_shared<Request>();
      for (size_t i = 0; i < n;) {
        auto end = buffer.find('\0', i);
        request->arguments.emplace_back(buffer.substr(i, end - i));
        i = end + 1;
      }
      auto reply = request->reply.get_future();
      {
        std::lock_guard<std::mutex> guard(lock);
        pending = request;
      }
      if (!PostMessageW(window, kCliMessage, 0, 0)) return;
      auto result = reply.get();
      const uint64_t length = result.size();
      DWORD sent;
      if (WriteFile(pipe.h, &length, sizeof(length), &sent, nullptr) && Write(pipe.h, result)) {
        FlushFileBuffers(pipe.h);
      }
    }
    DisconnectNamedPipe(pipe.h);
  }
}
}  // namespace

std::wstring CurrentSid() { return UserSid(GetCurrentProcess()); }

void RememberExecutable() {
  auto path = Executable();
  if (!path.empty()) RegSetKeyValueW(HKEY_CURRENT_USER, L"Software\\nekoium\\Allium",
      L"ExecutablePath", REG_SZ, path.c_str(), static_cast<DWORD>((path.size()+1)*sizeof(wchar_t)));
}

void StartCliServer(HWND window, const std::wstring& sid) {
  std::thread(Serve, window, sid).detach();
}

void DispatchCli(flutter::MethodChannel<Value>& channel) {
  std::shared_ptr<Request> request;
  {
    std::lock_guard<std::mutex> guard(lock);
    request.swap(pending);
  }
  if (!request) return;
  channel.InvokeMethod("cli", std::make_unique<Value>(request->arguments),
      std::make_unique<flutter::MethodResultFunctions<Value>>(
          [request](const Value* value) {
            auto text = value ? std::get_if<std::string>(value) : nullptr;
            request->reply.set_value(text ? *text : "");
          },
          [request](const auto&, const auto&, const auto*) { request->reply.set_value(""); },
          [request]() { request->reply.set_value(""); }));
}

int RunCli(const std::vector<std::string>& args, const std::wstring& sid) {
  const bool json = std::find(args.begin(), args.end(), "--json") != args.end();
  if (args.size() == 1 || (args.size() == 2 && args.back() == "--json")) {
    if (args.front() == "--version") return Print(0, json ?
        "{\"version\":\"" FLUTTER_VERSION "\",\"cli\":1}" : "Allium " FLUTTER_VERSION " CLI 1");
    if (args.front() == "--help" || args.front() == "help" || args.front() == "-h") {
      constexpr char help[] = "allium [command] [--json] | --version | --help\n"
          "  send --text TEXT | (--file PATH | --image PATH)... [--confirm-large]\n"
          "  list | search QUERY  [--type text|file|image] [--limit N] [--since ISO8601]\n"
          "  get ID [--export NEW_PATH] | status | delete ID --yes\n"
          "Local inbox only. Sync is asynchronous. See SKILL.md for details.";
      if (!json) return Print(0, help);
      std::string escaped;
      for (char c : std::string(help)) escaped += c == '\n' ? "\\n" : std::string(1, c);
      return Print(0, "{\"help\":\"" + escaped + "\"}");
    }
  }
  auto failed = [json]() { return Print(6, json ? "{\"error\":\"unavailable\"}" :
      "unavailable: check the running Allium version and inbox before retrying."); };
  auto name = Pipe(sid);
  std::wstring cwd(32768, L'\0');
  auto size = GetCurrentDirectoryW(static_cast<DWORD>(cwd.size()), cwd.data());
  if (!size || size >= cwd.size() || name.empty()) return failed();
  std::string message = Utf8FromUtf16(cwd.c_str()) + '\0';
  for (auto& arg : args) message += arg + '\0';
  Handle pipe{INVALID_HANDLE_VALUE};
  auto deadline = GetTickCount64() + 15000;
  bool launched = false;
  while (pipe.h == INVALID_HANDLE_VALUE) {
    pipe.h = CreateFileW(name.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr,
        OPEN_EXISTING, SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION, nullptr);
    if (pipe.h != INVALID_HANDLE_VALUE) break;
    auto error = GetLastError();
    if (GetTickCount64() >= deadline || (error != ERROR_FILE_NOT_FOUND && error != ERROR_PIPE_BUSY)) return failed();
    if (!launched && error == ERROR_FILE_NOT_FOUND) {
      if (!StartHidden()) return failed();
      launched = true;
    }
    Sleep(40);
  }
  ULONG pid;
  if (!GetNamedPipeServerProcessId(pipe.h, &pid)) return failed();
  Handle server{OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid)};
  if (!server.h || UserSid(server.h) != sid) return failed();
  DWORD n;
  if (!WriteFile(pipe.h, message.data(), static_cast<DWORD>(message.size()), &n, nullptr) || n != message.size()) return failed();
  uint64_t length;
  if (!ReadFile(pipe.h, &length, sizeof(length), &n, nullptr) || n != sizeof(length) || !length) return failed();
  std::string response;
  char bytes[16384];
  while (response.size() < length) {
    if (!ReadFile(pipe.h, bytes, sizeof(bytes), &n, nullptr) || !n) return failed();
    response.append(bytes, n);
  }
  if (response.size() != length || response[0] < '0' || response[0] > '6') return failed();
  return Print(response[0] - '0', response.substr(1));
}
