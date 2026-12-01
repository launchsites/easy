import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../storage/attachment_store.dart';
import 'note_images.dart';
import 'note_model.dart';

final class NotePhotoActionFailure implements Exception {
  const NotePhotoActionFailure(this.message);

  final String message;
}

class NotePhotosDialog extends StatefulWidget {
  const NotePhotosDialog({
    required this.note,
    required this.onAdd,
    required this.onRemove,
    required this.onRead,
    required this.onSave,
    super.key,
  });

  final NoteItem note;
  final Future<NoteItem?> Function()? onAdd;
  final Future<NoteItem> Function(AttachmentRef) onRemove;
  final Future<StoredAttachment> Function(AttachmentRef) onRead;
  final Future<void> Function(StoredAttachment) onSave;

  @override
  State<NotePhotosDialog> createState() => _NotePhotosDialogState();
}

class _NotePhotosDialogState extends State<NotePhotosDialog> {
  late List<AttachmentRef> _images = widget.note.images;
  bool _working = false;
  String? _message;

  Future<T?> _run<T>(Future<T> Function() action) async {
    if (_working) return null;
    setState(() {
      _working = true;
      _message = null;
    });
    try {
      return await action();
    } on NotePhotoActionFailure catch (error) {
      if (mounted) setState(() => _message = error.message);
    } on Object {
      if (mounted) {
        setState(() => _message = 'The photo action could not be completed.');
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
    return null;
  }

  Future<void> _add() => _run(() async {
    final note = await widget.onAdd!();
    if (mounted && note != null) setState(() => _images = note.images);
  });

  Future<void> _remove(AttachmentRef image) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('Remove photo from this note?'),
        content: const Text('The original can remain in history and backups.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove photo'),
          ),
        ],
      ),
    );
    if (!mounted || approved != true) return;
    final note = await _run(() => widget.onRemove(image));
    if (mounted && note != null) setState(() => _images = note.images);
  }

  Future<void> _view(AttachmentRef image, int position) async {
    final original = await _run(() => widget.onRead(image));
    if (!mounted || original == null) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _NotePhotoPreview(
        title: 'Photo ${position + 1}',
        original: original,
        save: () => widget.onSave(original),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_working,
      child: AlertDialog(
        scrollable: true,
        title: const Text('Note photos'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_images.isEmpty) const Text('No photos attached.'),
              for (final (position, image) in _images.indexed)
                Row(
                  children: [
                    Expanded(
                      child: TextButton.icon(
                        onPressed: _working
                            ? null
                            : () => _view(image, position),
                        icon: const Icon(Icons.image_outlined),
                        label: Text('View photo ${position + 1}'),
                        style: TextButton.styleFrom(
                          alignment: AlignmentDirectional.centerStart,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove photo ${position + 1}',
                      onPressed: _working ? null : () => _remove(image),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
              if (widget.onAdd == null)
                const Text('Photo storage is unavailable on this device.')
              else if (_images.length >= noteImageLimit)
                const Text('This note has the maximum number of photos.'),
              if (_working) const LinearProgressIndicator(minHeight: 2),
              if (_message case final message?)
                Semantics(liveRegion: true, child: Text(message)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _working ? null : () => Navigator.pop(context),
            child: const Text('Close'),
          ),
          if (widget.onAdd != null)
            FilledButton.tonalIcon(
              onPressed: _working || _images.length >= noteImageLimit
                  ? null
                  : _add,
              icon: const Icon(Icons.add_photo_alternate_outlined),
              label: const Text('Attach photo'),
            ),
        ],
      ),
    );
  }
}

class _NotePhotoPreview extends StatefulWidget {
  const _NotePhotoPreview({
    required this.title,
    required this.original,
    required this.save,
  });

  final String title;
  final StoredAttachment original;
  final Future<void> Function() save;

  @override
  State<_NotePhotoPreview> createState() => _NotePhotoPreviewState();
}

class _NotePhotoPreviewState extends State<_NotePhotoPreview> {
  late final _image = ResizeImage(
    MemoryImage(widget.original.bytes),
    width: 1600,
    height: 1600,
    policy: ResizeImagePolicy.fit,
  );
  bool _saving = false;
  bool _failed = false;

  @override
  void dispose() {
    unawaited(_image.evict());
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _failed = false;
    });
    try {
      await widget.save();
    } on Object {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(widget.title),
      content: Column(
        children: [
          SizedBox(
            width: 580,
            height: 380,
            child: Image(
              image: _image,
              semanticLabel: widget.title,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const Center(
                child: Text('This photo format cannot be previewed here.'),
              ),
            ),
          ),
          if (_failed)
            Semantics(
              liveRegion: true,
              child: const Text('The original could not be saved.'),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        FilledButton.tonal(
          onPressed: _saving ? null : _save,
          child: const Text('Save original'),
        ),
      ],
    );
  }
}
