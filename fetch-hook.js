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
