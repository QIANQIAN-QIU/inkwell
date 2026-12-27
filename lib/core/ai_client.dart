import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// 可选的「直连 AI」：OpenAI 兼容的 chat/completions 接口（含本机 Ollama / LM Studio 等）。
/// 不配也能用离线协作（导出提示词 → 粘贴 JSON 导入）。
class AiClientException implements Exception {
  final String message;
  const AiClientException(this.message);
  @override
  String toString() => message;
}

/// 用户主动取消（关闭弹窗 / 点取消生成）。
class AiCancelledException implements Exception {
  const AiCancelledException();
  @override
  String toString() => '已取消';
}

/// 取消令牌：cancel() 后立刻断开正在进行的 HTTP 连接。
class AiCancelToken {
  bool _cancelled = false;
  HttpClient? _client;

  bool get cancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    _client?.close(force: true);
  }

  void _attach(HttpClient c) {
    _client = c;
    if (_cancelled) c.close(force: true);
  }

  void _detach() {
    _client = null;
  }
}

/// 把用户填的 baseUrl 规范成 chat/completions 完整地址。
String chatCompletionsUrl(String baseUrl) {
  var b = baseUrl.trim();
  if (b.isEmpty) return '';
  while (b.endsWith('/')) {
    b = b.substring(0, b.length - 1);
  }
  if (b.endsWith('/chat/completions')) return b;
  return '$b/chat/completions';
}

Uri _resolveUri(String baseUrl, String model) {
  if (baseUrl.trim().isEmpty || model.trim().isEmpty) {
    throw const AiClientException('还没配置 AI 接口（设置 → 排版与码字 → AI 接口：地址、密钥、模型名）');
  }
  final url = chatCompletionsUrl(baseUrl);
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    throw const AiClientException('AI 接口地址不合法，示例：https://api.example.com/v1');
  }
  return uri;
}

Map<String, dynamic> _payload(String model, String prompt, {required bool stream}) => {
      'model': model.trim(),
      'messages': [
        {'role': 'system', 'content': '你是中文网文写作助手，严格按用户要求的格式输出。'},
        {'role': 'user', 'content': prompt},
      ],
      'temperature': 0.8,
      'stream': stream,
    };

String _contentText(Object? content) {
  if (content is String) return content;
  if (content is List) {
    final parts = <String>[];
    for (final p in content) {
      if (p is Map && p['text'] is String) parts.add(p['text'] as String);
    }
    return parts.join();
  }
  return '';
}

/// 从完整的 chat/completions JSON 里取 message.content。
String _contentOfResponse(dynamic decoded) {
  if (decoded is! Map) return '';
  final choices = decoded['choices'];
  if (choices is List && choices.isNotEmpty) {
    final m = choices[0];
    if (m is Map) {
      final msg = m['message'];
      if (msg is Map) {
        final c = _contentText(msg['content']);
        if (c.isNotEmpty) return c;
      }
      if (m['text'] is String) return m['text'] as String;
    }
  }
  return '';
}

/// 从流式分片（choices[0].delta / message / text）里取本片增量文本。
String _deltaOfChunk(dynamic j) {
  if (j is! Map) return '';
  final choices = j['choices'];
  if (choices is List && choices.isNotEmpty) {
    final c = choices[0];
    if (c is Map) {
      final d = c['delta'];
      if (d is Map) {
        final t = _contentText(d['content']);
        if (t.isNotEmpty) return t;
      }
      final msg = c['message'];
      if (msg is Map) return _contentText(msg['content']);
      if (c['text'] is String) return c['text'] as String;
    }
  }
  return '';
}

/// 解析一行 SSE `data:` 内容，返回增量文本；`[DONE]` 或无效行返回空串。
String parseSseDataLine(String line) {
  final t = line.trim();
  if (t.isEmpty || !t.startsWith('data:')) return '';
  final data = t.substring(5).trim();
  if (data.isEmpty || data == '[DONE]') return '';
  try {
    return _deltaOfChunk(jsonDecode(data));
  } catch (_) {
    return '';
  }
}

String _briefBody(String raw) => raw.length > 300 ? raw.substring(0, 300) : raw;

class AiClient {
  AiClient._();

  static Future<String> chat({
    required String baseUrl,
    required String apiKey,
    required String model,
    required String prompt,
    int timeoutSeconds = 120,
  }) async {
    final uri = _resolveUri(baseUrl, model);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.postUrl(uri).timeout(const Duration(seconds: 20));
      req.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
      if (apiKey.trim().isNotEmpty) {
        req.headers.set('Authorization', 'Bearer ${apiKey.trim()}');
      }
      req.add(utf8.encode(jsonEncode(_payload(model, prompt, stream: false))));
      final resp = await req.close().timeout(Duration(seconds: timeoutSeconds));
      final raw = await resp.transform(utf8.decoder).join().timeout(const Duration(seconds: 30));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw AiClientException('接口返回 HTTP ${resp.statusCode}：${_briefBody(raw)}');
      }
      dynamic decoded;
      try {
        decoded = jsonDecode(raw);
      } catch (_) {
        throw const AiClientException('接口返回不是 JSON，请检查地址是否兼容 OpenAI 协议（通常以 /v1 结尾）');
      }
      final content = _contentOfResponse(decoded);
      if (content.trim().isEmpty) {
        throw const AiClientException('AI 没有返回内容（可能被限流或模型名不对）');
      }
      return content;
    } on AiClientException {
      rethrow;
    } on TimeoutException {
      throw const AiClientException('请求超时，请检查网络/接口地址，或换更快的模型');
    } on HandshakeException catch (e) {
      throw AiClientException('HTTPS 握手失败：${e.message}');
    } on SocketException catch (e) {
      throw AiClientException('连接失败：${e.message}');
    } catch (e) {
      throw AiClientException('调用 AI 失败：$e');
    } finally {
      client.close(force: true);
    }
  }

  /// 流式生成：每来一片就回调 [onDelta]（边生成边显示），支持 [cancel] 即时取消。
  /// 若服务端不支持 SSE（忽略 stream 参数直接返回整段 JSON），也能自动兼容。
  static Future<String> chatStream({
    required String baseUrl,
    required String apiKey,
    required String model,
    required String prompt,
    required void Function(String delta) onDelta,
    AiCancelToken? cancel,
    int idleTimeoutSeconds = 180,
  }) async {
    final uri = _resolveUri(baseUrl, model);
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    cancel?._attach(client);
    try {
      if (cancel?.cancelled == true) throw const AiCancelledException();
      final req = await client.postUrl(uri).timeout(const Duration(seconds: 20));
      req.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
      req.headers.set('Accept', 'text/event-stream');
      if (apiKey.trim().isNotEmpty) {
        req.headers.set('Authorization', 'Bearer ${apiKey.trim()}');
      }
      req.add(utf8.encode(jsonEncode(_payload(model, prompt, stream: true))));
      final resp = await req.close().timeout(const Duration(seconds: 30));
      final mime = resp.headers.contentType?.mimeType.toLowerCase() ?? '';

      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        final raw = await resp.transform(utf8.decoder).join();
        throw AiClientException('接口返回 HTTP ${resp.statusCode}：${_briefBody(raw)}');
      }

      // 服务端没走 SSE（直接返回整段 JSON）
      if (!mime.contains('event-stream') && !mime.contains('stream')) {
        final raw = await resp.transform(utf8.decoder).join();
        dynamic decoded;
        try {
          decoded = jsonDecode(raw);
        } catch (_) {
          throw const AiClientException('接口返回既不是流式数据也不是 JSON，请检查地址是否兼容 OpenAI 协议');
        }
        final content = _contentOfResponse(decoded);
        if (content.trim().isEmpty) {
          throw const AiClientException('AI 没有返回内容（可能被限流或模型名不对）');
        }
        onDelta(content);
        return content;
      }

      final buffer = StringBuffer();
      final lines = resp
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .timeout(Duration(seconds: idleTimeoutSeconds));
      await for (final line in lines) {
        if (cancel?.cancelled == true) throw const AiCancelledException();
        if (!line.trim().startsWith('data:')) continue;
        final delta = parseSseDataLine(line);
        if (delta.isNotEmpty) {
          buffer.write(delta);
          onDelta(delta);
        }
      }
      if (cancel?.cancelled == true) throw const AiCancelledException();
      if (buffer.isEmpty) {
        throw const AiClientException('AI 没有返回内容（可能被限流、模型名不对或余额不足）');
      }
      return buffer.toString();
    } on AiCancelledException {
      rethrow;
    } on AiClientException {
      rethrow;
    } on TimeoutException {
      if (cancel?.cancelled == true) throw const AiCancelledException();
      throw const AiClientException('生成超时（长时间没有新内容），请检查网络或换更快的模型');
    } on HandshakeException catch (e) {
      throw AiClientException('HTTPS 握手失败：${e.message}');
    } on SocketException catch (e) {
      if (cancel?.cancelled == true) throw const AiCancelledException();
      throw AiClientException('连接失败：${e.message}');
    } on HttpException catch (e) {
      if (cancel?.cancelled == true) throw const AiCancelledException();
      throw AiClientException('连接中断：${e.message}');
    } catch (e) {
      if (cancel?.cancelled == true) throw const AiCancelledException();
      throw AiClientException('调用 AI 失败：$e');
    } finally {
      cancel?._detach();
      client.close(force: true);
    }
  }
}
