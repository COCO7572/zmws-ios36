// cocos2d-x 3.6 的 iOS WebView 实现在 iOS 14 SDK 起无法编译（UIWebView 已从 UIKit 移除）。
// 造梦西游4 不使用 WebView，这里提供空实现保持符号完整，避免链接失败。
#import "UIWebViewImpl-ios.h"
#include <string>

namespace cocos2d {
namespace experimental {
namespace ui {

WebViewImpl::WebViewImpl(WebView *webView)
: _uiWebViewWrapper(nullptr), _webView(webView) {}

WebViewImpl::~WebViewImpl() {}

void WebViewImpl::setJavascriptInterfaceScheme(const std::string &) {}
void WebViewImpl::loadData(const cocos2d::Data &, const std::string &, const std::string &, const std::string &) {}
void WebViewImpl::loadHTMLString(const std::string &, const std::string &) {}
void WebViewImpl::loadURL(const std::string &) {}
void WebViewImpl::loadFile(const std::string &) {}
void WebViewImpl::stopLoading() {}
void WebViewImpl::reload() {}
bool WebViewImpl::canGoBack() { return false; }
bool WebViewImpl::canGoForward() { return false; }
void WebViewImpl::goBack() {}
void WebViewImpl::goForward() {}
void WebViewImpl::evaluateJS(const std::string &) {}
void WebViewImpl::setScalesPageToFit(const bool) {}
void WebViewImpl::draw(cocos2d::Renderer *, cocos2d::Mat4 const &, uint32_t) {}
void WebViewImpl::setVisible(bool) {}

} // namespace ui
} // namespace experimental
} // namespace cocos2d
