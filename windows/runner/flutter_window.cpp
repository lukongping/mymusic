#include "flutter_window.h"

#include <memory>
#include <optional>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include "desktop_multi_window/desktop_multi_window_plugin.h"
#include "flutter/generated_plugin_registrant.h"

namespace {

// 桌面歌词是唯一的子窗口，样式由 runner 直接配置，不再把 window_manager
// 插件注册进子引擎。旧版 window_manager 把 MethodChannel 放在全局静态
// 变量里，第二个引擎注册会覆盖主引擎通道并造成 native 崩溃。
constexpr int kLyricsWidth = 720;
constexpr int kLyricsHeight = 110;

std::shared_ptr<flutter::MethodChannel<flutter::EncodableValue>>
    g_lyrics_channel;

void ConfigureLyricsWindow(HWND hwnd) {
  LONG style = ::GetWindowLong(hwnd, GWL_STYLE);
  style &= ~(WS_CAPTION | WS_THICKFRAME | WS_SYSMENU | WS_MINIMIZEBOX |
             WS_MAXIMIZEBOX);
  style |= WS_POPUP;
  ::SetWindowLong(hwnd, GWL_STYLE, style);

  LONG ex_style = ::GetWindowLong(hwnd, GWL_EXSTYLE);
  ex_style |= WS_EX_LAYERED | WS_EX_TOOLWINDOW;
  ::SetWindowLong(hwnd, GWL_EXSTYLE, ex_style);
  ::SetLayeredWindowAttributes(hwnd, 0, 230, LWA_ALPHA);

  const int screen_width = ::GetSystemMetrics(SM_CXSCREEN);
  const int screen_height = ::GetSystemMetrics(SM_CYSCREEN);
  const int x = (screen_width - kLyricsWidth) / 2;
  const int y = screen_height - kLyricsHeight - 120;
  ::SetWindowPos(hwnd, HWND_TOPMOST, x, y, kLyricsWidth, kLyricsHeight,
                 SWP_NOACTIVATE | SWP_FRAMECHANGED);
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
  // 只给歌词子窗口做原生配置和拖动通道，绝不把 window_manager / mpv /
  // QuickJS 等主窗口插件塞进子引擎，避免跨引擎全局状态冲突。
  DesktopMultiWindowSetWindowCreatedCallback([](void *controller) {
    auto *view_controller =
        reinterpret_cast<flutter::FlutterViewController *>(controller);
    HWND hwnd = view_controller->view()->GetNativeWindow();
    ConfigureLyricsWindow(hwnd);

    g_lyrics_channel =
        std::make_shared<flutter::MethodChannel<flutter::EncodableValue>>(
            view_controller->engine()->messenger(), "mymusic/lyrics_window",
            &flutter::StandardMethodCodec::GetInstance());
    g_lyrics_channel->SetMethodCallHandler(
        [hwnd](const auto &call, auto result) {
          if (call.method_name() == "startDragging") {
            ::SendMessage(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, 0);
            result->Success();
          } else if (call.method_name() == "close") {
            ::PostMessage(hwnd, WM_CLOSE, 0, 0);
            result->Success();
          } else {
            result->NotImplemented();
          }
        });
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
