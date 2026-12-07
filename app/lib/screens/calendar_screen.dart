import 'package:flutter/material.dart';
import '../database/database_helper.dart';
import '../models/case_model.dart';
import '../utils/constants.dart';
import 'case_detail_screen.dart';

class CalendarScreen extends StatefulWidget {
  final VoidCallback onDataChanged;
  const CalendarScreen({super.key, required this.onDataChanged});

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  static const List<String> _monthsHi = [
    'जनवरी', 'फ़रवरी', 'मार्च', 'अप्रैल', 'मई', 'जून',
    'जुलाई', 'अगस्त', 'सितंबर', 'अक्टूबर', 'नवंबर', 'दिसंबर',
  ];
  static const List<String> _weekdaysHi = ['सोम', 'मंगल', 'बुध', 'गुरु', 'शुक्र', 'शनि', 'रवि'];

  DateTime _focusedMonth = DateTime(DateTime.now().year, DateTime.now().month, 1);
  String _selectedYmd = AppConstants.todayYmd();
  List<CaseModel> _monthCases = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadMonth();
  }

  Future<void> _loadMonth() async {
    setState(() => _loading = true);
    final list = await DatabaseHelper.instance.getCasesByMonth(_focusedMonth.year, _focusedMonth.month);
    if (!mounted) return;
    setState(() {
      _monthCases = list;
      _loading = false;
    });
  }

  void _changeMonth(int delta) {
    setState(() {
      _focusedMonth = DateTime(_focusedMonth.year, _focusedMonth.month + delta, 1);
    });
    _loadMonth();
  }

  @override
  Widget build(BuildContext context) {
    final daysInMonth = DateTime(_focusedMonth.year, _focusedMonth.month + 1, 0).day;
    final firstWeekday = DateTime(_focusedMonth.year, _focusedMonth.month, 1).weekday; // 1=Mon..7=Sun
    final leadingEmpty = firstWeekday - 1;

    final Map<String, int> countByDate = {};
    for (final c in _monthCases) {
      countByDate[c.nextDate] = (countByDate[c.nextDate] ?? 0) + 1;
    }

    final selectedCases = _monthCases.where((c) => c.nextDate == _selectedYmd).toList();
    final todayYmd = AppConstants.todayYmd();

    return Scaffold(
      appBar: AppBar(
        title: const Text('मासिक सुनवाई कैलेंडर'),
        backgroundColor: AppConstants.primaryColor,
        foregroundColor: Colors.white,
      ),
      body: Column(
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(icon: const Icon(Icons.chevron_left), onPressed: () => _changeMonth(-1)),
                    Text(
                      '${_monthsHi[_focusedMonth.month - 1]} ${_focusedMonth.year}',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                    IconButton(icon: const Icon(Icons.chevron_right), onPressed: () => _changeMonth(1)),
                  ],
                ),
                Row(
                  children: _weekdaysHi
                      .map((w) => Expanded(
                            child: Center(
                              child: Text(w, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey.shade700)),
                            ),
                          ))
                      .toList(),
                ),
                const SizedBox(height: 6),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: leadingEmpty + daysInMonth,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 7,
                    mainAxisSpacing: 4,
                    crossAxisSpacing: 4,
                    childAspectRatio: 1.0,
                  ),
                  itemBuilder: (_, idx) {
                    if (idx < leadingEmpty) return const SizedBox.shrink();
                    final day = idx - leadingEmpty + 1;
                    final ymd = '${_focusedMonth.year}-${_focusedMonth.month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
                    final count = countByDate[ymd] ?? 0;
                    final isSelected = ymd == _selectedYmd;
                    final isToday = ymd == todayYmd;

                    return InkWell(
                      onTap: () => setState(() => _selectedYmd = ymd),
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        decoration: BoxDecoration(
                          color: isSelected
                              ? AppConstants.accentColor
                              : (isToday ? Colors.red.shade50 : Colors.grey.shade50),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isToday ? Colors.red.shade400 : Colors.grey.shade300,
                          ),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              '$day',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: isSelected ? Colors.white : Colors.black87,
                              ),
                            ),
                            if (count > 0)
                              Container(
                                margin: const EdgeInsets.only(top: 2),
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                decoration: BoxDecoration(
                                  color: isSelected ? Colors.white : Colors.red.shade600,
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  '$count',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: isSelected ? AppConstants.accentColor : Colors.white,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'दिनांक ${AppConstants.formatDisplayDate(_selectedYmd)} के मुकदमे (${selectedCases.length})',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
              ),
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : selectedCases.isEmpty
                    ? const Center(child: Text('इस तारीख़ पर कोई मुकदमा नियत नहीं है।'))
                    : ListView.builder(
                        padding: const EdgeInsets.all(10),
                        itemCount: selectedCases.length,
                        itemBuilder: (_, i) {
                          final c = selectedCases[i];
                          return Card(
                            child: ListTile(
                              title: Text(c.parties, style: const TextStyle(fontWeight: FontWeight.bold)),
                              subtitle: Text('${c.courtName} • मु.सं. ${c.mukadmaNo} • ${c.sections}'),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => CaseDetailScreen(
                                    caseItem: c,
                                    onUpdated: () {
                                      widget.onDataChanged();
                                      _loadMonth();
                                    },
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
