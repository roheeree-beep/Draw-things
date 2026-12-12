import SwiftUI
import WebKit

// Runs any Perchance generator inside the app. Internet traffic behaves
// exactly like Safari (so the AI text plugin, image plugin, uploads, etc.
// all keep working). Requests to 127.0.0.1 / localhost are executed by
// native URLSession instead: pages in a browser/WebView are forbidden by
// CORS from reading loopback servers, native code has no such rule.

private let defaultGeneratorURL = "https://perchance.org/g860bknbbg"

private let fetchHookJS = """
// Injected at document start into every frame. Intercepts ONLY requests to
// loopback hosts (Draw Things) and routes them through native URLSession via
// the "loopbackBridge" message handler. Everything else uses normal fetch.
// Outside the wrapper (no native handler) it silently does nothing.
(function () {
  if (window.__loopbackBridgeInstalled) return;
  window.__loopbackBridgeInstalled = true;
  var origFetch = window.fetch.bind(window);
  var seq = 0;
  var pending = {};
  function nativeHandler() {
    try {
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.loopbackBridge) {
        return window.webkit.messageHandlers.loopbackBridge;
      }
    } catch (e) {}
    return null;
  }
  window.__loopbackBridgeResolve = function (id, ok, status, statusText, headers, bodyB64) {
    var p = pending[id];
    if (!p) return;
    delete pending[id];
    if (!ok) {
      p.reject(new TypeError("loopbackBridge: " + (statusText || "request failed")));
      return;
    }
    var bytes;
    try {
      var bin = atob(bodyB64 || "");
      bytes = new Uint8Array(bin.length);
      for (var i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    } catch (e) {
      bytes = new Uint8Array(0);
    }
    var h = {};
    if (headers) {
      for (var k in headers) h[k] = headers[k];
    }
    p.resolve(new Response(bytes, { status: status || 200, statusText: statusText || "", headers: h }));
  };
  function isLoopback(u) {
    try {
      var host = new URL(String(u), window.location.href).hostname;
      return host === "localhost" || host === "127.0.0.1" || host === "[::1]" || host === "::1" || host.indexOf("127.") === 0;
    } catch (e) {
      return false;
    }
  }
  function strToB64(s) {
    var u8 = new TextEncoder().encode(s);
    var bin = "";
    for (var i = 0; i < u8.length; i++) bin += String.fromCharCode(u8[i]);
    return btoa(bin);
  }
  function bufToB64(buf) {
    var u8 = new Uint8Array(buf);
    var bin = "";
    for (var i = 0; i < u8.length; i++) bin += String.fromCharCode(u8[i]);
    return btoa(bin);
  }
  function bodyToB64(body) {
    if (body === undefined || body === null) return Promise.resolve(null);
    if (typeof body === "string") return Promise.resolve(strToB64(body));
    if (body instanceof ArrayBuffer) return Promise.resolve(bufToB64(body));
    if (typeof ArrayBuffer !== "undefined" && ArrayBuffer.isView && ArrayBuffer.isView(body)) {
      return Promise.resolve(bufToB64(body.buffer.slice(body.byteOffset, body.byteOffset + body.byteLength)));
    }
    if (typeof Blob !== "undefined" && body instanceof Blob) {
      return body.arrayBuffer().then(function (ab) { return bufToB64(ab); });
    }
    if (typeof URLSearchParams !== "undefined" && body instanceof URLSearchParams) {
      return Promise.resolve(strToB64(body.toString()));
    }
    if (typeof FormData !== "undefined" && body instanceof FormData) {
      return new Response(body).arrayBuffer().then(function (ab) { return bufToB64(ab); });
    }
    try {
      return Promise.resolve(strToB64(String(body)));
    } catch (e) {
      return Promise.resolve(null);
    }
  }
  window.fetch = function (input, init) {
    var url = typeof input === "string" ? input : input && input.url;
    var handler = isLoopback(url) ? nativeHandler() : null;
    if (!handler) return origFetch(input, init);
    var method = "GET";
    var headers = {};
    var bodyPromise = Promise.resolve(null);
    if (init) {
      if (init.method) method = init.method;
      if (init.headers) {
        new Headers(init.headers).forEach(function (v, k) {
          headers[k] = v;
        });
      }
      if (init.body !== undefined && init.body !== null) bodyPromise = bodyToB64(init.body);
    } else if (input && typeof input !== "string") {
      try {
        if (input.method) method = input.method;
        input.headers.forEach(function (v, k) {
          headers[k] = v;
        });
        bodyPromise = input.arrayBuffer().then(function (ab) {
          return ab.byteLength ? bufToB64(ab) : null;
        });
      } catch (e) {}
    }
    var id = "lb" + ++seq + "_" + Date.now();
    return bodyPromise.then(function (b64) {
      return new Promise(function (resolve, reject) {
        pending[id] = { resolve: resolve, reject: reject };
        handler.postMessage({ id: id, url: String(url), method: method, headers: headers, bodyB64: b64 });
      });
    });
  };
})();

"""

@main
struct PerchanceLocalApp: App {
  var body: some Scene {
    WindowGroup { ContentView() }
  }
}

struct ContentView: View {
  @StateObject private var store = WebViewStore()
  @State private var address = defaultGeneratorURL

  var body: some View {
    VStack(spacing: 0) {
      HStack {
        TextField("perchance.org URL", text: $address)
          .textFieldStyle(.roundedBorder)
          .keyboardType(.URL)
          .autocapitalization(.none)
          .disableAutocorrection(true)
          .onSubmit { go() }
        Button("Go") { go() }
      }
      .padding(8)
      WebViewContainer(webView: store.webView)
    }
  }

  private func go() {
    var s = address.trimmingCharacters(in: .whitespacesAndNewlines)
    if !s.contains("://") { s = "https://" + s }
    if let url = URL(string: s) {
      address = s
      store.webView.load(URLRequest(url: url))
    }
  }
}

final class WebViewStore: ObservableObject {
  let webView: WKWebView
  let bridge: BridgeHandler

  init() {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .default()
    config.allowsInlineMediaPlayback = true
    let controller = WKUserContentController()
    let handler = BridgeHandler()
    controller.add(handler, name: "loopbackBridge")
    controller.addUserScript(
      WKUserScript(source: fetchHookJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
    config.userContentController = controller
    let prefs = WKWebpagePreferences()
    prefs.allowsContentJavaScript = true
    config.defaultWebpagePreferences = prefs
    webView = WKWebView(frame: .zero, configuration: config)
    webView.allowsBackForwardNavigationGestures = true
    handler.webView = webView
    bridge = handler
    if let url = URL(string: defaultGeneratorURL) {
      webView.load(URLRequest(url: url))
    }
  }
}

struct WebViewContainer: UIViewRepresentable {
  let webView: WKWebView
  func makeUIView(context: Context) -> WKWebView { webView }
  func updateUIView(_ uiView: WKWebView, context: Context) {}
}

final class BridgeHandler: NSObject, WKScriptMessageHandler {
  weak var webView: WKWebView?

  func userContentController(
    _ userContentController: WKUserContentController, didReceive message: WKScriptMessage
  ) {
    guard message.name == "loopbackBridge",
      let d = message.body as? [String: Any],
      let id = d["id"] as? String,
      let urlStr = d["url"] as? String,
      let url = URL(string: urlStr)
    else { return }
    let frame = message.frameInfo
    var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 600)
    req.httpMethod = (d["method"] as? String) ?? "GET"
    if let h = d["headers"] as? [String: String] {
      for (k, v) in h { req.setValue(v, forHTTPHeaderField: k) }
    }
    if let b = d["bodyB64"] as? String, !b.isEmpty, let data = Data(base64Encoded: b) {
      req.httpBody = data
    }
    URLSession.shared.dataTask(with: req) { [weak self] data, resp, err in
      let http = resp as? HTTPURLResponse
      var headers: [String: String] = [:]
      if let fields = http?.allHeaderFields as? [AnyHashable: Any] {
        for (k, v) in fields { headers[String(describing: k)] = String(describing: v) }
      }
      let b64 = (data ?? Data()).base64EncodedString()
      let js: String
      if data == nil && (http?.statusCode ?? 0) == 0 {
        let msg = (err as NSError?)?.localizedDescription ?? "request failed"
        js =
          "window.__loopbackBridgeResolve(" + jsStr(id) + ",false,0," + jsStr(msg) + ",null,null)"
      } else {
        let status = http?.statusCode ?? 0
        js =
          "window.__loopbackBridgeResolve(" + jsStr(id) + ",true," + String(status) + ","
          + jsStr(HTTPURLResponse.localizedString(forStatusCode: status)) + "," + jsDict(headers)
          + "," + jsStr(b64) + ")"
      }
      DispatchQueue.main.async {
        if let wv = self?.webView {
          wv.evaluateJavaScript(js, inFrame: frame, in: .defaultClient, completionHandler: nil)
        }
      }
    }.resume()
  }
}

private func jsStr(_ s: String) -> String {
  var o = "\""
  for ch in s.unicodeScalars {
    switch ch.value {
    case 0x22: o += "\\\""
    case 0x5C: o += "\\\\"
    case 0x0A: o += "\\n"
    case 0x0D: o += "\\r"
    case 0x09: o += "\\t"
    default:
      if ch.value < 0x20 {
        o += String(format: "\\u%04x", ch.value)
      } else {
        o.unicodeScalars.append(ch)
      }
    }
  }
  return o + "\""
}

private func jsDict(_ d: [String: String]) -> String {
  return "{" + d.map { jsStr($0.key) + ":" + jsStr($0.value) }.joined(separator: ",") + "}"
}
