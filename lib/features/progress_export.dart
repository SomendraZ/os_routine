import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../state/application_sync.dart';
import 'progress_delivery.dart'
    if (dart.library.js_interop) 'progress_delivery_web.dart';

Future<void> openProgressExport(BuildContext context, ApplicationSync sync) =>
    showDialog<void>(
      context: context,
      builder: (_) => _ProgressExportDialog(sync),
    );

class _ProgressExportDialog extends StatefulWidget {
  const _ProgressExportDialog(this.sync);
  final ApplicationSync sync;

  @override
  State<_ProgressExportDialog> createState() => _ProgressExportDialogState();
}

class _ProgressExportDialogState extends State<_ProgressExportDialog> {
  ProgressExport _selection = ProgressExport.complete;
  bool _busy = false;
  String? _error;

  Future<void> _export() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final data = widget.sync.export(_selection);
      final json = const JsonEncoder.withIndent('  ').convert(data);
      final feedback = await deliverProgress(
        Uint8List.fromList(utf8.encode(json)),
        'routineos_${_selection.type}.json',
      );
      if (!mounted || feedback == null) return;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      messenger.showSnackBar(SnackBar(content: Text(feedback)));
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is StateError
              ? error.message.toString()
              : 'The JSON file could not be exported. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: AlertDialog(
      title: const Text('Export progress data'),
      scrollable: true,
      content: SizedBox(
        width: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Choose which progress data you want to export.'),
            RadioGroup<ProgressExport>(
              groupValue: _selection,
              onChanged: (value) {
                if (value != null && !_busy) setState(() => _selection = value);
              },
              child: Column(
                children: [
                  for (final entry in ProgressExport.values)
                    RadioListTile<ProgressExport>(
                      contentPadding: EdgeInsets.zero,
                      value: entry,
                      enabled: !_busy,
                      title: Text(entry.label),
                      subtitle: Text(entry.description),
                    ),
                ],
              ),
            ),
            const Text('Format: JSON'),
            if (_error case final error?)
              Text(
                error,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _export,
          child: _busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Export'),
        ),
      ],
    ),
  );
}
