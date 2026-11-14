import 'package:flutter/material.dart';

import '../../data/virtual_album_store.dart';

/// Dialog nama album virtual (buat baru / ganti nama). Mengembalikan nama
/// yang sudah divalidasi, null bila dibatalkan atau nama tidak berubah.
Future<String?> showAlbumNameDialog(
  BuildContext context, {
  required VirtualAlbumStore store,
  VirtualAlbum? album,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _AlbumNameDialog(store: store, album: album),
  );
}

class _AlbumNameDialog extends StatefulWidget {
  const _AlbumNameDialog({required this.store, this.album});

  final VirtualAlbumStore store;

  /// null = buat album baru.
  final VirtualAlbum? album;

  @override
  State<_AlbumNameDialog> createState() => _AlbumNameDialogState();
}

class _AlbumNameDialogState extends State<_AlbumNameDialog> {
  late final _input = TextEditingController(text: widget.album?.name ?? '')
    ..selection = TextSelection(
      baseOffset: 0,
      extentOffset: widget.album?.name.length ?? 0,
    );
  String? _error;

  bool get _creating => widget.album == null;

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _input.text.trim();
    if (!_creating && name == widget.album!.name) {
      Navigator.pop(context);
      return;
    }
    final error = widget.store.validateName(name, exceptId: widget.album?.id);
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(_creating ? 'Album baru' : 'Ganti nama album'),
      content: TextField(
        controller: _input,
        autofocus: true,
        maxLength: VirtualAlbumStore.maxNameLength,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
        onSubmitted: (_) => _submit(),
        onChanged: (_) {
          if (_error != null) setState(() => _error = null);
        },
        decoration: InputDecoration(
          labelText: 'Nama album',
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
