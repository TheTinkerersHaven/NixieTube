// Pure-Dart artwork pipeline: integrity-checked disk cache with failure
// tracking. Downloads thumbnails and exposes stable rendered files;
// square tiles display YouTube's own square art (or fetched album art)
// exactly as served — no client-side crop and no bar trimming — so a
// cover that ships with its own black border keeps it. Decode work runs
// on worker isolates and nothing decoded is retained in memory.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:image/image.dart' as img;

import 'package:nixietube/sys/http_client.dart';
import 'package:nixietube/sys/paths.dart';

/// Legacy format suffix written by earlier releases (`{sha}.img4`).
const _legacyImg4 = '.img4';

/// How many decoded-palette answers the memo keeps before it starts
/// dropping the oldest, so a long session cannot grow it without bound.
const maxMemoKeys = 2000;

/// Age after which a cached artwork file no longer earns its disk
/// space: files older than this are deleted on the next startup's
/// prune pass and simply re-download on demand if they are used again.
const artworkMaxAge = Duration(days: 30);

/// Soft ceiling for the whole artwork cache. A prune pass that finds
/// more than this on disk deletes the oldest files until the cache is
/// back under it, so a long browsing session cannot bloat the disk.
/// (A 30-day age and this cap keep the store bounded even when the app
/// runs for weeks between restarts.)
const artworkMaxBytes = _artworkMaxMebibytes * _bytesPerMebibyte;

/// The soft cache ceiling above, counted in mebibytes.
const _artworkMaxMebibytes = 512;

/// Bytes in a mebibyte, for the ceilings measured in MiB or KiB.
const _bytesPerMebibyte = 1024 * 1024;

/// Consecutive download failures before a URL is skipped. Each failure
/// is already the end of a retry ladder ([newResilientClient] retries
/// transient statuses and transport blips several times), so this is
/// the last resort: a url must fail its whole budget this many times
/// before the session stops trying it. Cleared by `clearCache`.
const maxFailures = 5;

/// Weights of the sRGB primaries in a perceived-luminance average.
const _lumaRed = 0.2126;
const _lumaGreen = 0.7152;
const _lumaBlue = 0.0722;

/// Channel spread above which a pixel counts as coloured rather than grey: a
/// wordmark drawn in one shade spreads nothing, a coloured one spreads
/// across its hue.
const _logoChromaSpread = 24;

/// Share of a mark's drawn pixels that may be coloured before it stops
/// counting as monochrome — enough room for the antialiased fringe of a grey
/// mark.
const _logoMonochromeShare = 0.05;

/// The scale a luminance is reported at, since the worker replies with plain
/// data rather than a double.
const _logoLuminanceScale = 1000;

/// Fields a `'logo'` job replies with: the PNG, its luminance and whether the
/// mark is monochrome.
const _logoReplyLength = 3;

/// Top of a colour channel.
const _channelMax = 255;

/// A wordmark cut out of its background: the PNG to draw, and how the mark is
/// coloured so the hero can shade one that would otherwise vanish into the
/// page.
class LogoCutout {
  /// Creates a cut-out; [png] is empty when the image was not one.
  const LogoCutout({
    required this.png,
    this.luminance = 0,
    this.monochrome = false,
  });

  /// The answer for an image with no transparency to cut.
  static final none = LogoCutout(png: Uint8List(0));

  /// The cut-out PNG, empty when the image was not a cut-out.
  final Uint8List png;

  /// Average relative luminance of the drawn pixels, 0 (black) to 1 (white).
  final double luminance;

  /// True when the mark is essentially one shade, so recolouring it keeps it
  /// recognisable.
  final bool monochrome;

  /// True when there is something to draw.
  bool get isAvailable => png.isNotEmpty;
}

/// `maxresdefault.jpg` guess for `i.ytimg.com` video stills: the Data
/// API often lists only `hqdefault` (480px) while the 1280px still
/// exists. Tried first, original kept as fallback (a 404 lands as a
/// normal response and falls through the same null path).
String? maxResGuess(String url) {
  final m = RegExp(r'https://i\.ytimg\.com/vi/([^/]+)/').firstMatch(url);
  if (m == null || url.contains('maxresdefault')) return null;

  return 'https://i.ytimg.com/vi/${m.group(1)}/maxresdefault.jpg';
}

/// Ceiling for a derived pixel dimension in [upgradeArt] and
/// [upscaleArtworkUrl]: a signed 32-bit magnitude, so `clamp` never
/// truncates a real cover's height.
const _maxClampedDimensionPx = 1 << _clampedMagnitudeBits;

/// Bit position that turns 1 into the [_maxClampedDimensionPx] ceiling.
const _clampedMagnitudeBits = 31;

/// Rewrites a thumbnail URL to request a ~1080px cover, preserving the
/// source aspect ratio (the server clamps to the original when it is
/// smaller, so this never invents pixels). Tiles decode up to
/// 360px×devicePixelRatio, and anything smaller upscales into grain.
/// Forcing a square box (`=w540-h540`) makes the image service
/// letterbox/crop non-square art server-side before we ever see the
/// true rectangle — which crops too close. Keeping the ratio means a
/// non-square thumbnail arrives non-square, and callers pick a true
/// square (YouTube square art or album art) instead.
String upgradeArt(String url) {
  final re = RegExp(r'=w(\d+)-h(\d+)([^?]*)$');
  final m = re.firstMatch(url);
  if (m == null) return url;
  final w = int.tryParse(m.group(1) ?? '') ?? 0;
  final h = int.tryParse(m.group(2) ?? '') ?? 0;
  if (w <= 0 || h <= 0) return url;
  const target = 1080;
  final nh = ((target * h) / w).round().clamp(1, _maxClampedDimensionPx);
  final suffix = m.group(3) ?? '';

  return url.replaceRange(m.start, m.end, '=w$target-h$nh$suffix');
}

String _originalArt(String url) =>
    url.replaceAll(RegExp(r'=w\d+-h\d+[^?]*'), '');

/// Rewrites Google image size params up to [targetWidth]; never downscales.
String upscaleArtworkUrl(String url, int targetWidth) {
  final re = RegExp(r'=w(\d+)(?:-h(\d+))?');
  final m = re.firstMatch(url);
  if (m == null) return '$url=w$targetWidth';
  final w = int.tryParse(m.group(1) ?? '') ?? 0;
  if (w >= targetWidth) return url;
  final h = int.tryParse(m.group(2) ?? '') ?? 0;
  final replacement = (w > 0 && h > 0)
      ? '=w$targetWidth-h${((targetWidth * h) ~/ w).clamp(1, _maxClampedDimensionPx)}'
      : '=w$targetWidth';

  return url.replaceRange(m.start, m.end, replacement);
}

/// Leading byte of a JPEG marker; the byte after it names the marker.
const _jpegMarkerPrefix = 0xFF;

/// Second byte of the start-of-image marker (SOI, `FF D8`).
const _jpegStartOfImage = 0xD8;

/// Second byte of the end-of-image marker (EOI, `FF D9`).
const _jpegEndOfImage = 0xD9;

/// Shortest payload that can carry both an SOI and an EOI marker.
const _shortestJpegBytes = 4;

/// Checks payload completeness (JPEG must end with EOI) to keep partial
/// downloads out of the cache.
bool looksComplete(List<int> bytes) {
  if (bytes.length < _shortestJpegBytes) return false;
  final isJpeg = bytes[0] == _jpegMarkerPrefix && bytes[1] == _jpegStartOfImage;
  if (!isJpeg) return true;
  final n = bytes.length;

  return bytes[n - 2] == _jpegMarkerPrefix && bytes[n - 1] == _jpegEndOfImage;
}

String _sha1Hex(String url) => sha1.convert(utf8.encode(url)).toString();

/// A PNG file header, used to identify stored bytes — not to parse them.
const _pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

/// Bytes of a WebP header up to and including the `WEBP` form type.
const _webpHeaderBytes = 12;

/// The `RIFF` tag and `WEBP` form type that bracket a WebP payload,
/// written out byte by byte around the 4-byte size word.
const _webpRiffR = 0x52;
const _webpRiffI = 0x49;
const _webpRiffF = 0x46;
const _webpFormW = 0x57;
const _webpFormE = 0x45;
const _webpFormB = 0x42;
const _webpFormP = 0x50;

/// Numbers a payload's container from its magic bytes: every stored
/// file is named for the format it actually holds, so file paths (and
/// the URIs built on them, like MPRIS artwork) report correctly.
String _extensionFor(List<int> bytes) {
  if (bytes.length >= 2 &&
      bytes[0] == _jpegMarkerPrefix &&
      bytes[1] == _jpegStartOfImage) {
    return '.jpg';
  }
  if (bytes.length >= _pngSignature.length) {
    var isPng = true;
    for (var i = 0; i < _pngSignature.length; i++) {
      if (bytes[i] != _pngSignature[i]) {
        isPng = false;
        break;
      }
    }
    if (isPng) return '.png';
  }
  // RIFF....WEBP
  final isWebp =
      bytes.length >= _webpHeaderBytes &&
      bytes[0] == _webpRiffR &&
      bytes[1] == _webpRiffI &&
      bytes[2] == _webpRiffF &&
      bytes[3] == _webpRiffF &&
      bytes[8] == _webpFormW &&
      bytes[9] == _webpFormE &&
      bytes[10] == _webpFormB &&
      bytes[11] == _webpFormP;
  if (isWebp) return '.webp';

  return '.img';
}

/// How many header bytes a size sniff may read: enough for any
/// JFIF header this cache writes (ours carry no EXIF thumbnails).
const _headerReadMax = _headerReadKibibytes * 1024;

/// The [_headerReadMax] window counted in kibibytes.
const _headerReadKibibytes = 128;

/// Pixel dimensions parsed straight from the container header: PNG's
/// IHDR word-pair, and JPEG's SOFn segment found by walking the marker
/// list (baseline and progressive). WebP and unknown containers return
/// null — the callers decode those unbounded rather than guess an
/// aspect ratio.
(int, int)? _sizeFromHeader(List<int> bytes) =>
    _pngSize(bytes) ?? _jpegSize(bytes);

/// Bytes a PNG's width and height live in: the signature and chunk
/// header take the first 16, then the two big-endian 32-bit words.
const _pngSizeHeaderBytes = 24;

/// Offsets of the IHDR width and height words.
const _pngWidthOffset = 16;
const _pngHeightOffset = 20;

/// Width/height from a PNG IHDR chunk: the signature, then the chunk
/// header (length 13, "IHDR") and two big-endian 32-bit words at 16..24.
/// Null when [bytes] is not a PNG or the chunk is malformed.
(int, int)? _pngSize(List<int> bytes) {
  if (bytes.length < _pngSizeHeaderBytes) return null;
  for (var i = 0; i < _pngSignature.length; i++) {
    if (bytes[i] != _pngSignature[i]) return null;
  }
  final width = _read32(bytes, _pngWidthOffset);
  final height = _read32(bytes, _pngHeightOffset);

  return (width > 0 && height > 0) ? (width, height) : null;
}

/// Marker codes as they read through [_read16], prefix included.
const _sofFirstMarker = 0xFFC0;
const _sofLastMarker = 0xFFCF;

/// SOFn codes that carry no dimensions: DHT, the reserved JPG
/// extension, and DAC.
const _dhtMarker = 0xFFC4;
const _jpgMarker = 0xFFC8;
const _dacMarker = 0xFFCC;

/// Standalone markers that carry no length word: SOI, EOI, and the
/// restart markers `FFD0`..`FFD7` picked out by the mask.
const _soiMarker = 0xFFD8;
const _eoiMarker = 0xFFD9;
const _restartMarkerMask = 0x00F8;
const _restartMarkerBase = 0xFFD0;

/// Bytes of a SOFn segment read below: marker, length, precision, then
/// the height and width words at [_sofHeightOffset] and [_sofWidthOffset].
const _sofSegmentBytes = 9;
const _sofHeightOffset = 5;
const _sofWidthOffset = 7;

/// Width/height from a JPEG SOFn segment, found by walking the marker
/// list (baseline and progressive). Null when [bytes] is not a JPEG or
/// carries no frame header.
(int, int)? _jpegSize(List<int> bytes) {
  if (bytes.length < _shortestJpegBytes ||
      bytes[0] != _jpegMarkerPrefix ||
      bytes[1] != _jpegStartOfImage) {
    return null;
  }
  var i = 2;
  while (i + _sofSegmentBytes <= bytes.length) {
    if (bytes[i] != _jpegMarkerPrefix) return null;
    final marker = _read16(bytes, i);
    // SOF0..SOF15 except DHT/C4, JPG/C8, DAC/CC carry dimensions.
    if (marker >= _sofFirstMarker &&
        marker <= _sofLastMarker &&
        marker != _dhtMarker &&
        marker != _jpgMarker &&
        marker != _dacMarker) {
      final height = _read16(bytes, i + _sofHeightOffset);
      final width = _read16(bytes, i + _sofWidthOffset);

      return (width > 0 && height > 0) ? (width, height) : null;
    }
    // APPn/COM and segment framing skip by declared length.
    if (marker == _soiMarker ||
        marker == _eoiMarker ||
        (marker & _restartMarkerMask) == _restartMarkerBase) {
      i += 2; // standalone markers carry no length
      continue;
    }
    i += 2 + _read16(bytes, i + 2);
  }

  return null;
}

/// Bit positions the bytes of a big-endian word are shifted to, counting
/// down from the most significant byte.
const _highByteShift = 24;
const _middleByteShift = 16;
const _lowByteShift = 8;

int _read16(List<int> bytes, int i) =>
    (bytes[i] << _lowByteShift) | bytes[i + 1];

int _read32(List<int> bytes, int i) =>
    (bytes[i] << _highByteShift) |
    (bytes[i + 1] << _middleByteShift) |
    (bytes[i + 2] << _lowByteShift) |
    bytes[i + 3];

/// Decodes image bytes exactly as served — no client-side crop and no
/// bar trimming. A cover that ships with its own black frame (square
/// art with a printed border) keeps it; tiles show YouTube's own square
/// art as-is rather than cropping it.
img.Image? _decode(List<int> bytes) {
  try {
    return img.decodeImage(Uint8List.fromList(bytes));
  } on Object catch (_) {
    return null;
  }
}

/// Alpha at or below this counts as nothing drawn — a logo's cut-out
/// background rather than a very faint part of the mark.
const _logoClearAlpha = 8;

/// Share of a logo's area that has to be clear for it to count as a
/// cut-out. Wordmarks on a transparent background measure 60-92 % clear;
/// one that ships on a solid panel measures none, and painting that over a
/// page hero would show its box instead of the artist.
const _logoClearShare = 0.1;

/// Margin kept around the trimmed wordmark, as a share of its height.
const _logoTrimMarginShare = 0.02;

/// Payloads smaller than this (64 KiB) are already small enough that
/// re-encoding cannot help; see [_compressBytes].
const _recompressMinBytes = _recompressMinKibibytes * 1024;

/// The [_recompressMinBytes] floor counted in kibibytes.
const _recompressMinKibibytes = 64;

/// JPEG quality the cache re-encodes at: high enough that a cover keeps
/// its detail, low enough to shrink a multi-MB original many times over.
const _recompressJpegQuality = 85;

/// Re-encodes an image payload as a JPEG at quality 85 on a worker
/// isolate, so the disk cache stores a compact copy instead of the
/// full-resolution original (which can be several MB). Returns the
/// original bytes unchanged when decoding fails or the payload is
/// already small enough that re-encoding would not help. Lossless
/// PNGs (transparency) are kept as-is.
Future<Uint8List> _compressBytes(Uint8List bytes) async {
  if (bytes.length < _recompressMinBytes) return bytes;
  // Only re-encode JPEGs; PNGs are already compressed and re-encoding
  // them to JPEG would cost quality for no benefit (and could break
  // callers that rely on lossless pixels).
  if (bytes.length < 2 ||
      bytes[0] != _jpegMarkerPrefix ||
      bytes[1] != _jpegStartOfImage) {
    return bytes;
  }
  try {
    return await Isolate.run<Uint8List>(() {
      final img.Image? decoded = img.decodeImage(bytes);
      if (decoded == null) return bytes;
      if (decoded.hasAlpha) return bytes;
      try {
        return Uint8List.fromList(
          img.encodeJpg(decoded, quality: _recompressJpegQuality),
        );
      } on Object catch (_) {
        return bytes;
      }
    });
  } on Object catch (_) {
    return bytes;
  }
}

/// Cover palette for tinted backdrops: average colors of a
/// 5x5 grid over the cover (row-major: TL→BR): 25 points, so the
/// wash can follow the whole artwork.
/// Null when the image is empty.
///
/// The sampling window is inset from the edges: border and vignette
/// pixels would otherwise dominate the outer rows and columns.
/// [coverBands] from compressed [bytes], for a worker isolate.
List<(int, int, int)>? _coverBandsFromBytes(Uint8List bytes) {
  final image = img.decodeImage(bytes);
  if (image == null) return null;

  return coverBands(image);
}

/// Decode [bytes] as an artist wordmark: empty unless it is a cut-out (a
/// logo with real transparency), otherwise a PNG trimmed to the mark with a
/// hair of margin — so the hero draws the letters rather than the padding
/// around them — together with how the mark is coloured, which the hero needs
/// to shade a monochrome one. Runs on a worker isolate.
List<Object?> _renderLogoPng(Uint8List bytes) {
  final image = img.decodeImage(bytes);
  if (image == null || !image.hasAlpha) return _noLogo;
  final width = image.width;
  final height = image.height;
  if (width <= 0 || height <= 0) return _noLogo;
  var clear = 0;
  var drawn = 0;
  var coloured = 0;
  var luma = 0.0;
  var left = width;
  var top = height;
  var right = -1;
  var bottom = -1;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final pixel = image.getPixel(x, y);
      if (pixel.a.toInt() <= _logoClearAlpha) {
        clear++;
        continue;
      }
      drawn++;
      final red = pixel.r.toInt();
      final green = pixel.g.toInt();
      final blue = pixel.b.toInt();
      final high = red > green
          ? (red > blue ? red : blue)
          : (green > blue ? green : blue);
      final low = red < green
          ? (red < blue ? red : blue)
          : (green < blue ? green : blue);
      if (high - low > _logoChromaSpread) coloured++;
      luma +=
          (_lumaRed * red + _lumaGreen * green + _lumaBlue * blue) /
          _channelMax;
      if (x < left) left = x;
      if (x > right) right = x;
      if (y < top) top = y;
      if (y > bottom) bottom = y;
    }
  }
  if (right < left || bottom < top || drawn == 0) return _noLogo;
  if (clear / (width * height) < _logoClearShare) return _noLogo;
  final markHeight = bottom - top + 1;
  final margin = (markHeight * _logoTrimMarginShare).round();
  final x0 = left - margin < 0 ? 0 : left - margin;
  final y0 = top - margin < 0 ? 0 : top - margin;
  final x1 = right + margin > width - 1 ? width - 1 : right + margin;
  final y1 = bottom + margin > height - 1 ? height - 1 : bottom + margin;
  try {
    final png = Uint8List.fromList(
      img.encodePng(
        img.copyCrop(
          image,
          x: x0,
          y: y0,
          width: x1 - x0 + 1,
          height: y1 - y0 + 1,
        ),
      ),
    );

    return [
      png,
      ((luma / drawn) * _logoLuminanceScale).round(),
      coloured / drawn < _logoMonochromeShare,
    ];
  } on Object catch (_) {
    return _noLogo;
  }
}

/// The reply for an image that is not a cut-out.
const _noLogo = <Object?>[];

/// Decode [bytes], shrink to [width] and PNG-encode, for a worker isolate.
Uint8List _renderBannerPng(Uint8List bytes, int width) {
  final image = img.decodeImage(bytes);
  if (image == null) return Uint8List(0);
  final sized = image.width > width
      ? img.copyResize(image, width: width)
      : image;
  try {
    return Uint8List.fromList(img.encodePng(sized));
  } on Object catch (_) {
    return Uint8List(0);
  }
}

/// Eighth of the sampling window trimmed off each edge before it is
/// averaged: border and vignette pixels would dominate the outer bands.
const _coverInsetDivisor = 8;

/// The cover's 5x5 grid of average colours, row-major from the top left,
/// as RGB triples. Null when the image has no pixels to sample.
List<(int, int, int)>? coverBands(img.Image src) {
  if (src.width <= 0 || src.height <= 0) return null;
  const size = 48;
  final thumb = img.copyResize(
    src,
    width: size,
    height: size,
    interpolation: img.Interpolation.average,
  );
  const inset = size ~/ _coverInsetDivisor;
  const grid = 5;
  const region = size - inset * 2;
  final out = <(int, int, int)>[];
  for (var bandY = 0; bandY < grid; bandY++) {
    final y0 = inset + (region * bandY) ~/ grid;
    final y1 = inset + (region * (bandY + 1)) ~/ grid;
    for (var bandX = 0; bandX < grid; bandX++) {
      final x0 = inset + (region * bandX) ~/ grid;
      final x1 = inset + (region * (bandX + 1)) ~/ grid;
      var red = 0;
      var green = 0;
      var blue = 0;
      var n = 0;
      for (var y = y0; y < y1; y++) {
        for (var x = x0; x < x1; x++) {
          final px = thumb.getPixel(x, y);
          red += px.r.toInt();
          green += px.g.toInt();
          blue += px.b.toInt();
          n++;
        }
      }
      if (n == 0) return null;
      out.add((red ~/ n, green ~/ n, blue ~/ n));
    }
  }

  return out;
}

/// Persistent worker main: one warm isolate per pool, listening for jobs
/// and replying on each job's own reply port. Spawned once and reused,
/// so artwork loads never pay an isolate spawn per decode.
void _workerMain(List<dynamic> args) {
  final SendPort announce = args[0] as SendPort;
  final jobs = ReceivePort();
  announce.send(jobs.sendPort);
  jobs.listen((dynamic message) {
    final job = message as List<dynamic>;
    final SendPort replyTo = job[0] as SendPort;
    final Uint8List bytes = job[1] as Uint8List;
    final extra = job.length > 2 ? job[2] : null;
    try {
      // Banner, logo and image jobs each decode their own payload once;
      // the covers stay whole, and only a wordmark is trimmed (to its own
      // mark, which is what a logo is). Tile renders no longer produce a
      // separate file: the UI decodes directly from the cached
      // (compressed) source bytes.
      final kind = extra is List && extra.isNotEmpty ? extra[0] : 'decode';
      replyTo.send(switch (kind) {
        'bands' => _coverBandsFromBytes(bytes),
        'banner' => _renderBannerPng(bytes, extra[1] as int),
        'logo' => _renderLogoPng(bytes),
        _ => _decode(bytes),
      });
    } on Object catch (_) {
      replyTo.send(null);
    }
    // This worker is free again: re-offer it so the pool can dispatch
    // the next queued job. Without this the pool only ever sees each
    // worker idle once and stalls after its first `_poolSize` jobs.
    announce.send(jobs.sendPort);
  });
}

/// Workers per pool. Two keep short decodes pipelined without paying the
/// per-job spawn cost.
const _poolSize = 2;

/// Lazily-spawned pool of persistent worker isolates for one job kind.
/// Jobs are dispatched FIFO to idle workers; each reply routes through its
/// own ReceivePort, so results can't be misattributed. No isolates exist
/// until the first job (tests that never decode pay no spawn cost).
class _ArtPool {
  _ArtPool();

  ReceivePort? _announce;
  final List<Future<Isolate>> _isolates = [];
  final List<SendPort> _idle = [];
  final List<(SendPort, Uint8List, List<dynamic>?)> _jobs = [];

  /// Runs [bytes] through the pool, resolving to its reply.
  ///
  /// [extra] names the job kind (`'decode'` when absent, `'bands'` or
  /// `'banner'`) and carries its arguments — the pool exists because a
  /// second isolate per job is the cost this avoids.
  Future<T?> run<T>(Uint8List bytes, {List<dynamic>? extra}) {
    _ensureStarted();
    final reply = ReceivePort();
    _jobs.add((reply.sendPort, bytes, extra));
    _drain();

    return reply.first
        .timeout(const Duration(seconds: 30))
        .then((dynamic v) => v as T?)
        .whenComplete(reply.close);
  }

  void dispose() {
    _announce?.close();
    for (final f in _isolates) {
      unawaited(f.then((iso) => iso.kill(priority: Isolate.immediate)));
    }
    _isolates.clear();
    _idle.clear();
    _jobs.clear();
  }

  void _ensureStarted() {
    if (_announce != null) return;
    final announce = ReceivePort()
      ..listen((dynamic p) {
        _idle.add(p as SendPort);
        _drain();
      });
    _announce = announce;
    for (var i = 0; i < _poolSize; i++) {
      _isolates.add(Isolate.spawn(_workerMain, [announce.sendPort]));
    }
  }

  void _drain() {
    while (_idle.isNotEmpty && _jobs.isNotEmpty) {
      final worker = _idle.removeLast();
      final job = _jobs.removeAt(0);
      worker.send([job.$1, job.$2, job.$3]);
    }
  }
}

/// Pure-Dart artwork pipeline: integrity-checked disk cache with
/// failure tracking. Decoded bitmaps are never retained in memory —
/// Flutter's image cache plus the on-disk renders are the caches, and all
/// decode work runs on worker isolates.
class ArtworkStore {
  /// Opens the store over `cacheDirPath` (the app's cache root by default).
  /// [maxAge] and [maxBytes] are the prune thresholds the sweep applies.
  ArtworkStore({
    Dio? dio,
    String? cacheDirPath,
    this.maxAge = artworkMaxAge,
    this.maxBytes = artworkMaxBytes,
  }) : _dio = dio ?? newResilientClient(),
       _dirPath = cacheDirPath ?? '${cacheDir().path}/art2',
       _imagePool = _ArtPool(),
       _bannerPool = _ArtPool(),
       _renderPool = _ArtPool() {
    // Ensure directory exists - use sync for constructor, but this is fine
    // as it only happens once during initialization
    Directory(_dirPath).createSync(recursive: true);
    // Startup prune is async and unawaited: an old file's deletion can
    // wait a frame, and construction must not block the first display.
    unawaited(prune());
  }

  /// cached artwork older than this is deleted by [prune].
  final Duration maxAge;

  /// Files beyond this total are evicted oldest-first by [prune].
  /// Defaults to [artworkMaxBytes]; tests pass a smaller value.
  final int maxBytes;

  final Dio _dio;
  final String _dirPath;
  final Map<String, int> _failures = {};
  final Map<String, int> _sourceFailures = {};
  final Map<String, Future<dynamic>> _inflight = {};

  /// Stems whose on-disk file has been located (and, after [_store],
  /// where it was written). Memoized so repeated checks (MPRIS polls
  /// its artwork path, the library re-renders) never stat the disk;
  /// [clearCache] drops the memo with the files it points at.
  final Map<String, String> _resolved = {};

  /// Stems whose header size has been read ([_headerReadMax] bytes),
  /// so a tile's bounded decode target is resolved from disk once.
  final Map<String, (int, int)> _sizes = {};

  final _ArtPool _imagePool;
  final _ArtPool _bannerPool;

  /// Bands and banner PNGs: jobs that come back as plain data, not pixels.
  final _ArtPool _renderPool;

  /// Suffixes a stored file may carry, tried in read order.
  static const _readExts = ['.jpg', '.png', '.webp', '.img'];

  /// New files since the last size/age pass; see [_store].
  int _storedSincePrune = 0;
  static const _pruneEvery = 64;

  /// Finished banner PNG bytes for `url` at display width, memoized:
  /// list tiles unmount on scroll and remount constantly, and without
  /// this every return trip re-decoded, re-encoded and re-decoded the
  /// banner (the visible second-long reload). FIFO-capped; banners are
  /// ~1MB each at display size.
  final Map<String, Future<Uint8List>> _bannerPng = {};
  static const _bannerPngCap = 8;

  /// Finished wordmark bytes for a logo URL, memoized: the artist page is
  /// remounted on every navigation back to it, and the cut-out costs a
  /// download, a decode and a PNG encode.
  final Map<String, Future<LogoCutout>> _logoPng = {};
  static const _logoPngCap = 32;

  /// Shuts down the HTTP client and the worker pools. In-flight jobs
  /// fail fast; call once at app/test teardown.
  void close() {
    _dio.close();
    _imagePool.dispose();
    _bannerPool.dispose();
    _renderPool.dispose();
  }

  /// Deletes every cached artwork file (raw bytes and tile renders) so
  /// the next display re-downloads and re-renders from scratch. Also
  /// resets the failure skip-lists, the path memo and the banner memo:
  /// without this, previously-failed URLs would stay skipped, paths
  /// would point at deleted files, and banners would keep serving stale
  /// bytes, so the clear would only partly take. Used by the Settings
  /// "Clear artwork cache" debug action (which additionally evicts
  /// Flutter's in-memory image cache — same-path re-renders would
  /// otherwise decode from memory and look unchanged).
  void clearCache() {
    _failures.clear();
    _sourceFailures.clear();
    _resolved.clear();
    _sizes.clear();
    _bannerPng.clear();
    _logoPng.clear();
    try {
      final dir = Directory(_dirPath);
      if (dir.existsSync()) {
        for (final entry in dir.listSync()) {
          try {
            entry.deleteSync(recursive: true);
          } on Object catch (_) {}
        }
      }
    } on Object catch (_) {}
  }

  /// On-disk path of the cached (compressed) source bytes for [url].
  /// Tiles and the UI decode directly from this file, so there is no
  /// separate rendered copy on disk. Format-suffix resolved via the
  /// memo (or a bounded sync probe); the legacy name is the fallback
  /// while a download is still in flight.
  String tileFilePath(String url) {
    final stem = _stem(url);
    final hit = _resolved[stem];
    if (hit != null && hit.isNotEmpty) return hit;
    for (final path in _variants(stem, '$stem$_legacyImg4')) {
      try {
        if (File(path).existsSync()) {
          _resolved[stem] = path;
          _capResolved();

          return path;
        }
      } on Object catch (_) {}
    }

    return '$stem$_legacyImg4';
  }

  /// Deletes cached artwork older than [maxAge], then trims the
  /// contents back under [maxBytes] by deleting the oldest files
  /// first. Runs unawaited at startup; safe to call again, and a file
  /// that vanishes under the pass (a `.tmp` rename or a clear) is
  /// skipped, not reported.
  Future<void> prune() async {
    try {
      final dir = Directory(_dirPath);
      if (!dir.existsSync()) return;
      final keep = await _deleteOlderThan(dir, DateTime.now().subtract(maxAge));
      await _evictToCap(keep);
    } on Object catch (_) {}
  }

  /// Decoded cover for [url] (whole frame, uncropped), downloading and
  /// caching on miss. Decode runs on a worker isolate; nothing decoded
  /// is retained. Uses async file operations to prevent UI thread
  /// blocking.
  Future<img.Image?> image(String url) async {
    final bytes = await coverBytes(url);
    if (bytes == null) return null;
    try {
      return await _imagePool.run<img.Image>(bytes);
    } on Object catch (_) {
      return null;
    }
  }

  /// The stored, compressed bytes of [url]'s cover, downloading on miss.
  ///
  /// Nothing is decoded here: callers that only need pixels off the UI
  /// isolate (the palette bands) take the bytes and decode in a worker,
  /// instead of materialising a multi-megabyte [img.Image] on the frame.
  Future<Uint8List?> coverBytes(String url) {
    if (url.trim().isEmpty) return Future.value();
    if ((_failures[url] ?? 0) >= maxFailures) return Future.value();

    return _keyed('img:$url', () async {
      final stem = _stem(url);
      final legacy = '$stem$_legacyImg4';
      var bytes = await _readCached(stem, legacy);
      if (bytes == null) {
        bytes = await _download(url);
        if (bytes == null) {
          _noteFailure(_failures, url);

          return null;
        }
        final compressed = await _compressBytes(Uint8List.fromList(bytes));
        await _store(stem, legacy, compressed);
        bytes = compressed;
      }

      // Hand back the bytes as they are: the cached read, the download and
      // the compressor all already produce a `Uint8List`, so the copy only
      // ever duplicated a few hundred KB per palette computation.
      return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    });
  }

  /// The cover's palette bands, computed on a worker isolate.
  ///
  /// The decode and the 48x48 box filter used to run on the caller, with
  /// the whole decoded frame (4.6 MB for a 1080px cover) crossing back from
  /// the decode pool: one dropped frame per new cover, exactly when the
  /// artwork animates in.
  Future<List<(int, int, int)>?> coverBandsOf(String url) async {
    final bytes = await coverBytes(url);
    if (bytes == null) return null;
    try {
      return await _renderPool.run<List<(int, int, int)>>(
        bytes,
        extra: const ['bands'],
      );
    } on Object catch (_) {
      return null;
    }
  }

  /// The banner's palette bands, computed on a worker isolate.
  ///
  /// Same 5x5 grid as [coverBandsOf], but sampled from the full-size bytes
  /// a page hero renders from ([sourceBytes]) instead of the square cover
  /// crop: the artist page's accent then costs no second download of the
  /// same artwork.
  Future<List<(int, int, int)>?> sourceBandsOf(String url) async {
    final bytes = await sourceBytes(url);
    if (bytes == null) return null;
    try {
      return await _renderPool.run<List<(int, int, int)>>(
        bytes,
        extra: const ['bands'],
      );
    } on Object catch (_) {
      return null;
    }
  }

  /// A banner-shaped PNG of [url] rendered at [width], memoized because
  /// tiles remount on every scroll back.
  Future<Uint8List> bannerPng(String url, {int width = 1280}) {
    final key = '$width|$url';
    final hit = _bannerPng[key];
    if (hit != null) return hit;
    if (_bannerPng.length >= _bannerPngCap) {
      unawaited(_bannerPng.remove(_bannerPng.keys.first));
    }
    Future<Uint8List> build() async {
      final bytes = await sourceBytes(url);
      if (bytes == null) return Uint8List(0);
      // The resize and the PNG encode are the expensive half (a 1280px
      // banner is millions of pixels through a Dart filter plus deflate),
      // and they used to run on the isolate that draws the frame, inside
      // the artist page's first build.
      try {
        final png = await _renderPool.run<Uint8List>(
          bytes,
          extra: ['banner', width],
        );

        return png ?? Uint8List(0);
      } on Object catch (_) {
        return Uint8List(0);
      }
    }

    final future = build();
    _bannerPng[key] = future;

    return future;
  }

  /// The artist's wordmark for the logo at [url]: a PNG trimmed to the mark
  /// with how it is coloured, or [LogoCutout.none] when the image is not a
  /// cut-out — a logo on a solid panel would paint its box over the hero, so
  /// the name text stays.
  Future<LogoCutout> logoPng(String url) {
    if (url.trim().isEmpty) return Future.value(LogoCutout.none);
    final hit = _logoPng[url];
    if (hit != null) return hit;
    if (_logoPng.length >= _logoPngCap) {
      unawaited(_logoPng.remove(_logoPng.keys.first));
    }
    Future<LogoCutout> build() async {
      final bytes = await coverBytes(url);
      if (bytes == null) return LogoCutout.none;
      try {
        final reply = await _renderPool.run<List<Object?>>(
          bytes,
          extra: const ['logo'],
        );
        if (reply == null || reply.length < _logoReplyLength) {
          return LogoCutout.none;
        }
        final png = reply.first;
        if (png is! Uint8List || png.isEmpty) return LogoCutout.none;
        final luminance = reply[1];
        final monochrome = reply[2];

        return LogoCutout(
          png: png,
          luminance: luminance is int ? luminance / _logoLuminanceScale : 0,
          monochrome: monochrome == true,
        );
      } on Object catch (_) {
        return LogoCutout.none;
      }
    }

    final future = build();
    _logoPng[url] = future;

    return future;
  }

  /// Original, uncropped banner image at served aspect ratio.
  /// Uses async file operations to prevent UI thread blocking.
  Future<img.Image?> source(String url) async {
    final bytes = await sourceBytes(url);
    if (bytes == null) return null;
    try {
      return await _bannerPool.run<img.Image>(bytes);
    } on Object catch (_) {
      return null;
    }
  }

  /// The stored, compressed bytes of [url]'s full-size banner.
  Future<Uint8List?> sourceBytes(String url) {
    if (url.trim().isEmpty) return Future.value();
    if ((_sourceFailures[url] ?? 0) >= maxFailures) return Future.value();

    return _keyed('src:$url', () async {
      final stem = '${_stem(url)}.source';
      final legacy = '${stem}4.img'; // legacy: `{sha}.source4.img`
      var bytes = await _readCached(stem, legacy);
      if (bytes == null) {
        bytes = await _downloadSource(url);
        if (bytes == null) {
          _noteFailure(_sourceFailures, url);

          return null;
        }
        final compressed = await _compressBytes(Uint8List.fromList(bytes));
        await _store(stem, legacy, compressed);
        bytes = compressed;
      }

      // Hand back the bytes as they are: the cached read, the download and
      // the compressor all already produce a `Uint8List`, so the copy only
      // ever duplicated a few hundred KB per palette computation.
      return bytes is Uint8List ? bytes : Uint8List.fromList(bytes);
    });
  }

  /// Whole-frame render for [url] (the single stored file), downloading
  /// on miss. Uses async file operations to prevent UI thread blocking.
  Future<File?> file(String url) {
    if (url.trim().isEmpty) return Future.value();

    return _keyed('file:$url', () async {
      final stem = _stem(url);
      final legacy = '$stem$_legacyImg4';
      final cachedPath = await _cachedPath(stem, legacy);
      if (cachedPath != null) {
        final target = File(cachedPath);
        try {
          if (await target.length() > 0) return target;
        } on Object catch (_) {}
        // The memoized path vanished (pruned or cleared under us).
        if (_resolved[stem] == cachedPath) _resolved.remove(stem);
      }
      var bytes = await _readCached(stem, legacy);
      if (bytes == null) {
        bytes = await _download(url);
        if (bytes == null) {
          _noteFailure(_failures, url);

          return null;
        }
        final compressed = await _compressBytes(Uint8List.fromList(bytes));
        final path = await _store(stem, legacy, compressed);

        return File(path);
      }
      // Reads only happen when the file existed; the probe memoized
      // its path.
      final memo = _resolved[stem];

      return memo == null ? null : File(memo);
    });
  }

  /// The stored file only if it is already on disk.
  /// Uses async file check to prevent UI thread blocking.
  Future<File?> cachedFile(String url) async {
    if (url.trim().isEmpty) return null;
    final stem = _stem(url);
    final path = await _cachedPath(stem, '$stem$_legacyImg4');
    if (path == null) return null;

    return File(path);
  }

  /// Pixel size of the stored file for [url], read from the container
  /// header alone (no full decode, no isolate), memoized per URL.
  /// Null when the format's header is not understood or carries no
  /// dimensions.
  ///
  /// Tiles bound their decodes to the box they actually show, which
  /// needs the source's aspect ratio: a 16:9 still must decode its
  /// WIDTH so its height still reaches the box short side, a portrait
  /// frame the other way round a square cover straight. Guessing costs
  /// either crispness (too small on the short side) or memory (a
  /// 1080px bitmap for a 200px tile).
  Future<(int, int)?> tileSize(String url) async {
    if (url.trim().isEmpty) return null;
    final stem = _stem(url);
    final hit = _sizes[stem];
    if (hit != null) return hit;
    final path = await _cachedPath(stem, '$stem$_legacyImg4');
    if (path == null) return null;
    try {
      final raf = await File(path).open();
      try {
        final length = await raf.length();
        if (length == 0) return null;
        final bytes = await raf.read(
          length > _headerReadMax ? _headerReadMax : length,
        );
        final dims = _sizeFromHeader(bytes);
        if (dims != null) {
          _sizes[stem] = dims;
          while (_sizes.length > maxMemoKeys) {
            _sizes.remove(_sizes.keys.first);
          }
        }

        return dims;
      } finally {
        await raf.close();
      }
    } on Object catch (_) {
      return null;
    }
  }

  // Naming: `{sha}<ext>` (and `{sha}.source<ext>` for banner sources),
  // where <ext> reports the stored format (jpg/png/webp, .img when
  // nothing matched). The legacy `{sha}.img4` and `{sha}.source4.img`
  // names are still read, so files written by earlier releases keep
  // serving until [prune] ages them out.
  String _stem(String url) => '$_dirPath/${_sha1Hex(url)}';

  /// Every name the stem's payload could live under right now: the
  /// current format suffixes plus the generation's legacy name.
  List<String> _variants(String stem, String legacy) => [
    for (final ext in _readExts) '$stem$ext',
    legacy,
  ];

  void _capResolved() {
    while (_resolved.length > maxMemoKeys) {
      _resolved.remove(_resolved.keys.first);
    }
  }

  /// Path of the stored file for [stem], found from the memo or by
  /// probing the current and legacy names once. Null when nothing is
  /// stored (the negative result is not memoized: the file can appear
  /// the moment a download finishes).
  Future<String?> _cachedPath(String stem, String legacy) async {
    final hit = _resolved[stem];
    if (hit != null) {
      unawaited(_touch(hit));

      return hit;
    }
    for (final path in _variants(stem, legacy)) {
      try {
        if (await File(path).exists()) {
          _resolved[stem] = path;
          _capResolved();
          unawaited(_touch(path));

          return path;
        }
      } on Object catch (_) {}
    }

    return null;
  }

  /// Marks a cover as just used, so the age-based [prune] keeps one that is
  /// on screen: otherwise a file whose album has not been opened in a month
  /// is deleted while its tile is visible and re-downloaded straight after.
  ///
  /// Only a file already halfway to [maxAge] is refreshed: this runs on
  /// every cache hit, and rewriting the timestamp of every tile on every
  /// paint costs a syscall and a disk write for nothing.
  Future<void> _touch(String path) async {
    try {
      final file = File(path);
      final age = DateTime.now().difference(await file.lastModified());
      if (age < maxAge ~/ 2) return;
      await file.setLastModified(DateTime.now());
    } on Object catch (_) {}
  }

  /// Reads the stored bytes for [stem] through the memoized probe.
  /// Null when nothing is stored, or the memoized file vanished (it is
  /// forgotten there so a re-probe can find a re-rendered copy).
  Future<List<int>?> _readCached(String stem, String legacy) async {
    final path = await _cachedPath(stem, legacy);
    if (path == null) return null;
    final bytes = await _readCachedBytesAsync(path);
    if (bytes == null && _resolved[stem] == path) {
      // The memoized path is unreadable; the integrity check already
      // deleted the incomplete file. Forget it.
      _resolved.remove(stem);
    }

    return bytes;
  }

  /// Stores [bytes] for [stem], naming the file for the format the
  /// bytes actually carry, and removes every other name (legacy ones
  /// included) so one URL maps to exactly one file. Returns the path.
  Future<String> _store(String stem, String legacy, List<int> bytes) async {
    final path = '$stem${_extensionFor(bytes)}';
    if (!await _writeAtomicallyAsync(path, bytes)) {
      // Keep the old file and its memo: pointing the store at a path that
      // was never written re-downloads the cover on every render.
      return _resolved[stem] ?? path;
    }
    for (final variant in _variants(stem, legacy)) {
      if (variant == path) continue;
      try {
        final f = File(variant);
        if (f.existsSync()) f.deleteSync();
      } on Object catch (_) {}
    }
    _resolved[stem] = path;
    _capResolved();
    // The cap is a promise the settings screen makes; pruning only at
    // startup let a long session grow past it until the next launch.
    _storedSincePrune++;
    if (_storedSincePrune >= _pruneEvery) {
      _storedSincePrune = 0;
      unawaited(prune());
    }

    return path;
  }

  /// Deletes the files in [dir] older than [cutoff], returning the
  /// survivors as `(file, modified, size)`. A file that vanishes under
  /// the pass is skipped, not reported.
  Future<List<(File, DateTime, int)>> _deleteOlderThan(
    Directory dir,
    DateTime cutoff,
  ) async {
    final keep = <(File, DateTime, int)>[];
    await for (final entry in dir.list()) {
      if (entry is! File) continue;
      try {
        final modified = entry.lastModifiedSync();
        if (modified.isBefore(cutoff)) {
          try {
            await entry.delete();
          } on Object catch (_) {}
          continue;
        }
        keep.add((entry, modified, await entry.length()));
      } on Object catch (_) {}
    }

    return keep;
  }

  /// Deletes the oldest of [entries] until their total size is back
  /// under [maxBytes].
  Future<void> _evictToCap(List<(File, DateTime, int)> entries) async {
    var total = 0;
    for (final (_, _, size) in entries) {
      total += size;
    }
    if (total <= maxBytes) return;
    entries.sort((a, b) => a.$2.compareTo(b.$2));
    for (final (file, _, size) in entries) {
      if (total <= maxBytes) break;
      try {
        await file.delete();
        total -= size;
      } on Object catch (_) {
        // Deleted by a concurrent clear or prune pass under us: treat a
        // vanished file as removed, or its phantom bytes would keep
        // evicting newer files than needed.
        try {
          if (!file.existsSync()) total -= size;
        } on Object catch (_) {}
      }
    }
  }

  void _noteFailure(Map<String, int> failures, String url) {
    failures[url] = (failures[url] ?? 0) + 1;
    while (failures.length > maxMemoKeys) {
      failures.remove(failures.keys.first);
    }
  }

  /// Runs [block] coalesced per URL so concurrent requests for one URL
  /// share a single download/decode.
  Future<T> _keyed<T>(String url, Future<T> Function() block) {
    final existing = _inflight[url];
    if (existing != null) return existing as Future<T>;
    final future = block();
    _inflight[url] = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_inflight[url], future)) unawaited(_inflight.remove(url));
      }),
    );

    return future;
  }

  /// Asynchronously reads cached bytes from file with integrity check.
  /// Returns null if file doesn't exist, is incomplete, or can't be read.
  Future<List<int>?> _readCachedBytesAsync(String path) async {
    try {
      final raw = await File(path).readAsBytes();
      if (!looksComplete(raw)) {
        try {
          await File(path).delete();
        } on Object catch (_) {}

        return null;
      }

      return raw;
    } on Object catch (_) {
      return null;
    }
  }

  /// Asynchronously writes bytes to file atomically using temp file + rename.
  /// This prevents corruption if the write is interrupted.
  Future<bool> _writeAtomicallyAsync(String path, List<int> bytes) async {
    final tmp =
        '$path.tmp.${DateTime.now().microsecondsSinceEpoch}.${_tmpNonce()}';
    try {
      final file = File(tmp);
      await file.writeAsBytes(bytes, flush: true);
      await file.rename(path);

      return true;
    } on Object catch (_) {
      // A half-written temp on a full disk is what keeps it full, and
      // nothing else ever deletes a fresh one.
      try {
        final file = File(tmp);
        if (file.existsSync()) file.deleteSync();
      } on Object catch (_) {}

      return false;
    }
  }

  Future<List<int>?> _tryDownload(String url) =>
      _keyed('net:$url', () => _fetchBytes(url));

  Future<List<int>?> _fetchBytes(String url) async {
    try {
      final effectiveUrl = url.startsWith('//') ? 'https:$url' : url;
      // Bounded like every other request: a stalled GET must fail
      // (placeholder + one retry) instead of shimmering forever.
      final res = await _dio
          .getUri<List<int>>(
            Uri.parse(effectiveUrl),
            options: Options(responseType: ResponseType.bytes),
          )
          .timeout(const Duration(seconds: 30));
      // Error pages (404 HTML and friends) must not pass as art: the
      // download chain falls through to the next candidate instead.
      final contentType = res.headers.value('content-type') ?? '';
      if (contentType.startsWith('text/')) return null;
      final bytes = res.data;
      if (bytes != null && bytes.length > 100 && looksComplete(bytes)) {
        return bytes;
      }

      return null;
    } on Object catch (_) {
      return null;
    }
  }

  Future<List<int>?> _download(String url) async {
    final guess = maxResGuess(url);
    if (guess != null) {
      final bytes = await _tryDownload(guess);
      if (bytes != null) return bytes;
    }
    final upgraded = upgradeArt(url);
    if (upgraded != url) {
      final bytes = await _tryDownload(upgraded);
      if (bytes != null) return bytes;
    }

    return _tryDownload(url);
  }

  Future<List<int>?> _downloadSource(String url) async {
    final candidates = <String>[
      upscaleArtworkUrl(url, _sourceArtRequestPx),
      url,
      _originalArt(url),
    ];
    final guess = maxResGuess(url);
    if (guess != null) candidates.insert(0, guess);
    // Deduplicate while preserving order (upgrades can no-op).
    final seen = <String>{};
    for (final candidate in candidates) {
      if (!seen.add(candidate)) continue;
      final bytes = await _tryDownload(candidate);
      if (bytes != null) return bytes;
    }

    return null;
  }
}

/// Width the store asks the image service for when it wants the largest
/// original a thumbnail URL can be rewritten to.
const _sourceArtRequestPx = 1920;

int _tmpNonceSuffix = 0;

/// Mask that wraps the temp-file counter at 16 bits.
const _tmpNonceMask = 0xFFFF;

/// Process-unique temp-file suffix.
int _tmpNonce() => _tmpNonceSuffix = (_tmpNonceSuffix + 1) & _tmpNonceMask;
