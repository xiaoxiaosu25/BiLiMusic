#ifndef RUNNER_LYRICS_WINDOW_H_
#define RUNNER_LYRICS_WINDOW_H_

#include <windows.h>

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

struct LyricWord {
  std::wstring text;
  bool active;
  double fill = 0;
};

struct LyricsDisplay {
  std::wstring current;
  std::wstring secondary;
  std::vector<LyricWord> words;
  int font_size;
  COLORREF color = RGB(255, 255, 255);
  COLORREF highlight = RGB(244, 205, 135);
  bool double_line = true;
  bool playing = false;
  bool reduce_motion = false;
  bool timed = false;
  double progress = 0;
  double secondary_progress = 0;
  std::wstring ref_key;
};

class LyricsWindow {
 public:
  explicit LyricsWindow(std::function<void(const char*)> action);
  ~LyricsWindow();
  LyricsWindow(const LyricsWindow&) = delete;
  LyricsWindow& operator=(const LyricsWindow&) = delete;

  bool Update(HWND main_window, LyricsDisplay display, bool visible);
  void Lock(bool locked);
  void Reset(HWND main_window);
  void Close();
  HWND handle() const { return window_; }
  bool locked() const { return locked_; }
  const LyricsDisplay& display() const { return display_; }
  int primary_shift() const { return primary_shift_; }
  std::vector<uint8_t> Pixels(int* width, int* height) const;

 private:
  static LRESULT CALLBACK WindowProc(HWND window, UINT message,
                                     WPARAM wparam, LPARAM lparam);
  void Draw(HDC dc, const RECT& bounds) const;
  int Scale(int logical) const;
  void EnsureFonts();
  void ClearFonts();
  void DisplayOptions();

  HWND window_ = nullptr;
  bool locked_ = false;
  bool hover_ = false;
  LyricsDisplay display_;
  HFONT main_font_ = nullptr;
  HFONT small_font_ = nullptr;
  HFONT toolbar_font_ = nullptr;
  int font_size_ = 0;
  UINT font_dpi_ = 0;
  mutable int primary_shift_ = 0;
  std::function<void(const char*)> action_;
};

#endif  // RUNNER_LYRICS_WINDOW_H_
