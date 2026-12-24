#ifndef RUNNER_PCM_CAPTURE_H_
#define RUNNER_PCM_CAPTURE_H_

#include <windows.h>
#include <atomic>
#include <mutex>
#include <thread>
#include <vector>

// Windows process loopback taps only this process's existing audio output.
// It never creates a decoder, captures a microphone or mixes other apps.
class PcmCapture {
 public:
  ~PcmCapture();
  void Start();
  void Stop();
  struct Snapshot {
    std::vector<float> samples;
    uint64_t sequence;
    uint64_t frames;
    HRESULT result;
    bool running;
    bool thread_owned;
  };
  Snapshot Read();

 private:
  void Capture();
  std::thread thread_;
  std::atomic<bool> stop_{false};
  std::mutex mutex_;
  std::vector<float> ring_ = std::vector<float>(4096, 0);
  size_t offset_ = 0;
  uint64_t sequence_ = 0, frames_ = 0;
  HRESULT result_ = S_FALSE;
  bool running_ = false;
};
#endif
