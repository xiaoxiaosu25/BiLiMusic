#include "flutter_window.h"

#include <optional>
#include <algorithm>
#include <vector>
#include <shellapi.h>
#include <commctrl.h>
#include "lyrics_window.h"
#include "pcm_capture.h"
#include "instance_guard.h"
#include "render_recovery.h"
#include "resource.h"
#include <flutter/method_channel.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>

#include "flutter/generated_plugin_registrant.h"

namespace {
// The in-process capture harness uses Flutter input events and never reads
// MSAA/UIA. Keep external accessibility probes out of that mode: the
// bundled engine can dereference a null parent during AX reparenting.
LRESULT CALLBACK CaptureViewProc(HWND window, UINT message, WPARAM wparam,
                                 LPARAM lparam, UINT_PTR id, DWORD_PTR) {
  if (message == WM_GETOBJECT) return 0;
  if (message == WM_NCDESTROY) {
    RemoveWindowSubclass(window, CaptureViewProc, id);
  }
  return DefSubclassProc(window, message, wparam, lparam);
}

using Value = flutter::EncodableValue;
using Map = flutter::EncodableMap;
struct WindowBridge {
  HWND window;
  bool frameless = false;
  bool prevent_close = false;
  bool tray_visible = false;
  bool playing = false;
  bool floating = false;
  bool locked = false;
  NOTIFYICONDATAW tray = {};
  std::unique_ptr<flutter::MethodChannel<Value>> channel;
  std::unique_ptr<LyricsWindow> lyrics;
  PcmCapture pcm;
  InstanceGuard instance;
  std::shared_ptr<RenderRecovery> recovery;
};
std::shared_ptr<WindowBridge> main_bridge;
constexpr UINT kTrayMessage = WM_APP + 112;
std::wstring WideText(const std::string& text) {
  const int count = MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
  std::wstring value(static_cast<size_t>(count), L'\0');
  if (count) MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), value.data(), count);
  return value;
}
std::string Utf8Text(const std::wstring& text) {
  const int count = WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0, nullptr, nullptr);
  std::string value(static_cast<size_t>(count), '\0');
  if (count) WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), value.data(), count, nullptr, nullptr);
  return value;
}
bool Flag(const Map* args, const char* key) {
  if (!args) return false;
  auto it = args->find(Value(key));
  return it != args->end() && std::get_if<bool>(&it->second) && std::get<bool>(it->second);
}
double Number(const Map* args, const char* key, double fallback) {
  if (!args) return fallback;
  auto it = args->find(Value(key));
  if (it == args->end()) return fallback;
  if (auto value = std::get_if<double>(&it->second)) return *value;
  if (auto value = std::get_if<int>(&it->second)) return *value;
  if (auto value = std::get_if<int64_t>(&it->second)) return static_cast<double>(*value);
  return fallback;
}
std::wstring Text(const Map* args, const char* key) {
  if (!args) return {};
  const auto it = args->find(Value(key));
  if (it == args->end()) return {};
  const auto* text = std::get_if<std::string>(&it->second);
  return text ? WideText(*text) : std::wstring();
}
Map WindowMetrics(HWND handle) {
  RECT frame = {};
  GetWindowRect(handle, &frame);
  const double scale = GetDpiForWindow(handle) / 96.0;
  return {{Value("width"), Value((frame.right - frame.left) / scale)},
          {Value("height"), Value((frame.bottom - frame.top) / scale)},
          {Value("maximized"), Value(IsZoomed(handle) != FALSE)},
          {Value("visible"), Value(IsWindowVisible(handle) != FALSE)}};
}
LyricsDisplay ReadLyrics(const Map* args) {
  auto secondary = Text(args, "translation");
  if (secondary.empty()) secondary = Text(args, "next");
  LyricsDisplay display{Text(args, "current"), std::move(secondary), {},
                       static_cast<int>(std::clamp(Number(args, "size", 32), 18.0, 64.0))};
  if (!args) return display;
  auto color = [&](const char* key, DWORD fallback) {
    const DWORD value = static_cast<DWORD>(Number(args, key, fallback));
    return RGB((value >> 16) & 255, (value >> 8) & 255, value & 255);
  };
  display.color = color("color", 0xffffffff);
  display.highlight = color("highlight", 0xfff4cd87);
  if (args->find(Value("doubleLine")) != args->end()) display.double_line = Flag(args, "doubleLine");
  display.playing = Flag(args, "playing");
  display.reduce_motion = Flag(args, "reduceMotion");
  display.timed = Flag(args, "timed");
  display.progress = Number(args, "progress", 0);
  display.secondary_progress = Number(args, "secondaryProgress", 0);
  display.ref_key = Text(args, "refKey");
  const auto it = args->find(Value("words"));
  if (it == args->end()) return display;
  if (const auto* words = std::get_if<flutter::EncodableList>(&it->second)) {
    for (const auto& word : *words) {
      const auto* fields = std::get_if<Map>(&word);
      if (fields) display.words.push_back({Text(fields, "text"), Flag(fields, "active"), Number(fields, "fill", Flag(fields, "active") ? 1 : 0)});
    }
  }
  return display;
}
void PlaceWindow(HWND window, double width, double height) {
  MONITORINFO monitor = {sizeof(MONITORINFO)};
  if (!GetMonitorInfo(MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST), &monitor) ||
      monitor.rcWork.right <= monitor.rcWork.left ||
      monitor.rcWork.bottom <= monitor.rcWork.top) {
    // A disconnected display must not turn a valid window into a zero-sized
    // surface, or pass inverted bounds to std::clamp. Keep its last placement.
    return;
  }
  const double scale = std::max(GetDpiForWindow(window), 96u) / 96.0;
  const double available_width = monitor.rcWork.right - monitor.rcWork.left;
  const double available_height = monitor.rcWork.bottom - monitor.rcWork.top;
  const int w = static_cast<int>(std::clamp(width * scale, std::min(320.0, available_width), available_width));
  const int h = static_cast<int>(std::clamp(height * scale, std::min(100.0, available_height), available_height));
  const int x = monitor.rcWork.left + (monitor.rcWork.right - monitor.rcWork.left - w) / 2;
  const int y = monitor.rcWork.top + (monitor.rcWork.bottom - monitor.rcWork.top - h) / 2;
  SetWindowPos(window, HWND_NOTOPMOST, x, y, w, h, SWP_FRAMECHANGED | SWP_NOACTIVATE);
}
void RegisterWindowBridge(flutter::FlutterViewController* view, HWND window) {
  auto bridge = std::make_shared<WindowBridge>();
  bridge->window = window;
  bridge->channel = std::make_unique<flutter::MethodChannel<Value>>(view->engine()->messenger(), "bilimusic/native_window", &flutter::StandardMethodCodec::GetInstance());
  bridge->recovery = std::make_shared<RenderRecovery>(window, view,
    [owner = bridge.get()](std::function<void(bool)> ready) {
      owner->channel->InvokeMethod("prepare_restart", std::make_unique<Value>(),
        std::make_unique<flutter::MethodResultFunctions<Value>>(
          [ready](const Value* response) {
            const bool* saved = response ? std::get_if<bool>(response) : nullptr;
            ready(saved && *saved);
          },
          [ready](const std::string&, const std::string&, const Value*) { ready(false); },
          [ready]() { ready(false); }));
    }, [owner = bridge.get()]() {
      owner->prevent_close = false;
      PostMessageW(owner->window, WM_CLOSE, 0, 0);
    });
  bridge->lyrics = std::make_unique<LyricsWindow>([owner = bridge.get()](const char* action) {
    owner->channel->InvokeMethod("tray_action", std::make_unique<Value>(action));
  });
  bridge->channel->SetMethodCallHandler([bridge](const flutter::MethodCall<Value>& call, std::unique_ptr<flutter::MethodResult<Value>> result) {
    const HWND handle = bridge->window;
    if (!IsWindow(handle)) { result->Error("closed", "Window is closed"); return; }
    const std::string method = call.method_name();
    const Map* args = call.arguments() ? std::get_if<Map>(call.arguments()) : nullptr;
    if (method == "claim_instance") {
      const int status = bridge->instance.Claim(Text(args, "directory"), handle, !Flag(args, "wait"));
      if (status < 0) {
        result->Error("instance-lock", "The data directory cannot be locked",
          Value(static_cast<int64_t>(bridge->instance.error())));
      } else {
        if (status == 1) bridge->recovery->SetDirectory(bridge->instance.directory());
        result->Success(Value(status == 1));
      }
      return;
    } else if (method == "recovery_status") {
      const auto state = bridge->recovery->snapshot();
      result->Success(Value(Map{
        {Value("frames"), Value(static_cast<int64_t>(state.frames))},
        {Value("probes"), Value(static_cast<int64_t>(state.probes))},
        {Value("timeouts"), Value(static_cast<int64_t>(state.timeouts))},
        {Value("firstFrame"), Value(state.first_frame)},
        {Value("pending"), Value(state.pending)},
        {Value("injected"), Value(state.injected)},
        {Value("nativeDialog"), Value(state.dialog)},
        {Value("restarting"), Value(state.restarting)},
        {Value("replacementPid"), Value(static_cast<int64_t>(state.replacement_pid))},
      }));
      return;
    } else if (method == "recovery_inject_timeout") {
      bridge->recovery->InjectTimeout();
    } else if (method == "recovery_clear_injection") {
      bridge->recovery->ClearInjection();
    } else if (method == "recovery_restart") {
      bridge->recovery->RequestRestart();
    } else if (method == "open_logs") {
      const auto directory = Text(args, "directory") + L"\\logs";
      const auto status = reinterpret_cast<INT_PTR>(ShellExecuteW(handle, L"open", directory.c_str(), nullptr, nullptr, SW_SHOWNORMAL));
      if (status <= 32) { result->Error("logs", "The log directory cannot be opened", Value(static_cast<int64_t>(status))); return; }
    } else if (method == "configure_main") {
      bridge->frameless = true;
      bridge->prevent_close = true;
      LONG_PTR style = GetWindowLongPtr(handle, GWL_STYLE);
      style &= ~static_cast<LONG_PTR>(WS_CAPTION);
      SetWindowLongPtr(handle, GWL_STYLE, style);
      SetWindowTextW(handle, L"BiLiMusic");
      PlaceWindow(handle, Number(args, "width", 1360), Number(args, "height", 900));
    } else if (method == "pcm_start") {
      bridge->pcm.Start();
    } else if (method == "pcm_stop") {
      bridge->pcm.Stop();
    } else if (method == "pcm_read") {
      auto snapshot = bridge->pcm.Read();
      std::vector<double> samples(snapshot.samples.begin(), snapshot.samples.end());
      result->Success(Value(Map{{Value("samples"), Value(samples)},
        {Value("sequence"), Value(static_cast<int64_t>(snapshot.sequence))},
        {Value("frames"), Value(static_cast<int64_t>(snapshot.frames))},
        {Value("sampleRate"), Value(48000)},
        {Value("hresult"), Value(static_cast<int64_t>(snapshot.result))},
        {Value("running"), Value(snapshot.running)},
        {Value("threadOwned"), Value(snapshot.thread_owned)}}));
      return;
    } else if (method == "metrics") {
      result->Success(Value(WindowMetrics(handle)));
      return;
    } else if (method == "show") {
      ShowWindow(handle, IsIconic(handle) ? SW_RESTORE : SW_SHOW);
      SetForegroundWindow(handle);
    } else if (method == "hide") { ShowWindow(handle, SW_HIDE);
    } else if (method == "minimize") { ShowWindow(handle, SW_MINIMIZE);
    } else if (method == "maximize") { ShowWindow(handle, IsZoomed(handle) ? SW_RESTORE : SW_MAXIMIZE);
    } else if (method == "request_close") { PostMessage(handle, WM_CLOSE, 0, 0);
    } else if (method == "destroy") { bridge->prevent_close = false; PostMessage(handle, WM_CLOSE, 0, 0);
    } else if (method == "lyrics_update") {
      if (!bridge->lyrics->Update(handle, ReadLyrics(args), Flag(args, "visible"))) {
        result->Error("lyrics", "Windows could not create the lyrics window");
        return;
      }
    } else if (method == "lyrics_lock") {
      const auto* locked = call.arguments() ? std::get_if<bool>(call.arguments()) : nullptr;
      bridge->lyrics->Lock(locked && *locked);
      result->Success(Value(bridge->lyrics->handle() != nullptr));
      return;
    } else if (method == "lyrics_reset") {
      bridge->lyrics->Reset(handle);
    } else if (method == "lyrics_destroy") {
      bridge->lyrics->Close();
    } else if (method == "lyrics_metrics") {
      const HWND lyrics = bridge->lyrics->handle();
      if (!lyrics) { result->Success(); return; }
      auto metrics = WindowMetrics(lyrics);
      metrics[Value("type")] = Value("lyrics");
      metrics[Value("locked")] = Value(bridge->lyrics->locked());
      metrics[Value("topmost")] = Value((GetWindowLongPtrW(lyrics, GWL_EXSTYLE) & WS_EX_TOPMOST) != 0);
      metrics[Value("clickThrough")] = Value((GetWindowLongPtrW(lyrics, GWL_EXSTYLE) & WS_EX_TRANSPARENT) != 0);
      metrics[Value("databaseOpened")] = Value(false);
      metrics[Value("playerCreated")] = Value(false);
      const auto& display = bridge->lyrics->display();
      RECT location = {}; GetWindowRect(lyrics, &location);
      metrics[Value("left")] = Value(location.left);
      metrics[Value("top")] = Value(location.top);
      metrics[Value("fontSize")] = Value(display.font_size);
      metrics[Value("doubleLine")] = Value(display.double_line);
      metrics[Value("progress")] = Value(display.progress);
      metrics[Value("primaryShiftPhysicalPx")] = Value(bridge->lyrics->primary_shift());
      metrics[Value("reduceMotion")] = Value(display.reduce_motion);
      metrics[Value("refKey")] = Value(Utf8Text(display.ref_key));
      metrics[Value("current")] = Value(Utf8Text(display.current));
      metrics[Value("secondary")] = Value(Utf8Text(display.secondary));
      metrics[Value("playing")] = Value(display.playing);
      metrics[Value("color")] = Value(static_cast<int64_t>(display.color));
      metrics[Value("highlight")] = Value(static_cast<int64_t>(display.highlight));
      const auto hit = SendMessageW(lyrics, WM_NCHITTEST, 0, MAKELPARAM(location.left + 40, location.top + 60));
      metrics[Value("hitTest")] = Value(static_cast<int>(hit));
      result->Success(Value(std::move(metrics)));
      return;
    } else if (method == "lyrics_pixels") {
      int width = 0, height = 0;
      auto pixels = bridge->lyrics->Pixels(&width, &height);
      if (pixels.empty()) { result->Success(); return; }
      result->Success(Value(Map{{Value("width"), Value(width)}, {Value("height"), Value(height)},
                                {Value("pixels"), Value(std::move(pixels))}}));
      return;
    } else if (method == "drag" || method == "resize") {
      POINT cursor; GetCursorPos(&cursor); ReleaseCapture();
      PostMessage(handle, WM_NCLBUTTONDOWN, method == "drag" ? HTCAPTION : static_cast<WPARAM>(Number(args, "edge", HTRIGHT)), MAKELPARAM(cursor.x, cursor.y));
    } else if (method == "tray_create") {
      bridge->tray.cbSize = sizeof(NOTIFYICONDATAW);
      bridge->tray.hWnd = handle;
      bridge->tray.uID = 1;
      bridge->tray.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
      bridge->tray.uCallbackMessage = kTrayMessage;
      bridge->tray.hIcon = static_cast<HICON>(LoadImageW(GetModuleHandle(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON, 32, 32, LR_SHARED));
      wcscpy_s(bridge->tray.szTip, L"BiLiMusic");
      if (!Shell_NotifyIconW(NIM_ADD, &bridge->tray)) {
        result->Error("tray", "Windows notification area is unavailable"); return;
      }
      bridge->tray_visible = true;
      bridge->tray.uVersion = NOTIFYICON_VERSION_4;
      Shell_NotifyIconW(NIM_SETVERSION, &bridge->tray);
    } else if (method == "tray_update") {
      bridge->playing = Flag(args, "playing");
      bridge->floating = Flag(args, "floating");
      bridge->locked = Flag(args, "locked");
      if (bridge->tray_visible && args) {
        auto it = args->find(Value("title"));
        if (it != args->end() && std::get_if<std::string>(&it->second)) {
          const auto tip = WideText(std::get<std::string>(it->second));
          wcsncpy_s(bridge->tray.szTip, tip.c_str(), _TRUNCATE);
          Shell_NotifyIconW(NIM_MODIFY, &bridge->tray);
        }
      }
    } else if (method == "tray_destroy") {
      if (bridge->tray_visible) Shell_NotifyIconW(NIM_DELETE, &bridge->tray);
      bridge->tray_visible = false;
    } else { result->NotImplemented(); return; }
    result->Success(Value(true));
  });
  main_bridge = std::move(bridge);
}
std::optional<LRESULT> BridgeMessage(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  const auto bridge = main_bridge;
  if (bridge && bridge->window == hwnd) {
    if (message == InstanceGuard::kActivateMessage) {
      ShowWindow(hwnd, IsIconic(hwnd) ? SW_RESTORE : SW_SHOW);
      SetForegroundWindow(hwnd);
      bridge->channel->InvokeMethod("window_visible", std::make_unique<Value>(true));
      return 0;
    }
    if (bridge->recovery->Handle(message, wparam)) return 0;
    if (message == WM_SHOWWINDOW || message == WM_SIZE) {
      const bool visible = message == WM_SHOWWINDOW ? wparam != 0 : wparam != SIZE_MINIMIZED && IsWindowVisible(hwnd);
      bridge->channel->InvokeMethod("window_visible", std::make_unique<Value>(visible));
    }
    static const UINT taskbar_created = RegisterWindowMessageW(L"TaskbarCreated");
    if (message == taskbar_created && bridge->tray_visible) {
      Shell_NotifyIconW(NIM_ADD, &bridge->tray);
      Shell_NotifyIconW(NIM_SETVERSION, &bridge->tray);
    }
    if (message == kTrayMessage) {
      const UINT event = LOWORD(lparam);
      if (event == NIN_SELECT || event == NIN_KEYSELECT) {
        bridge->channel->InvokeMethod("tray_action", std::make_unique<Value>("show"));
      } else if (event == WM_CONTEXTMENU) {
        HMENU menu = CreatePopupMenu();
        AppendMenuW(menu, MF_STRING, 1, L"打开 BiLiMusic");
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(menu, MF_STRING, 2, bridge->playing ? L"暂停" : L"继续播放");
        AppendMenuW(menu, MF_STRING, 3, L"上一首");
        AppendMenuW(menu, MF_STRING, 4, L"下一首");
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(menu, MF_STRING | (bridge->floating ? MF_CHECKED : 0), 5, L"悬浮歌词");
        AppendMenuW(menu, MF_STRING | (bridge->locked ? 0 : MF_GRAYED), 6, L"解锁悬浮歌词");
        AppendMenuW(menu, MF_STRING, 7, L"重置歌词位置");
        AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(menu, MF_STRING, 8, L"退出");
        POINT cursor; GetCursorPos(&cursor);
        SetForegroundWindow(hwnd);
        const UINT chosen = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
          cursor.x, cursor.y, 0, hwnd, nullptr);
        DestroyMenu(menu);
        PostMessage(hwnd, WM_NULL, 0, 0);
        const char* actions[] = {"", "show", "toggle", "previous", "next", "floating", "unlock", "reset", "exit"};
        if (chosen > 0 && chosen < 9) bridge->channel->InvokeMethod("tray_action", std::make_unique<Value>(actions[chosen]));
      }
      return 0;
    }
    if (message == WM_CLOSE && bridge->prevent_close) { bridge->channel->InvokeMethod("close_request", std::make_unique<Value>()); return 0; }
    if (message == WM_NCCALCSIZE && wparam && bridge->frameless) return 0;
    if (message == WM_GETMINMAXINFO) {
      auto* bounds = reinterpret_cast<MINMAXINFO*>(lparam);
      const double scale = GetDpiForWindow(hwnd) / 96.0;
      bounds->ptMinTrackSize.x = static_cast<LONG>(761 * scale);
      bounds->ptMinTrackSize.y = static_cast<LONG>(580 * scale);
      MONITORINFO monitor = {sizeof(MONITORINFO)};
      if (GetMonitorInfo(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &monitor)) {
        bounds->ptMaxPosition.x = monitor.rcWork.left - monitor.rcMonitor.left;
        bounds->ptMaxPosition.y = monitor.rcWork.top - monitor.rcMonitor.top;
        bounds->ptMaxSize.x = monitor.rcWork.right - monitor.rcWork.left;
        bounds->ptMaxSize.y = monitor.rcWork.bottom - monitor.rcWork.top;
      }
    }
  }
  return std::nullopt;
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool scripted_capture)
    : project_(project), scripted_capture_(scripted_capture) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  RegisterWindowBridge(flutter_controller_.get(), GetHandle());
  const HWND content = flutter_controller_->view()->GetNativeWindow();
  if (scripted_capture_ &&
      !SetWindowSubclass(content, CaptureViewProc, 1, 0)) {
    return false;
  }
  SetChildContent(content);

  main_bridge->recovery->Start();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (main_bridge) {
    main_bridge->recovery->Stop();
    main_bridge->pcm.Stop();
    main_bridge->lyrics->Close();
    main_bridge->instance.Release();
    main_bridge->channel->SetMethodCallHandler(nullptr);
    if (main_bridge->tray_visible) {
      Shell_NotifyIconW(NIM_DELETE, &main_bridge->tray);
      main_bridge->tray_visible = false;
    }
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }
  main_bridge.reset();

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  if (scripted_capture_ && message == WM_GETOBJECT) return 0;
  if (auto result = BridgeMessage(hwnd, message, wparam, lparam)) return *result;
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      if (flutter_controller_) flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
