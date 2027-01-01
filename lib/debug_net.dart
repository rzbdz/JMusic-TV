// Network visibility for debug mode: wraps the app's HttpClient so every Dart
// HTTP request (plugin API calls, image/audio cache, updater, analytics) lands
// in the debug ring as "→ METHOD url" / "← METHOD url 200 123ms 456 B".
//
// The wrapper is always installed, but when debug mode is off it only checks a
// bool per request and returns the real request untouched.
//
// Native traffic (libmpv fetching audio) does not go through Dart's HttpClient
// and does not appear here; plugin JS fetch does, because the plugin runtime
// builds its HttpClient through the global HttpOverrides.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'debug.dart';

/// Returns a client that reports requests to [debugNetStart]/[debugNetEnd].
HttpClient debugWrapHttpClient(HttpClient inner) => _DebugHttpClient(inner);

class _DebugHttpClient implements HttpClient {
  _DebugHttpClient(this._inner);

  final HttpClient _inner;

  @override
  bool get autoUncompress => _inner.autoUncompress;
  @override
  set autoUncompress(bool value) => _inner.autoUncompress = value;

  @override
  Duration? get connectionTimeout => _inner.connectionTimeout;
  @override
  set connectionTimeout(Duration? value) => _inner.connectionTimeout = value;

  @override
  Duration get idleTimeout => _inner.idleTimeout;
  @override
  set idleTimeout(Duration value) => _inner.idleTimeout = value;

  @override
  int? get maxConnectionsPerHost => _inner.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? value) => _inner.maxConnectionsPerHost = value;

  @override
  String? get userAgent => _inner.userAgent;
  @override
  set userAgent(String? value) => _inner.userAgent = value;

  @override
  set authenticate(
    Future<bool> Function(Uri url, String scheme, String? realm)? f,
  ) => _inner.authenticate = f;

  @override
  set authenticateProxy(
    Future<bool> Function(String host, int port, String scheme, String? realm)?
    f,
  ) => _inner.authenticateProxy = f;

  @override
  set badCertificateCallback(
    bool Function(X509Certificate cert, String host, int port)? callback,
  ) => _inner.badCertificateCallback = callback;

  @override
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(
      Uri url,
      String? proxyHost,
      int? proxyPort,
    )?
    f,
  ) => _inner.connectionFactory = f;

  @override
  set findProxy(String Function(Uri url)? f) => _inner.findProxy = f;

  @override
  set keyLog(void Function(String line)? callback) => _inner.keyLog = callback;

  @override
  void close({bool force = false}) => _inner.close(force: force);

  @override
  void addCredentials(
    Uri url,
    String realm,
    HttpClientCredentials credentials,
  ) => _inner.addCredentials(url, realm, credentials);

  @override
  void addProxyCredentials(
    String host,
    int port,
    String realm,
    HttpClientCredentials credentials,
  ) => _inner.addProxyCredentials(host, port, realm, credentials);

  Future<HttpClientRequest> _open(
    String method,
    Uri url,
    Future<HttpClientRequest> Function() open,
  ) async {
    if (!debugEnabled) return open();
    final sw = Stopwatch()..start();
    debugNetStart(method, url);
    try {
      final req = await open();
      return _DebugHttpClientRequest(req, method, url, sw);
    } catch (e) {
      debugNetEnd(method, url, sw.elapsedMilliseconds, error: '$e');
      rethrow;
    }
  }

  Uri _url(String host, int port, String path) =>
      Uri(scheme: 'http', host: host, port: port, path: path);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _open(method, url, () => _inner.openUrl(method, url));

  @override
  Future<HttpClientRequest> open(
    String method,
    String host,
    int port,
    String path,
  ) => _open(
    method,
    _url(host, port, path),
    () => _inner.open(method, host, port, path),
  );

  @override
  Future<HttpClientRequest> getUrl(Uri url) =>
      _open('GET', url, () => _inner.getUrl(url));
  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      _open('GET', _url(host, port, path), () => _inner.get(host, port, path));

  @override
  Future<HttpClientRequest> headUrl(Uri url) =>
      _open('HEAD', url, () => _inner.headUrl(url));
  @override
  Future<HttpClientRequest> head(String host, int port, String path) => _open(
    'HEAD',
    _url(host, port, path),
    () => _inner.head(host, port, path),
  );

  @override
  Future<HttpClientRequest> postUrl(Uri url) =>
      _open('POST', url, () => _inner.postUrl(url));
  @override
  Future<HttpClientRequest> post(String host, int port, String path) => _open(
    'POST',
    _url(host, port, path),
    () => _inner.post(host, port, path),
  );

  @override
  Future<HttpClientRequest> putUrl(Uri url) =>
      _open('PUT', url, () => _inner.putUrl(url));
  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      _open('PUT', _url(host, port, path), () => _inner.put(host, port, path));

  @override
  Future<HttpClientRequest> deleteUrl(Uri url) =>
      _open('DELETE', url, () => _inner.deleteUrl(url));
  @override
  Future<HttpClientRequest> delete(String host, int port, String path) => _open(
    'DELETE',
    _url(host, port, path),
    () => _inner.delete(host, port, path),
  );

  @override
  Future<HttpClientRequest> patchUrl(Uri url) =>
      _open('PATCH', url, () => _inner.patchUrl(url));
  @override
  Future<HttpClientRequest> patch(String host, int port, String path) => _open(
    'PATCH',
    _url(host, port, path),
    () => _inner.patch(host, port, path),
  );
}

class _DebugHttpClientRequest implements HttpClientRequest {
  _DebugHttpClientRequest(this._inner, this._method, this._url, this._sw);

  final HttpClientRequest _inner;
  final String _method;
  final Uri _url;
  final Stopwatch _sw;
  bool _logged = false;

  void _log({int? status, String? error, int? bytes}) {
    if (_logged) return;
    _logged = true;
    debugNetEnd(
      _method,
      _url,
      _sw.elapsedMilliseconds,
      status: status,
      error: error,
      bytes: bytes,
    );
  }

  @override
  Future<HttpClientResponse> close() async {
    try {
      final res = await _inner.close();
      _log(
        status: res.statusCode,
        bytes: res.contentLength >= 0 ? res.contentLength : null,
      );
      return res;
    } catch (e) {
      _log(error: e is TimeoutException ? 'timeout' : '$e');
      rethrow;
    }
  }

  @override
  void abort([Object? exception, StackTrace? stackTrace]) {
    _log(error: exception == null ? 'aborted' : '$exception');
    _inner.abort(exception, stackTrace);
  }

  @override
  Future<HttpClientResponse> get done => _inner.done;

  @override
  HttpConnectionInfo? get connectionInfo => _inner.connectionInfo;

  @override
  List<Cookie> get cookies => _inner.cookies;

  @override
  HttpHeaders get headers => _inner.headers;

  @override
  String get method => _inner.method;

  @override
  Uri get uri => _inner.uri;

  @override
  bool get bufferOutput => _inner.bufferOutput;
  @override
  set bufferOutput(bool value) => _inner.bufferOutput = value;

  @override
  int get contentLength => _inner.contentLength;
  @override
  set contentLength(int value) => _inner.contentLength = value;

  @override
  Encoding get encoding => _inner.encoding;
  @override
  set encoding(Encoding value) => _inner.encoding = value;

  @override
  bool get followRedirects => _inner.followRedirects;
  @override
  set followRedirects(bool value) => _inner.followRedirects = value;

  @override
  int get maxRedirects => _inner.maxRedirects;
  @override
  set maxRedirects(int value) => _inner.maxRedirects = value;

  @override
  bool get persistentConnection => _inner.persistentConnection;
  @override
  set persistentConnection(bool value) => _inner.persistentConnection = value;

  @override
  void add(List<int> data) => _inner.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _inner.addError(error, stackTrace);

  @override
  Future addStream(Stream<List<int>> stream) => _inner.addStream(stream);

  @override
  Future flush() => _inner.flush();

  @override
  void write(Object? object) => _inner.write(object);

  @override
  void writeAll(Iterable objects, [String separator = '']) =>
      _inner.writeAll(objects, separator);

  @override
  void writeCharCode(int charCode) => _inner.writeCharCode(charCode);

  @override
  void writeln([Object? object = '']) => _inner.writeln(object);
}
