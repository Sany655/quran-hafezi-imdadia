import 'package:flutter/material.dart';

class QuranPagesScreen extends StatefulWidget {
  const QuranPagesScreen({super.key});

  static const int pageCount = 612;

  @override
  State<QuranPagesScreen> createState() => _QuranPagesScreenState();
}

class _QuranPagesScreenState extends State<QuranPagesScreen> {
  final PageController _pageController = PageController();
  int _currentPage = 1;

  void _goToPage(int pageNumber) {
    if (pageNumber < 1 || pageNumber > QuranPagesScreen.pageCount) return;

    _pageController.animateToPage(
      pageNumber - 1,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  int? _parsePageNumber(String value) {
    final normalized = value.trim().replaceAllMapped(
      RegExp('[০-৯]'),
      (match) => '${match[0]!.codeUnitAt(0) - 0x09E6}',
    );
    final pageNumber = int.tryParse(normalized);
    if (pageNumber == null ||
        pageNumber < 1 ||
        pageNumber > QuranPagesScreen.pageCount) {
      return null;
    }
    return pageNumber;
  }

  String _toBengaliDigits(int number) {
    return number.toString().replaceAllMapped(
          RegExp('[0-9]'),
          (match) => String.fromCharCode(match[0]!.codeUnitAt(0) + 0x09E6 - 0x30),
        );
  }

  Future<void> _showPagePicker() async {
    final controller = TextEditingController(text: '$_currentPage');
    final pageNumber = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('পৃষ্ঠা নম্বরে যান'),
        content: TextField(
          key: const Key('pageNumberInput'),
          controller: controller,
          keyboardType: TextInputType.number,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'পৃষ্ঠা (১–৬১২)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('বাতিল'),
          ),
          FilledButton(
            key: const Key('goToPageButton'),
            onPressed: () {
              final parsedPage = _parsePageNumber(controller.text);
              if (parsedPage != null) {
                Navigator.pop(context, parsedPage);
              }
            },
            child: const Text('যান'),
          ),
        ],
      ),
    );
    controller.dispose();

    if (pageNumber != null) _goToPage(pageNumber);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F5132),
        foregroundColor: Colors.white,
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('আল-কুরআন হাফেজী', style: TextStyle(fontSize: 17)),
            Text(
              'শুধু মুশাফের পৃষ্ঠা • অনুবাদ ও তাফসীর নেই',
              style: TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
      ),
      body: Directionality(
        textDirection: TextDirection.rtl,
        child: PageView.builder(
          controller: _pageController,
          itemCount: QuranPagesScreen.pageCount,
          onPageChanged: (index) => setState(() => _currentPage = index + 1),
          itemBuilder: (context, index) {
            final pageNumber = index + 1;
            final assetPath =
                'assets/pages/page_${pageNumber.toString().padLeft(3, '0')}.jpg';
            return InteractiveViewer(
              minScale: 1,
              maxScale: 3.5,
              child: Center(
                child: Image.asset(
                  assetPath,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  errorBuilder: (context, error, stackTrace) => Center(
                    child: Text(
                      'পৃষ্ঠা ${_toBengaliDigits(pageNumber)} লোড করা যায়নি',
                      textDirection: TextDirection.ltr,
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          color: const Color(0xFF0F5132),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                tooltip: 'আগের পৃষ্ঠা',
                color: Colors.white,
                onPressed: _currentPage > 1 ? () => _goToPage(_currentPage - 1) : null,
                icon: const Icon(Icons.chevron_right),
              ),
              TextButton(
                key: const Key('jumpPageButton'),
                onPressed: _showPagePicker,
                child: Text(
                  'পৃষ্ঠা ${_toBengaliDigits(_currentPage)} / ৬১২',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'পরের পৃষ্ঠা',
                color: Colors.white,
                onPressed: _currentPage < QuranPagesScreen.pageCount
                    ? () => _goToPage(_currentPage + 1)
                    : null,
                icon: const Icon(Icons.chevron_left),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
