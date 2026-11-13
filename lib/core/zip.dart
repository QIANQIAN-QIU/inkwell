import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 极简 ZIP 读写（deflate），只为实现「一键备份 / 恢复」，
/// 避免为了一个打包功能拖进整个归档库。
class ZipUtil {
  static final Uint32List _crcTable = _buildCrcTable();

  static Uint32List _buildCrcTable() {
    final t = Uint32List(256);
    for (var n = 0; n < 256; n++) {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
      }
      t[n] = c;
    }
    return t;
  }

  static int crc32(List<int> data) {
    var c = 0xFFFFFFFF;
    for (final b in data) {
      c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
    }
    return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  /// 把 (相对路径 -> 内容) 打成 zip。
  static Uint8List pack(Map<String, List<int>> entries) {
    final out = BytesBuilder(copy: false);
    final central = BytesBuilder(copy: false);
    var offset = 0;

    entries.forEach((name, raw) {
      final nameBytes = utf8.encode(name);
      final crc = crc32(raw);
      final compressed = raw.isEmpty ? <int>[] : ZLibEncoder(raw: true, level: 6).convert(raw);
      final useDeflate = compressed.isNotEmpty && compressed.length < raw.length;
      final payload = useDeflate ? compressed : raw;
      final method = useDeflate ? 8 : 0;
      final now = DateTime.now();
      final dosTime = (now.hour << 11) | (now.minute << 5) | (now.second ~/ 2);
      final dosDate = ((now.year - 1980) << 9) | (now.month << 5) | now.day;

      final local = BytesBuilder(copy: false);
      local.add(_u32(0x04034b50));
      local.add(_u16(20)); // version needed
      local.add(_u16(0x0800)); // UTF-8 flag
      local.add(_u16(method));
      local.add(_u16(dosTime));
      local.add(_u16(dosDate));
      local.add(_u32(crc));
      local.add(_u32(payload.length));
      local.add(_u32(raw.length));
      local.add(_u16(nameBytes.length));
      local.add(_u16(0));
      local.add(nameBytes);
      local.add(payload);

      final localBytes = local.takeBytes();
      out.add(localBytes);

      central.add(_u32(0x02014b50));
      central.add(_u16(20)); // made by
      central.add(_u16(20)); // needed
      central.add(_u16(0x0800));
      central.add(_u16(method));
      central.add(_u16(dosTime));
      central.add(_u16(dosDate));
      central.add(_u32(crc));
      central.add(_u32(payload.length));
      central.add(_u32(raw.length));
      central.add(_u16(nameBytes.length));
      central.add(_u16(0));
      central.add(_u16(0));
      central.add(_u16(0));
      central.add(_u16(0));
      central.add(_u32(0));
      central.add(_u32(offset));
      central.add(nameBytes);

      offset += localBytes.length;
    });

    final centralBytes = central.takeBytes();
    final cdOffset = offset;
    out.add(centralBytes);
    out.add(_u32(0x06054b50));
    out.add(_u16(0));
    out.add(_u16(0));
    out.add(_u16(entries.length));
    out.add(_u16(entries.length));
    out.add(_u32(centralBytes.length));
    out.add(_u32(cdOffset));
    out.add(_u16(0));
    return out.takeBytes();
  }

  /// 解包，返回 (相对路径 -> 内容)。
  static Map<String, Uint8List> unpack(Uint8List bytes) {
    final result = <String, Uint8List>{};
    final data = ByteData.sublistView(bytes);
    // 找 EOCD
    var eocd = -1;
    for (var i = bytes.length - 22; i >= 0 && i > bytes.length - 66000; i--) {
      if (data.getUint32(i, Endian.little) == 0x06054b50) {
        eocd = i;
        break;
      }
    }
    if (eocd < 0) throw const FormatException('不是有效的 zip 文件');
    final count = data.getUint16(eocd + 10, Endian.little);
    var ptr = data.getUint32(eocd + 16, Endian.little);

    for (var i = 0; i < count; i++) {
      if (data.getUint32(ptr, Endian.little) != 0x02014b50) break;
      final method = data.getUint16(ptr + 10, Endian.little);
      final compSize = data.getUint32(ptr + 20, Endian.little);
      final uncompSize = data.getUint32(ptr + 24, Endian.little);
      final nameLen = data.getUint16(ptr + 28, Endian.little);
      final extraLen = data.getUint16(ptr + 30, Endian.little);
      final commentLen = data.getUint16(ptr + 32, Endian.little);
      final localOffset = data.getUint32(ptr + 42, Endian.little);
      final name = utf8.decode(bytes.sublist(ptr + 46, ptr + 46 + nameLen), allowMalformed: true);
      ptr += 46 + nameLen + extraLen + commentLen;

      final lNameLen = data.getUint16(localOffset + 26, Endian.little);
      final lExtraLen = data.getUint16(localOffset + 28, Endian.little);
      final dataStart = localOffset + 30 + lNameLen + lExtraLen;
      final payload = bytes.sublist(dataStart, dataStart + compSize);
      if (method == 8) {
        result[name] = Uint8List.fromList(ZLibDecoder(raw: true).convert(payload));
      } else if (method == 0) {
        result[name] = Uint8List.fromList(payload);
      }
      if (name.endsWith('/')) result.remove(name);
      // 防御：解压后大小与声明不符时丢弃
      final got = result[name];
      if (got != null && uncompSize != 0 && got.length != uncompSize) {
        result.remove(name);
      }
    }
    return result;
  }

  static Uint8List _u16(int v) => Uint8List(2)..buffer.asByteData().setUint16(0, v, Endian.little);

  static Uint8List _u32(int v) => Uint8List(4)..buffer.asByteData().setUint32(0, v, Endian.little);
}
