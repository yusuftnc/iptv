import 'package:flutter/material.dart';
import '../models/watch_history.dart';
import '../models/content_item.dart';
import '../services/app_settings.dart';
import '../services/cloud_sync_service.dart';
import '../services/database_service.dart';
import 'player_screen.dart';
import 'series_detail_screen.dart';
import '../services/iptv_service.dart';
import '../widgets/brand_pulse_logo.dart';

class WatchHistoryScreen extends StatefulWidget {
  const WatchHistoryScreen({super.key});

  @override
  State<WatchHistoryScreen> createState() => _WatchHistoryScreenState();
}

class _WatchHistoryScreenState extends State<WatchHistoryScreen>
    with WidgetsBindingObserver {
  final DatabaseService _databaseService = DatabaseService();
  List<WatchHistory> _watchHistory = [];
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    CloudSyncService.instance.revision.addListener(_onCloudRevision);
    _loadWatchHistory(fromCloud: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    CloudSyncService.instance.revision.removeListener(_onCloudRevision);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _loadWatchHistory(fromCloud: true, showSpinner: false);
    }
  }

  void _onCloudRevision() {
    _loadWatchHistory(fromCloud: false, showSpinner: false);
  }

  Future<void> _loadWatchHistory({
    bool fromCloud = false,
    bool showSpinner = true,
  }) async {
    if (showSpinner && mounted) {
      setState(() {
        _isLoading = true;
      });
    }

    try {
      final history =
          await _databaseService.getWatchHistory(refreshFromCloud: fromCloud);
      if (!mounted) return;
      setState(() {
        _watchHistory = history;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('İzleme geçmişi yüklenirken hata: $e')),
      );
    }
  }

  Future<void> _clearWatchHistory() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('İzleme Geçmişini Temizle'),
        content: const Text(
            'Tüm izleme geçmişiniz silinecek. Devam etmek istiyor musunuz?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('İptal'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Temizle'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await _databaseService.clearWatchHistory();
      _loadWatchHistory();
    }
  }

  Future<void> _removeFromHistory(WatchHistory item) async {
    setState(() {
      _watchHistory = _watchHistory
          .where((e) => e.historyId != item.historyId)
          .toList();
    });
    await _databaseService.removeFromWatchHistory(item.historyId);
    _loadWatchHistory(showSpinner: false);
  }

  Future<void> _playContent(WatchHistory item) async {
    // Dizi kayıtlarında contentId = bölüm, historyId = dizi serisi API id'si.
    final effectiveId = item.streamType == 'series'
        ? item.historyId
        : item.contentId;
    final contentItem = ContentItem(
      id: effectiveId,
      name: item.name,
      streamUrl: item.streamUrl,
      streamType: item.streamType,
      position: item.position,
      duration: item.duration,
      streamIcon: item.streamIcon,
      historyId: item.historyId,
    );

    if (item.streamType == 'series') {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => SeriesDetailScreen(seriesItem: contentItem),
        ),
      ).then((_) => _loadWatchHistory(fromCloud: true, showSpinner: false));
    } else {
      final IptvService iptv = IptvService();
      String url = '';
      // M3U kanalının kimliği yayın adresinin kendisidir. Xtream canlı yayını
      // gibi yeniden üretilirse oynatıcı sunucuda olmayan bir yola gider.
      if (_isDirectStream(item.contentId)) {
        url = item.contentId;
      } else if (item.streamType != 'live' && (item.streamUrl ?? '').isNotEmpty) {
        url = item.streamUrl!;
      }
      if (url.isEmpty) {
        url = await iptv.getStreamUrl(
                streamId: item.contentId,
                streamType: item.streamType ?? 'movie') ??
            '';
      }

      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => PlayerScreen(
            contentId: item.contentId, // gerçek oynatılacak akış
            historyId: item.historyId, // kayıt anahtarı
            streamUrl: url,
            contentType: item.streamType ?? 'movie',
            name: item.name ?? '',
            streamIcon: item.streamIcon,
          ),
        ),
      ).then((_) => _loadWatchHistory(fromCloud: true, showSpinner: false));
    }
  }

  bool _isDirectStream(String value) {
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return false;
    switch (uri.scheme.toLowerCase()) {
      case 'http':
      case 'https':
      case 'rtsp':
      case 'rtmp':
      case 'rtsps':
        return true;
      default:
        return false;
    }
  }

  String _formatWatchDate(DateTime date) {
    final now = DateTime.now();
    final difference = now.difference(date);

    if (difference.inDays == 0) {
      return 'Bugün ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    } else if (difference.inDays == 1) {
      return 'Dün ${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
    } else if (difference.inDays < 7) {
      return '${difference.inDays} gün önce';
    } else {
      return '${date.day}/${date.month}/${date.year}';
    }
  }

  String _formatDuration(int? position, int? duration) {
    if (position == null || duration == null) {
      return '';
    }

    final positionMinutes = (position / 60).floor();
    final positionSeconds = position % 60;

    final durationMinutes = (duration / 60).floor();
    final durationSeconds = duration % 60;

    return '${positionMinutes.toString().padLeft(2, '0')}:${positionSeconds.toString().padLeft(2, '0')} / ${durationMinutes.toString().padLeft(2, '0')}:${durationSeconds.toString().padLeft(2, '0')}';
  }

  double _calculateProgress(int? position, int? duration) {
    if (position == null || duration == null || duration == 0) {
      return 0.0;
    }
    return position / duration;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.palette.background,
      appBar: AppBar(
        title: const Text('İzleme Geçmişi'),
        backgroundColor: context.accent,
        actions: [
          IconButton(
            icon: const Icon(Icons.delete_forever),
            onPressed: _clearWatchHistory,
            tooltip: 'Geçmişi Temizle',
          ),
        ],
      ),
      body: _isLoading
          ? const Center(child: BrandPulseLogo(size: 64))
          : RefreshIndicator(
              color: context.accent,
              onRefresh: () =>
                  _loadWatchHistory(fromCloud: true, showSpinner: false),
              child: _watchHistory.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: [
                        SizedBox(height: 160),
                        Center(
                          child: Text(
                            'İzleme geçmişiniz boş',
                            style:
                                TextStyle(color: context.palette.text, fontSize: 16),
                          ),
                        ),
                      ],
                    )
                  : ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      itemCount: _watchHistory.length,
                  itemBuilder: (context, index) {
                    final item = _watchHistory[index];
                    return Dismissible(
                      key: Key(item.historyId),
                      background: Container(
                        color: Colors.red,
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 20),
                        child: Icon(Icons.delete, color: context.palette.text),
                      ),
                      direction: DismissDirection.endToStart,
                      onDismissed: (direction) {
                        _removeFromHistory(item);
                      },
                      child: InkWell(
                        onTap: () => _playContent(item),
                        child: Card(
                          color: context.palette.card,
                          margin: const EdgeInsets.symmetric(
                              vertical: 4, horizontal: 8),
                          child: ListTile(
                            leading: item.streamIcon != null &&
                                    item.streamIcon!.isNotEmpty
                                ? ClipRRect(
                                    borderRadius: BorderRadius.circular(4),
                                    child: Image.network(
                                      item.streamIcon!,
                                      width: 50,
                                      height: 50,
                                      fit: BoxFit.cover,
                                      errorBuilder:
                                          (context, error, stackTrace) {
                                        return Container(
                                          width: 50,
                                          height: 50,
                                          color: Colors.grey[800],
                                          child: const Icon(Icons.error),
                                        );
                                      },
                                    ),
                                  )
                                : Container(
                                    width: 50,
                                    height: 50,
                                    color: Colors.grey[800],
                                    child: Icon(
                                      item.streamType == 'live'
                                          ? Icons.live_tv
                                          : item.streamType == 'movie'
                                              ? Icons.movie
                                              : Icons.tv,
                                      color: context.palette.text,
                                    ),
                                  ),
                            title: Text(
                              item.name,
                              style: TextStyle(color: context.palette.text),
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _formatWatchDate(item.watchDate),
                                  style: TextStyle(
                                      color: Colors.grey[400], fontSize: 12),
                                ),
                                if (item.position != null &&
                                    item.duration != null)
                                  Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const SizedBox(height: 4),
                                      Text(
                                        _formatDuration(
                                            item.position, item.duration),
                                        style: TextStyle(
                                            color: Colors.grey[400],
                                            fontSize: 12),
                                      ),
                                      const SizedBox(height: 4),
                                      LinearProgressIndicator(
                                        value: _calculateProgress(
                                            item.position, item.duration),
                                        backgroundColor: Colors.grey[700],
                                        valueColor:
                                            AlwaysStoppedAnimation<Color>(
                                                Colors.red),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                            trailing: Icon(
                              item.streamType == 'live'
                                  ? Icons.live_tv
                                  : item.streamType == 'movie'
                                      ? Icons.movie
                                      : Icons.tv,
                              color: context.accent,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
            ),
    );
  }
}
