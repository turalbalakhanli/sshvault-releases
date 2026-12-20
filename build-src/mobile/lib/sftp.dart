import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'main.dart' show acc, mute, toast, promptText, confirm;
import 'ssh.dart';
import 'sync.dart';
import 'i18n.dart';

String fmtSize(int n) => n < 1024 ? '$n B' : n < 1048576 ? '${(n / 1024).toStringAsFixed(1)} KB' : n < 1073741824 ? '${(n / 1048576).toStringAsFixed(1)} MB' : '${(n / 1073741824).toStringAsFixed(2)} GB';

class SftpScreen extends StatefulWidget {
  final Item host;
  const SftpScreen({super.key, required this.host});
  @override
  State<SftpScreen> createState() => _SftpState();
}

class _SftpState extends State<SftpScreen> {
  SSHClient? client;
  SftpClient? sftp;
  String cwd = '';
  List<SftpName> files = [];
  String? err;
  String busy = 'Qoşulur…';
  String logId = '';

  @override
  void initState() {
    super.initState();
    _connect();
  }

  @override
  void dispose() {
    Logs.end(logId);
    try { sftp?.close(); client?.close(); } catch (_) {}
    super.dispose();
  }

  Future<void> _connect() async {
    final h = VaultStore.instance?.resolve(widget.host) ?? widget.host.d;
    try {
      client = await connectClient(h);
      sftp = await client!.sftp();
      cwd = await sftp!.absolute('.');
      logId = await Logs.start('sftp', widget.host.title, hostId: widget.host.id, user: '${h['username']}', detail: '${h['username']}@${h['host']}:${hostPort(h)}');
      await _load();
    } catch (e) {
      Logs.start('sftp', widget.host.title, hostId: widget.host.id, user: '${h['username']}', error: '$e');
      if (mounted) setState(() { err = tr('Qoşulmaq olmadı: $e'); busy = ''; });
    }
  }

  String _join(String name) => cwd.endsWith('/') ? '$cwd$name' : '$cwd/$name';

  Future<void> _load() async {
    setState(() => busy = tr('Yüklənir…'));
    try {
      final l = (await sftp!.listdir(cwd)).where((f) => f.filename != '.' && f.filename != '..').toList();
      l.sort((a, b) => a.attr.isDirectory != b.attr.isDirectory ? (a.attr.isDirectory ? -1 : 1) : a.filename.toLowerCase().compareTo(b.filename.toLowerCase()));
      if (mounted) setState(() { files = l; err = null; busy = ''; });
    } catch (e) {
      if (mounted) setState(() { err = '$e'; busy = ''; });
    }
  }

  void _up() {
    if (cwd == '/' || cwd.isEmpty) return;
    final i = cwd.lastIndexOf('/');
    cwd = i <= 0 ? '/' : cwd.substring(0, i);
    _load();
  }

  Future<void> _download(SftpName f) async {
    setState(() => busy = 'Endirilir: ${f.filename}…');
    try {
      final file = await sftp!.open(_join(f.filename));
      final bytes = await file.readBytes();
      await file.close();
      final uri = await FilePicker.saveFile(fileName: f.filename, bytes: bytes);
      if (uri != null && mounted) toast(context, tr('Saxlanıldı: ${f.filename}'));
    } catch (e) {
      if (mounted) toast(context, tr('Xəta: $e'));
    }
    if (mounted) setState(() => busy = '');
  }

  Future<void> _upload() async {
    final picked = await FilePicker.pickFiles();
    if (picked.isEmpty) return;
    for (final p in picked) {
      setState(() => busy = tr('Yüklənir: ${p.name}…'));
      try {
        final Uint8List bytes = await p.xFile.readAsBytes();
        final f = await sftp!.open(_join(p.name), mode: SftpFileOpenMode.create | SftpFileOpenMode.write | SftpFileOpenMode.truncate);
        await f.writeBytes(bytes);
        await f.close();
      } catch (e) {
        if (mounted) toast(context, tr('Xəta: $e'));
      }
    }
    if (mounted) { toast(context, tr('${picked.length} fayl yükləndi')); _load(); }
  }

  void _menu(SftpName f) {
    final path = _join(f.filename);
    showModalBottomSheet(
      context: context,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(f.filename, style: const TextStyle(fontWeight: FontWeight.bold)), subtitle: Text(path, style: const TextStyle(color: mute))),
          if (!f.attr.isDirectory) ListTile(leading: const Icon(Icons.download), title: Text(tr('Endir')), onTap: () { Navigator.pop(c); _download(f); }),
          ListTile(leading: const Icon(Icons.edit), title: Text(tr('Adını dəyiş')), onTap: () async {
            Navigator.pop(c);
            final n = await promptText(context, tr('Yeni ad'), f.filename);
            if (n == null || n.isEmpty || n == f.filename) return;
            try { await sftp!.rename(path, _join(n)); } catch (e) { if (mounted) toast(context, '$e'); }
            _load();
          }),
          ListTile(leading: const Icon(Icons.delete_outline, color: Colors.redAccent), title: Text(tr('Sil'), style: TextStyle(color: Colors.redAccent)), onTap: () async {
            Navigator.pop(c);
            if (!await confirm(context, tr('Silinsin?'), f.filename)) return;
            try { f.attr.isDirectory ? await sftp!.rmdir(path) : await sftp!.remove(path); } catch (e) { if (mounted) toast(context, '$e'); }
            _load();
          }),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('SFTP · ${widget.host.title}', style: const TextStyle(fontSize: 16)),
            Text(cwd, style: const TextStyle(fontSize: 12, color: mute), overflow: TextOverflow.ellipsis),
          ]),
          actions: [
            IconButton(icon: const Icon(Icons.arrow_upward), tooltip: tr('Yuxarı'), onPressed: sftp == null ? null : _up),
            IconButton(icon: const Icon(Icons.create_new_folder_outlined), tooltip: tr('Yeni qovluq'), onPressed: sftp == null ? null : () async {
              final n = await promptText(context, tr('Qovluq adı'), '');
              if (n == null || n.isEmpty) return;
              try { await sftp!.mkdir(_join(n)); } catch (e) { if (context.mounted) toast(context, '$e'); }
              _load();
            }),
            IconButton(icon: const Icon(Icons.refresh), onPressed: sftp == null ? null : _load),
          ],
          bottom: busy.isNotEmpty ? const PreferredSize(preferredSize: Size.fromHeight(3), child: LinearProgressIndicator(minHeight: 3)) : null,
        ),
        floatingActionButton: sftp == null ? null : FloatingActionButton.extended(onPressed: _upload, backgroundColor: acc, foregroundColor: Colors.black, icon: const Icon(Icons.upload), label: Text(tr('Yüklə'))),
        body: err != null && files.isEmpty
            ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(err!, style: const TextStyle(color: Colors.redAccent))))
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView.builder(
                  padding: const EdgeInsets.only(bottom: 90),
                  itemCount: files.length,
                  itemBuilder: (_, i) {
                    final f = files[i];
                    final dir = f.attr.isDirectory || f.attr.isSymbolicLink;
                    final t = f.attr.modifyTime;
                    return ListTile(
                      leading: Icon(dir ? Icons.folder : Icons.insert_drive_file_outlined, color: dir ? const Color(0xFF4C9BE8) : mute),
                      title: Text(f.filename),
                      subtitle: Text([if (!dir) fmtSize(f.attr.size ?? 0), if (t != null) DateTime.fromMillisecondsSinceEpoch(t * 1000).toString().substring(0, 16)].join('  ·  '), style: const TextStyle(color: mute, fontSize: 12)),
                      onTap: () { if (dir) { cwd = _join(f.filename); _load(); } else { _menu(f); } },
                      onLongPress: () => _menu(f),
                    );
                  },
                ),
              ),
      );
}
