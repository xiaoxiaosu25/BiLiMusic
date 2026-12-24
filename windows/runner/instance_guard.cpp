#include "instance_guard.h"
#include <cstdint>

namespace {
struct Identity { DWORD magic = 0x424C4D31; DWORD process = 0; uint64_t window = 0; };
}
InstanceGuard::~InstanceGuard() { Release(); }
void InstanceGuard::Release() {
  if (file_ != INVALID_HANDLE_VALUE) CloseHandle(file_);
  file_ = INVALID_HANDLE_VALUE;
  directory_.clear();
}
int InstanceGuard::Claim(const std::wstring& directory, HWND window, bool activate) {
  error_ = ERROR_SUCCESS;
  if (file_ != INVALID_HANDLE_VALUE) {
    if (directory_ == directory) return 1;
    error_ = ERROR_INVALID_PARAMETER;
    return -1;
  }
  if (directory.empty()) { error_ = ERROR_INVALID_PARAMETER; return -1; }
  const auto path = directory + L"\\.bilimusic.instance";
  file_ = CreateFileW(path.c_str(), GENERIC_READ | GENERIC_WRITE, FILE_SHARE_READ,
      nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_HIDDEN, nullptr);
  if (file_ != INVALID_HANDLE_VALUE) {
    Identity identity;
    identity.process = GetCurrentProcessId();
    identity.window = static_cast<uint64_t>(reinterpret_cast<uintptr_t>(window));
    DWORD bytes = 0;
    if (!WriteFile(file_, &identity, sizeof(identity), &bytes, nullptr) ||
        bytes != sizeof(identity) || !SetEndOfFile(file_) || !FlushFileBuffers(file_)) {
      error_ = GetLastError();
      Release();
      return -1;
    }
    directory_ = directory;
    return 1;
  }
  error_ = GetLastError();
  if (error_ != ERROR_SHARING_VIOLATION) return -1;
  if (!activate) return 0;
  const HANDLE reader = CreateFileW(path.c_str(), GENERIC_READ,
      FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr, OPEN_EXISTING, 0, nullptr);
  if (reader == INVALID_HANDLE_VALUE) return 0;
  Identity identity;
  DWORD bytes = 0;
  const bool read = ReadFile(reader, &identity, sizeof(identity), &bytes, nullptr) != FALSE;
  CloseHandle(reader);
  const auto target = reinterpret_cast<HWND>(static_cast<uintptr_t>(identity.window));
  DWORD process = 0;
  GetWindowThreadProcessId(target, &process);
  if (read && bytes == sizeof(identity) && identity.magic == 0x424C4D31 &&
      process == identity.process && IsWindow(target)) {
    AllowSetForegroundWindow(process);
    PostMessageW(target, kActivateMessage, 0, 0);
  }
  return 0;
}
