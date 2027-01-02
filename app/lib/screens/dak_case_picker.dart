part of 'dak_form_screen.dart';

class _DakCasePicker extends StatefulWidget {
  const _DakCasePicker({required this.dak});
  final DakRecord dak;
  @override
  State<_DakCasePicker> createState() => _DakCasePickerState();
}

class _DakCasePickerState extends State<_DakCasePicker> {
  final _query = TextEditingController();
  List<CaseModel> _cases = [];
  bool _busy = false, _failed = false;
  int _request = 0;
  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final request = ++_request;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final cases = await DatabaseHelper.instance.getFilteredCases(
        query: _query.text,
        smartSearch: true,
      );
      final ranked = [...cases];
      ranked.sort((a, b) {
        final score = DakIdentity.caseScore(widget.dak, b).compareTo(DakIdentity.caseScore(widget.dak, a));
        return score != 0 ? score : a.nextDate.compareTo(b.nextDate);
      });
      if (mounted && request == _request)
        setState(() {
          _cases = ranked;
          _busy = false;
        });
    } catch (_) {
      if (mounted && request == _request)
        setState(() {
          _busy = false;
          _failed = true;
        });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('मुकदमा चुनें')),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: TextField(
            controller: _query,
            decoration: InputDecoration(
              labelText: 'मुकदमा / अपराध संख्या या नाम',
              suffixIcon: IconButton(
                tooltip: 'खोजें',
                onPressed: _search,
                icon: const Icon(Icons.search),
              ),
            ),
            onSubmitted: (_) => _search(),
          ),
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_failed)
          TextButton(
            onPressed: _search,
            child: const Text('खोज नहीं हुई। दोबारा प्रयास करें'),
          ),
        if (!_busy && !_failed && _cases.isEmpty)
          const Text('कोई सक्रिय मुकदमा नहीं मिला।'),
        Expanded(
          child: ListView.builder(
            itemCount: _cases.length,
            itemBuilder: (ctx, index) {
              final item = _cases[index];
              return ListTile(
                title: Text('${item.mukadmaNo} • ${item.parties}'),
                subtitle: Text(
                  '${item.courtName} • अपराध ${DakIdentity.caseCrime(item).isEmpty ? item.crimeNo : DakIdentity.caseCrime(item)}'
                  '${item.thana.isEmpty ? '' : ' • थाना ${item.thana}'}'
                  '${DakIdentity.caseScore(widget.dak,item) > 0 ? '\nसंभावित मिलान — जाँचें' : ''}',
                ),
                onTap: _busy || _failed ? null : () async {
                  if (await confirmDakAction(context, title: 'इस मुकदमे से लिंक करें?',
                    message: '${item.mukadmaNo} • ${item.parties}\n${item.courtName} • ${item.thana}\nकेवल लिंक बनेगा; मुकदमे की जानकारी या तारीख नहीं बदलेगी।',
                    action: 'लिंक करें') && context.mounted) Navigator.pop(context, item);
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}
