#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <optional>

#include "utils.h"

#include "flutter/generated_plugin_registrant.h"

namespace {
using Microsoft::WRL::ComPtr;
using Value = flutter::EncodableValue;

// The runner initializes COM in an STA. Leave authorization to the coordinator.
void PickFolder(HWND owner, flutter::MethodResult<Value>& result, bool download) {
  ComPtr<IFileOpenDialog> dialog;
  FILEOPENDIALOGOPTIONS options;
  if (FAILED(CoCreateInstance(CLSID_FileOpenDialog, nullptr, CLSCTX_INPROC_SERVER,
                              IID_PPV_ARGS(&dialog))) ||
      FAILED(dialog->GetOptions(&options)) ||
      FAILED(dialog->SetOptions(options | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM |
                                FOS_PATHMUSTEXIST | FOS_NOCHANGEDIR |
                                FOS_DONTADDTORECENT | FOS_NODEREFERENCELINKS))) {
    result.Error("pickerUnavailable");
    return;
  }
  dialog->SetTitle(download ? L"Save a verified copy in this folder" : L"Choose a folder to index");
  dialog->SetOkButtonLabel(download ? L"Save here" : L"Add folder");
  const HRESULT response = dialog->Show(owner);
  if (response == HRESULT_FROM_WIN32(ERROR_CANCELLED)) {
    result.Success();
    return;
  }
  ComPtr<IShellItem> item;
  PWSTR path = nullptr;
  if (FAILED(response) || FAILED(dialog->GetResult(&item)) ||
      FAILED(item->GetDisplayName(SIGDN_FILESYSPATH, &path))) {
    result.Error("invalidSelection");
    return;
  }
  const auto selected = Utf8FromUtf16(path);
  CoTaskMemFree(path);
  if (selected.empty()) {
    result.Error("invalidSelection");
    return;
  }
  result.Success(Value(selected));
}
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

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
  flutter::MethodChannel<Value> folders(
      flutter_controller_->engine()->messenger(), "com.seekspan.seekspan/folders",
      &flutter::StandardMethodCodec::GetInstance());
  folders.SetMethodCallHandler(
      [this](const auto& call, auto result) {
        if (call.method_name() == "pick" || call.method_name() == "download") {
          PickFolder(GetHandle(), *result, call.method_name() == "download");
        } else {
          result->NotImplemented();
        }
      });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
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
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
