import 'dart:math' as math;

/// 两步路原生接口返回的轨迹 / 线路补充数据：难度、统计、互动与简介。
class NativeTrackMeta {
  const NativeTrackMeta({
    this.difficultyName,
    this.difficulty,
    this.durationName,
    this.durationSeconds,
    this.distanceMeters,
    this.climbMeters,
    this.descentMeters,
    this.minEle,
    this.maxEle,
    this.avgSpeedKmh,
    this.pointCount,
    this.markPointCount,
    this.downloads,
    this.likes,
    this.comments,
    this.collects,
    this.completedCount,
    this.author,
    this.publishDate,
    this.recordDate,
    this.startPoint,
    this.endPoint,
    this.tags = const [],
    this.description,
    this.roadTypeName,
    this.viewTypeName,
    this.riskName,
    this.suitableMonth,
  });

  final String? difficultyName;
  final int? difficulty;
  final String? durationName;
  final int? durationSeconds;
  final double? distanceMeters;
  final double? climbMeters;
  final double? descentMeters;
  final double? minEle;
  final double? maxEle;
  final double? avgSpeedKmh;
  final int? pointCount;
  final int? markPointCount;
  final int? downloads;
  final int? likes;
  final int? comments;
  final int? collects;
  final int? completedCount;
  final String? author;
  final String? publishDate;

  /// 实际记录日期（yyyy-MM-dd）：优先 beginTime，回退 recordTime / 创建时间。
  final String? recordDate;
  final String? startPoint;
  final String? endPoint;
  final List<String> tags;
  final String? description;
  final String? roadTypeName;
  final String? viewTypeName;
  final String? riskName;
  final String? suitableMonth;

  Map<String, dynamic> toJson() => {
    if (difficultyName != null) 'difficultyName': difficultyName,
    if (difficulty != null) 'difficulty': difficulty,
    if (durationName != null) 'durationName': durationName,
    if (durationSeconds != null) 'durationSeconds': durationSeconds,
    if (distanceMeters != null) 'distanceMeters': distanceMeters,
    if (climbMeters != null) 'climbMeters': climbMeters,
    if (descentMeters != null) 'descentMeters': descentMeters,
    if (minEle != null) 'minEle': minEle,
    if (maxEle != null) 'maxEle': maxEle,
    if (avgSpeedKmh != null) 'avgSpeedKmh': avgSpeedKmh,
    if (pointCount != null) 'pointCount': pointCount,
    if (markPointCount != null) 'markPointCount': markPointCount,
    if (downloads != null) 'downloads': downloads,
    if (likes != null) 'likes': likes,
    if (comments != null) 'comments': comments,
    if (collects != null) 'collects': collects,
    if (completedCount != null) 'completedCount': completedCount,
    if (author != null) 'author': author,
    if (publishDate != null) 'publishDate': publishDate,
    if (recordDate != null) 'recordDate': recordDate,
    if (startPoint != null) 'startPoint': startPoint,
    if (endPoint != null) 'endPoint': endPoint,
    if (tags.isNotEmpty) 'tags': tags,
    if (description != null) 'description': description,
    if (roadTypeName != null) 'roadTypeName': roadTypeName,
    if (viewTypeName != null) 'viewTypeName': viewTypeName,
    if (riskName != null) 'riskName': riskName,
    if (suitableMonth != null) 'suitableMonth': suitableMonth,
  };

  factory NativeTrackMeta.fromJson(Map<String, dynamic> m) => NativeTrackMeta(
    difficultyName: m['difficultyName']?.toString(),
    difficulty: (m['difficulty'] as num?)?.toInt(),
    durationName: m['durationName']?.toString(),
    durationSeconds: (m['durationSeconds'] as num?)?.toInt(),
    distanceMeters: (m['distanceMeters'] as num?)?.toDouble(),
    climbMeters: (m['climbMeters'] as num?)?.toDouble(),
    descentMeters: (m['descentMeters'] as num?)?.toDouble(),
    minEle: (m['minEle'] as num?)?.toDouble(),
    maxEle: (m['maxEle'] as num?)?.toDouble(),
    avgSpeedKmh: (m['avgSpeedKmh'] as num?)?.toDouble(),
    pointCount: (m['pointCount'] as num?)?.toInt(),
    markPointCount: (m['markPointCount'] as num?)?.toInt(),
    downloads: (m['downloads'] as num?)?.toInt(),
    likes: (m['likes'] as num?)?.toInt(),
    comments: (m['comments'] as num?)?.toInt(),
    collects: (m['collects'] as num?)?.toInt(),
    completedCount: (m['completedCount'] as num?)?.toInt(),
    author: m['author']?.toString(),
    publishDate: m['publishDate']?.toString(),
    recordDate: m['recordDate']?.toString(),
    startPoint: m['startPoint']?.toString(),
    endPoint: m['endPoint']?.toString(),
    tags: [
      for (final v in (m['tags'] as List?) ?? const [])
        if (v.toString().trim().isNotEmpty) v.toString(),
    ],
    description: m['description']?.toString(),
    roadTypeName: m['roadTypeName']?.toString(),
    viewTypeName: m['viewTypeName']?.toString(),
    riskName: m['riskName']?.toString(),
    suitableMonth: m['suitableMonth']?.toString(),
  );

  /// 依次合并多份补充数据：后面的非空字段覆盖前面的同名字段。
  static NativeTrackMeta merge(Iterable<NativeTrackMeta?> parts) {
    String? difficultyName;
    int? difficulty;
    String? durationName;
    int? durationSeconds;
    double? distanceMeters;
    double? climbMeters;
    double? descentMeters;
    double? minEle;
    double? maxEle;
    double? avgSpeedKmh;
    int? pointCount;
    int? markPointCount;
    int? downloads;
    int? likes;
    int? comments;
    int? collects;
    int? completedCount;
    String? author;
    String? publishDate;
    String? recordDate;
    String? startPoint;
    String? endPoint;
    List<String> tags = const [];
    String? description;
    String? roadTypeName;
    String? viewTypeName;
    String? riskName;
    String? suitableMonth;
    for (final p in parts) {
      if (p == null) continue;
      difficultyName = p.difficultyName ?? difficultyName;
      difficulty = p.difficulty ?? difficulty;
      durationName = p.durationName ?? durationName;
      durationSeconds = p.durationSeconds ?? durationSeconds;
      distanceMeters = p.distanceMeters ?? distanceMeters;
      climbMeters = p.climbMeters ?? climbMeters;
      descentMeters = p.descentMeters ?? descentMeters;
      minEle = p.minEle ?? minEle;
      maxEle = p.maxEle ?? maxEle;
      avgSpeedKmh = p.avgSpeedKmh ?? avgSpeedKmh;
      pointCount = p.pointCount ?? pointCount;
      markPointCount = p.markPointCount ?? markPointCount;
      downloads = p.downloads ?? downloads;
      likes = p.likes ?? likes;
      comments = p.comments ?? comments;
      collects = p.collects ?? collects;
      completedCount = p.completedCount ?? completedCount;
      author = p.author ?? author;
      publishDate = p.publishDate ?? publishDate;
      recordDate = p.recordDate ?? recordDate;
      startPoint = p.startPoint ?? startPoint;
      endPoint = p.endPoint ?? endPoint;
      if (p.tags.isNotEmpty) tags = p.tags;
      description = p.description ?? description;
      roadTypeName = p.roadTypeName ?? roadTypeName;
      viewTypeName = p.viewTypeName ?? viewTypeName;
      riskName = p.riskName ?? riskName;
      suitableMonth = p.suitableMonth ?? suitableMonth;
    }
    return NativeTrackMeta(
      difficultyName: difficultyName,
      difficulty: difficulty,
      durationName: durationName,
      durationSeconds: durationSeconds,
      distanceMeters: distanceMeters,
      climbMeters: climbMeters,
      descentMeters: descentMeters,
      minEle: minEle,
      maxEle: maxEle,
      avgSpeedKmh: avgSpeedKmh,
      pointCount: pointCount,
      markPointCount: markPointCount,
      downloads: downloads,
      likes: likes,
      comments: comments,
      collects: collects,
      completedCount: completedCount,
      author: author,
      publishDate: publishDate,
      recordDate: recordDate,
      startPoint: startPoint,
      endPoint: endPoint,
      tags: tags,
      description: description,
      roadTypeName: roadTypeName,
      viewTypeName: viewTypeName,
      riskName: riskName,
      suitableMonth: suitableMonth,
    );
  }
}

/// 没有官方难度评级时，按距离和累计爬升推导的强度参考。
String? intensityLabelOf({double? distanceKm, double? ascentMeters}) {
  if (distanceKm == null && ascentMeters == null) return null;
  final km = distanceKm ?? 0;
  final climb = ascentMeters ?? 0;
  if (km >= 25 || climb >= 1500) return '挑战';
  if (km >= 15 || climb >= 800) return '进阶';
  if (km >= 8 || climb >= 300) return '适中';
  return '入门';
}

/// 搜索结果里的一条轨迹（来自两步路搜索页 DOM 的启发式解析）。
class TrackSummary {
  const TrackSummary({
    required this.href,
    required this.title,
    required this.typeLabel,
    required this.cleanTitle,
    this.official = false,
    this.author,
    this.region,
    this.thumb,
    this.distanceKm,
    this.ascentMeters,
    this.maxEle,
    this.likes,
    this.downloads,
    this.collects,
    this.publishDate,
    this.routeId,
    this.meta,
  });

  /// 两步路站内相对路径，例如 /track/t-xxxx.htm
  final String href;

  /// 原始标题，例如“【步行】 官方 鲲鹏径（第十段）-深圳远足径专区发布…”
  final String title;

  /// 轨迹类型：步行 / 驾车 / 骑行 / 水上 / 飞行 / 其他
  final String typeLabel;

  /// 去掉类型前缀与“官方”字样的展示标题
  final String cleanTitle;

  final bool official;
  final String? author;
  final String? region;
  final String? thumb;
  final double? distanceKm;
  final double? ascentMeters;
  final double? maxEle;
  final int? likes;
  final int? downloads;
  final int? collects;

  /// 轨迹发布日期（yyyy-MM-dd），从列表标题里的日期提取。
  final String? publishDate;

  /// 两步路线路编号（仅线路详情/附近线路带），用于拉取线路路评。
  final String? routeId;

  /// 线路编号：优先显式字段，其次从 `/route/detail?id=` 链接解析。
  String? get resolvedRouteId {
    final id = (routeId ?? '').trim();
    if (id.isNotEmpty) return id;
    final url = href.startsWith('http') ? href : 'https://www.2bulu.com$href';
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    if (!RegExp(
      r'^/(?:mc/)?route/detail/?$',
      caseSensitive: false,
    ).hasMatch(uri.path)) {
      return null;
    }
    final rid =
        (uri.queryParameters['id'] ?? uri.queryParameters['routeId'] ?? '')
            .trim();
    return rid.isEmpty ? null : rid;
  }

  /// 两步路原生接口的补充数据（难度、下降、点数、互动、简介等）。
  final NativeTrackMeta? meta;

  /// 本地缓存用的序列化（弱网下首页秒开）。
  Map<String, dynamic> toJson() => {
    'href': href,
    'title': title,
    'typeLabel': typeLabel,
    'cleanTitle': cleanTitle,
    'official': official,
    'author': author,
    'region': region,
    'thumb': thumb,
    'distanceKm': distanceKm,
    'ascentMeters': ascentMeters,
    'maxEle': maxEle,
    'likes': likes,
    'downloads': downloads,
    'collects': collects,
    'publishDate': publishDate,
    if (routeId != null) 'routeId': routeId,
    if (meta != null) 'meta': meta!.toJson(),
  };

  factory TrackSummary.fromJson(Map<String, dynamic> m) => TrackSummary(
    href: (m['href'] ?? '').toString(),
    title: (m['title'] ?? '').toString(),
    typeLabel: (m['typeLabel'] ?? '轨迹').toString(),
    cleanTitle: (m['cleanTitle'] ?? m['title'] ?? '').toString(),
    official: m['official'] == true,
    author: cleanAuthor(m['author']?.toString()),
    region: m['region']?.toString(),
    thumb: m['thumb']?.toString(),
    distanceKm: (m['distanceKm'] as num?)?.toDouble(),
    ascentMeters: (m['ascentMeters'] as num?)?.toDouble(),
    maxEle: (m['maxEle'] as num?)?.toDouble(),
    likes: (m['likes'] as num?)?.toInt(),
    downloads: (m['downloads'] as num?)?.toInt(),
    collects: (m['collects'] as num?)?.toInt(),
    publishDate: m['publishDate']?.toString(),
    routeId: m['routeId']?.toString(),
    meta: m['meta'] is Map
        ? NativeTrackMeta.fromJson(Map<String, dynamic>.from(m['meta'] as Map))
        : null,
  );

  // 解析列表卡片文案用的正则：预编译复用，避免每条结果重复构造
  static final RegExp _reType = RegExp(r'^【(.+?)】');
  static final RegExp _reKm = RegExp(r'([\d.]+)\s*km', caseSensitive: false);
  static final RegExp _reAuthor = RegExp(r'by\s+(.+)');
  static final RegExp _reAuthorTail = RegExp(
    r'\s*20\d{2}[-/.年]\d{1,2}[-/.月]\d{1,2}.*$',
  );

  // 站点标题常把时间和名称粘在一起：“2025-11-09 10:46武汉之巅徒步”“2019-09-06 15:19:50Palo Alto到Los Altos”
  static final RegExp _reTitleDateTime = RegExp(
    r'^(\d{4}[-/.]\d{1,2}[-/.]\d{1,2})\s+(\d{1,2}:\d{2}(?::\d{2})?)\s*(.*)$',
  );
  static final RegExp _reTitleSep = RegExp(r'^[·\-—\s]+');

  /// 规范化标题：时间与名称之间补分隔符，压缩多余空格。
  static String formatTitle(String raw) {
    final t = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    final m = _reTitleDateTime.firstMatch(t);
    if (m == null) return t;
    final rest = (m.group(3) ?? '').trim();
    if (rest.isEmpty || rest.startsWith('·')) return t;
    return '${m.group(1)} ${m.group(2)} · $rest';
  }

  /// 展示标题：在 [formatTitle] 基础上去掉与旁边“发布日期”重复的日期时间前缀。
  static String displayTitleOf(String raw) {
    final t = formatTitle(raw);
    final m = _reTitleDateTime.firstMatch(t);
    if (m == null) return t;
    final rest = (m.group(3) ?? '').replaceFirst(_reTitleSep, '').trim();
    return rest.isEmpty ? t : rest;
  }

  /// 列表/详情展示用标题（不含重复的日期前缀）。
  String get displayTitle => displayTitleOf(cleanTitle);

  /// 列表卡片展示用地区：空值统一兜底，不用轨迹类型顶替。
  String get displayRegion {
    final r = region?.trim() ?? '';
    return r.isEmpty ? '地区未知' : r;
  }

  /// 作者名清洗：卡片文案里作者后常跟发布日期（如“徒步少年Lin 2026-05-24 发布”），去掉日期及之后内容。
  static String? cleanAuthor(String? raw) {
    if (raw == null) return null;
    final a = raw.split('\n').first.replaceFirst(_reAuthorTail, '').trim();
    return a.isEmpty ? null : a;
  }

  static final RegExp _reMobileRegion = RegExp(r'^(.+?)\s+点赞\s+\d+\s+下载\s+\d+');
  static final RegExp _reLikes = RegExp(r'赞\((\d+)\)');
  static final RegExp _reDownloads = RegExp(r'下载\((\d+)\)');
  static final RegExp _reCollects = RegExp(r'收藏\((\d+)\)');
  static final RegExp _reMobileLikes = RegExp(r'点赞\s+(\d+)');
  static final RegExp _reMobileDownloads = RegExp(r'下载\s+(\d+)');
  static final RegExp _reDate = RegExp(
    r'(20\d{2})[-/.年](\d{1,2})[-/.月](\d{1,2})',
  );
  static final RegExp _reRawPub = RegExp(r'^20\d{2}-\d{2}-\d{2}$');

  static TrackSummary fromRaw(Map<String, dynamic> raw) {
    final href = (raw['href'] ?? '').toString();
    final title = (raw['title'] ?? '').toString().trim();
    final text = (raw['cardText'] ?? '').toString();

    var typeLabel = '轨迹';
    var official = false;
    var clean = title;

    final typeMatch = _reType.firstMatch(clean);
    if (typeMatch != null) {
      typeLabel = typeMatch.group(1)!;
      clean = clean.substring(typeMatch.end).trim();
    }
    if (clean.startsWith('官方')) {
      official = true;
      clean = clean.substring(2).trim();
    }
    if (clean.isEmpty) clean = title.isEmpty ? '未命名轨迹' : title;
    clean = formatTitle(clean);

    double? km;
    final kmMatch = _reKm.firstMatch(text);
    if (kmMatch != null) km = double.tryParse(kmMatch.group(1)!);

    String? author;
    final authorMatch = _reAuthor.firstMatch(text);
    if (authorMatch != null) author = cleanAuthor(authorMatch.group(1));

    String? region;
    for (final line in text.split('\n')) {
      final l = line.trim();
      if (l.contains(' - ') && !l.toLowerCase().contains('km')) {
        region = l;
        break;
      }
      // 移动端卡片：地区与点赞/下载在同一行，例如“深圳 罗湖 点赞 831 下载 1266”
      final mobileRegion = _reMobileRegion.firstMatch(l);
      if (mobileRegion != null) {
        region = mobileRegion.group(1)!.trim();
        break;
      }
    }

    int? likes, downloads, collects;
    int? countOf(RegExp re) {
      final m = re.firstMatch(text);
      return m == null ? null : int.tryParse(m.group(1)!);
    }

    likes = countOf(_reLikes) ?? countOf(_reMobileLikes);
    downloads = countOf(_reDownloads) ?? countOf(_reMobileDownloads);
    collects = countOf(_reCollects);

    var thumb = (raw['thumb'] ?? '').toString().trim();
    if (thumb.startsWith('//')) thumb = 'https:$thumb';
    if (thumb.startsWith('/')) thumb = 'https://www.2bulu.com$thumb';

    // 发布日期：优先从原始标题取“yyyy-MM-dd”，再从卡片文案兜底
    String? publishDate;
    final dateMatch = _reDate.firstMatch('$title $text');
    if (dateMatch != null) {
      final y = dateMatch.group(1)!;
      final mo = int.tryParse(dateMatch.group(2)!) ?? 0;
      final da = int.tryParse(dateMatch.group(3)!) ?? 0;
      if (mo >= 1 && mo <= 12 && da >= 1 && da <= 31) {
        final m = mo.toString().padLeft(2, '0');
        final d = da.toString().padLeft(2, '0');
        publishDate = '$y-$m-$d';
      }
    }
    if (publishDate == null) {
      final rawPub = (raw['publishDate'] ?? '').toString().trim();
      if (_reRawPub.hasMatch(rawPub)) publishDate = rawPub;
    }

    return TrackSummary(
      href: href,
      title: title,
      typeLabel: typeLabel,
      cleanTitle: clean,
      official: official,
      author: author,
      region: region,
      thumb: thumb.isEmpty ? null : thumb,
      distanceKm: km,
      ascentMeters: (raw['ascentMeters'] as num?)?.toDouble(),
      maxEle: (raw['maxEle'] as num?)?.toDouble(),
      likes: likes,
      downloads: downloads,
      collects: collects,
      publishDate: publishDate,
    );
  }
}

class TrackPoint {
  const TrackPoint({
    required this.lat,
    required this.lng,
    this.ele,
    this.timeMs,
    this.speed,
  });

  final double lat;
  final double lng;
  final double? ele;
  final int? timeMs;
  final double? speed;

  /// 紧凑数组序列化：`[lat, lng, ele, timeMs, speed]`，用于本地缓存。
  List<num?> toCompact() => [lat, lng, ele, timeMs, speed];

  static TrackPoint fromCompact(List<dynamic> a) => TrackPoint(
    lat: (a[0] as num).toDouble(),
    lng: (a[1] as num).toDouble(),
    ele: a.length > 2 ? (a[2] as num?)?.toDouble() : null,
    timeMs: a.length > 3 ? (a[3] as num?)?.toInt() : null,
    speed: a.length > 4 ? (a[4] as num?)?.toDouble() : null,
  );
}

class TrackMarker {
  const TrackMarker({
    required this.lat,
    required this.lng,
    required this.name,
    this.desc,
    this.ele,
    this.photos = const [],
  });

  final double lat;
  final double lng;
  final String name;
  final String? desc;
  final double? ele;

  /// 标注点自带的照片（KML 描述中的图片）。
  final List<String> photos;
}

/// 一条轨迹的完整数据：分段坐标 + 标注点 + 由坐标推导出的统计信息。
class TrackDetail {
  TrackDetail({
    required this.trackId,
    required this.title,
    required this.segments,
    required this.markers,
    this.images = const [],
    this.markersLoaded = true,
    this.imagesLoaded = true,
    this.meta,
  }) {
    _computeStats();
  }

  final String trackId;
  final String title;

  /// 轨迹可能由多段组成（暂停记录、分段记录等）
  final List<List<TrackPoint>> segments;
  final List<TrackMarker> markers;

  /// 轨迹相册图片（轨迹详情页提取），用于图片展示区。
  final List<String> images;

  /// 两步路原生接口补充数据（难度、统计、互动、简介）。
  final NativeTrackMeta? meta;

  /// 标注点 / 相册是否已成功加载：失败或尚未加载时为 false，
  /// 下次进入只补拉失败的模块，避免坏数据被缓存永久固化。
  final bool markersLoaded;
  final bool imagesLoaded;

  bool get extrasComplete => markersLoaded && imagesLoaded;

  /// 只更新标题（如线路链接解析出的线路名），轨迹点与统计保持不变。
  TrackDetail copyWithTitle(String title) {
    return TrackDetail(
      trackId: trackId,
      title: title,
      segments: segments,
      markers: markers,
      images: images,
      markersLoaded: markersLoaded,
      imagesLoaded: imagesLoaded,
      meta: meta,
    );
  }

  /// 只更新原生补充数据，轨迹点与统计保持不变。
  TrackDetail copyWithMeta(NativeTrackMeta? meta) {
    return TrackDetail(
      trackId: trackId,
      title: title,
      segments: segments,
      markers: markers,
      images: images,
      markersLoaded: markersLoaded,
      imagesLoaded: imagesLoaded,
      meta: meta ?? this.meta,
    );
  }

  /// 只更新附属模块，轨迹点与统计保持不变。
  TrackDetail copyWithExtras({
    List<TrackMarker>? markers,
    List<String>? images,
    bool? markersLoaded,
    bool? imagesLoaded,
  }) {
    return TrackDetail(
      trackId: trackId,
      title: title,
      segments: segments,
      markers: markers ?? this.markers,
      images: images ?? this.images,
      markersLoaded: markersLoaded ?? this.markersLoaded,
      imagesLoaded: imagesLoaded ?? this.imagesLoaded,
      meta: meta,
    );
  }

  double distanceMeters = 0;
  double ascentMeters = 0;
  double descentMeters = 0;
  double? minEle;
  double? maxEle;
  int pointCount = 0;
  int? startTimeMs;
  int? endTimeMs;

  Duration? get duration {
    if (startTimeMs == null || endTimeMs == null) return null;
    final ms = endTimeMs! - startTimeMs!;
    if (ms <= 0) return null;
    return Duration(milliseconds: ms);
  }

  double get distanceKm => distanceMeters / 1000;

  /// 展示口径：优先原生里程（与列表同源），缺失时回退轨迹点累计距离。
  double get displayDistanceKm {
    final nativeMeters = meta?.distanceMeters;
    if (nativeMeters != null && nativeMeters > 0) return nativeMeters / 1000;
    return distanceKm;
  }

  // 与缓存序列化精度保持一致（坐标 6 位小数、海拔 0.1 m），
  // 避免首次拉取与命中缓存时统计读数出现几米级跳变。
  static double _qCoord(double v) => (v * 1000000).roundToDouble() / 1000000;
  static double _qEle(double v) => (v * 10).roundToDouble() / 10;

  void _computeStats() {
    const earthRadius = 6371000.0;
    double rad(double d) => d * math.pi / 180.0;

    for (final seg in segments) {
      pointCount += seg.length;
      double? prevLat;
      double? prevLng;
      double? prevEle;
      for (var i = 0; i < seg.length; i++) {
        final p = seg[i];
        final lat = _qCoord(p.lat);
        final lng = _qCoord(p.lng);
        final ele = p.ele == null ? null : _qEle(p.ele!);
        if (ele != null) {
          if (minEle == null || ele < minEle!) minEle = ele;
          if (maxEle == null || ele > maxEle!) maxEle = ele;
        }
        if (p.timeMs != null) {
          if (startTimeMs == null || p.timeMs! < startTimeMs!)
            startTimeMs = p.timeMs;
          if (endTimeMs == null || p.timeMs! > endTimeMs!) endTimeMs = p.timeMs;
        }
        if (prevLat != null && prevLng != null) {
          final dLat = rad(lat - prevLat);
          final dLng = rad(lng - prevLng);
          final a =
              math.sin(dLat / 2) * math.sin(dLat / 2) +
              math.cos(rad(prevLat)) *
                  math.cos(rad(lat)) *
                  math.sin(dLng / 2) *
                  math.sin(dLng / 2);
          distanceMeters +=
              2 * earthRadius * math.atan2(math.sqrt(a), math.sqrt(1 - a));

          if (ele != null && prevEle != null) {
            final diff = ele - prevEle;
            // 过滤掉高程抖动
            if (diff.abs() >= 0.5) {
              if (diff > 0) {
                ascentMeters += diff;
              } else {
                descentMeters += -diff;
              }
            }
          }
        }
        prevLat = lat;
        prevLng = lng;
        prevEle = ele;
      }
    }
  }

  /// 按顺序展平所有轨迹点（用于绘制与剖面图）。
  ///
  /// 只计算一次：列表身份稳定，供 Expando 缓存（累计距离等）复用，避免每次
  /// build / 拖动都重建并分配几千个对象。
  late final List<TrackPoint> flatPoints = List<TrackPoint>.unmodifiable([
    for (final s in segments) ...s,
  ]);

  /// 依赖轨迹中的时间戳是否可用
  bool get hasTime => duration != null;

  /// 紧凑序列化，用于本地缓存（坐标只保留 6 位小数，足够 0.1m 精度）。
  /// 用数值取整代替 toStringAsFixed + double.parse，避免逐点字符串分配。
  Map<String, dynamic> toJson() => {
    'trackId': trackId,
    'title': title,
    'segments': [
      for (final seg in segments)
        [
          for (final p in seg)
            [
              (p.lat * 1000000).roundToDouble() / 1000000,
              (p.lng * 1000000).roundToDouble() / 1000000,
              p.ele == null ? null : (p.ele! * 10).roundToDouble() / 10,
              p.timeMs,
              p.speed == null ? null : (p.speed! * 100).roundToDouble() / 100,
            ],
        ],
    ],
    'markers': [
      for (final m in markers)
        {
          'lat': m.lat,
          'lng': m.lng,
          'name': m.name,
          if (m.desc != null) 'desc': m.desc,
          if (m.ele != null) 'ele': m.ele,
          if (m.photos.isNotEmpty) 'photos': m.photos,
        },
    ],
    'images': images,
    'markersLoaded': markersLoaded,
    'imagesLoaded': imagesLoaded,
    if (meta != null) 'meta': meta!.toJson(),
  };

  static TrackDetail fromJson(Map<String, dynamic> m) {
    final segments = <List<TrackPoint>>[];
    for (final rawSeg in (m['segments'] as List?) ?? const []) {
      if (rawSeg is! List) continue;
      final seg = <TrackPoint>[];
      for (final raw in rawSeg) {
        if (raw is! List || raw.length < 2) continue;
        final lat = (raw[0] as num?)?.toDouble();
        final lng = (raw[1] as num?)?.toDouble();
        if (lat == null || lng == null) continue;
        seg.add(
          TrackPoint(
            lat: lat,
            lng: lng,
            ele: raw.length > 2 ? (raw[2] as num?)?.toDouble() : null,
            timeMs: raw.length > 3 ? (raw[3] as num?)?.toInt() : null,
            speed: raw.length > 4 ? (raw[4] as num?)?.toDouble() : null,
          ),
        );
      }
      if (seg.isNotEmpty) segments.add(seg);
    }
    final markers = <TrackMarker>[];
    for (final raw in (m['markers'] as List?) ?? const []) {
      if (raw is! Map) continue;
      final lat = (raw['lat'] as num?)?.toDouble();
      final lng = (raw['lng'] as num?)?.toDouble();
      if (lat == null || lng == null) continue;
      markers.add(
        TrackMarker(
          lat: lat,
          lng: lng,
          name: (raw['name'] ?? '标注点').toString(),
          desc: raw['desc']?.toString(),
          ele: (raw['ele'] as num?)?.toDouble(),
          photos: [
            for (final v in (raw['photos'] as List?) ?? const [])
              if (v.toString().trim().isNotEmpty) v.toString(),
          ],
        ),
      );
    }
    final images = <String>[
      for (final v in (m['images'] as List?) ?? const []) v.toString(),
    ];
    // 旧缓存没有标记字段：有内容视为已加载，空内容下次进入尝试补拉一次
    final rawMarkersLoaded = m['markersLoaded'];
    final rawImagesLoaded = m['imagesLoaded'];
    return TrackDetail(
      trackId: (m['trackId'] ?? '').toString(),
      title: (m['title'] ?? '').toString(),
      segments: segments,
      markers: markers,
      images: images,
      markersLoaded: rawMarkersLoaded is bool
          ? rawMarkersLoaded
          : markers.isNotEmpty,
      imagesLoaded: rawImagesLoaded is bool
          ? rawImagesLoaded
          : images.isNotEmpty,
      meta: m['meta'] is Map
          ? NativeTrackMeta.fromJson(
              Map<String, dynamic>.from(m['meta'] as Map),
            )
          : null,
    );
  }
}

/// “地图选点”返回的一条附近轨迹。
class NearbyTrack {
  const NearbyTrack({
    required this.id,
    required this.title,
    this.distanceKm,
    this.distanceFromPointKm,
    this.ascentMeters,
    this.maxEle,
    this.paths = const [],
    this.publishDate,
    this.downloads,
    this.summary,
  });

  final String id;
  final String title;
  final double? distanceKm;
  final double? distanceFromPointKm;
  final double? ascentMeters;
  final double? maxEle;
  final List<List<TrackPoint>> paths;
  final String? publishDate;
  final int? downloads;

  /// 本地收藏 / 缓存轨迹自带原始 summary（含正确 href），优先使用。
  final TrackSummary? summary;

  /// 复用轨迹详情页：两步路的附近列表使用 track_detail.htm?trackId=... 形式的链接。
  TrackSummary toSummary() =>
      summary ??
      TrackSummary(
        href: '/track/track_detail.htm?trackId=$id',
        title: title,
        typeLabel: '轨迹',
        cleanTitle: title,
        distanceKm: distanceKm,
        publishDate: publishDate,
        downloads: downloads,
      );
}

class NearbyOutcome {
  const NearbyOutcome.ok(this.items, {this.hasMore = false})
    : error = null,
      needLogin = false;
  const NearbyOutcome.error(this.error, {this.needLogin = false})
    : items = const [],
      hasMore = false;

  final List<NearbyTrack> items;
  final String? error;
  final bool hasMore;

  /// 是否因为未登录被站点拦截。
  final bool needLogin;
}

/// 数据引擎返回的结果：要么有 detail，要么有错误/需要登录标记。
class TrackFetchResult {
  const TrackFetchResult.ok(this.detail) : error = null, needLogin = false;

  const TrackFetchResult.error(this.error) : detail = null, needLogin = false;

  const TrackFetchResult.needLogin()
    : detail = null,
      error = null,
      needLogin = true;

  final TrackDetail? detail;
  final String? error;
  final bool needLogin;
}

/// 详情附属模块（标注点 / 相册）加载结果。
///
/// 每个模块独立记录是否成功：即使一个失败、另一个成功，
/// 下次进入也只会单独补拉失败的那个模块。
class TrackExtrasResult {
  const TrackExtrasResult({
    this.markers,
    this.markersOk = false,
    this.images,
    this.imagesOk = false,
    this.requestedMarkers = false,
    this.requestedImages = false,
    this.needLogin = false,
    this.error,
    this.detail,
  });

  /// 成功时返回的数据；空列表同样代表“成功且确实没有内容”。
  final List<TrackMarker>? markers;
  final bool markersOk;
  final List<String>? images;
  final bool imagesOk;

  /// 本次实际请求了哪些模块。
  final bool requestedMarkers;
  final bool requestedImages;

  final bool needLogin;
  final String? error;

  /// 缓存层合并后的最新详情，界面直接用它替换当前详情。
  final TrackDetail? detail;

  bool get anyRequested => requestedMarkers || requestedImages;
}

/// 两步路线路路评（只读）。
class RouteComment {
  const RouteComment({
    required this.id,
    required this.author,
    required this.content,
    this.date,
    this.recommend = 0,
    this.completed = false,
    this.replies = 0,
    this.useful = 0,
  });

  final int id;
  final String author;
  final String content;

  /// 评论日期（yyyy-MM-dd）。
  final String? date;

  /// 1 表示推荐；其余值不展示推荐标记。
  final int recommend;

  /// 作者是否已走完该线路。
  final bool completed;
  final int replies;
  final int useful;
}

class RouteCommentsOutcome {
  const RouteCommentsOutcome.ok(this.items, {this.hasMore = false})
    : error = null;
  const RouteCommentsOutcome.error(this.error)
    : items = const [],
      hasMore = false;

  final List<RouteComment> items;
  final bool hasMore;
  final String? error;
}
