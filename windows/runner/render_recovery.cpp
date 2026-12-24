#include "render_recovery.h"
#include <commctrl.h>
#include <shellapi.h>
#include <algorithm>
#include <cstdio>
#include <vector>

namespace {
constexpr int kRestart = 100;
constexpr int kLogs = 101;
constexpr int kExit = 102;
constexpr int kWait = 103;
std::wstring Quote(const std::wstring& value) {
  std::wstring quoted = L"\"";
  size_t slashes = 0;
  for (const wchar_t character : value) {
    if (character == L'\\') { ++slashes; continue; }
    if (character == L'\"') quoted.append(slashes * 2 + 1, L'\\');
    else quoted.append(slashes, L'\\');
    quoted += character;
    slashes = 0;
  }
  quoted.append(slashes * 2, L'\\');
  return quoted + L"\"";
}
}

RenderRecovery::RenderRecovery(HWND window, flutter::FlutterViewController* view,
    Prepare prepare, std::function<void()> close)
    : window_(window), view_(view), prepare_(std::move(prepare)), close_(std::move(close)) {}
void RenderRecovery::Start() {
  stopped_ = false;
  last_tick_ = GetTickCount64();
  SetTimer(window_, kTimer, 2000, nullptr);
  RequestFrame();
}
void RenderRecovery::Stop() {
  stopped_ = true;
  KillTimer(window_, kTimer);
  view_ = nullptr;
}
void RenderRecovery::SetDirectory(const std::wstring& directory) {
  directory_ = directory;
  Log("renderer-attached");
}
void RenderRecovery::RequestFrame() {
  if (stopped_ || !view_) return;
  if (!state_.pending) {
    state_.pending = true;
    pending_since_ = GetTickCount64();
    ++state_.probes;
    const std::weak_ptr<RenderRecovery> weak = shared_from_this();
    view_->engine()->SetNextFrameCallback([weak]() {
      if (const auto self = weak.lock()) self->FrameDrawn();
    });
  }
  view_->ForceRedraw();
}
void RenderRecovery::FrameDrawn() {
  if (stopped_) return;
  ++state_.frames;
  if (state_.injected) return;
  const bool first = !state_.first_frame;
  state_.first_frame = true;
  state_.pending = false;
  if (first) ShowWindow(window_, SW_SHOWNORMAL);
  if (state_.dialog && !saving_ && dialog_window_) {
    Log("frame-resumed-in-process");
    SendMessageW(dialog_window_, TDM_CLICK_BUTTON, kWait, 0);
  }
}
bool RenderRecovery::Handle(UINT message, WPARAM wparam) {
  if (message == WM_POWERBROADCAST &&
      (wparam == PBT_APMRESUMEAUTOMATIC || wparam == PBT_APMRESUMESUSPEND)) {
    grace_until_ = GetTickCount64() + 20000;
    state_.pending = false;
    Log("power-resume-grace");
  }
  if (message != WM_TIMER || wparam != kTimer) return false;
  Check();
  return true;
}
void RenderRecovery::Check() {
  if (stopped_ || state_.restarting) return;
  const auto now = GetTickCount64();
  if (now - last_tick_ > 6000) {
    grace_until_ = now + 20000;
    state_.pending = false;
    Log("scheduler-resume-grace");
  }
  last_tick_ = now;
  if (saving_) {
    if (now > prepare_deadline_) {
      saving_ = false;
      Log("restart-save-timeout");
      ShowFallback(true);
    }
    return;
  }
  const bool visible = IsWindowVisible(window_) && !IsIconic(window_);
  const bool foreground = GetAncestor(GetForegroundWindow(), GA_ROOT) == window_;
  if (state_.first_frame && (!visible || !foreground) && !state_.injected) {
    state_.pending = false;
    grace_until_ = now + 4000;
    return;
  }
  if (now < grace_until_ || state_.dialog) return;
  if (state_.pending && now - pending_since_ >= 12000) {
    ++state_.timeouts;
    Log(state_.injected ? "controlled-redraw-timeout" : "redraw-timeout");
    ShowFallback();
    return;
  }
  RequestFrame();
}
void RenderRecovery::InjectTimeout() {
  state_.injected = true;
  state_.pending = true;
  pending_since_ = GetTickCount64() - 12000;
  grace_until_ = 0;
  Log("controlled-injection-not-device-removed");
  PostMessageW(window_, WM_TIMER, kTimer, 0);
}
void RenderRecovery::ClearInjection() {
  state_.injected = false;
  state_.pending = false;
  RequestFrame();
}
void RenderRecovery::ShowFallback(bool preparation_failed) {
  if (stopped_ || state_.dialog || state_.restarting) return;
  state_.dialog = true;
  ShowWindow(window_, IsIconic(window_) ? SW_RESTORE : SW_SHOW);
  const TASKDIALOG_BUTTON buttons[] = {
    {kRestart, preparation_failed ? L"重启并恢复最后保存的资料" : L"保存并重启 BiLiMusic"},
    {kLogs, L"打开诊断日志"}, {kExit, L"退出"}, {kWait, L"继续等待"},
  };
  TASKDIALOGCONFIG config = {sizeof(TASKDIALOGCONFIG)};
  config.hwndParent = window_;
  config.hInstance = GetModuleHandleW(nullptr);
  config.dwFlags = TDF_ALLOW_DIALOG_CANCELLATION | TDF_SIZE_TO_CONTENT;
  config.pszWindowTitle = L"BiLiMusic 显示恢复";
  config.pszMainIcon = TD_WARNING_ICON;
  config.pszMainInstruction = preparation_failed ? L"本次状态未能完整保存" : L"画面暂时没有完成绘制";
  config.pszContent = preparation_failed
    ? L"可以重启并恢复已持久化的歌库、队列、歌词和设置。尚未保存的改动可能丢失。"
    : state_.injected
    ? L"这是受控的绘制超时验证，并非真实显卡故障。原生恢复窗口可以保存状态、关闭本进程并启动同一资料目录的新实例。"
    : L"已尝试重新绘制。若画面仍未恢复，可以保存队列、歌词和设置，再启动同一资料目录的新实例。歌库不会被替换。";
  config.cButtons = static_cast<UINT>(std::size(buttons));
  config.pButtons = buttons;
  config.nDefaultButton = kRestart;
  config.lpCallbackData = reinterpret_cast<LONG_PTR>(this);
  config.pfCallback = [](HWND dialog, UINT notification, WPARAM, LPARAM, LONG_PTR data) -> HRESULT {
    if (notification == TDN_CREATED) reinterpret_cast<RenderRecovery*>(data)->dialog_window_ = dialog;
    return S_OK;
  };
  int selected = kWait;
  const auto status = TaskDialogIndirect(&config, &selected, nullptr, nullptr);
  dialog_window_ = nullptr;
  state_.dialog = false;
  if (FAILED(status)) { Log("native-dialog-failed"); return; }
  if (selected == kLogs) {
    const auto logs = directory_ + L"\\logs";
    ShellExecuteW(window_, L"open", logs.c_str(), nullptr, nullptr, SW_SHOWNORMAL);
  } else if (selected == kRestart) {
    if (preparation_failed) {
      if (!StartReplacement()) { grace_until_ = GetTickCount64() + 10000; }
    } else { RequestRestart(); }
  } else if (selected == kExit) {
    if (preparation_failed) close_();
    else {
      saving_ = true;
      prepare_deadline_ = GetTickCount64() + 15000;
      const std::weak_ptr<RenderRecovery> weak = shared_from_this();
      prepare_([weak](bool saved) {
        if (const auto self = weak.lock()) {
          if (!self->saving_ || self->stopped_) return;
          self->saving_ = false;
          if (saved) self->close_();
          else self->ShowFallback(true);
        }
      });
    }
  }
  grace_until_ = GetTickCount64() + 30000;
}
void RenderRecovery::RequestRestart() {
  if (stopped_ || saving_ || state_.restarting) return;
  if (directory_.empty()) { Log("restart-without-data-directory"); return; }
  if (prepared_) { StartReplacement(); return; }
  saving_ = true;
  prepare_deadline_ = GetTickCount64() + 15000;
  Log("restart-saving");
  const std::weak_ptr<RenderRecovery> weak = shared_from_this();
  prepare_([weak](bool saved) {
    if (const auto self = weak.lock()) {
      if (!self->saving_ || self->stopped_) return;
      self->saving_ = false;
      self->prepared_ = saved;
      self->Log(saved ? "restart-state-saved" : "restart-save-failed");
      if (saved) {
        if (!self->StartReplacement()) self->ShowFallback(true);
      } else self->ShowFallback(true);
    }
  });
}
bool RenderRecovery::StartReplacement() {
  std::vector<wchar_t> executable(32768);
  const DWORD count = GetModuleFileNameW(nullptr, executable.data(), static_cast<DWORD>(executable.size()));
  if (count == 0 || count >= executable.size()) { Log("restart-executable-failed"); return false; }
  const std::wstring program(executable.data(), count);
  std::wstring command = Quote(program);
  int argc = 0;
  auto argv = CommandLineToArgvW(GetCommandLineW(), &argc);
  if (!argv) { Log("restart-arguments-failed"); return false; }
  for (int i = 1; i < argc; ++i) {
    const std::wstring argument(argv[i]);
    if (argument == L"--restart-wait") continue;
    command += L" " + Quote(argument == L"--gpu-recovery-check" ? L"--gpu-recovery-reopened" : argument);
  }
  LocalFree(argv);
  command += L" --restart-wait";
  const auto separator = program.find_last_of(L"\\/");
  const auto working = program.substr(0, separator);
  STARTUPINFOW startup = {sizeof(STARTUPINFOW)};
  PROCESS_INFORMATION process = {};
  if (!CreateProcessW(program.c_str(), command.data(), nullptr, nullptr, FALSE,
      CREATE_UNICODE_ENVIRONMENT, nullptr, working.c_str(), &startup, &process)) {
    Log("restart-create-process-failed");
    return false;
  }
  state_.replacement_pid = process.dwProcessId;
  state_.restarting = true;
  CloseHandle(process.hThread);
  CloseHandle(process.hProcess);
  Log(prepared_ ? "restart-created-saved-state" : "restart-created-last-persisted-state");
  close_();
  return true;
}
void RenderRecovery::Log(const char* event) {
  if (directory_.empty()) return;
  const auto folder = directory_ + L"\\logs";
  CreateDirectoryW(folder.c_str(), nullptr);
  const auto path = folder + L"\\renderer.jsonl";
  WIN32_FILE_ATTRIBUTE_DATA attributes = {};
  if (GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &attributes) &&
      (attributes.nFileSizeHigh || attributes.nFileSizeLow > 256 * 1024)) {
    MoveFileExW(path.c_str(), (path + L".previous").c_str(), MOVEFILE_REPLACE_EXISTING);
  }
  const HANDLE file = CreateFileW(path.c_str(), FILE_APPEND_DATA, FILE_SHARE_READ,
      nullptr, OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return;
  SYSTEMTIME utc = {}; GetSystemTime(&utc);
  char line[768];
  const int length = std::snprintf(line, sizeof(line),
      "{\"at\":\"%04u-%02u-%02uT%02u:%02u:%02uZ\",\"event\":\"%s\",\"pid\":%lu,\"frames\":%llu,\"probes\":%llu,\"timeouts\":%llu,\"injected\":%s,\"replacementPid\":%lu}\n",
      utc.wYear, utc.wMonth, utc.wDay, utc.wHour, utc.wMinute, utc.wSecond,
      event, GetCurrentProcessId(), static_cast<unsigned long long>(state_.frames),
      static_cast<unsigned long long>(state_.probes), static_cast<unsigned long long>(state_.timeouts),
      state_.injected ? "true" : "false", state_.replacement_pid);
  DWORD bytes = 0;
  if (length > 0) WriteFile(file, line, static_cast<DWORD>(std::min(length, static_cast<int>(sizeof(line) - 1))), &bytes, nullptr);
  FlushFileBuffers(file);
  CloseHandle(file);
}
