#pragma once
#include <windows.h>
#include <string>
#include <system_error>

// Match ATL's default Windows ANSI code-page conversion, including lifetime.
// BiLiMusic's storage keys are ASCII; existing upstream key names are preserved.
class BiLiAnsiToWide {
 private:
  std::wstring value_;

 public:
  // ATL exposes this mutable pointer; WinCred's CREDENTIALW needs LPWSTR.
  // Copies are forbidden so the pointer always belongs to this conversion.
  LPWSTR m_psz = nullptr;

  explicit BiLiAnsiToWide(const char* input) {
    if (input == nullptr) return;
    const int count = MultiByteToWideChar(CP_ACP, 0, input, -1, nullptr, 0);
    if (count == 0) {
      throw std::system_error(GetLastError(), std::system_category());
    }
    value_.resize(static_cast<size_t>(count));
    if (MultiByteToWideChar(CP_ACP, 0, input, -1, value_.data(), count) == 0) {
      throw std::system_error(GetLastError(), std::system_category());
    }
    value_.resize(static_cast<size_t>(count - 1));
    m_psz = value_.data();
  }
  BiLiAnsiToWide(const BiLiAnsiToWide&) = delete;
  BiLiAnsiToWide& operator=(const BiLiAnsiToWide&) = delete;
  BiLiAnsiToWide(BiLiAnsiToWide&&) = delete;
  BiLiAnsiToWide& operator=(BiLiAnsiToWide&&) = delete;
  operator LPCWSTR() const { return m_psz; }
};

class BiLiWideToAnsi {
 private:
  std::string value_;

 public:
  LPSTR m_psz = nullptr;

  explicit BiLiWideToAnsi(const wchar_t* input) {
    if (input == nullptr) return;
    const int count = WideCharToMultiByte(CP_ACP, 0, input, -1, nullptr, 0, nullptr, nullptr);
    if (count == 0) {
      throw std::system_error(GetLastError(), std::system_category());
    }
    value_.resize(static_cast<size_t>(count));
    if (WideCharToMultiByte(CP_ACP, 0, input, -1, value_.data(), count, nullptr, nullptr) == 0) {
      throw std::system_error(GetLastError(), std::system_category());
    }
    value_.resize(static_cast<size_t>(count - 1));
    m_psz = value_.data();
  }
  BiLiWideToAnsi(const BiLiWideToAnsi&) = delete;
  BiLiWideToAnsi& operator=(const BiLiWideToAnsi&) = delete;
  BiLiWideToAnsi(BiLiWideToAnsi&&) = delete;
  BiLiWideToAnsi& operator=(BiLiWideToAnsi&&) = delete;
  operator const char*() const { return m_psz; }
};
