// Keep C++ exceptions and all Tesseract allocations on this side of FFI.
#include <tesseract/capi.h>
#include <cstring>
#include <memory>

#ifdef _WIN32
#define EXPORT extern "C" __declspec(dllexport)
#else
#define EXPORT extern "C" __attribute__((visibility("default")))
#endif

EXPORT TessBaseAPI* seekspan_init(const char* model, int length,
                                  const char* language) noexcept {
  try {
    std::unique_ptr<TessBaseAPI, decltype(&TessBaseAPIDelete)> api(
        TessBaseAPICreate(), TessBaseAPIDelete);
    if (!api || !model || length <= 0 || !language ||
        TessBaseAPIInit5(api.get(), model, length, language,
                         tesseract::OEM_LSTM_ONLY, nullptr, 0, nullptr,
                         nullptr, 0, 0) != 0) return nullptr;
    TessBaseAPISetVariable(api.get(), "debug_file", "/dev/null");
    TessBaseAPISetPageSegMode(api.get(), tesseract::PSM_AUTO);
    return api.release();
  } catch (...) {
    return nullptr;
  }
}

EXPORT void seekspan_close(TessBaseAPI* api) noexcept {
  TessBaseAPIDelete(api);
}

// Input is an already decoded, contiguous 8-bit luminance plane.
// Returns a confidence in [0,100], or a path-free failure code.
EXPORT int seekspan_read(TessBaseAPI* api, const unsigned char* pixels,
                         int width, int height, int length, char* out,
                         int capacity) noexcept {
  if (!api || !pixels || width < 1 || height < 1 || width > 8192 ||
      height > 8192 || width * height != length || length > 4000000 ||
      !out || capacity < 2) return -1;
  try {
    std::unique_ptr<TessBaseAPI, decltype(&TessBaseAPIClear)> clear(
        api, TessBaseAPIClear);
    std::unique_ptr<ETEXT_DESC, decltype(&TessMonitorDelete)> monitor(
        TessMonitorCreate(), TessMonitorDelete);
    if (!monitor) return -1;
    TessBaseAPISetImage(api, pixels, width, height, 1, width);
    TessBaseAPISetSourceResolution(api, 300);
    TessMonitorSetDeadlineMSecs(monitor.get(), 15000);
    if (TessBaseAPIRecognize(api, monitor.get()) != 0) return -2;
    std::unique_ptr<const char, decltype(&TessDeleteText)> text(
        TessBaseAPIGetUTF8Text(api), TessDeleteText);
    if (!text) return -1;
    size_t size = std::strlen(text.get());
    if (size >= static_cast<size_t>(capacity)) {
      size = capacity - 1;
      while (size && (text.get()[size] & 0xc0) == 0x80) --size;
    }
    std::memcpy(out, text.get(), size);
    out[size] = '\0';
    return TessBaseAPIMeanTextConf(api);
  } catch (...) {
    return -1;
  }
}
