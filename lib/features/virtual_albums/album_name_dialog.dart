import 'package:flutter/material.dart';

import '../../data/album_group_store.dart';
import '../../data/media_folder.dart';
import '../../data/virtual_album_store.dart';

/// Dialog nama album virtual (buat baru / ganti nama). Mengembalikan nama
/// yang sudah divalidasi, null bila dibatalkan atau nama tidak berubah.
Future<String?> showAlbumNameDialog(
  BuildContext context, {
  required VirtualAlbumStore store,
  VirtualAlbum? album,
}) {
  return showNameDialog(
    context,
    title: album == null ? 'Album virtual baru' : 'Ganti nama album',
    label: 'Nama album',
    initial: album?.name,
    maxLength: VirtualAlbumStore.maxNameLength,
    validate: (name) => store.validateName(name, exceptId: album?.id),
  );
}

/// Dialog nama album asli (folder perangkat di `DCIM/<Nama>/`).
Future<String?> showRealAlbumNameDialog(
  BuildContext context, {
  Iterable<String> existingNames = const [],
}) {
  return showNameDialog(
    context,
    title: 'Album baru',
    label: 'Nama folder album',
    maxLength: MediaFolder.maxNameLength,
    validate: (name) =>
        MediaFolder.validateName(name, existingNames: existingNames),
  );
}

/// Dialog nama grup album (buat baru / ganti nama).
Future<String?> showGroupNameDialog(
  BuildContext context, {
  required AlbumGroupStore store,
  AlbumGroup? group,
}) {
  return showNameDialog(
    context,
    title: group == null ? 'Grup baru' : 'Ganti nama grup',
    label: 'Nama grup',
    initial: group?.name,
    maxLength: AlbumGroupStore.maxNameLength,
    validate: (name) => store.validateName(name, exceptId: group?.id),
  );
}

/// Dialog satu kolom nama. [initial] null = buat baru (tombol "Buat"),
/// selain itu ganti nama (tombol "Simpan"; nama sama = tutup tanpa hasil).
Future<String?> showNameDialog(
  BuildContext context, {
  required String title,
  required String label,
  required int maxLength,
  required String? Function(String name) validate,
  String? initial,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _NameDialog(
      title: title,
      label: label,
      maxLength: maxLength,
      validate: validate,
      initial: initial,
    ),
  );
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({
    required this.title,
    required this.label,
    required this.maxLength,
    required this.validate,
    this.initial,
  });

  final String title;
  final String label;
  final int maxLength;
  final String? Function(String name) validate;
  final String? initial;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _input = TextEditingController(text: widget.initial ?? '')
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.initial?.length ?? 0,
    );
  String? _error;

  bool get _creating => widget.initial == null;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _input.text.trim();
    if (!_creating && name == widget.initial) {
      Navigator.pop(context);
      return;
    }
    final error = widget.validate(name);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _input,
        autofocus: true,
        maxLength: widget.maxLength,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        decoration: InputDecoration(
          labelText: widget.label,
          errorText: _error,
          errorMaxLines: 2,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Batal'),
        ),
        TextButton(
          onPressed: _submit,
          child: Text(_creating ? 'Buat' : 'Simpan'),
        ),
      ],
    );
  }
}
