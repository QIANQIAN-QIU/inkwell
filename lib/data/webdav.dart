import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 取消令牌。
///
/// 光靠「在阶段之间检查一个 bool」是掐不断已经发出去的请求的，
/// 所以这里把 HttpClient 一起记住，取消时直接强制关闭连接。
class CancelToken {
  bool _cancelled = false;
  HttpClient? _client;

  bool get cancelled => _cancelled;

  void bind(HttpClient client) {
    _client = client;
    if (_cancelled) client.close(force: true);
  }

  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
  }
}

/// WebDAV 条目（HEAD 的结果）。
class DavEntry {
  const DavEntry({this.length, this.modified});

  final int? length;
  final DateTime? modified;
}

/// 极简 WebDAV 客户端（Basic Auth）。
///
/// 只做同步需要的几件事：探测目录、建目录、PUT、GET、HEAD。
/// 兼容坚果云 / Nextcloud / 群晖 / 自建 nginx-dav 这类常见服务。
class WebDavClient {
  WebDavClient({
    required this.baseUrl,
    required this.user,
    required this.token,
    CancelToken? cancelToken,
  }) : _cancel = cancelToken;

  final String baseUrl;
  final String user;
  final String token;
  final CancelToken? _cancel;

  static const _probeTimeout = Duration(seconds: 15);
  static const _transferTimeout = Duration(seconds: 90);

  /// 网络错误统一用这个前缀，界面据此给出「重试」而不是「格式错误」。
  static const errNetwork = 'NETWORK';
  static const errAuth = 'AUTH';

  String get _authHeader {
    final raw = '$user:$token';
    return 'Basic ${base64Encode(utf8.encode(raw))}';
  }

  Uri _uri(String path) {
    var base = baseUrl.trim();
    if (!base.endsWith('/')) base = '$base/';
    final p = path.startsWith('/') ? path.substring(1) : path;
    return Uri.parse('$base${Uri.encodeComponent(p).replaceAll('%2F', '/')}');
  }

  Future<HttpClient> _open() async {
    final c = HttpClient()
      ..connectionTimeout = _probeTimeout
      ..idleTimeout = _probeTimeout
      ..userAgent = 'Inkwell/1.0 (Dart)';
    _cancel?.bind(c);
    return c;
  }

  /// 探测目录是否存在、凭据是否有效。返回 null 表示成功。
  Future<String?> test() async {
    if (_cancel?.cancelled == true) return 'CANCELLED';
    final client = await _open();
    try {
      final req = await client.openUrl('PROPFIND', _uri('')).timeout(_probeTimeout);
      req.headers.set(HttpHeaders.authorizationHeader, _authHeader);
      req.headers.set('Depth', '0');
      final res = await req.close().timeout(_probeTimeout);
      await res.drain<void>();
      if (res.statusCode == 207 || res.statusCode == 200 || res.statusCode == 204) return null;
      if (res.statusCode == 401) return '$errAuth 账号或应用密码不正确（401）';
      if (res.statusCode == 403) return '$errAuth 账号没有这个目录的权限（403）';
      if (res.statusCode == 404) return '路径不存在（404），检查地址是否指到已有文件夹';
      if (res.statusCode == 405) return '服务端不支持 WebDAV（405）';
      return '服务器返回 ${res.statusCode}';
    } on SocketException {
      return '$errNetwork 连不上服务器，检查地址与网络';
    } on HandshakeException {
      return '$errNetwork 证书校验失败，检查 HTTPS 配置';
    } on TimeoutException {
      return '$errNetwork 连接超时';
    } catch (e) {
      if (_cancel?.cancelled == true) return 'CANCELLED';
      return '$errNetwork 连接失败：$e';
    } finally {
      client.close(force: true);
    }
  }

  /// 创建目录。已存在（405）或重定向（301）都算成功。
  Future<String?> ensureDir() async {
    final client = await _open();
    try {
      final req = await client.openUrl('MKCOL', _uri('')).timeout(_probeTimeout);
      req.headers.set(HttpHeaders.authorizationHeader, _authHeader);
      final res = await req.close().timeout(_probeTimeout);
      await res.drain<void>();
      if (res.statusCode == 201 ||
          res.statusCode == 405 ||
          res.statusCode == 301 ||
          res.statusCode == 200 ||
          res.statusCode == 204) {
        return null;
      }
      if (res.statusCode == 401 || res.statusCode == 403) {
        return '$errAuth 没有创建目录的权限（${res.statusCode}）';
      }
      return '创建目录失败（${res.statusCode}）';
    } catch (e) {
      if (_cancel?.cancelled == true) return 'CANCELLED';
      return '$errNetwork 创建目录失败：$e';
    } finally {
      client.close(force: true);
    }
  }

  Future<String?> upload(String fileName, Uint8List bytes) async {
    if (_cancel?.cancelled == true) return 'CANCELLED';
    final dirErr = await ensureDir();
    if (dirErr != null) return dirErr;

    final client = await _open();
    try {
      final req = await client.putUrl(_uri(fileName)).timeout(_transferTimeout);
      req.headers.set(HttpHeaders.authorizationHeader, _authHeader);
      req.headers.contentType = ContentType('application', 'zip');
      req.contentLength = bytes.length;
      req.add(bytes);
      final res = await req.close().timeout(_transferTimeout);
      await res.drain<void>();
      if (res.statusCode == 200 || res.statusCode == 201 || res.statusCode == 204) return null;
      if (res.statusCode == 401 || res.statusCode == 403) return '$errAuth 上传被拒绝（${res.statusCode}）';
      if (res.statusCode == 507) return '云端空间不足（507）';
      if (res.statusCode == 412) return '云端文件被占用，稍后重试（412）';
      return '上传失败（${res.statusCode}）';
    } catch (e) {
      if (_cancel?.cancelled == true) return 'CANCELLED';
      return '$errNetwork 上传失败：$e';
    } finally {
      client.close(force: true);
    }
  }

  /// 返回 (错误信息, 数据)。文件不存在时错误信息为 'NOT_FOUND'。
  Future<(String?, Uint8List?)> download(String fileName) async {
    if (_cancel?.cancelled == true) return ('CANCELLED', null);
    final client = await _open();
    try {
      final req = await client.getUrl(_uri(fileName)).timeout(_probeTimeout);
      req.headers.set(HttpHeaders.authorizationHeader, _authHeader);
      final res = await req.close().timeout(_transferTimeout);
      if (res.statusCode == 404) {
        await res.drain<void>();
        return ('NOT_FOUND', null);
      }
      if (res.statusCode == 401 || res.statusCode == 403) {
        await res.drain<void>();
        return ('$errAuth 下载被拒绝（${res.statusCode}）', null);
      }
      if (res.statusCode != 200) {
        await res.drain<void>();
        return ('下载失败（${res.statusCode}）', null);
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in res.timeout(_transferTimeout)) {
        builder.add(chunk);
      }
      return (null, builder.takeBytes());
    } catch (e) {
      if (_cancel?.cancelled == true) return ('CANCELLED', null);
      return ('$errNetwork 下载失败：$e', null);
    } finally {
      client.close(force: true);
    }
  }

  /// HEAD：用于判断远端快照是否存在、多大、什么时候更新的。
  Future<(String?, DavEntry?)> stat(String fileName) async {
    if (_cancel?.cancelled == true) return ('CANCELLED', null);
    final client = await _open();
    try {
      final req = await client.openUrl('HEAD', _uri(fileName)).timeout(_probeTimeout);
      req.headers.set(HttpHeaders.authorizationHeader, _authHeader);
      final res = await req.close().timeout(_probeTimeout);
      await res.drain<void>();
      if (res.statusCode == 404) return (null, null);
      if (res.statusCode != 200) return ('HEAD 失败（${res.statusCode}）', null);
      final len = int.tryParse(res.headers.value(HttpHeaders.contentLengthHeader) ?? '');
      final lm = res.headers.value(HttpHeaders.lastModifiedHeader);
      return (
        null,
        DavEntry(length: len, modified: lm == null ? null : _parseHttpDate(lm)),
      );
    } catch (e) {
      if (_cancel?.cancelled == true) return ('CANCELLED', null);
      return ('$errNetwork 探测失败：$e', null);
    } finally {
      client.close(force: true);
    }
  }

  static DateTime? _parseHttpDate(String raw) {
    // 只处理 WebDAV 常见的 RFC1123（GMT），失败就交给 meta 里的时间
    try {
      final parts = raw.split(' ');
      if (parts.length < 6) return null;
      const months = {
        'Jan': 1, 'Feb': 2, 'Mar': 3, 'Apr': 4, 'May': 5, 'Jun': 6,
        'Jul': 7, 'Aug': 8, 'Sep': 9, 'Oct': 10, 'Nov': 11, 'Dec': 12,
      };
      final day = int.parse(parts[1]);
      final month = months[parts[2]] ?? 1;
      final year = int.parse(parts[3]);
      final hms = parts[4].split(':');
      return DateTime.utc(
        year,
        month,
        day,
        int.parse(hms[0]),
        int.parse(hms[1]),
        int.parse(hms[2]),
      ).toLocal();
    } catch (_) {
      return null;
    }
  }
}
