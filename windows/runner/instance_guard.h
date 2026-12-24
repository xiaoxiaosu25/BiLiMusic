#ifndef RUNNER_INSTANCE_GUARD_H_
#define RUNNER_INSTANCE_GUARD_H_
#include <windows.h>
#include <string>

// The file lock follows the actual directory, including aliases and casing.
// It stores window identity only, never library contents or credentials.
class InstanceGuard {
 public:
  ~InstanceGuard();
  int Claim(const std::wstring& directory, HWND window, bool activate);
  void Release();
  DWORD error() const { return error_; }
  const std::wstring& directory() const { return directory_; }
  static constexpr UINT kActivateMessage = WM_APP + 114;
 private:
  HANDLE file_ = INVALID_HANDLE_VALUE;
  std::wstring directory_;
  DWORD error_ = ERROR_SUCCESS;
};
#endif
