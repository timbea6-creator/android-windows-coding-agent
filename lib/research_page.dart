import 'package:material_ui/material_ui.dart';

import 'learning_store.dart';
import 'research_service.dart';

typedef ResearchAction =
    Future<String> Function(String question, List<ResearchSource> sources);

class ResearchPage extends StatefulWidget {
  const ResearchPage({
    required this.store,
    required this.onResearch,
    super.key,
  });

  final LearningStore store;
  final ResearchAction onResearch;

  @override
  State<ResearchPage> createState() => _ResearchPageState();
}

class _ResearchPageState extends State<ResearchPage> {
  final _urlsController = TextEditingController();
  final _questionController = TextEditingController();
  final _transcriptController = TextEditingController();
  final _researchService = ResearchService();
  List<ResearchSource> _sources = [];
  String? _summary;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _urlsController.dispose();
    _questionController.dispose();
    _transcriptController.dispose();
    _researchService.close();
    super.dispose();
  }

  Future<void> _research() async {
    final question = _questionController.text.trim();
    final urls = _urlsController.text
        .split(RegExp(r'[\r\n]+'))
        .map((url) => url.trim())
        .where((url) => url.isNotEmpty)
        .toList();
    if (question.isEmpty || urls.isEmpty) {
      _showError('Enter a research question and at least one source URL.');
      return;
    }
    if (urls.length > 3) {
      _showError('Research is limited to three URLs per request.');
      return;
    }

    setState(() {
      _busy = true;
      _error = null;
      _summary = null;
      _sources = [];
    });
    try {
      final sources = <ResearchSource>[];
      for (final url in urls) {
        sources.add(
          await _researchService.fetch(
            Uri.parse(url),
            manualTranscript: _transcriptController.text,
          ),
        );
      }
      final summary = await widget.onResearch(question, sources);
      if (!mounted) return;
      setState(() {
        _sources = sources;
        _summary = summary;
      });
      final record = LearningRecord(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        kind: 'research',
        createdAt: DateTime.now(),
        prompt: question,
        response: summary,
        sources: [
          for (final source in sources)
            {'title': source.title, 'url': source.url.toString()},
        ],
      );
      try {
        await widget.store.add(record);
      } catch (error) {
        _showError('Research succeeded, but could not save it to memory: $error');
      }
    } catch (error) {
      _showError('Research failed: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showError(String message) {
    if (mounted) setState(() => _error = message);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: ListView(
        children: [
          const Text(
            'Paste up to three documentation, web-page, or YouTube URLs. '
            'The page text and your question are sent to the selected model '
            'endpoint for a cited summary. No search is performed.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _urlsController,
            enabled: !_busy,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Source URLs (one per line)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _questionController,
            enabled: !_busy,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'What should the agent research?',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _transcriptController,
            enabled: !_busy,
            minLines: 2,
            maxLines: 5,
            decoration: const InputDecoration(
              labelText: 'Optional video transcript fallback',
              hintText: 'Used when a YouTube video has no publicly available captions',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: _busy ? null : _research,
              icon: _busy
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.travel_explore),
              label: Text(_busy ? 'Researching…' : 'Research sources'),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (_summary != null) ...[
            const Divider(height: 32),
            Text('Summary', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            SelectableText(_summary!),
            const SizedBox(height: 16),
            Text('Sources', style: Theme.of(context).textTheme.titleMedium),
            for (var index = 0; index < _sources.length; index++)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(child: Text('${index + 1}')),
                title: Text(_sources[index].title),
                subtitle: SelectableText(_sources[index].url.toString()),
              ),
          ],
        ],
      ),
    );
  }
}
