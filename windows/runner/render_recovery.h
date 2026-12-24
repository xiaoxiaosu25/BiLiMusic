#ifndef RUNNER_RENDER_RECOVERY_H_
#define RUNNER_RENDER_RECOVERY_H_
#include <windows.h>
#include <flutter/flutter_view_controller.h>
#include <functional>
#include <memory>
#include <string>

// Low-frequency checks request a real Flutter redraw. The fallback is native
// Win32 UI and remains usable without a functioning Flutter raster surface.
class RenderRecovery : public std::enable_shared_from_this<RenderRecovery> {
 public:
  struct Snapshot {
    uint64_t frames = 0;
    uint64_t probes = 0;
    uint64_t timeouts = 0;
    bool first_frame = false;
    bool pending = false;
    bool injected = false;
    bool dialog = false;
    bool restarting = false;
    DWORD replacement_pid = 0;
  };
  using Prepare = std::function<void(std::function<void(bool)>)>;
  RenderRecovery(HWND window, flutter::FlutterViewController* view,
                 Prepare prepare, std::function<void()> close);
  void Start();
  void Stop();
  void SetDirectory(const std::wstring& directory);
  bool Handle(UINT message, WPARAM wparam);
  void InjectTimeout();
  void ClearInjection();
  void RequestRestart();
  Snapshot snapshot() const { return state_; }
  static constexpr UINT_PTR kTimer = 0xB117;
 private:
  void RequestFrame();
  void FrameDrawn();
  void Check();
  void ShowFallback(bool preparation_failed = false);
  bool StartReplacement();
  void Log(const char* event);
  HWND window_;
  HWND dialog_window_ = nullptr;
  flutter::FlutterViewController* view_;
  Prepare prepare_;
  std::function<void()> close_;
  std::wstring directory_;
  Snapshot state_;
  bool stopped_ = false;
  bool saving_ = false;
  bool prepared_ = false;
  uint64_t pending_since_ = 0;
  uint64_t last_tick_ = 0;
  uint64_t grace_until_ = 0;
  uint64_t prepare_deadline_ = 0;
};
#endif
