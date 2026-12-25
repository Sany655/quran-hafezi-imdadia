import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:share_plus/share_plus.dart';
import '../database/quran_db_helper.dart';
import '../models/juz.dart';
import '../models/surah.dart';
import '../utils/juz_page_navigation.dart';
import 'study_sheet.dart';
import 'search_screen.dart';

class MushafViewScreen extends StatefulWidget {
  final int initialPage;

  const MushafViewScreen({super.key, required this.initialPage});

  @override
  State<MushafViewScreen> createState() => _MushafViewScreenState();
}

class _MushafViewScreenState extends State<MushafViewScreen> {
  late PageController _pageController;
  late int _currentPage;
  bool _isUiVisible = true;
  bool _isBookmarked = false;
  List<Surah> _surahs = [];
  List<Juz> _juzList = [];

  @override
  void initState() {
    super.initState();
    _currentPage = widget.initialPage;
    _pageController = PageController(initialPage: _currentPage - 1);
    _loadSurahs();
    _loadJuz();
    _checkBookmarkStatus();
    _saveCurrentLastRead();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _precacheAdjacentPages(_currentPage);
    });
  }

  /// Pre-caches 2 pages ahead and 2 pages behind (images + DB ayahs) so
  /// rapid sliding and study-sheet opening never hang or stutter.
  Future<void> _precacheAdjacentPages(int centerPage) async {
    if (!mounted) return;
    // Prefetch DB ayah/translation/WBW data for ±2 pages
    QuranDbHelper.instance.prefetchAdjacentPages(centerPage, radius: 2);

    // Pre-decode scan images in priority order: ±1 first, then ±2
    for (final offset in [1, -1, 2, -2]) {
      final p = centerPage + offset;
      if (p < 1 || p > 612 || !mounted) continue;
      final fileName = 'assets/pages/page_${p.toString().padLeft(3, '0')}.jpg';
      try {
        await precacheImage(AssetImage(fileName), context);
      } catch (_) {}
    }
  }

  void _loadSurahs() async {
    final list = await QuranDbHelper.instance.getAllSurahs();
    if (mounted) {
      setState(() {
        _surahs = list;
      });
      _saveCurrentLastRead();
    }
  }

  Future<void> _loadJuz() async {
    final list = await QuranDbHelper.instance.getAllJuz();
    if (mounted) {
      setState(() {
        _juzList = list;
      });
    }
  }

  void _checkBookmarkStatus() async {
    final status = await QuranDbHelper.instance.isBookmarked(_currentPage);
    if (mounted) {
      setState(() {
        _isBookmarked = status;
      });
    }
  }

  void _saveCurrentLastRead() async {
    final s = _getCurrentSurah(_currentPage);
    final sname = s?.nameBn ?? 'সূরা';
    await QuranDbHelper.instance.saveLastRead(_currentPage, sname);
  }

  Surah? _getCurrentSurah(int page) {
    if (_surahs.isEmpty) return null;
    Surah current = _surahs.first;
    for (var s in _surahs) {
      if (page >= s.startPage) {
        current = s;
      } else {
        break;
      }
    }
    return current;
  }

  int _getCurrentJuz(int page) {
    return JuzPageNavigation.juzForGlobalPage(_juzList, page) ?? 1;
  }

  void _goToPage(int pageNumber) {
    if (pageNumber >= 1 && pageNumber <= 612) {
      _pageController.jumpToPage(pageNumber - 1);
      setState(() {
        _currentPage = pageNumber;
      });
      _checkBookmarkStatus();
      _saveCurrentLastRead();
      _precacheAdjacentPages(pageNumber);
    }
  }

  void _openStudySheet() {
    final surah = _getCurrentSurah(_currentPage);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) {
        return DraggableScrollableSheet(
          initialChildSize: 0.70,
          maxChildSize: 0.95,
          minChildSize: 0.35,
          builder: (ctx, scrollController) => StudySheet(
            pageNumber: _currentPage,
            surah: surah,
            scrollController: scrollController,
          ),
        );
      },
    );
  }

  Future<void> _showJumpDialog() async {
    if (_juzList.isEmpty) await _loadJuz();
    if (!mounted) return;

    final globalPageController = TextEditingController(text: '$_currentPage');
    final juzPageController = TextEditingController();
    var selectedJuz =
        JuzPageNavigation.juzForGlobalPage(_juzList, _currentPage) ??
        (_juzList.isEmpty ? 1 : _juzList.first.id);
    int? currentJuzStartPage;
    for (final juz in _juzList) {
      if (juz.id == selectedJuz) {
        currentJuzStartPage = juz.startPage;
        break;
      }
    }
    final currentJuzPage = currentJuzStartPage == null
        ? 1
        : _currentPage - currentJuzStartPage + 1;
    juzPageController.text = currentJuzPage < 1 ? '1' : '$currentJuzPage';
    var mode = 'global';
    String? errorMessage;

    final targetPage = await showDialog<int>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final pageCount = JuzPageNavigation.pageCountForJuz(
            _juzList,
            selectedJuz,
          );
          return AlertDialog(
            scrollable: true,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            title: Text(
              'পৃষ্ঠা বা পারায় যান',
              style: GoogleFonts.notoSansBengali(
                fontWeight: FontWeight.bold,
                fontSize: 18,
              ),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  value: mode,
                  decoration: InputDecoration(
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    labelText: 'যাওয়ার ধরন',
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'global',
                      child: Text(
                        'সরাসরি পৃষ্ঠা',
                        style: GoogleFonts.notoSansBengali(),
                      ),
                    ),
                    if (_juzList.isNotEmpty)
                      DropdownMenuItem(
                        value: 'juz',
                        child: Text(
                          'পারা ও পৃষ্ঠার ক্রম',
                          style: GoogleFonts.notoSansBengali(),
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setDialogState(() {
                      mode = value;
                      errorMessage = null;
                    });
                  },
                ),
                const SizedBox(height: 10),
                if (mode == 'global') ...[
                  TextField(
                    controller: globalPageController,
                    keyboardType: TextInputType.number,
                    autofocus: true,
                    decoration: InputDecoration(
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      labelText: 'পৃষ্ঠা নম্বর',
                      hintText: '১-৬১২',
                    ),
                  ),
                ] else ...[
                  DropdownButtonFormField<int>(
                    value: selectedJuz,
                    isExpanded: true,
                    decoration: InputDecoration(
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      labelText: 'পারা',
                    ),
                    items: _juzList
                        .map(
                          (juz) => DropdownMenuItem(
                            value: juz.id,
                            child: Text(
                              'পারা ${juz.id} (${juz.nameBn})',
                              style: GoogleFonts.notoSansBengali(),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value == null) return;
                      setDialogState(() {
                        selectedJuz = value;
                        juzPageController.text = '1';
                        errorMessage = null;
                      });
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: juzPageController,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      labelText: 'পারার মধ্যে পৃষ্ঠা',
                      hintText: pageCount == null ? null : '১-$pageCount',
                    ),
                    onChanged: (_) {
                      if (errorMessage != null) {
                        setDialogState(() {
                          errorMessage = null;
                        });
                      }
                    },
                  ),
                  if (pageCount == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        'এই পারার পৃষ্ঠা-সীমা নির্ধারণ করা যাচ্ছে না।',
                        style: GoogleFonts.notoSansBengali(
                          color: Theme.of(ctx).colorScheme.error,
                          fontSize: 12,
                        ),
                      ),
                    ),
                ],
                if (_juzList.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'পারা-ভিত্তিক নেভিগেশন তথ্য পাওয়া যায়নি।',
                      style: GoogleFonts.notoSansBengali(
                        color: Theme.of(ctx).colorScheme.error,
                        fontSize: 12,
                      ),
                    ),
                  ),
                if (errorMessage != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      errorMessage!,
                      style: GoogleFonts.notoSansBengali(
                        color: Theme.of(ctx).colorScheme.error,
                        fontSize: 12,
                      ),
                    ),
                  ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(
                  'বাতিল',
                  style: GoogleFonts.notoSansBengali(color: Colors.grey[700]),
                ),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0F5132),
                  foregroundColor: Colors.white,
                ),
                onPressed: () {
                  final page = mode == 'global'
                      ? JuzPageNavigation.parsePositiveInteger(
                          globalPageController.text,
                        )
                      : JuzPageNavigation.globalPageForJuzPage(
                          juzList: _juzList,
                          juzId: selectedJuz,
                          pageWithinJuz:
                              JuzPageNavigation.parsePositiveInteger(
                                juzPageController.text,
                              ) ??
                              0,
                        );
                  if (page != null && page <= JuzPageNavigation.totalPages) {
                    Navigator.pop(ctx, page);
                  } else {
                    setDialogState(() {
                      errorMessage = mode == 'global'
                          ? 'পৃষ্ঠা নম্বর ১ থেকে ৬১২ এর মধ্যে দিন।'
                          : 'নির্বাচিত পারার পৃষ্ঠা-সীমার মধ্যে নম্বর দিন।';
                    });
                  }
                },
                child: Text('যান', style: GoogleFonts.notoSansBengali()),
              ),
            ],
          );
        },
      ),
    );
    globalPageController.dispose();
    juzPageController.dispose();
    if (targetPage != null) _goToPage(targetPage);
  }

  void _promptBookmarkDialog() {
    final s = _getCurrentSurah(_currentPage);
    final sname = s?.nameBn ?? 'সূরা';
    final juzNum = _getCurrentJuz(_currentPage);

    if (_isBookmarked) {
      // Prompt to Remove
      showDialog(
        context: context,
        builder: (ctx) {
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.bookmark_remove, color: Colors.redAccent),
                const SizedBox(width: 8),
                Text(
                  'বুকমার্ক অপসারণ',
                  style: GoogleFonts.notoSansBengali(fontWeight: FontWeight.bold, fontSize: 18),
                ),
              ],
            ),
            content: Text(
              'আপনি কি পৃষ্ঠা $_currentPage ($sname) বুকমার্ক থেকে অপসারণ করতে চান?',
              style: GoogleFonts.notoSansBengali(fontSize: 15, height: 1.5),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('না', style: GoogleFonts.notoSansBengali(color: Colors.grey[700])),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.redAccent,
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  Navigator.pop(ctx);
                  await QuranDbHelper.instance.removeBookmark(_currentPage);
                  setState(() {
                    _isBookmarked = false;
                  });
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('পৃষ্ঠা $_currentPage বুকমার্ক মুছে ফেলা হয়েছে', style: GoogleFonts.notoSansBengali()),
                        duration: const Duration(seconds: 2),
                      ),
                    );
                  }
                },
                child: Text('হ্যাঁ, মুছুন', style: GoogleFonts.notoSansBengali()),
              ),
            ],
          );
        },
      );
    } else {
      // Prompt to Add
      showDialog(
        context: context,
        builder: (ctx) {
          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Row(
              children: [
                const Icon(Icons.bookmark_add, color: Color(0xFFD4AF37)),
                const SizedBox(width: 8),
                Text(
                  'বুকমার্ক সংরক্ষণ',
                  style: GoogleFonts.notoSansBengali(fontWeight: FontWeight.bold, fontSize: 18),
                ),
              ],
            ),
            content: Text(
              'আপনি কি পৃষ্ঠা $_currentPage ($sname) বুকমার্ক হিসেবে সংরক্ষণ করতে চান?',
              style: GoogleFonts.notoSansBengali(fontSize: 15, height: 1.5),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('না', style: GoogleFonts.notoSansBengali(color: Colors.grey[700])),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0F5132),
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  Navigator.pop(ctx);
                  await QuranDbHelper.instance.addBookmark(_currentPage, sname, juzNum);
                  setState(() {
                    _isBookmarked = true;
                  });
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: const Color(0xFF0F5132),
                        content: Text('পৃষ্ঠা $_currentPage বুকমার্ক সংরক্ষণ করা হয়েছে', style: GoogleFonts.notoSansBengali()),
                        duration: const Duration(seconds: 2),
                      ),
                    );
                  }
                },
                child: Text('হ্যাঁ, সংরক্ষণ করুন', style: GoogleFonts.notoSansBengali()),
              ),
            ],
          );
        },
      );
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentSurah = _getCurrentSurah(_currentPage);

    return Scaffold(
      backgroundColor: const Color(0xFFFBF8EE), // Authentic Quran Parchment tone
      appBar: _isUiVisible
          ? AppBar(
              backgroundColor: const Color(0xFF0F5132),
              foregroundColor: Colors.white,
              elevation: 0,
              leading: IconButton(
                icon: const Icon(Icons.arrow_back),
                tooltip: 'সূচীপত্র',
                onPressed: () => Navigator.pop(context),
              ),
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    currentSurah?.nameBn ?? 'হাফেজী কুরআন',
                    style: GoogleFonts.notoSansBengali(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                  Text(
                    'পৃষ্ঠা: $_currentPage / ৬১২',
                    style: GoogleFonts.notoSansBengali(fontSize: 12, color: Colors.white70),
                  ),
                ],
              ),
              actions: [
                IconButton(
                  icon: Icon(
                    _isBookmarked ? Icons.bookmark : Icons.bookmark_border,
                    color: _isBookmarked ? const Color(0xFFD4AF37) : Colors.white,
                  ),
                  tooltip: _isBookmarked ? 'বুকমার্ক সরানো' : 'বুকমার্ক করা',
                  onPressed: _promptBookmarkDialog,
                ),
                IconButton(
                  icon: const Icon(Icons.share),
                  tooltip: 'পৃষ্ঠা শেয়ার করুন',
                  onPressed: () {
                    final s = _getCurrentSurah(_currentPage);
                    final sname = s?.nameBn ?? 'সূরা';
                    final juzNum = _getCurrentJuz(_currentPage);
                    final text = '📖 আল-কুরআন\n'
                        '• পৃষ্ঠা: ' + _currentPage.toString() + '\n'
                        '• পারা: ' + juzNum.toString() + '\n'
                        '• সূরা: ' + sname + '\n\n'
                        'আল-কুরআন';
                    Share.share(text);
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.search),
                  tooltip: 'অনুসন্ধান',
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => SearchScreen(
                          onResultSelected: (sid, aid) async {
                            final ayahPage = await QuranDbHelper.instance.getPageForAyah(sid, aid);
                            if (!mounted) return;
                            if (ayahPage != null) {
                              _goToPage(ayahPage);
                            } else {
                              final s = _surahs.firstWhere((e) => e.id == sid);
                              _goToPage(s.startPage);
                            }
                          },
                        ),
                      ),
                    );
                  },
                ),
              ],
            )
          : null,
      body: GestureDetector(
        onTap: () {
          setState(() {
            _isUiVisible = !_isUiVisible;
          });
        },
        onLongPress: _promptBookmarkDialog,
        child: Stack(
          children: [
            Directionality(
              textDirection: TextDirection.rtl, // Authentic Right-to-Left Quran pagination
              child: PageView.builder(
                controller: _pageController,
                itemCount: 612,
                allowImplicitScrolling: true,
                onPageChanged: (index) {
                  final newPage = index + 1;
                  setState(() {
                    _currentPage = newPage;
                  });
                  _checkBookmarkStatus();
                  _saveCurrentLastRead();
                  _precacheAdjacentPages(newPage);
                },
                itemBuilder: (context, index) {
                  final pageNum = index + 1;
                  final fileName = 'assets/pages/page_${pageNum.toString().padLeft(3, '0')}.jpg';

                  return InteractiveViewer(
                    minScale: 1.0,
                    maxScale: 3.5,
                    child: Center(
                      child: Image.asset(
                        fileName,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        errorBuilder: (_, __, ___) => Center(
                          child: Text('পৃষ্ঠা $pageNum লোড করা যায়নি'),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            // Gold Bookmark Ribbon Indicator when bookmarked
            if (_isBookmarked)
              Positioned(
                top: 0,
                left: 16,
                child: Container(
                  width: 32,
                  height: 44,
                  decoration: const BoxDecoration(
                    color: Color(0xFFD4AF37),
                    borderRadius: BorderRadius.vertical(bottom: Radius.circular(6)),
                    boxShadow: [
                      BoxShadow(color: Colors.black26, blurRadius: 4, offset: Offset(0, 2)),
                    ],
                  ),
                  child: const Icon(Icons.bookmark, color: Colors.white, size: 20),
                ),
              ),
          ],
        ),
      ),
      bottomNavigationBar: _isUiVisible
          ? Container(
              color: const Color(0xFF0F5132),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: SafeArea(
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'পারা ${_getCurrentJuz(_currentPage)}',
                      style: GoogleFonts.notoSansBengali(color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: const Color(0xFF0F5132),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                      ),
                      icon: const Icon(Icons.pin_drop, size: 18),
                      label: Text(
                        'পৃষ্ঠা: $_currentPage',
                        style: GoogleFonts.notoSansBengali(fontWeight: FontWeight.bold),
                      ),
                      onPressed: _showJumpDialog,
                    ),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFD4AF37), // Islamic Gold
                        foregroundColor: Colors.black87,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                      ),
                      icon: const Icon(Icons.translate),
                      label: Text(
                        'অনুবাদ ও তাফসীর',
                        style: GoogleFonts.notoSansBengali(fontWeight: FontWeight.bold),
                      ),
                      onPressed: _openStudySheet,
                    ),
                  ],
                ),
              ),
            )
          : null,
    );
  }
}
