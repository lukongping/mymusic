import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:quickjs_engine/quickjs_engine.dart';

/// 封装 QuickJS 运行时：加载脚本、注入受限宿主 API、异步调用 JS 函数。
///
/// 每个 JS 音源独占一个 runtime，dispose 时释放，杜绝跨插件污染。
/// 脚本内的 fetch 由 quickjs_engine 提供（走 dart:http，支持 HTTPS）。
///
/// 支持两种脚本风格：
///  - MF / 通用：module.exports = { search, getMediaSource, getLyric }（走 [call]）
///  - 落雪 LX：解构 globalThis.lx，on(EVENT_NAMES.request, handler)，
///    send(EVENT_NAMES.inited, {...})（走 [callLx]）
class JsRuntime {
  final String sourceId;
  JavascriptRuntime? _runtime;
  bool _disposed = false;
  final http.Client _httpClient;
  String? _kind;

  /// JS 调用超时。测试可注入短超时做回归。
  final Duration evalTimeout;

  /// 宿主注入的脚本日志落盘回调。null 表示静默丢弃（默认）。
  static void Function(String line)? logSink;

  static const _promiseSentinel = '__MYMUSIC_PROMISE_PENDING__';
  int _promiseSeq = 0;

  JsRuntime({
    required this.sourceId,
    http.Client? httpClient,
    this.evalTimeout = const Duration(seconds: 20),
  }) : _httpClient = httpClient ?? http.Client();

  /// 加载脚本并注入受限宿主 API。
  /// [kind] 为 'mf' 或 'lx'，决定注入的宿主契约。
  Future<void> load(String scriptSource, {required String kind}) async {
    _kind = kind;
    final runtime = getJavascriptRuntime(xhr: true);
    _runtime = runtime;

    try {
      // 1. 注入宿主能力：crypto / log / LX 事件协议，无 fs / process / dart:io。
      _injectHost(runtime);

      // 2. 注入脚本风格对应的兼容层。
      _injectCompatShim(runtime, kind);

      // 3. 执行用户脚本。MF 的 module.exports / LX 的 on() 在此时被捕获。
      // 包一层 try/catch 抓取 JS 层堆栈：混淆脚本（webpack 等）抛错时
      // stringResult 只有 "TypeError: not a function"，无堆栈无法定位；
      // 捕获后错误文案带上调用链，用户与诊断测试都能看到具体位置。
      // var 声明仍在脚本全局作用域（try 块不引入作用域），行为不变。
      final instrumented = 'try {\n$scriptSource\n} catch (__mmErr) {'
          'globalThis.__mmScriptErrorStack = '
          '(__mmErr && __mmErr.stack) ? String(__mmErr.stack) : String(__mmErr);'
          'throw __mmErr; }';
      final result = runtime.evaluate(
        instrumented,
        sourceUrl: 'mymusic://$sourceId.js',
      );
      if (result.isError) {
        String stack = '';
        try {
          stack = runtime
              .evaluate('globalThis.__mmScriptErrorStack || ""')
              .stringResult;
        } catch (_) {}
        final detail = stack.isNotEmpty && stack != 'null'
            ? '\n$stack'
            : '';
        // 顶层执行期抛错 ≠ 语法错误。混淆脚本常因 anti-tamper / 环境指纹
        // 初始化失败，文案必须准确，否则用户以为是语法坏了反复重导。
        final raw = result.stringResult;
        final isSyntax = raw.contains('SyntaxError') ||
            raw.contains('Unexpected') ||
            raw.contains('missing') ||
            raw.contains('invalid token');
        final label = isSyntax ? '脚本语法错误' : '脚本初始化失败';
        throw StateError('$label: $raw$detail');
      }

      // 4. 归一化 MF 导出到全局 __plugin（LX 不使用，但保持无副作用）。
      runtime.evaluate(_normalizeExportCode);
    } catch (e) {
      // 加载失败必须释放刚创建的 native runtime，否则每次失败泄漏一份 QuickJS。
      // 不 close httpClient（可能由外部注入共享），仅释放 JS 运行时。
      runtime.dispose();
      _runtime = null;
      _disposed = true;
      rethrow;
    }
  }

  void _injectHost(JavascriptRuntime runtime) {
    runtime.onMessage('mmSha256', (args) {
      final text = args is List ? args.first.toString() : args.toString();
      return sha256.convert(utf8.encode(text)).toString();
    });
    runtime.onMessage('mmMd5', (args) {
      final text = args is List ? args.first.toString() : args.toString();
      return md5.convert(utf8.encode(text)).toString();
    });
    runtime.onMessage('mmLog', (args) {
      // 脚本日志默认静默丢弃；开启调试日志时由宿主注入 sink 落盘。
      logSink?.call('[$sourceId] ${args is List ? args.join(' ') : args}');
      return null;
    });

    // LX 脚本 send() 的事件回传（inited / debug 等），宿主只记录不执行。
    runtime.onMessage('mmLxEvent', (args) {
      if (args is List && args.isNotEmpty && args.first == 'inited') {
        _lxInitedSeen = true;
      }
      return null;
    });

    // LX 脚本的 request(url, options, callback)：走受限 http 白名单。
    //
    // 重要：这里绝不能返回 Future。quickjs_engine 的 Dart→JS 函数桥在把
    // Future 转成 Promise 时会持有 _JSFunction 引用；脚本加载期顶层多次
    // 同步 sendMessage 后，evaluate 返回导致该引用被释放，异步 resolve 时
    // 抛 "InternalError: JSValue released"（星海/长青脚本实测复现）。
    // 因此改为：同步返回 requestId，真实 http 在 Dart 异步执行，
    // 完成后用 evaluate 主动回注 JS Promise 的 resolve/reject。
    runtime.onMessage('mmLxRequest', (args) {
      try {
        final list = args is List ? args : <Object?>[];
        final id = list.isNotEmpty ? list[0] : null;
        final url = list.length > 1 ? list[1].toString() : '';
        if (id == null || url.isEmpty) return null;
        final opts = list.length > 2 && list[2] is Map
            ? Map<String, dynamic>.from(list[2] as Map)
            : <String, dynamic>{};
        // 异步发请求，完成后回注结果；不阻塞也不返回 Future 给 JS。
        _startLxRequest(runtime, id, url, opts);
      } catch (_) {
        // 同步阶段任何异常都不应向 JS 抛，保持桥稳定。
      }
      return null;
    });

    runtime.evaluate(r'''
      globalThis.mymusic = {
        sha256: (s) => sendMessage('mmSha256', JSON.stringify([String(s)])),
        md5: (s) => sendMessage('mmMd5', JSON.stringify([String(s)])),
        log: (...args) => sendMessage('mmLog', JSON.stringify(args)),
      };
      globalThis.crypto = globalThis.crypto || {};
      globalThis.crypto.md5 = globalThis.mymusic.md5;
      globalThis.crypto.sha256 = globalThis.mymusic.sha256;

      // 部分社区脚本由 webpack/browserify 打包，含 Node 内置模块探测与
      // require('crypto') / typeof process 分支。提供最小兼容层，
      // 映射到宿主已注入的安全能力，不开放 fs/child_process/process.binding。
      if (typeof globalThis.require === 'undefined') {
        globalThis.require = function(name) {
          var n = String(name).toLowerCase();
          if (n === 'crypto' || n === 'node:crypto') return globalThis.crypto;
          if (n === 'http' || n === 'https' || n === 'node:http' || n === 'node:https') {
            return { request: function() { throw new Error('http.request 请使用 lx.request'); } };
          }
          if (n === 'buffer' || n === 'node:buffer') {
            return { Buffer: (typeof globalThis.Buffer !== 'undefined') ? globalThis.Buffer : function() {} };
          }
          return {};
        };
      }
      if (typeof globalThis.process === 'undefined') {
        globalThis.process = {
          env: {}, version: 'v18.0.0', platform: 'win32',
          versions: { node: '18.0.0' },
          nextTick: function(fn) { if (typeof fn === 'function') fn(); }
        };
      }
      if (typeof globalThis.global === 'undefined') globalThis.global = globalThis;
      // 浏览器风格全局别名：webpack 打包脚本常访问 self/window/navigator。
      if (typeof globalThis.self === 'undefined') globalThis.self = globalThis;
      if (typeof globalThis.window === 'undefined') globalThis.window = globalThis;
      if (typeof globalThis.navigator === 'undefined') {
        globalThis.navigator = { userAgent: 'Mozilla/5.0 lx-music', platform: 'Win32' };
      }
      if (typeof globalThis.Buffer === 'undefined') {
        var __Buf = {
          from: function(v, enc) {
            if (typeof v === 'string') {
              var out = [];
              for (var i = 0; i < v.length; i++) out.push(v.charCodeAt(i) & 0xff);
              out.toString = function(enc2) {
                return String(enc2).toLowerCase() === 'base64'
                  ? __bufToBase64(out)
                  : __bufToUtf8(out);
              };
              return out;
            }
            return v || [];
          },
          isBuffer: function(v) { return !!(v && v.__isBuf); }
        };
        var __utf8Bytes = function(str) {
          var out = [];
          for (var i = 0; i < str.length; i++) {
            var c = str.charCodeAt(i);
            if (c < 0x80) out.push(c);
            else if (c < 0x800) out.push(0xc0 | (c >> 6), 0x80 | (c & 0x3f));
            else out.push(0xe0 | (c >> 12), 0x80 | ((c >> 6) & 0x3f), 0x80 | (c & 0x3f));
          }
          return out;
        };
        var __bufToUtf8 = function(bytes) {
          var s = '';
          for (var i = 0; i < bytes.length; i++) {
            var c = bytes[i];
            if (c < 0x80) s += String.fromCharCode(c);
            else if (c < 0xe0 && i + 1 < bytes.length) {
              s += String.fromCharCode(((c & 0x1f) << 6) | (bytes[i + 1] & 0x3f)); i++;
            } else if (i + 2 < bytes.length) {
              s += String.fromCharCode(((c & 0x0f) << 12) | ((bytes[i + 1] & 0x3f) << 6) | (bytes[i + 2] & 0x3f)); i += 2;
            }
          }
          return s;
        };
        var __b64chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
        var __bufToBase64 = function(bytes) {
          var s = '';
          for (var i = 0; i < bytes.length; i += 3) {
            var a = bytes[i], b = bytes[i + 1], c = bytes[i + 2];
            s += __b64chars.charAt(a >> 2);
            s += __b64chars.charAt(((a & 3) << 4) | ((b || 0) >> 4));
            s += b === undefined ? '=' : __b64chars.charAt(((b & 15) << 2) | ((c || 0) >> 6));
            s += c === undefined ? '=' : __b64chars.charAt(c & 63);
          }
          return s;
        };
        var __b64ToBuf = function(str) {
          var clean = String(str).replace(/[^A-Za-z0-9+/=]/g, '');
          var out = [];
          for (var i = 0; i < clean.length; i += 4) {
            var a = __b64chars.indexOf(clean.charAt(i));
            var b = __b64chars.indexOf(clean.charAt(i + 1));
            var c = __b64chars.indexOf(clean.charAt(i + 2));
            var d = __b64chars.indexOf(clean.charAt(i + 3));
            if (a >= 0) out.push((a << 2) | (b >> 4));
            if (b >= 0 && clean.charAt(i + 2) !== '=') out.push(((b & 15) << 4) | (c >> 2));
            if (c >= 0 && clean.charAt(i + 3) !== '=') out.push(((c & 3) << 6) | d);
          }
          return out;
        };
        globalThis.Buffer = __Buf;
        globalThis.btoa = function(str) { return __bufToBase64(__utf8Bytes(String(str))); };
        globalThis.atob = function(str) { return __bufToUtf8(__b64ToBuf(str)); };
      }

      // quickjs_engine 只注入 setTimeout，未注入 clearTimeout/clearInterval。
      // 混淆脚本（玉宁熙等）在超时保护分支直接调用 clearTimeout，
      // 缺失时抛 ReferenceError 并导致 Promise 链挂死。
      if (typeof globalThis.clearTimeout === 'undefined') {
        globalThis.clearTimeout = function() {};
      }
      if (typeof globalThis.clearInterval === 'undefined') {
        globalThis.clearInterval = function() {};
      }

      // webpack/browserify 打包脚本（如「独家音源-v5」）在顶层做 Web API
      // 能力探测：`typeof TextEncoder !== "undefined" ? ... : void 0`，
      // 探测失败后直接调用得到 undefined，抛 "TypeError: not a function"，
      // 导致整个脚本加载失败。QuickJS 0.1.7 未内置这 4 个对象，补齐最小实现。
      if (typeof globalThis.TextEncoder === 'undefined') {
        globalThis.TextEncoder = function() {
          this.encode = function(str) {
            var bytes = __utf8Bytes(String(str == null ? '' : str));
            return Uint8Array.from ? Uint8Array.from(bytes) : bytes;
          };
        };
      }
      if (typeof globalThis.TextDecoder === 'undefined') {
        globalThis.TextDecoder = function() {
          this.decode = function(bytes) {
            var arr = [];
            if (bytes && typeof bytes.length === 'number') {
              for (var i = 0; i < bytes.length; i++) arr.push(bytes[i] & 0xff);
            }
            return __bufToUtf8(arr);
          };
        };
      }
      if (typeof globalThis.URLSearchParams === 'undefined') {
        globalThis.URLSearchParams = function(init) {
          var map = {};
          var raw = String(init || '');
          if (raw.charAt(0) === '?') raw = raw.slice(1);
          if (raw) {
            var parts = raw.split('&');
            for (var i = 0; i < parts.length; i++) {
              var kv = parts[i].split('=');
              var k = decodeURIComponentSafe(kv[0]);
              var v = kv.length > 1 ? decodeURIComponentSafe(kv.slice(1).join('=')) : '';
              (map[k] = map[k] || []).push(v);
            }
          }
          function decodeURIComponentSafe(s) {
            try { return decodeURIComponent(s.replace(/\+/g, ' ')); }
            catch (_) { return s; }
          }
          this.get = function(k) { return (map[k] || [])[0] || null; };
          this.getAll = function(k) { return map[k] || []; };
          this.has = function(k) { return Object.prototype.hasOwnProperty.call(map, k); };
          this.set = function(k, v) { map[k] = [String(v)]; };
          this.append = function(k, v) { (map[k] = map[k] || []).push(String(v)); };
          this.delete = function(k) { delete map[k]; };
          this.forEach = function(fn) {
            for (var k in map) for (var i = 0; i < map[k].length; i++) fn(map[k][i], k);
          };
          this.toString = function() {
            var out = [];
            for (var k in map) for (var i = 0; i < map[k].length; i++) {
              out.push(encodeURIComponent(k) + '=' + encodeURIComponent(map[k][i]));
            }
            return out.join('&');
          };
        };
      }
      if (typeof globalThis.URL === 'undefined') {
        globalThis.URL = function(url, base) {
          var full = String(url || '');
          if (base && !/^[a-zA-Z][a-zA-Z0-9+.-]*:/.test(full)) {
            var b = String(base).replace(/\/[^/]*$/, '/');
            full = full.charAt(0) === '/' ? String(base).replace(/^(https?:\/\/[^/]+).*$/, '$1') + full : b + full;
          }
          var m = /^([a-zA-Z][a-zA-Z0-9+.-]*):\/\/([^/?#]*)([^?#]*)(\?[^#]*)?(#.*)?$/.exec(full);
          var href = full;
          var protocol = m ? m[1] + ':' : '';
          var host = m ? m[2] : '';
          var pathname = m ? m[3] : full;
          var search = m && m[4] ? m[4] : '';
          var hash = m && m[5] ? m[5] : '';
          this.href = href;
          this.protocol = protocol;
          this.host = host;
          this.hostname = host.split(':')[0];
          this.pathname = pathname || '/';
          this.search = search;
          this.hash = hash;
          this.toString = function() { return href; };
          this.searchParams = new globalThis.URLSearchParams(search);
        };
      }
    ''');
  }

  /// 注入 LX 标准工具集（lx.utils.buffer / crypto），对齐 LX Music 沙箱契约。
  void _injectLxUtils(JavascriptRuntime runtime) {
    runtime.evaluate(r'''
      (function() {
        if (!globalThis.lx) return;
        if (typeof globalThis.lx.utils === 'undefined') globalThis.lx.utils = {};
        var u = globalThis.lx.utils;
        if (typeof u.buffer === 'undefined') {
          u.buffer = {
            from: function(str, enc) {
              return (typeof Buffer !== 'undefined' && Buffer.from)
                ? Buffer.from(String(str), enc || 'utf-8')
                : [];
            },
            bufToString: function(buf, enc) {
              var e = String(enc || 'utf-8').toLowerCase();
              if (buf && typeof buf.toString === 'function') return buf.toString(e);
              if (Array.isArray(buf)) {
                var s = '';
                for (var i = 0; i < buf.length; i++) s += String.fromCharCode(buf[i] & 0xff);
                return s;
              }
              return buf == null ? '' : String(buf);
            }
          };
        }
        if (typeof u.crypto === 'undefined') {
          u.crypto = {
            md5: function(s) { return globalThis.mymusic ? globalThis.mymusic.md5(s) : ''; },
            sha256: function(s) { return globalThis.mymusic ? globalThis.mymusic.sha256(s) : ''; }
          };
        }
      })()
    ''');
  }

  bool _lxInitedSeen = false;

  /// 异步执行 LX 脚本的网络请求，完成后用 evaluate 主动回注 JS Promise。
  Future<void> _startLxRequest(
    JavascriptRuntime runtime,
    Object? id,
    String url,
    Map<String, dynamic> opts,
  ) async {
    Map<String, dynamic> result;
    try {
      final method = (opts['method'] ?? 'GET').toString().toUpperCase();
      final headers = <String, String>{};
      final rawHeaders = opts['headers'];
      if (rawHeaders is Map) {
        rawHeaders.forEach((k, v) {
          final value = v.toString();
          // 个别混淆脚本会把 JSON 数组/对象直接塞进某个 header，
          // dart:http 会抛 Invalid HTTP header field value 让整次取流失败。
          // 真实 LX 宿主会丢弃这类非法头部；这里同样跳过，避免单字段毁掉整首歌。
          final looksLikeJson =
              (value.startsWith('[') && value.endsWith(']')) ||
              (value.startsWith('{') && value.endsWith('}'));
          final hasControl = value.contains(RegExp(r'[\r\n\x00-\x1f]'));
          if (looksLikeJson || hasControl) {
            logSink?.call('[$sourceId] 已忽略非法请求头 $k');
            return;
          }
          headers[k.toString()] = value;
        });
      }
      // LX Music 宿主统一强制注入 User-Agent：lx-music-{env}/{version}。
      // 这是 LX 生态的既有做法——上游 API（metingapi 等）以此做来源校验，
      // 缺失或浏览器 UA 会被 418/403 拒绝。实测证据：
      //   curl 默认/Mozilla UA -> 418；curl -A lx-music-windows/2.12.6 -> 302 mp3。
      // 因此即便脚本显式传了浏览器 UA（玉宁熙给 metingapi 传的就是
      // Mozilla/5.0），也要按 LX 标准覆盖为 lx-music UA，否则播放链路全挂。
      // 例外：脚本传的是自定义非浏览器 UA（如自搭代理的鉴权串）时予以保留。
      final uaKey = headers.keys.firstWhere(
        (k) => k.toLowerCase() == 'user-agent',
        orElse: () => '',
      );
      final existingUa = uaKey.isEmpty ? null : headers[uaKey];
      final isBrowserUa =
          existingUa != null && existingUa.toLowerCase().contains('mozilla/');
      if (existingUa == null || isBrowserUa) {
        if (uaKey.isNotEmpty) headers.remove(uaKey);
        headers['User-Agent'] = 'lx-music-windows/2.12.6';
      }
      final uri = Uri.parse(url);
      final http.Response resp;
      if (method == 'POST') {
        resp = await _httpClient.post(
          uri,
          headers: headers,
          body: opts['body']?.toString(),
        );
      } else if (method == 'HEAD') {
        resp = await _httpClient.head(uri, headers: headers);
      } else {
        resp = await _httpClient.get(uri, headers: headers);
      }
      result = {
        'statusCode': resp.statusCode,
        'headers': resp.headers,
        'body': resp.body,
      };
    } catch (e) {
      result = {'error': e.toString()};
    }
    if (_disposed) return;
    final idJson = jsonEncode(id);
    // __lxResolveRequest 内部对第三个参数执行 JSON.parse(json)，
    // 因此这里必须传入「JSON 字符串」而不是对象字面量：
    // 双重 jsonEncode 生成带引号的 JS 字符串字面量。
    // 曾因直接拼接对象字面量导致 JSON.parse("[object Object]") →
    // SyntaxError: unexpected token: 'object'，所有真实音源请求失败。
    final resultJson = jsonEncode(jsonEncode(result));
    runtime.evaluate('''
      (function() {
        try {
          if (globalThis.__lxResolveRequest) {
            globalThis.__lxResolveRequest($idJson, true, $resultJson);
          }
        } catch (e) {}
      })()
    ''');
    // 驱动微任务队列，让 Promise.then / async-await 继续执行。
    runtime.executePendingJob();
  }

  /// 注入 CommonJS 风格 shim，捕获 module.exports / exports 到全局变量。
  void _injectCompatShim(JavascriptRuntime runtime, String kind) {
    runtime.evaluate(r'''
      globalThis.module = { exports: {} };
      globalThis.exports = globalThis.module.exports;
      globalThis.__captureExports = function() {
        var e = globalThis.module.exports;
        if (e && typeof e === 'object' && Object.keys(e).length === 0) {
          e = globalThis.exports;
        }
        globalThis.__rawExport = e;
        return e;
      };
    ''');
    if (kind == 'lx') {
      // 落雪 LX Music 自定义音源协议：脚本顶层解构 globalThis.lx，
      // 通过 on(EVENT_NAMES.request, handler) 注册请求处理器，
      // 通过 send(EVENT_NAMES.inited, {...}) 上报能力与音源列表。
      runtime.evaluate(r'''
        (function() {
          var EVENT_NAMES = {
            inited: 'inited',
            request: 'request',
            search: 'search',
            musicUrl: 'musicUrl',
            lyric: 'lyric',
            pic: 'pic',
            album: 'album',
            artist: 'artist',
            playlist: 'playlist',
            http: 'http'
          };
          globalThis.__lxRequestHandler = null;
          globalThis.__lxInited = null;

          // 请求-回注桥：避免 Dart→JS Future 桥的 JSValue released 缺陷。
          // request() 同步拿到 id 后返回 Promise；Dart 完成 http 后调用
          // __lxResolveRequest(id, ok, json) 兑现该 Promise。
          globalThis.__lxPending = {};
          globalThis.__lxReqSeq = 0;
          globalThis.__lxResolveRequest = function(id, ok, json) {
            var entry = globalThis.__lxPending[id];
            if (!entry) return;
            delete globalThis.__lxPending[id];
            try {
              var data = json ? JSON.parse(json) : null;
              if (!ok || (data && data.error)) {
                var err = (data && data.error) || 'request failed';
                if (entry.callback) entry.callback(err, null, null);
                entry.reject(err);
              } else {
                var resp = {
                  statusCode: data && data.statusCode,
                  headers: data && data.headers,
                  body: data && data.body
                };
                if (entry.callback) entry.callback(null, resp, data && data.body);
                entry.resolve(resp);
              }
            } catch (e) {
              entry.reject(String(e));
            }
          };

          var lx = {
            EVENT_NAMES: EVENT_NAMES,
            // LX 标准：env 是平台字符串（windows/android），脚本常拼进
            // User-Agent（`lx-music-${env}/${version}`）。传对象会得到
            // `lx-music-[object Object]/...` 被上游 API 拒绝。
            env: 'windows',
            platform: 'windows',
            version: '2.12.6',
            // LX 宿主还会注入当前脚本元信息。混淆脚本常解构
            // currentScriptInfo.version 拼进请求头；缺失时顶层即抛
            // "cannot read property 'version' of undefined"（真实用户脚本实测）。
            currentScriptInfo: {
              name: 'MyMusic LX Source',
              version: '1.0.0',
              author: '',
              description: '',
              platform: 'windows',
            },
            on: function(event, handler) {
              if (event === EVENT_NAMES.request || event === 'request') {
                globalThis.__lxRequestHandler = handler;
              }
              return lx;
            },
            send: function(event, data) {
              if (event === EVENT_NAMES.inited || event === 'inited') {
                globalThis.__lxInited = data;
              }
              sendMessage('mmLxEvent', JSON.stringify([event, data || null]));
              return lx;
            },
            request: function(url, options, callback) {
              return new Promise(function(resolve, reject) {
                var id = ++globalThis.__lxReqSeq;
                globalThis.__lxPending[id] = {
                  resolve: resolve, reject: reject, callback: callback
                };
                // 同步调用；Dart 侧只登记并立即返回 null，不产生 Future 桥。
                sendMessage('mmLxRequest', JSON.stringify([id, url, options || {}]));
              });
            }
          };
          globalThis.lx = lx;
          globalThis.LX = lx;
          globalThis.currentScriptInfo = lx.currentScriptInfo;
        })()
      ''');
      _injectLxUtils(runtime);
    }
  }

  static const String _normalizeExportCode = r'''
    (function() {
      var e = globalThis.__captureExports();
      globalThis.__plugin = e || {};
      if (typeof globalThis.__plugin === 'function') {
        try {
          globalThis.__plugin = globalThis.__plugin();
        } catch (err) {
          globalThis.__plugin = {};
        }
      }
      var p = globalThis.__plugin;
      if (!p.search && typeof p.getMusicSources === 'function') {
        p.search = p.getMusicSources;
      }
      if (!p.getMediaSource && typeof p.getMusicUrl === 'function') {
        p.getMediaSource = p.getMusicUrl;
      }
      if (!p.getLyric && typeof p.getLrc === 'function') {
        p.getLyric = p.getLrc;
      }
      return typeof p;
    })()
  ''';

  /// 执行 JS 表达式（可为 async IIFE / Promise），驱动微任务并拆包装。
  ///
  /// 不再使用 quickjs_engine 的 handlePromise()：它在超时后仍自递归
  /// 调度 Future.delayed，约万层后 Stack Overflow，真实发布日志已复现。
  /// 这里改为「JS 侧写完成槽 + 有界轮询」，超时即停止，不残留定时器。
  Future<Object?> _evalAndUnwrap(String code) async {
    final runtime = _runtime;
    if (runtime == null || _disposed) {
      throw StateError('JS 运行时未初始化或已释放');
    }
    final token = '__mymusic_resolve_${_promiseSeq++}';
    final wrapped = '''
(function() {
  var __r;
  try { __r = ($code); }
  catch (__e) { return JSON.stringify({ __error: (__e && __e.message) ? String(__e.message) : String(__e) }); }
  if (__r && typeof __r.then === 'function') {
    var __slot = { done: false, ok: true, value: null };
    globalThis['$token'] = __slot;
    __r.then(
      function(v) { __slot.done = true; __slot.value = (v === undefined) ? null : v; },
      function(e) { __slot.done = true; __slot.ok = false; __slot.value = (e && e.message) ? String(e.message) : String(e); }
    );
    return '$_promiseSentinel';
  }
  return JSON.stringify(__r === undefined ? null : __r);
})()
''';
    final JsEvalResult raw = runtime.evaluate(wrapped);
    if (raw.isError) throw StateError(raw.stringResult);
    if (raw.stringResult == _promiseSentinel) {
      return _awaitResolvedSlot(runtime, token);
    }
    return _parseResult(raw.stringResult);
  }

  /// 有界轮询 JS 完成槽：每次只执行一次微任务泵，超时立即停止。
  Future<Object?> _awaitResolvedSlot(
    JavascriptRuntime runtime,
    String token,
  ) async {
    final deadline = DateTime.now().add(evalTimeout);
    while (!_disposed && DateTime.now().isBefore(deadline)) {
      for (var i = 0; i < 8; i++) {
        if (runtime.executePendingJob() <= 0) break;
      }
      final state = runtime.evaluate('''
(function() {
  var s = globalThis['$token'];
  if (!s || !s.done) return null;
  globalThis['$token'] = null;
  try {
    return JSON.stringify({ ok: s.ok, value: s.value === undefined ? null : s.value });
  } catch (e) {
    return JSON.stringify({ ok: false, value: String(e) });
  }
})()
''');
      final text = state.stringResult;
      if (!state.isError &&
          text.isNotEmpty &&
          text != 'null' &&
          text != 'undefined') {
        final decoded = jsonDecode(text);
        if (decoded is! Map) throw StateError('JS 结果解析失败: $text');
        if (decoded['ok'] != true) {
          throw StateError('JS 调用失败: ${decoded['value']}');
        }
        return _normalizeResult(decoded['value']);
      }
      await Future.delayed(const Duration(milliseconds: 5));
    }
    throw StateError('JS 调用超时（${evalTimeout.inSeconds} 秒）');
  }

  /// 调用 MF / 通用风格导出对象上的方法。
  Future<Object?> call(String method, List<Object?> args) async {
    final argsJson = jsonEncode(args);
    return _evalAndUnwrap('''
      (async function() {
        try {
          var fn = globalThis.__plugin && globalThis.__plugin['$method'];
          if (typeof fn !== 'function') { return { __error: 'method $method not found' }; }
          var res = await fn.apply(globalThis.__plugin, $argsJson);
          return { __ok: true, data: res === undefined ? null : res };
        } catch (e) {
          return { __error: String(e && e.message ? e.message : e) };
        }
      })()
    ''');
  }

  /// 调用 LX 脚本 on(EVENT_NAMES.request, handler) 注册的处理器。
  Future<Object?> callLx(String action, Map<String, dynamic> payload) async {
    if (_kind != 'lx') {
      throw StateError('callLx 仅适用于 LX 音源');
    }
    final payloadJson = jsonEncode({'action': action, ...payload});
    return _evalAndUnwrap('''
      (async function() {
        try {
          var h = globalThis.__lxRequestHandler;
          if (typeof h !== 'function') {
            return { __error: 'LX request handler not registered' };
          }
          var res = await h($payloadJson);
          return { __ok: true, data: res === undefined ? null : res };
        } catch (e) {
          return { __error: String(e && e.message ? e.message : e) };
        }
      })()
    ''');
  }

  /// LX 脚本在顶层 send(inited, {...}) 上报的能力数据。
  Map<String, dynamic>? get lxInited {
    final runtime = _runtime;
    if (runtime == null || _disposed || _kind != 'lx') return null;
    final result = runtime.evaluate('''
      (function() {
        var d = globalThis.__lxInited;
        return d ? JSON.stringify(d) : '';
      })()
    ''');
    if (result.isError || result.stringResult.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(result.stringResult);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }

  bool get isLxInited => _lxInitedSeen;

  Object? _parseResult(String raw) {
    if (raw.isEmpty || raw == 'undefined' || raw == 'null') return null;
    try {
      return _normalizeResult(jsonDecode(raw));
    } catch (e) {
      if (e is StateError) rethrow;
      throw StateError('JS 返回值解析失败: $raw');
    }
  }

  /// 拆掉 call() 注入的 {__ok, data} / {__error} 包装，检查错误。
  Object? _normalizeResult(Object? decoded) {
    if (decoded is Map) {
      if (decoded.containsKey('__error')) {
        throw StateError('JS 调用失败: ${decoded['__error']}');
      }
      if (decoded.containsKey('__ok')) return decoded['data'];
    }
    return decoded;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _runtime?.dispose();
    _runtime = null;
    _httpClient.close();
  }
}
