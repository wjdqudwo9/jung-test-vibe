import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await DeviceFeatureService.instance.initNotifications();

  final provider = BookLibraryProvider();
  await provider.loadFromStorage();

  runApp(
    ChangeNotifierProvider.value(
      value: provider,
      child: const JungTestApp(),
    ),
  );
}

// ============================================================================
// 1. 데이터 모델
// ============================================================================

enum BookStatus { read, wantToRead }

class BookEntry {
  final String id;
  final String title;
  final String author;
  final BookStatus status;
  final int rating;
  final String memo;
  final String? imagePath;
  final double? latitude;
  final double? longitude;
  final double? pressureHpa;
  final DateTime createdAt;

  const BookEntry({
    required this.id,
    required this.title,
    required this.author,
    required this.status,
    required this.rating,
    required this.memo,
    this.imagePath,
    this.latitude,
    this.longitude,
    this.pressureHpa,
    required this.createdAt,
  });

  BookEntry copyWith({
    String? title,
    String? author,
    BookStatus? status,
    int? rating,
    String? memo,
    String? imagePath,
    bool clearImage = false,
    double? latitude,
    double? longitude,
    double? pressureHpa,
  }) {
    return BookEntry(
      id: id,
      title: title ?? this.title,
      author: author ?? this.author,
      status: status ?? this.status,
      rating: rating ?? this.rating,
      memo: memo ?? this.memo,
      imagePath: clearImage ? null : (imagePath ?? this.imagePath),
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      pressureHpa: pressureHpa ?? this.pressureHpa,
      createdAt: createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'author': author,
        'status': status.name,
        'rating': rating,
        'memo': memo,
        'imagePath': imagePath,
        'latitude': latitude,
        'longitude': longitude,
        'pressureHpa': pressureHpa,
        'createdAt': createdAt.toIso8601String(),
      };

  factory BookEntry.fromJson(Map<String, dynamic> json) {
    return BookEntry(
      id: json['id'] as String,
      title: json['title'] as String? ?? '',
      author: json['author'] as String? ?? '',
      status: (json['status'] as String?) == BookStatus.wantToRead.name
          ? BookStatus.wantToRead
          : BookStatus.read,
      rating: (json['rating'] as num?)?.toInt() ?? 5,
      memo: json['memo'] as String? ?? '',
      imagePath: json['imagePath'] as String?,
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      pressureHpa: (json['pressureHpa'] as num?)?.toDouble(),
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
    );
  }
}

// ============================================================================
// 2. 기기 기능 서비스 (GPS, 기압계, 카메라, 알림)
// ============================================================================

class DeviceFeatureService {
  DeviceFeatureService._();
  static final DeviceFeatureService instance = DeviceFeatureService._();

  final FlutterLocalNotificationsPlugin _notifications =
      FlutterLocalNotificationsPlugin();
  final ImagePicker _picker = ImagePicker();

  Future<void> initNotifications() async {
    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const iosSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );
    const settings = InitializationSettings(
      android: androidSettings,
      iOS: iosSettings,
    );
    await _notifications.initialize(settings);
  }

  Future<void> sendReadingNotification({
    required String title,
    required String body,
  }) async {
    final androidPlugin = _notifications.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.requestNotificationsPermission();

    const details = NotificationDetails(
      android: AndroidNotificationDetails(
        'jung_test_book_channel',
        '독서 서재 알림',
        channelDescription: '읽은 책 및 읽고 싶은 책 독서 기록 알림',
        importance: Importance.high,
        priority: Priority.high,
      ),
      iOS: DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      ),
    );

    final id = DateTime.now().millisecondsSinceEpoch.remainder(100000);
    await _notifications.show(id, title, body, details);
  }

  Future<Position> captureCurrentPosition() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      throw Exception('기기의 위치 서비스(GPS)가 꺼져 있습니다.');
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      throw Exception('위치 권한이 허용되지 않았습니다.');
    }

    return Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.medium,
        timeLimit: Duration(seconds: 10),
      ),
    );
  }

  Future<double> readBarometerHpa() async {
    try {
      final event = await barometerEventStream().first.timeout(
            const Duration(seconds: 4),
          );
      return event.pressure;
    } on TimeoutException {
      throw Exception('기압계 센서 응답이 없습니다. (기압계 미지원 기기일 수 있습니다)');
    } catch (_) {
      throw Exception('이 기기에서 기압계 센서를 사용할 수 없습니다.');
    }
  }

  Future<String?> pickAndSaveImage(ImageSource source) async {
    final picked = await _picker.pickImage(
      source: source,
      maxWidth: 1200,
      imageQuality: 85,
    );
    if (picked == null) return null;

    final docsDir = await getApplicationDocumentsDirectory();
    final coversDir = Directory(p.join(docsDir.path, 'book_covers'));
    if (!await coversDir.exists()) {
      await coversDir.create(recursive: true);
    }

    final ext =
        p.extension(picked.path).isEmpty ? '.jpg' : p.extension(picked.path);
    final savedPath = p.join(
      coversDir.path,
      'cover_${DateTime.now().millisecondsSinceEpoch}$ext',
    );
    await File(picked.path).copy(savedPath);
    return savedPath;
  }
}

// ============================================================================
// 3. 상태 관리 (ChangeNotifier + shared_preferences)
// ============================================================================

class BookLibraryProvider extends ChangeNotifier {
  static const _booksKey = 'jung_test_books_v1';
  static const _darkModeKey = 'jung_test_dark_mode_v1';

  final List<BookEntry> _books = [];
  bool _isDarkMode = false;
  String _searchQuery = '';

  List<BookEntry> get allBooks => List.unmodifiable(_books);
  bool get isDarkMode => _isDarkMode;
  String get searchQuery => _searchQuery;

  int get readCount => _books.where((b) => b.status == BookStatus.read).length;
  int get wantToReadCount =>
      _books.where((b) => b.status == BookStatus.wantToRead).length;

  List<BookEntry> booksByStatus(BookStatus status) {
    final q = _searchQuery.trim().toLowerCase();
    return _books.where((book) {
      if (book.status != status) return false;
      if (q.isEmpty) return true;
      return book.title.toLowerCase().contains(q) ||
          book.author.toLowerCase().contains(q) ||
          book.memo.toLowerCase().contains(q);
    }).toList();
  }

  Future<void> loadFromStorage() async {
    final prefs = await SharedPreferences.getInstance();
    _isDarkMode = prefs.getBool(_darkModeKey) ?? false;

    final raw = prefs.getString(_booksKey);
    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw) as List<dynamic>;
      _books
        ..clear()
        ..addAll(
          decoded
              .map((item) => BookEntry.fromJson(item as Map<String, dynamic>)),
        );
    }
    notifyListeners();
  }

  Future<void> _saveBooks() async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(_books.map((b) => b.toJson()).toList());
    await prefs.setString(_booksKey, encoded);
  }

  Future<void> toggleDarkMode() async {
    _isDarkMode = !_isDarkMode;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_darkModeKey, _isDarkMode);
  }

  void setSearchQuery(String value) {
    _searchQuery = value;
    notifyListeners();
  }

  Future<void> addBook(BookEntry entry) async {
    _books.insert(0, entry);
    notifyListeners();
    await _saveBooks();
  }

  Future<void> updateBook(BookEntry updated) async {
    final idx = _books.indexWhere((b) => b.id == updated.id);
    if (idx == -1) return;
    _books[idx] = updated;
    notifyListeners();
    await _saveBooks();
  }

  Future<void> toggleStatus(String id) async {
    final idx = _books.indexWhere((b) => b.id == id);
    if (idx == -1) return;
    final current = _books[idx];
    final nextStatus = current.status == BookStatus.read
        ? BookStatus.wantToRead
        : BookStatus.read;
    _books[idx] = current.copyWith(status: nextStatus);
    notifyListeners();
    await _saveBooks();
  }

  Future<void> deleteBook(String id) async {
    _books.removeWhere((b) => b.id == id);
    notifyListeners();
    await _saveBooks();
  }
}

// ============================================================================
// 4. 고전적·화려한 파란색 계열 테마 정의
// ============================================================================

class RoyalPalette {
  static const royalNavy = Color(0xFF15325B);
  static const sapphire = Color(0xFF234E8C);
  static const lightSapphire = Color(0xFF5D92D8);
  static const antiqueGold = Color(0xFFC59D45);
  static const brightGold = Color(0xFFE3C270);
  static const parchment = Color(0xFFF6F1E6);
  static const ivory = Color(0xFFFFFDF8);
  static const midnightBg = Color(0xFF0C1526);
  static const midnightCard = Color(0xFF14223B);
}

class JungTestApp extends StatelessWidget {
  const JungTestApp({super.key});

  ThemeData _buildTheme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final colorScheme = ColorScheme.fromSeed(
      seedColor: RoyalPalette.royalNavy,
      brightness: brightness,
      primary: isDark ? RoyalPalette.lightSapphire : RoyalPalette.royalNavy,
      secondary: isDark ? RoyalPalette.brightGold : RoyalPalette.antiqueGold,
      surface: isDark ? RoyalPalette.midnightCard : RoyalPalette.ivory,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor:
          isDark ? RoyalPalette.midnightBg : RoyalPalette.parchment,
      appBarTheme: AppBarTheme(
        backgroundColor:
            isDark ? const Color(0xFF0F1C33) : RoyalPalette.royalNavy,
        foregroundColor: RoyalPalette.ivory,
        elevation: 4,
        centerTitle: true,
        titleTextStyle: const TextStyle(
          fontFamily: 'serif',
          fontSize: 21,
          fontWeight: FontWeight.bold,
          letterSpacing: 1.4,
          color: RoyalPalette.ivory,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor:
            isDark ? RoyalPalette.brightGold : RoyalPalette.royalNavy,
        foregroundColor: isDark ? RoyalPalette.midnightBg : RoyalPalette.ivory,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: isDark
            ? RoyalPalette.midnightBg.withAlpha(180)
            : RoyalPalette.ivory,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: (isDark ? RoyalPalette.brightGold : RoyalPalette.antiqueGold)
                .withAlpha(150),
          ),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: (isDark ? RoyalPalette.brightGold : RoyalPalette.antiqueGold)
                .withAlpha(130),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(
            color: isDark ? RoyalPalette.brightGold : RoyalPalette.royalNavy,
            width: 1.8,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark =
        context.select<BookLibraryProvider, bool>((p) => p.isDarkMode);
    return MaterialApp(
      title: 'jung test',
      debugShowCheckedModeBanner: false,
      theme: _buildTheme(Brightness.light),
      darkTheme: _buildTheme(Brightness.dark),
      themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
      home: const LibraryHomePage(),
    );
  }
}

// ============================================================================
// 5. 메인 서재 화면
// ============================================================================

class LibraryHomePage extends StatefulWidget {
  const LibraryHomePage({super.key});

  @override
  State<LibraryHomePage> createState() => _LibraryHomePageState();
}

class _LibraryHomePageState extends State<LibraryHomePage> {
  BookStatus _selectedTab = BookStatus.read;
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openEditor({BookEntry? existing}) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BookEditorPage(
          existingBook: existing,
          initialStatus: existing?.status ?? _selectedTab,
        ),
      ),
    );
  }

  Future<void> _triggerReminder(BookEntry book) async {
    try {
      await DeviceFeatureService.instance.sendReadingNotification(
        title: book.status == BookStatus.wantToRead
            ? '✦ 읽고 싶은 책 리마인더'
            : '✦ 서재 독서 기록 알림',
        body: '《${book.title}》 (${book.author}) — 오늘 한 페이지를 펼쳐보세요.',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('《${book.title}》 독서 알림을 보냈습니다.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('알림 발송 오류: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<BookLibraryProvider>();
    final isDark = provider.isDarkMode;
    final gold = isDark ? RoyalPalette.brightGold : RoyalPalette.antiqueGold;
    final books = provider.booksByStatus(_selectedTab);

    return Scaffold(
      appBar: AppBar(
        title: const Text('✦ jung test ✦'),
        actions: [
          IconButton(
            tooltip: isDark ? '라이트 모드로 전환' : '다크 모드로 전환',
            icon: Icon(
              isDark ? Icons.wb_sunny_outlined : Icons.nights_stay_outlined,
              color: RoyalPalette.brightGold,
            ),
            onPressed: provider.toggleDarkMode,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openEditor(),
        icon: const Icon(Icons.auto_stories),
        label: const Text(
          '책 기록하기',
          style: TextStyle(fontFamily: 'serif', fontWeight: FontWeight.bold),
        ),
      ),
      body: Column(
        children: [
          _buildOrnateBanner(provider, isDark, gold),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: _buildStatusSwitcher(isDark, gold),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: TextField(
              controller: _searchController,
              onChanged: provider.setSearchQuery,
              decoration: InputDecoration(
                hintText: '책 제목, 저자, 감상평 검색...',
                prefixIcon: Icon(Icons.search, color: gold),
                suffixIcon: provider.searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          provider.setSearchQuery('');
                        },
                      )
                    : null,
                contentPadding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
          Expanded(
            child: books.isEmpty
                ? _buildEmptyLibrary(gold)
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 96),
                    itemCount: books.length,
                    itemBuilder: (context, index) {
                      final book = books[index];
                      return _OrnateBookCard(
                        book: book,
                        isDark: isDark,
                        gold: gold,
                        onEdit: () => _openEditor(existing: book),
                        onToggleStatus: () => provider.toggleStatus(book.id),
                        onNotify: () => _triggerReminder(book),
                        onDelete: () => provider.deleteBook(book.id),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildOrnateBanner(
    BookLibraryProvider provider,
    bool isDark,
    Color gold,
  ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: isDark
              ? const [Color(0xFF10203A), Color(0xFF1A3561)]
              : const [RoyalPalette.royalNavy, RoyalPalette.sapphire],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: Border(
          bottom: BorderSide(color: gold, width: 2.2),
        ),
      ),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          border: Border.all(color: gold.withAlpha(170), width: 1.2),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _statBlock('읽은 책', provider.readCount, gold),
            Container(height: 34, width: 1, color: gold.withAlpha(140)),
            _statBlock('읽고 싶은 책', provider.wantToReadCount, gold),
          ],
        ),
      ),
    );
  }

  Widget _statBlock(String label, int count, Color gold) {
    return Column(
      children: [
        Text(
          label,
          style: TextStyle(
            fontFamily: 'serif',
            fontSize: 12,
            color: gold,
            letterSpacing: 1.0,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '$count 권',
          style: const TextStyle(
            fontFamily: 'serif',
            fontSize: 20,
            fontWeight: FontWeight.bold,
            color: RoyalPalette.ivory,
          ),
        ),
      ],
    );
  }

  Widget _buildStatusSwitcher(bool isDark, Color gold) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: isDark ? RoyalPalette.midnightCard : RoyalPalette.ivory,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: gold.withAlpha(180), width: 1.4),
      ),
      child: Row(
        children: [
          _tabItem(BookStatus.read, '읽은 책', Icons.menu_book, isDark, gold),
          _tabItem(BookStatus.wantToRead, '읽고 싶은 책', Icons.bookmark_border,
              isDark, gold),
        ],
      ),
    );
  }

  Widget _tabItem(
    BookStatus status,
    String label,
    IconData icon,
    bool isDark,
    Color gold,
  ) {
    final selected = _selectedTab == status;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _selectedTab = status),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            color: selected
                ? (isDark ? RoyalPalette.sapphire : RoyalPalette.royalNavy)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: selected ? Border.all(color: gold, width: 1.2) : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 18,
                color: selected
                    ? RoyalPalette.brightGold
                    : (isDark ? Colors.white70 : RoyalPalette.royalNavy),
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontFamily: 'serif',
                  fontWeight: FontWeight.bold,
                  color: selected
                      ? RoyalPalette.ivory
                      : (isDark ? Colors.white70 : RoyalPalette.royalNavy),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyLibrary(Color gold) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.auto_stories_outlined, size: 64, color: gold),
            const SizedBox(height: 14),
            Text(
              _selectedTab == BookStatus.read
                  ? '아직 기록된 완독 도서가 없습니다.'
                  : '아직 담아둔 읽고 싶은 책이 없습니다.',
              style: const TextStyle(
                fontFamily: 'serif',
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            const Text(
              '오른쪽 아래 [책 기록하기] 버튼을 눌러\n표지 사진·GPS·기압과 함께 서재를 채워보세요.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// 6. 화려한 금장 도서 카드 위젯
// ============================================================================

class _OrnateBookCard extends StatelessWidget {
  final BookEntry book;
  final bool isDark;
  final Color gold;
  final VoidCallback onEdit;
  final VoidCallback onToggleStatus;
  final VoidCallback onNotify;
  final VoidCallback onDelete;

  const _OrnateBookCard({
    required this.book,
    required this.isDark,
    required this.gold,
    required this.onEdit,
    required this.onToggleStatus,
    required this.onNotify,
    required this.onDelete,
  });

  String _formatDate(DateTime dt) {
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '${dt.year}.$m.$d';
  }

  @override
  Widget build(BuildContext context) {
    final hasFile =
        book.imagePath != null && File(book.imagePath!).existsSync();

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: isDark ? RoyalPalette.midnightCard : RoyalPalette.ivory,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: gold.withAlpha(190), width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(isDark ? 90 : 30),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onEdit,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: hasFile
                        ? Image.file(
                            File(book.imagePath!),
                            width: 68,
                            height: 94,
                            fit: BoxFit.cover,
                          )
                        : Container(
                            width: 68,
                            height: 94,
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [
                                  RoyalPalette.royalNavy,
                                  RoyalPalette.sapphire,
                                ],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                              border: Border.all(color: gold, width: 1.2),
                            ),
                            child: Center(
                              child: Icon(
                                Icons.menu_book_rounded,
                                color: gold,
                                size: 30,
                              ),
                            ),
                          ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          book.title,
                          style: const TextStyle(
                            fontFamily: 'serif',
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${book.author}  ·  ${_formatDate(book.createdAt)}',
                          style: TextStyle(
                            fontSize: 13,
                            color: isDark ? Colors.white70 : Colors.black54,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: List.generate(
                            5,
                            (i) => Icon(
                              i < book.rating ? Icons.star : Icons.star_border,
                              size: 16,
                              color: gold,
                            ),
                          ),
                        ),
                        if (book.memo.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            book.memo,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13, height: 1.35),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (book.latitude != null || book.pressureHpa != null) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (book.latitude != null && book.longitude != null)
                      _metaBadge(
                        Icons.location_on_outlined,
                        '${book.latitude!.toStringAsFixed(4)}, ${book.longitude!.toStringAsFixed(4)}',
                        isDark,
                        gold,
                      ),
                    if (book.pressureHpa != null)
                      _metaBadge(
                        Icons.speed,
                        '${book.pressureHpa!.toStringAsFixed(1)} hPa',
                        isDark,
                        gold,
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Divider(color: gold.withAlpha(90), height: 1),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton.icon(
                    onPressed: onToggleStatus,
                    icon: const Icon(Icons.swap_horiz, size: 18),
                    label: Text(
                      book.status == BookStatus.read ? '읽고 싶음으로' : '완독 처리',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  IconButton(
                    tooltip: '독서 알림 보내기',
                    icon: Icon(Icons.notifications_active_outlined,
                        size: 20, color: gold),
                    onPressed: onNotify,
                  ),
                  IconButton(
                    tooltip: '삭제',
                    icon: const Icon(Icons.delete_outline,
                        size: 20, color: Colors.redAccent),
                    onPressed: onDelete,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _metaBadge(IconData icon, String text, bool isDark, Color gold) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: (isDark ? RoyalPalette.royalNavy : RoyalPalette.parchment),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: gold.withAlpha(130)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: gold),
          const SizedBox(width: 4),
          Text(text, style: const TextStyle(fontSize: 11)),
        ],
      ),
    );
  }
}

// ============================================================================
// 7. 책 추가 / 수정 화면 (카메라, GPS, 기압계, 알림 연동)
// ============================================================================

class BookEditorPage extends StatefulWidget {
  final BookEntry? existingBook;
  final BookStatus initialStatus;

  const BookEditorPage({
    super.key,
    this.existingBook,
    required this.initialStatus,
  });

  @override
  State<BookEditorPage> createState() => _BookEditorPageState();
}

class _BookEditorPageState extends State<BookEditorPage> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titleController;
  late final TextEditingController _authorController;
  late final TextEditingController _memoController;

  late BookStatus _status;
  late int _rating;
  String? _imagePath;
  double? _latitude;
  double? _longitude;
  double? _pressureHpa;
  bool _sendNotificationOnSave = true;
  bool _busyGps = false;
  bool _busyBarometer = false;

  @override
  void initState() {
    super.initState();
    final b = widget.existingBook;
    _titleController = TextEditingController(text: b?.title ?? '');
    _authorController = TextEditingController(text: b?.author ?? '');
    _memoController = TextEditingController(text: b?.memo ?? '');
    _status = b?.status ?? widget.initialStatus;
    _rating = b?.rating ?? 5;
    _imagePath = b?.imagePath;
    _latitude = b?.latitude;
    _longitude = b?.longitude;
    _pressureHpa = b?.pressureHpa;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _authorController.dispose();
    _memoController.dispose();
    super.dispose();
  }

  Future<void> _captureImage(ImageSource source) async {
    try {
      final path = await DeviceFeatureService.instance.pickAndSaveImage(source);
      if (path != null && mounted) {
        setState(() => _imagePath = path);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('사진 가져오기 실패: $e')),
      );
    }
  }

  Future<void> _captureGps() async {
    setState(() => _busyGps = true);
    try {
      final pos = await DeviceFeatureService.instance.captureCurrentPosition();
      if (!mounted) return;
      setState(() {
        _latitude = pos.latitude;
        _longitude = pos.longitude;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e')),
      );
    } finally {
      if (mounted) setState(() => _busyGps = false);
    }
  }

  Future<void> _captureBarometer() async {
    setState(() => _busyBarometer = true);
    try {
      final hpa = await DeviceFeatureService.instance.readBarometerHpa();
      if (!mounted) return;
      setState(() => _pressureHpa = hpa);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e')),
      );
    } finally {
      if (mounted) setState(() => _busyBarometer = false);
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    final provider = context.read<BookLibraryProvider>();
    final title = _titleController.text.trim();
    final author = _authorController.text.trim();
    final memo = _memoController.text.trim();

    if (widget.existingBook == null) {
      final entry = BookEntry(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        title: title,
        author: author.isEmpty ? '저자 미상' : author,
        status: _status,
        rating: _rating,
        memo: memo,
        imagePath: _imagePath,
        latitude: _latitude,
        longitude: _longitude,
        pressureHpa: _pressureHpa,
        createdAt: DateTime.now(),
      );
      await provider.addBook(entry);
    } else {
      final updated = widget.existingBook!.copyWith(
        title: title,
        author: author.isEmpty ? '저자 미상' : author,
        status: _status,
        rating: _rating,
        memo: memo,
        imagePath: _imagePath,
        clearImage: _imagePath == null,
        latitude: _latitude,
        longitude: _longitude,
        pressureHpa: _pressureHpa,
      );
      await provider.updateBook(updated);
    }

    if (_sendNotificationOnSave) {
      await DeviceFeatureService.instance.sendReadingNotification(
        title: '✦ jung test 서재 업데이트',
        body: _status == BookStatus.read
            ? '《$title》 완독 기록이 저장되었습니다.'
            : '《$title》을(를) 읽고 싶은 책 목록에 담았습니다.',
      );
    }

    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final gold = isDark ? RoyalPalette.brightGold : RoyalPalette.antiqueGold;
    final hasFile = _imagePath != null && File(_imagePath!).existsSync();

    return Scaffold(
      appBar: AppBar(
        title:
            Text(widget.existingBook == null ? '✦ 새 책 기록 ✦' : '✦ 책 기록 수정 ✦'),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(18),
          children: [
            Center(
              child: Container(
                width: 120,
                height: 164,
                decoration: BoxDecoration(
                  color: isDark ? RoyalPalette.midnightCard : RoyalPalette.ivory,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: gold, width: 1.8),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: hasFile
                      ? Image.file(File(_imagePath!), fit: BoxFit.cover)
                      : Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.photo_camera_outlined,
                                size: 36, color: gold),
                            const SizedBox(height: 6),
                            const Text('책 표지', style: TextStyle(fontSize: 12)),
                          ],
                        ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _captureImage(ImageSource.camera),
                  icon: const Icon(Icons.camera_alt_outlined, size: 18),
                  label: const Text('카메라 촬영'),
                ),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  onPressed: () => _captureImage(ImageSource.gallery),
                  icon: const Icon(Icons.photo_library_outlined, size: 18),
                  label: const Text('앨범 선택'),
                ),
              ],
            ),
            const SizedBox(height: 18),
            SegmentedButton<BookStatus>(
              segments: const [
                ButtonSegment(
                  value: BookStatus.read,
                  label: Text('읽은 책'),
                  icon: Icon(Icons.menu_book),
                ),
                ButtonSegment(
                  value: BookStatus.wantToRead,
                  label: Text('읽고 싶은 책'),
                  icon: Icon(Icons.bookmark_border),
                ),
              ],
              selected: {_status},
              onSelectionChanged: (s) => setState(() => _status = s.first),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _titleController,
              decoration: const InputDecoration(labelText: '책 제목 *'),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? '책 제목을 입력해 주세요.' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _authorController,
              decoration: const InputDecoration(labelText: '저자'),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                const Text(
                  '평점  ',
                  style: TextStyle(
                      fontFamily: 'serif', fontWeight: FontWeight.bold),
                ),
                ...List.generate(
                  5,
                  (i) => IconButton(
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 36),
                    icon: Icon(
                      i < _rating ? Icons.star : Icons.star_border,
                      color: gold,
                    ),
                    onPressed: () => setState(() => _rating = i + 1),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextFormField(
              controller: _memoController,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: '독서 감상평 / 메모',
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 18),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isDark ? RoyalPalette.midnightCard : RoyalPalette.ivory,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: gold.withAlpha(170)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '✦ 독서 순간의 기기 기록 (GPS · 기압계)',
                    style: TextStyle(
                      fontFamily: 'serif',
                      fontWeight: FontWeight.bold,
                      color: gold,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busyGps ? null : _captureGps,
                          icon: _busyGps
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2),
                                )
                              : const Icon(Icons.my_location, size: 18),
                          label: const Text('GPS 위치 측정'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _busyBarometer ? null : _captureBarometer,
                          icon: _busyBarometer
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2),
                                )
                              : const Icon(Icons.speed, size: 18),
                          label: const Text('기압(hPa) 측정'),
                        ),
                      ),
                    ],
                  ),
                  if (_latitude != null && _longitude != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      '• GPS: ${_latitude!.toStringAsFixed(5)}, ${_longitude!.toStringAsFixed(5)}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                  if (_pressureHpa != null) ...[
                    const SizedBox(height: 4),
                    Text(
                      '• 대기압: ${_pressureHpa!.toStringAsFixed(2)} hPa',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('저장 시 독서 기록 알림 보내기'),
              value: _sendNotificationOnSave,
              onChanged: (v) => setState(() => _sendNotificationOnSave = v),
            ),
            const SizedBox(height: 16),
            SizedBox(
              height: 50,
              child: ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor:
                      isDark ? RoyalPalette.brightGold : RoyalPalette.royalNavy,
                  foregroundColor:
                      isDark ? RoyalPalette.midnightBg : RoyalPalette.ivory,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                onPressed: _save,
                icon: const Icon(Icons.save_outlined),
                label: const Text(
                  '서재에 기록 저장',
                  style: TextStyle(
                    fontFamily: 'serif',
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
