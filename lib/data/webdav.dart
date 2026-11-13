import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 极简 WebDAV 客户端（Basic Auth）。
///
/// 只做三件事：创建目录、PUT 覆盖、GET 下载。
/// 兼容坚果云 / Nextcloud / 群晖 / 自建 nginx-dav 这类常见服务。
class WebDavClient {
  WebDavClient({required this.baseUrl, required this.user, required this.token});

  final String baseUrl;
  final String user;
  final String token;

  static const _timeout = Duration(seconds: 20);

  String get _authHeader {
    final raw = '$user:$token';
    return 'Basic ${base64Encode(utf8.encode(raw))}';
  }

  Uri _uri(String path) {
    var base = baseUrl.trim();
    if (!base.endsWith('/')) base = '$base/';
    final p = path.startsWith('/') ? path.substring(1) : path;
    return Uri.parse('$base$p');
  }

  Future<HttpClient> _client() async {
    final c = HttpClient()
      ..connectionTimeout = _timeout
      ..idleTimeout = _timeout;
    return c;
  }

  /// 探测目录是否存在，返回 null 表示成功，否则返回错误说明。
  Future<String?> test() async {
    final client = await _client();
    try {
      final req = await client.openUrl('PROPFIND', _uri('')).timeout(_timeout);
      req.headers.set(HttpHeaders.authorizationHeader, _authHeader);
      req.headers.set('Depth', '0');
      final res = await req.close().timeout(_timeout);
      await res.drain<void>();
      if (res.statusCode == 207 || res.statusCode == 200) return null;
      if (res.statusCode == 401) return '账号或应用密码不正确（401）';
      if (res.statusCode == 404) return '路径不存在（404）';
      return '服务器返回 ${res.statusCode}';
    } on SocketException {
      return '连不上服务器，检查地址与网络';
    } on HandshakeException {
      return '证书校验失败，检查 HTTPS 配置';
    } catch (e) {
      return '连接失败：$e';
    } finally {
      client.close(force: true);
    }
  }

  Future<String?> ensureDir() async {
    final client = await _client();
    try {
      final req = await client.openUrl('MKCOL', _uri('')).timeout(_timeout);
      req.headers.set(HttpHeaders.authorizationHeader, _authHeader);
      final res = await req.close().timeout(_timeout);
      await res.drain<void>();
      if (res.statusCode == 201 || res.statusCode == 405 || res.statusCode == 301) return null;
      if (res.statusCode == 401) return '账号或应用密码不正确（401）';
      return '创建目录失败（${res.statusCode}）';
    } catch (e) {
      return '创建目录失败：$e';
    } finally {
      client.close(force: true);
    }
  }

  Future<String?> upload(String fileName, Uint8List bytes) async {
    final client = await _client();
    try {
      final uri = _uri(fileName);
      await ensureDir();
      final req = await client.putUrl(uri).timeout(_timeout);
      req.headers.set(HttpHeaders.authorizationHeader, _authHeader);
      req.headers.contentType = ContentType('application', 'zip');
      req.contentLength = bytes.length;
      req.add(bytes);
      final res = await req.close().timeout(_timeout);
      await res.drain<void>();
      if (res.statusCode == 200 || res.statusCode == 201 || res.statusCode == 204) return null;
      if (res.statusCode == 401) return '账号或应用密码不正确（401）';
      if (res.statusCode == 507) return '云端空间不足（507）';
      return '上传失败（${res.statusCode}）';
    } catch (e) {
      return '上传失败：$e';
    } finally {
      client.close(force: true);
    }
  }

  /// 返回 (错误信息, 数据)。文件不存在时错误信息为 'NOT_FOUND'。
  Future<(String?, Uint8List?)> download(String fileName) async {
    final client = await _client();
    try {
      final req = await client.getUrl(_uri(fileName)).timeout(_timeout);
      req.headers.set(HttpHeaders.authorizationHeader, _authHeader);
      final res = await req.close().timeout(_timeout);
      if (res.statusCode == 404) {
        await res.drain<void>();
        return ('NOT_FOUND', null);
      }
      if (res.statusCode == 401) {
        await res.drain<void>();
        return ('账号或应用密码不正确（401）', null);
      }
      if (res.statusCode != 200) {
        await res.drain<void>();
        return ('下载失败（${res.statusCode}）', null);
      }
      final chunks = <int>[];
      await for (final chunk in res) {
        chunks.addAll(chunk);
      }
      return (null, Uint8List.fromList(chunks));
    } catch (e) {
      return ('下载失败：$e', null);
    } finally {
      client.close(force: true);
    }
  }

  /// HEAD 拿远端修改时间，用于「本地更新才覆盖」的判断。
  Future<String?> remoteModified(String fileName) async {
    final client = await _client();
    try {
      final req = await client.openUrl('HEAD', _uri(fileName)).timeout(_timeout);
      req.headers.set(HttpHeaders.authorizationHeader, _authHeader);
      final res = await req.close().timeout(_timeout);
      await res.drain<void>();
      if (res.statusCode != 200) return null;
      return res.headers.value(HttpHeaders.lastModifiedHeader);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
