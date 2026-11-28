import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';
import '../models/media_models.dart';

class DandanplayService {
  static const String _baseUrl = 'https://api.dandanplay.net';
  static const int _hashSampleBytes = 16 * 1024 * 1024; // First 16 MB per Dandanplay spec

  final String? appId;
  final String? appSecret;

  const DandanplayService({this.appId, this.appSecret});

  Map<String, String> _buildHeaders(String apiPath) {
    final headers = <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      'User-Agent': 'AuraMPV/1.0.0',
    };
    if (appId != null &&
        appId!.isNotEmpty &&
        appSecret != null &&
        appSecret!.isNotEmpty) {
      final timestamp =
          (DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000).toString();
      final signatureSource = '$appId$timestamp$apiPath$appSecret';
      final signature =
          base64Encode(sha256.convert(utf8.encode(signatureSource)).bytes);
      headers['X-AppId'] = appId!;
      headers['X-Timestamp'] = timestamp;
      headers['X-Signature'] = signature;
    }
    return headers;
  }

  /// Computes MD5 of the first 16MB in a background Isolate to avoid UI jank.
  Future<String> computeFileHash(String filePath) async {
    return Isolate.run(() async {
      final file = File(filePath);
      final raf = await file.open();
      try {
        final len = await file.length();
        final toRead = len < _hashSampleBytes ? len : _hashSampleBytes;
        final bytes = await raf.read(toRead);
        return md5.convert(bytes).toString();
      } finally {
        await raf.close();
      }
    });
  }

  Future<List<DandanEpisodeMatch>> matchByFile(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) return [];

    final fileHash = await computeFileHash(filePath);
    final fileSize = await file.length();
    final fileName = p.basenameWithoutExtension(filePath);

    const apiPath = '/api/v2/match';
    final response = await http
        .post(
          Uri.parse('$_baseUrl$apiPath'),
          headers: _buildHeaders(apiPath),
          body: jsonEncode({
            'fileName': fileName,
            'fileHash': fileHash,
            'fileSize': fileSize,
            'matchMode': 'hashAndFileName',
          }),
        )
        .timeout(const Duration(seconds: 12));

    if (response.statusCode != 200) {
      throw HttpException(
        'Dandanplay match failed (${response.statusCode}): ${response.body}',
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final matches = data['matches'] as List<dynamic>? ?? [];
    return matches
        .map((m) => DandanEpisodeMatch.fromJson(m as Map<String, dynamic>))
        .toList();
  }

  Future<List<DandanEpisodeMatch>> searchEpisodes(String keyword) async {
    const apiPath = '/api/v2/search/episodes';
    final uri = Uri.parse('$_baseUrl$apiPath')
        .replace(queryParameters: {'anime': keyword});
    final response = await http
        .get(uri, headers: _buildHeaders(apiPath))
        .timeout(const Duration(seconds: 12));

    if (response.statusCode != 200) {
      throw HttpException(
        'Dandanplay search failed (${response.statusCode}): ${response.body}',
      );
    }

    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final animes = data['animes'] as List<dynamic>? ?? [];
    final results = <DandanEpisodeMatch>[];
    for (final anime in animes) {
      final animeMap = anime as Map<String, dynamic>;
      final animeId = (animeMap['animeId'] as num?)?.toInt() ?? 0;
      final animeTitle = animeMap['animeTitle'] as String? ?? '';
      final typeDesc = animeMap['typeDescription'] as String? ?? '';
      final episodes = animeMap['episodes'] as List<dynamic>? ?? [];
      for (final ep in episodes) {
        final epMap = ep as Map<String, dynamic>;
        results.add(
          DandanEpisodeMatch(
            episodeId: (epMap['episodeId'] as num?)?.toInt() ?? 0,
            animeId: animeId,
            animeTitle: animeTitle,
            episodeTitle: epMap['episodeTitle'] as String? ?? '',
            type: typeDesc,
          ),
        );
      }
    }
    return results;
  }

  Future<List<DanmakuComment>> fetchComments(
    int episodeId, {
    bool withRelated = true,
  }) async {
    final apiPath = '/api/v2/comment/$episodeId';
    final uri = Uri.parse('$_baseUrl$apiPath')
        .replace(queryParameters: {'withRelated': withRelated.toString()});
    final response = await http
        .get(uri, headers: _buildHeaders(apiPath))
        .timeout(const Duration(seconds: 15));

    if (response.statusCode != 200) {
      throw HttpException(
        'Dandanplay comment fetch failed (${response.statusCode})',
      );
    }

    return parseJsonDanmaku(response.body);
  }

  Future<List<DanmakuComment>> loadLocalDanmakuFile(String filePath) async {
    final content = await File(filePath).readAsString();
    final trimmed = content.trimLeft();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      return parseJsonDanmaku(content, source: p.basename(filePath));
    }
    return parseXmlDanmaku(content, source: p.basename(filePath));
  }

  List<DanmakuComment> parseJsonDanmaku(
    String rawJson, {
    String source = 'dandanplay',
  }) {
    final decoded = jsonDecode(rawJson);
    final List<dynamic> list = decoded is Map<String, dynamic>
        ? (decoded['comments'] as List<dynamic>? ?? [])
        : (decoded as List<dynamic>);

    final comments = <DanmakuComment>[];
    for (final item in list) {
      final map = item as Map<String, dynamic>;
      final pStr = (map['p'] ?? '') as String;
      final text = (map['m'] ?? '') as String;
      if (text.trim().isEmpty) continue;
      final parts = pStr.split(',');
      final timeSec = double.tryParse(parts.isNotEmpty ? parts[0] : '0') ?? 0.0;
      final modeNum = int.tryParse(parts.length > 1 ? parts[1] : '1') ?? 1;
      final colorRgb =
          int.tryParse(parts.length > 2 ? parts[2] : '16777215') ?? 0xFFFFFF;
      comments.add(
        DanmakuComment(
          timeSec: timeSec,
          mode: _mapMode(modeNum),
          colorValue: 0xFF000000 | (colorRgb & 0xFFFFFF),
          text: text,
          source: source,
        ),
      );
    }
    comments.sort((a, b) => a.timeSec.compareTo(b.timeSec));
    return comments;
  }

  List<DanmakuComment> parseXmlDanmaku(
    String rawXml, {
    String source = 'xml',
  }) {
    final doc = XmlDocument.parse(rawXml);
    final comments = <DanmakuComment>[];
    for (final node in doc.findAllElements('d')) {
      final pAttr = node.getAttribute('p') ?? '';
      final text = node.innerText.trim();
      if (text.isEmpty || pAttr.isEmpty) continue;
      final parts = pAttr.split(',');
      final timeSec = double.tryParse(parts.isNotEmpty ? parts[0] : '0') ?? 0.0;
      final modeNum = int.tryParse(parts.length > 1 ? parts[1] : '1') ?? 1;
      final colorRgb =
          int.tryParse(parts.length > 3 ? parts[3] : '16777215') ?? 0xFFFFFF;
      comments.add(
        DanmakuComment(
          timeSec: timeSec,
          mode: _mapMode(modeNum),
          colorValue: 0xFF000000 | (colorRgb & 0xFFFFFF),
          text: text,
          source: source,
        ),
      );
    }
    comments.sort((a, b) => a.timeSec.compareTo(b.timeSec));
    return comments;
  }

  DanmakuMode _mapMode(int modeNum) {
    if (modeNum == 4) return DanmakuMode.bottom;
    if (modeNum == 5) return DanmakuMode.top;
    return DanmakuMode.scroll;
  }
}
