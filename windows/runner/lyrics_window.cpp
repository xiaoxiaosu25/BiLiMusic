#include "lyrics_window.h"

#include <windowsx.h>

#include <algorithm>
#include <cmath>
#include <utility>

namespace {
constexpr wchar_t kClassName[] = L"BiLiMusicLyrics";
constexpr COLORREF kBackground = RGB(1, 2, 3);
constexpr UINT kLineStyle =
    DT_SINGLELINE | DT_CENTER | DT_VCENTER | DT_END_ELLIPSIS | DT_NOPREFIX;
}  // namespace

LyricsWindow::LyricsWindow(std::function<void(const char*)> action)
    : action_(std::move(action)) {}

LyricsWindow::~LyricsWindow() { Close(); }

bool LyricsWindow::Update(HWND main_window, LyricsDisplay display, bool visible) {
  display_ = std::move(display);
  if (!visible) {
    if (window_) ShowWindow(window_, SW_HIDE);
    hover_ = false;
    return true;
  }
  if (!window_) {
    static const ATOM registered_class = [] {
      WNDCLASSW window_class = {};
      window_class.lpfnWndProc = WindowProc;
      window_class.hInstance = GetModuleHandleW(nullptr);
      window_class.hCursor = LoadCursorW(nullptr, IDC_ARROW);
      window_class.lpszClassName = kClassName;
      return RegisterClassW(&window_class);
    }();
    if (!registered_class) return false;
    if (!CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE |
                             WS_EX_LAYERED,
                         kClassName, L"BiLiMusic Lyrics", WS_POPUP,
                         0, 0, 760, 148, nullptr, nullptr,
                         GetModuleHandleW(nullptr), this)) {
      return false;
    }
    if (!SetLayeredWindowAttributes(window_, kBackground, 255, LWA_COLORKEY)) {
      Close();
      return false;
    }
    Reset(main_window);
  }
  EnsureFonts();
  RECT bounds = {};
  GetWindowRect(window_, &bounds);
  const int height = Scale((std::max)(148, static_cast<int>(display_.font_size * 2.6 + 54)));
  if (bounds.bottom - bounds.top != height) {
    SetWindowPos(window_, nullptr, bounds.left, bounds.bottom - height, bounds.right - bounds.left, height,
                 SWP_NOACTIVATE | SWP_NOZORDER | SWP_NOSENDCHANGING);
  }
  if (!IsWindowVisible(window_)) ShowWindow(window_, SW_SHOWNOACTIVATE);
  InvalidateRect(window_, nullptr, FALSE);
  return true;
}

int LyricsWindow::Scale(int logical) const {
  return MulDiv(logical, GetDpiForWindow(window_), 96);
}

void LyricsWindow::Lock(bool locked) {
  if (!window_) return;
  locked_ = locked;
  hover_ = false;
  auto style = GetWindowLongPtrW(window_, GWL_EXSTYLE);
  style = locked ? style | WS_EX_TRANSPARENT : style & ~WS_EX_TRANSPARENT;
  SetWindowLongPtrW(window_, GWL_EXSTYLE, style);
  InvalidateRect(window_, nullptr, FALSE);
}

void LyricsWindow::Reset(HWND main_window) {
  if (!window_) return;
  const HMONITOR target = MonitorFromWindow(main_window, MONITOR_DEFAULTTONEAREST);
  MONITORINFO monitor = {sizeof(monitor)};
  if (!GetMonitorInfoW(target, &monitor)) return;
  const auto& work = monitor.rcWork;
  const int dpi = static_cast<int>(GetDpiForWindow(main_window));
  const int width = (std::min)(MulDiv(760, dpi, 96), static_cast<int>(work.right - work.left));
  const int height = (std::min)(MulDiv((std::max)(148, static_cast<int>(display_.font_size * 2.6 + 54)), dpi, 96), static_cast<int>(work.bottom - work.top));
  SetWindowPos(window_, HWND_TOPMOST,
               work.left + (work.right - work.left - width) / 2,
               (std::max)(work.top, work.bottom - height - MulDiv(24, dpi, 96)),
               width, height, SWP_NOACTIVATE);
}

void LyricsWindow::Close() {
  if (window_) DestroyWindow(window_);
  ClearFonts();
}

void LyricsWindow::ClearFonts() {
  if (main_font_) DeleteObject(main_font_);
  if (small_font_) DeleteObject(small_font_);
  if (toolbar_font_) DeleteObject(toolbar_font_);
  main_font_ = small_font_ = toolbar_font_ = nullptr;
}

void LyricsWindow::EnsureFonts() {
  const UINT dpi = GetDpiForWindow(window_);
  if (main_font_ && font_size_ == display_.font_size && font_dpi_ == dpi) return;
  ClearFonts();
  font_size_ = display_.font_size;
  font_dpi_ = dpi;
  auto font = [&](int size, int weight) {
    return CreateFontW(-Scale(size), 0, 0, 0, weight, FALSE, FALSE, FALSE,
      DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
      ANTIALIASED_QUALITY, DEFAULT_PITCH, L"Microsoft YaHei");
  };
  main_font_ = font(display_.font_size, FW_SEMIBOLD);
  small_font_ = font(static_cast<int>(display_.font_size * .75), FW_MEDIUM);
  toolbar_font_ = font(13, FW_NORMAL);
}

void LyricsWindow::DisplayOptions() {
  HMENU menu = CreatePopupMenu();
  AppendMenuW(menu, MF_STRING, 1, L"增大字号");
  AppendMenuW(menu, MF_STRING, 2, L"减小字号");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING | (display_.double_line ? MF_CHECKED : 0), 3, L"双行歌词");
  AppendMenuW(menu, MF_STRING, 4, L"显示／隐藏翻译");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, 5, L"暖金高亮");
  AppendMenuW(menu, MF_STRING, 6, L"薄荷高亮");
  AppendMenuW(menu, MF_STRING, 7, L"晴蓝高亮");
  AppendMenuW(menu, MF_STRING, 8, L"纯白高亮");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, 9, L"重置位置");
  AppendMenuW(menu, MF_STRING, 10, L"详细显示设置…");
  POINT cursor = {};
  GetCursorPos(&cursor);
  const UINT choice = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY,
                                    cursor.x, cursor.y, 0, window_, nullptr);
  DestroyMenu(menu);
  const char* actions[] = {"", "lyrics_font_up", "lyrics_font_down", "lyrics_lines",
    "lyrics_translation", "lyrics_gold", "lyrics_mint", "lyrics_blue", "lyrics_white",
    "lyrics_reset", "lyrics_options"};
  if (choice > 0 && choice < 11) action_(actions[choice]);
}

void LyricsWindow::Draw(HDC dc, const RECT& bounds) const {
  const auto brush = CreateSolidBrush(kBackground);
  FillRect(dc, &bounds, brush);
  DeleteObject(brush);
  SetBkMode(dc, TRANSPARENT);
  const int left = Scale(20);
  const int main_height = Scale(static_cast<int>(display_.font_size * 1.45));
  const int secondary_height = Scale(static_cast<int>(display_.font_size * .75 * 1.45));
  const int bottom = bounds.bottom - Scale(12);
  RECT primary = {left, bottom - secondary_height - Scale(3) - main_height,
                  bounds.right - left, bottom - secondary_height - Scale(3)};
  RECT secondary = {left, primary.bottom + Scale(3), bounds.right - left, bottom};
  auto old_font = SelectObject(dc, main_font_);
  auto text_width = [&](const std::wstring& text) {
    SIZE size = {};
    GetTextExtentPoint32W(dc, text.c_str(), static_cast<int>(text.size()), &size);
    return static_cast<int>(size.cx);
  };
  auto segment = [&](const std::wstring& text, int x, int y, COLORREF color) {
    SetTextColor(dc, RGB(0, 0, 0));
    for (const auto& delta : {POINT{-1, 0}, POINT{1, 0}, POINT{0, -1}, POINT{0, 2}}) {
      TextOutW(dc, x + Scale(delta.x), y + Scale(delta.y), text.c_str(), static_cast<int>(text.size()));
    }
    SetTextColor(dc, color);
    TextOutW(dc, x, y, text.c_str(), static_cast<int>(text.size()));
  };
  auto line = [&](const std::wstring& text, const RECT& area, double progress,
                  bool words, COLORREF color) {
    const int saved = SaveDC(dc);
    IntersectClipRect(dc, area.left, area.top, area.right, area.bottom);
    const int width = text_width(text);
    const int overflow = (std::max)(0, width - static_cast<int>(area.right - area.left));
    const int shift = display_.reduce_motion ? 0 : static_cast<int>(std::lround(overflow * std::clamp(progress, 0.0, 1.0)));
    if (words) primary_shift_ = shift;
    TEXTMETRICW metrics = {};
    GetTextMetricsW(dc, &metrics);
    int x = overflow > 0 ? area.left - shift : (area.left + area.right - width) / 2;
    const int y = (area.top + area.bottom - metrics.tmHeight) / 2;
    if (overflow > 0 && display_.reduce_motion) {
      RECT clipped = area;
      SetTextColor(dc, color);
      DrawTextW(dc, text.c_str(), static_cast<int>(text.size()), &clipped, kLineStyle);
      RestoreDC(dc, saved);
      return;
    }
    std::wstring suffix;
    if (words) for (const auto& word : display_.words) suffix += word.text;
    if (!suffix.empty() && text.size() >= suffix.size() &&
        text.compare(text.size() - suffix.size(), suffix.size(), suffix) == 0) {
      const auto prefix = text.substr(0, text.size() - suffix.size());
      segment(prefix, x, y, display_.color);
      x += text_width(prefix);
      for (const auto& word : display_.words) {
        const int size = text_width(word.text);
        segment(word.text, x, y, display_.color);
        if (word.fill > 0) {
          const int clip = SaveDC(dc);
          IntersectClipRect(dc, x, area.top, x + static_cast<int>(std::lround(size * std::clamp(word.fill, 0.0, 1.0))), area.bottom);
          segment(word.text, x, y, display_.highlight);
          RestoreDC(dc, clip);
        }
        x += size;
      }
    } else { segment(text, x, y, color); }
    RestoreDC(dc, saved);
  };
  line(display_.current, primary, display_.progress, true,
       display_.timed ? display_.highlight : display_.color);
  SelectObject(dc, small_font_);
  if (display_.double_line) line(display_.secondary, secondary, display_.secondary_progress,
                                 false, display_.color);
  if (hover_ && !locked_) {
    SelectObject(dc, toolbar_font_);
    const int width = Scale(301);
    const int x = (bounds.right - width) / 2;
    const auto background = CreateSolidBrush(RGB(32, 41, 34));
    const auto border = CreatePen(PS_SOLID, 1, RGB(67, 78, 68));
    const auto old_brush = SelectObject(dc, background);
    const auto old_pen = SelectObject(dc, border);
    RoundRect(dc, x, Scale(6), x + width, Scale(42), Scale(12), Scale(12));
    SelectObject(dc, old_brush);
    SelectObject(dc, old_pen);
    DeleteObject(background); DeleteObject(border);
    const wchar_t* labels[] = {L"♫", L"上一", display_.playing ? L"暂停" : L"播放",
                              L"下一", L"锁定", L"设置", L"×"};
    SetTextColor(dc, RGB(237, 242, 232));
    for (int i = 0; i < 7; i++) {
      RECT button = {x + Scale(i * 43), Scale(6), x + Scale((i + 1) * 43), Scale(42)};
      DrawTextW(dc, labels[i], -1, &button, kLineStyle);
    }
  }
  SelectObject(dc, old_font);
}

std::vector<uint8_t> LyricsWindow::Pixels(int* width, int* height) const {
  RECT bounds = {};
  if (!window_ || !GetClientRect(window_, &bounds)) return {};
  *width = bounds.right;
  *height = bounds.bottom;
  if (*width <= 0 || *height <= 0) return {};
  BITMAPINFO info = {};
  info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  info.bmiHeader.biWidth = *width;
  info.bmiHeader.biHeight = -*height;
  info.bmiHeader.biPlanes = 1;
  info.bmiHeader.biBitCount = 32;
  info.bmiHeader.biCompression = BI_RGB;
  void* buffer = nullptr;
  HDC dc = CreateCompatibleDC(nullptr);
  HBITMAP bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &buffer, nullptr, 0);
  std::vector<uint8_t> pixels;
  if (dc && bitmap) {
    auto old = SelectObject(dc, bitmap);
    Draw(dc, bounds);
    GdiFlush();
    const auto* data = static_cast<const uint8_t*>(buffer);
    pixels.assign(data, data + static_cast<size_t>(*width) * *height * 4);
    for (size_t index = 0; index < pixels.size(); index += 4) {
      pixels[index + 3] = pixels[index] == 3 && pixels[index + 1] == 2 && pixels[index + 2] == 1 ? 0 : 255;
      if (pixels[index + 3] == 0) pixels[index] = pixels[index + 1] = pixels[index + 2] = 0;
    }
    SelectObject(dc, old);
  }
  if (bitmap) DeleteObject(bitmap);
  if (dc) DeleteDC(dc);
  return pixels;
}

LRESULT CALLBACK LyricsWindow::WindowProc(HWND window, UINT message,
                                         WPARAM wparam, LPARAM lparam) {
  auto* self = reinterpret_cast<LyricsWindow*>(GetWindowLongPtrW(window, GWLP_USERDATA));
  if (message == WM_NCCREATE) {
    self = static_cast<LyricsWindow*>(reinterpret_cast<CREATESTRUCTW*>(lparam)->lpCreateParams);
    self->window_ = window;
    SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
  }
  if (!self) return DefWindowProcW(window, message, wparam, lparam);
  switch (message) {
    case WM_MOUSEACTIVATE:
      return MA_NOACTIVATE;
    case WM_NCHITTEST:
      return self->locked_ ? HTTRANSPARENT : HTCLIENT;
    case WM_MOUSEMOVE:
      if (!self->locked_ && !self->hover_) {
        TRACKMOUSEEVENT tracking = {sizeof(tracking), TME_LEAVE, window, 0};
        TrackMouseEvent(&tracking);
        self->hover_ = true;
        InvalidateRect(window, nullptr, FALSE);
      }
      return 0;
    case WM_MOUSELEAVE:
      self->hover_ = false;
      InvalidateRect(window, nullptr, FALSE);
      return 0;
    case WM_LBUTTONDOWN: {
      if (self->locked_) return 0;
      RECT bounds = {};
      GetClientRect(window, &bounds);
      const int x = GET_X_LPARAM(lparam);
      const int y = GET_Y_LPARAM(lparam);
      const int left = (bounds.right - self->Scale(301)) / 2;
      if (self->hover_ && y >= self->Scale(6) && y < self->Scale(42) && x >= left && x < left + self->Scale(301)) {
        const int button = (x - left) / self->Scale(43);
        const char* actions[] = {"show", "previous", "toggle", "next", "lock", "", "hide_lyrics"};
        if (button == 5) self->DisplayOptions();
        else if (button >= 0 && button < 7) self->action_(actions[button]);
      } else {
        POINT point = {x, GET_Y_LPARAM(lparam)};
        ClientToScreen(window, &point);
        PostMessageW(window, WM_NCLBUTTONDOWN, HTCAPTION, MAKELPARAM(point.x, point.y));
      }
      return 0;
    }
    case WM_RBUTTONUP:
      if (!self->locked_) self->DisplayOptions();
      return 0;
    case WM_DPICHANGED: {
      const auto& rect = *reinterpret_cast<RECT*>(lparam);
      SetWindowPos(window, nullptr, rect.left, rect.top, rect.right - rect.left,
                   rect.bottom - rect.top, SWP_NOACTIVATE | SWP_NOZORDER);
      self->EnsureFonts();
      return 0;
    }
    case WM_PAINT: {
      PAINTSTRUCT paint = {};
      const auto dc = BeginPaint(window, &paint);
      RECT bounds = {};
      GetClientRect(window, &bounds);
      self->Draw(dc, bounds);
      EndPaint(window, &paint);
      return 0;
    }
    case WM_NCDESTROY:
      self->window_ = nullptr;
      self->locked_ = false;
      self->hover_ = false;
      SetWindowLongPtrW(window, GWLP_USERDATA, 0);
      break;
  }
  return DefWindowProcW(window, message, wparam, lparam);
}
