#include "pcm_capture.h"

#include <audioclient.h>
#include <audioclientactivationparams.h>
#include <mmdeviceapi.h>
#include <wrl.h>
#include <cmath>
#include <algorithm>

using Microsoft::WRL::ComPtr;

namespace {
class Activation final : public Microsoft::WRL::RuntimeClass<
    Microsoft::WRL::RuntimeClassFlags<Microsoft::WRL::ClassicCom>,
    Microsoft::WRL::FtmBase, IActivateAudioInterfaceCompletionHandler> {
 public:
  Activation() : event(CreateEvent(nullptr, TRUE, FALSE, nullptr)) {}
  ~Activation() { CloseHandle(event); }
  STDMETHOD(ActivateCompleted)(IActivateAudioInterfaceAsyncOperation* operation) override {
    ComPtr<IUnknown> unknown;
    HRESULT activated = E_FAIL;
    result = operation->GetActivateResult(&activated, &unknown);
    if (SUCCEEDED(result)) result = activated;
    if (SUCCEEDED(result)) result = unknown.As(&client);
    SetEvent(event);
    return S_OK;
  }
  HANDLE event;
  HRESULT result = E_PENDING;
  ComPtr<IAudioClient> client;
};
}

PcmCapture::~PcmCapture() { Stop(); }

void PcmCapture::Start() {
  if (thread_.joinable()) return;
  stop_ = false;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    result_ = E_PENDING;
    sequence_ = frames_ = offset_ = 0;
    std::fill(ring_.begin(), ring_.end(), 0.0f);
  }
  thread_ = std::thread([this]() { Capture(); });
}

void PcmCapture::Stop() {
  stop_ = true;
  if (thread_.joinable()) thread_.join();
  std::lock_guard<std::mutex> lock(mutex_);
  running_ = false;
  std::fill(ring_.begin(), ring_.end(), 0.0f);
}

PcmCapture::Snapshot PcmCapture::Read() {
  std::lock_guard<std::mutex> lock(mutex_);
  Snapshot snapshot{{}, sequence_, frames_, result_, running_, thread_.joinable()};
  snapshot.samples.reserve(ring_.size());
  snapshot.samples.insert(snapshot.samples.end(), ring_.begin() + offset_, ring_.end());
  snapshot.samples.insert(snapshot.samples.end(), ring_.begin(), ring_.begin() + offset_);
  return snapshot;
}

void PcmCapture::Capture() {
  const HRESULT com = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  HRESULT result = com;
  int retries = 0;
  while (!stop_ && SUCCEEDED(com)) {
    result = com;
    HANDLE audio_event = nullptr;
    ComPtr<IAudioClient> client;
    ComPtr<IAudioCaptureClient> capture;
    if (SUCCEEDED(result)) {
      AUDIOCLIENT_ACTIVATION_PARAMS params = {};
      params.ActivationType = AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK;
      params.ProcessLoopbackParams.TargetProcessId = GetCurrentProcessId();
      params.ProcessLoopbackParams.ProcessLoopbackMode = PROCESS_LOOPBACK_MODE_INCLUDE_TARGET_PROCESS_TREE;
      PROPVARIANT variant = {};
      variant.vt = VT_BLOB;
      variant.blob.cbSize = sizeof(params);
      variant.blob.pBlobData = reinterpret_cast<BYTE*>(&params);
      auto completion = Microsoft::WRL::Make<Activation>();
      ComPtr<IActivateAudioInterfaceAsyncOperation> operation;
      result = ActivateAudioInterfaceAsync(VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK,
          __uuidof(IAudioClient), &variant, completion.Get(), &operation);
      if (SUCCEEDED(result)) {
        DWORD wait = WAIT_TIMEOUT;
        for (int i = 0; i < 100 && !stop_ && wait == WAIT_TIMEOUT; ++i) {
          wait = WaitForSingleObject(completion->event, 50);
        }
        result = stop_ ? HRESULT_FROM_WIN32(ERROR_CANCELLED) :
            wait == WAIT_OBJECT_0 ? completion->result : HRESULT_FROM_WIN32(ERROR_TIMEOUT);
        if (SUCCEEDED(result)) client = completion->client;
      }
    }
    if (SUCCEEDED(result)) {
      WAVEFORMATEX format = {};
      format.wFormatTag = WAVE_FORMAT_IEEE_FLOAT;
      format.nChannels = 2;
      format.nSamplesPerSec = 48000;
      format.wBitsPerSample = 32;
      format.nBlockAlign = 8;
      format.nAvgBytesPerSec = 384000;
      result = client->Initialize(AUDCLNT_SHAREMODE_SHARED,
          AUDCLNT_STREAMFLAGS_LOOPBACK | AUDCLNT_STREAMFLAGS_EVENTCALLBACK,
          200000, 0, &format, nullptr);
    }
    if (SUCCEEDED(result)) {
      audio_event = CreateEvent(nullptr, FALSE, FALSE, nullptr);
      result = audio_event ? client->SetEventHandle(audio_event) : HRESULT_FROM_WIN32(GetLastError());
      if (SUCCEEDED(result)) result = client->GetService(IID_PPV_ARGS(&capture));
      if (SUCCEEDED(result)) result = client->Start();
    }
    {
      std::lock_guard<std::mutex> lock(mutex_);
      result_ = result;
      running_ = SUCCEEDED(result);
    }
    if (SUCCEEDED(result)) {
      retries = 0;
    }
    while (!stop_ && SUCCEEDED(result)) {
      WaitForSingleObject(audio_event, 100);
      UINT32 packet = 0;
      result = capture->GetNextPacketSize(&packet);
      while (!stop_ && SUCCEEDED(result) && packet) {
        BYTE* bytes = nullptr;
        UINT32 count = 0;
        DWORD flags = 0;
        result = capture->GetBuffer(&bytes, &count, &flags, nullptr, nullptr);
        if (FAILED(result)) break;
        {
          std::lock_guard<std::mutex> lock(mutex_);
          const float* samples = reinterpret_cast<const float*>(bytes);
          for (UINT32 i = 0; i < count; ++i) {
            const float value = flags & AUDCLNT_BUFFERFLAGS_SILENT || !samples ? 0 : (samples[i * 2] + samples[i * 2 + 1]) * 0.5f;
            ring_[offset_] = std::isfinite(value) ? std::clamp(value, -1.0f, 1.0f) : 0;
            offset_ = (offset_ + 1) % ring_.size();
          }
          ++sequence_;
          frames_ += count;
        }
        result = capture->ReleaseBuffer(count);
        if (SUCCEEDED(result)) result = capture->GetNextPacketSize(&packet);
      }
    }
    if (client) client->Stop();
    capture.Reset();
    client.Reset();
    if (audio_event) CloseHandle(audio_event);
    const bool recoverable = !stop_ &&
        (result == AUDCLNT_E_DEVICE_INVALIDATED ||
         result == AUDCLNT_E_SERVICE_NOT_RUNNING ||
         result == AUDCLNT_E_RESOURCES_INVALIDATED) &&
        retries < 3;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      result_ = recoverable ? E_PENDING : result;
      running_ = false;
    }
    if (!recoverable) break;
    ++retries;
    for (int i = 0; i < 6 && !stop_; ++i) {
      Sleep(50);
    }
  }
  if (FAILED(com)) {
    std::lock_guard<std::mutex> lock(mutex_);
    result_ = com;
    running_ = false;
  }
  if (SUCCEEDED(com)) CoUninitialize();
}
