import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:html/parser.dart' as html;

class ResearchSource {
  const ResearchSource({
    required this.title,
    required this.url,
    required this.content,
  });

  final String title;
  final Uri url;
  final String content;
}

class ResearchService {
  ResearchService({HttpClient? httpClient})
    : _httpClient = httpClient ?? HttpClient();

  final HttpClient _httpClient;

  Future<ResearchSource> fetch(
    Uri uri, {
    String manualTranscript = '',
  }) async {
    if ((uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException('Research links must be valid HTTP(S) URLs.');
    }

    final isVideo = _isYouTube(uri);
    if (isVideo && manualTranscript.trim().isNotEmpty) {
      return ResearchSource(
        title: 'User-provided video transcript',
        url: uri,
        content: _limitText(manualTranscript.trim()),
      );
    }

    final page = await _getText(uri);
    if (isVideo) {
      final transcript = await _youtubeTranscript(page);
      return ResearchSource(
        title: 'YouTube video captions',
        url: uri,
        content: _limitText(transcript),
      );
    }

    final document = html.parse(page);
    final title = document.querySelector('title')?.text.trim();
    document
        .querySelectorAll('script,style,noscript,svg,iframe')
        .forEach((element) => element.remove());
    final content = (document.body?.text ?? page)
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (content.isEmpty) {
      throw FormatException('No readable page text was found at $uri.');
    }
    return ResearchSource(
      title: title == null || title.isEmpty ? uri.host : title,
      url: uri,
      content: _limitText(content),
    );
  }

  Future<String> _getText(Uri uri) async {
    final request = await _httpClient.getUrl(uri).timeout(
      const Duration(seconds: 20),
    );
    request.headers
      ..set(HttpHeaders.userAgentHeader, 'LocalCodingAgent/1.0')
      ..set(HttpHeaders.acceptHeader, 'text/html, text/plain, application/json');
    final response = await request.close().timeout(
      const Duration(seconds: 30),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException(
        'Could not retrieve $uri (HTTP ${response.statusCode}).',
        uri: uri,
      );
    }
    const maxDownloadBytes = 2 * 1024 * 1024;
    if (response.contentLength > maxDownloadBytes) {
      throw const FormatException('A research page is larger than 2 MiB.');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (bytes.length + chunk.length > maxDownloadBytes) {
        throw const FormatException('A research page is larger than 2 MiB.');
      }
      bytes.add(chunk);
    }
    return utf8.decode(bytes.takeBytes(), allowMalformed: true);
  }

  Future<String> _youtubeTranscript(String watchPage) async {
    final playerResponse = _extractPlayerResponse(watchPage);
    final rawCaptions =
        playerResponse?['captions']?['playerCaptionsTracklistRenderer']?['captionTracks'];
    if (rawCaptions is! List || rawCaptions.isEmpty) {
      throw const FormatException(
        'No public captions were found. Paste a transcript and try again.',
      );
    }

    final track = rawCaptions.whereType<Map>().first;
    final baseUrl = track['baseUrl'];
    if (baseUrl is! String) {
      throw const FormatException('The video did not provide a readable caption track.');
    }
    final captionText = await _getText(Uri.parse(baseUrl));
    final transcript = html
        .parse(captionText)
        .querySelectorAll('text')
        .map((node) => node.text.trim())
        .where((line) => line.isNotEmpty)
        .join(' ');
    if (transcript.isEmpty) {
      throw const FormatException(
        'The video captions were empty. Paste a transcript and try again.',
      );
    }
    return transcript;
  }

  static Map<String, dynamic>? _extractPlayerResponse(String page) {
    const markers = [
      'ytInitialPlayerResponse =',
      'var ytInitialPlayerResponse =',
    ];
    for (final marker in markers) {
      final markerIndex = page.indexOf(marker);
      if (markerIndex < 0) continue;
      final start = page.indexOf('{', markerIndex + marker.length);
      if (start < 0) continue;
      var depth = 0;
      var inString = false;
      var escaped = false;
      for (var index = start; index < page.length; index++) {
        final character = page[index];
        if (inString) {
          if (escaped) {
            escaped = false;
          } else if (character == r'\') {
            escaped = true;
          } else if (character == '"') {
            inString = false;
          }
          continue;
        }
        if (character == '"') {
          inString = true;
        } else if (character == '{') {
          depth++;
        } else if (character == '}') {
          depth--;
          if (depth == 0) {
            final decoded = jsonDecode(page.substring(start, index + 1));
            return decoded is Map<String, dynamic> ? decoded : null;
          }
        }
      }
    }
    return null;
  }

  static bool _isYouTube(Uri uri) {
    final host = uri.host.toLowerCase();
    return host == 'youtu.be' ||
        host == 'youtube.com' ||
        host.endsWith('.youtube.com');
  }

  static String _limitText(String text) {
    const maxCharacters = 20 * 1024;
    return text.length > maxCharacters
        ? text.substring(0, maxCharacters)
        : text;
  }

  void close() => _httpClient.close(force: true);
}
