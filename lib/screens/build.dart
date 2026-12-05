import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/builder.dart';
import '../services/github.dart';
import '../services/icon_util.dart';
import '../services/settings.dart';
import '../theme.dart';
import '../widgets/glass.dart';
import '../widgets/liquid_tab_bar.dart';

/// Tab "Build App": ubah URL website jadi APK lewat GitHub Actions.
class BuildPage extends StatefulWidget {
  const BuildPage({super.key});

  @override
  State<BuildPage> createState() => _BuildPageState();
}

class _BuildPageState extends State<BuildPage> {
  final AppSettings s = AppSettings.instance;
  final BuildController b = BuildController.instance;
  late final TextEditingController _url = TextEditingController(text: s.buildUrl);
  late final TextEditingController _pkg = TextEditingController(text: s.buildPkg.isEmpty ? 'com.package.app' : s.buildPkg);
  late final TextEditingController _name = TextEditingController(text: s.buildName);
  String? _icon;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    if (s.iconPath.isNotEmpty && File(s.iconPath).existsSync()) _icon = s.iconPath;
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (b.busy && mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    _url.dispose();
    _pkg.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _pickIcon() async {
    try {
      final r = await FilePicker.platform.pickFiles(type: FileType.image);
      final path = r?.files.single.path;
      if (path == null) return;
      final png = await normalizeIcon(path);
      if (png == null) {
        if (mounted) toast(context, 'Gagal membaca gambar');
        return;
      }
      setState(() => _icon = png);
    } catch (e) {
      if (mounted) toast(context, 'Gagal memilih gambar: $e');
    }
  }

  void _settings() {
    showGlassSheet<void>(context, builder: (_) => const _GhSettingsBody());
  }

  Future<void> _start() async {
    final url = _url.text.trim();
    final pkg = _pkg.text.trim();
    final name = _name.text.trim();
    if (!s.ghReady) {
      toast(context, 'Hubungkan akun GitHub dulu di pengaturan');
      _settings();
      return;
    }
    if (!RegExp(r'^https?://[^\s]+\.[^\s]+$').hasMatch(url)) {
      toast(context, 'URL tidak valid (harus diawali http:// atau https://)');
      return;
    }
    if (!RegExp(r'^[a-z][a-z0-9_]*(\.[a-z][a-z0-9_]*)+$').hasMatch(pkg)) {
      toast(context, 'Package name tidak valid, contoh: com.nama.app');
      return;
    }
    if (name.isEmpty) {
      toast(context, 'Isi nama aplikasi');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    s.buildUrl = url;
    s.buildPkg = pkg;
    s.buildName = name;
    s.iconPath = _icon ?? '';
    await s.save();
    b.start(url: url, pkg: pkg, name: name, iconPath: _icon);
  }

  Future<void> _saveFile(String name, Uint8List bytes, String title) async {
    try {
      final out = await FilePicker.platform.saveFile(dialogTitle: title, fileName: name, bytes: bytes);
      if (mounted) toast(context, out == null ? 'Dibatalkan' : 'Tersimpan: $name');
    } catch (e) {
      if (mounted) toast(context, 'Gagal menyimpan: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final nav = NavInset.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([b, s]),
      builder: (context, _) {
        return Scaffold(
          backgroundColor: Colors.transparent,
          body: SafeArea(
            bottom: false,
            child: Column(
              children: [
                _header(),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 260),
                    switchInCurve: Curves.easeOutCubic,
                    child: b.phase == BuildPhase.idle
                        ? KeyedSubtree(key: const ValueKey('form'), child: _form(nav))
                        : KeyedSubtree(key: const ValueKey('progress'), child: _progress(nav)),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 8, 6),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [AppColors.accent, AppColors.accent2]),
            ),
            child: const Icon(Icons.build_circle_rounded, size: 26),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Build App', style: AppFonts.ui(size: 22, weight: FontWeight.w800)),
                Text(
                  s.ghReady ? 'Repo: ${s.ghRepo}' : 'Akun GitHub belum dihubungkan',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppFonts.ui(size: 11.5, color: s.ghReady ? AppColors.ok : AppColors.warn),
                ),
              ],
            ),
          ),
          IconButton(tooltip: 'Pengaturan GitHub', icon: const Icon(Icons.settings_rounded), onPressed: _settings),
        ],
      ),
    );
  }

  Widget _form(double nav) {
    return ListView(
      padding: EdgeInsets.fromLTRB(20, 10, 20, nav + 20),
      children: [
        if (!s.ghReady)
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: GlassCard(
              tone: GlassTone.accent,
              radius: 24,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Hubungkan GitHub', style: AppFonts.ui(size: 16, weight: FontWeight.w800)),
                  const SizedBox(height: 6),
                  Text('Masukkan token GitHub, pilih repository, lalu unggah build.yml lewat ikon pengaturan di kanan atas.',
                      style: AppFonts.ui(size: 13, height: 1.45)),
                  const SizedBox(height: 12),
                  GlassButton(label: 'Buka pengaturan', icon: Icons.settings_rounded, filled: false, onPressed: _settings),
                ],
              ),
            ),
          ),
        GlassField(
          controller: _url,
          label: 'URL website',
          hint: 'https://contoh.com',
          icon: Icons.link_rounded,
          keyboard: TextInputType.url,
        ),
        const SizedBox(height: 14),
        Padding(
          padding: const EdgeInsets.only(left: 6, bottom: 6),
          child: Text('Icon aplikasi', style: AppFonts.ui(size: 12, weight: FontWeight.w700, color: AppColors.dim)),
        ),
        GlassCard(
          tone: GlassTone.charcoal,
          radius: 18,
          padding: const EdgeInsets.all(12),
          onTap: _pickIcon,
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  width: 62,
                  height: 62,
                  color: Colors.white.withAlpha(18),
                  child: _icon != null
                      ? Image.file(File(_icon!), fit: BoxFit.cover, cacheWidth: 160)
                      : const Icon(Icons.add_photo_alternate_rounded, size: 28, color: Colors.white54),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(_icon != null ? 'Icon dipilih' : 'Upload foto icon', style: AppFonts.ui(size: 14.5, weight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text('Otomatis dipotong persegi 512×512', style: AppFonts.ui(size: 11.5, color: AppColors.dim)),
                  ],
                ),
              ),
              if (_icon != null)
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: () => setState(() => _icon = null),
                )
              else
                const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
        const SizedBox(height: 14),
        GlassField(controller: _pkg, label: 'Package name', hint: 'com.package.app', icon: Icons.inventory_2_rounded, mono: true),
        const SizedBox(height: 14),
        GlassField(controller: _name, label: 'Nama aplikasi', hint: 'Aplikasi Saya', icon: Icons.badge_rounded),
        const SizedBox(height: 22),
        GlassButton(label: 'Mulai Build', icon: Icons.rocket_launch_rounded, expand: true, height: 54, onPressed: _start),
      ],
    );
  }

  String _elapsed() {
    final st = b.startedAt;
    if (st == null) return '';
    final d = (b.endedAt ?? DateTime.now()).difference(st);
    final m = d.inMinutes.toString().padLeft(2, '0');
    final sec = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$sec';
  }

  Widget _progress(double nav) {
    final failed = b.phase == BuildPhase.failed;
    final ok = b.phase == BuildPhase.success;
    return ListView(
      padding: EdgeInsets.fromLTRB(20, 10, 20, nav + 20),
      children: [
        GlassCard(
          tone: GlassTone.navy,
          radius: 28,
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  SizedBox(
                    width: 40,
                    height: 40,
                    child: failed
                        ? const Icon(Icons.error_rounded, color: AppColors.danger, size: 36)
                        : ok
                            ? const Icon(Icons.check_circle_rounded, color: AppColors.ok, size: 36)
                            : const Padding(padding: EdgeInsets.all(6), child: CircularProgressIndicator(strokeWidth: 3, color: Colors.white)),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Proses Build Aplikasi', style: AppFonts.ui(size: 18, weight: FontWeight.w800)),
                        const SizedBox(height: 2),
                        Text(b.status, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppFonts.ui(size: 12.5, color: Colors.white70)),
                      ],
                    ),
                  ),
                  Text(_elapsed(), style: AppFonts.code(size: 13, weight: FontWeight.w700, color: Colors.white70)),
                ],
              ),
              if (b.busy) ...[
                const SizedBox(height: 16),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: b.progress,
                    minHeight: 6,
                    color: Colors.white,
                    backgroundColor: Colors.white12,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Text('${b.appName}', style: AppFonts.ui(size: 12, color: AppColors.dim)),
            ],
          ),
        ),
        if (b.steps.isNotEmpty) ...[
          const SizedBox(height: 14),
          GlassCard(
            tone: GlassTone.charcoal,
            radius: 24,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Langkah build', style: AppFonts.ui(size: 13, weight: FontWeight.w800, color: AppColors.dim)),
                const SizedBox(height: 8),
                for (final st in b.steps) _stepRow(st),
              ],
            ),
          ),
        ],
        if (failed) ...[
          const SizedBox(height: 14),
          GlassCard(
            tone: GlassTone.charcoal,
            radius: 24,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  const Icon(Icons.error_outline_rounded, size: 18, color: AppColors.danger),
                  const SizedBox(width: 8),
                  Text('Penyebab gagal', style: AppFonts.ui(size: 14, weight: FontWeight.w800, color: AppColors.danger)),
                ]),
                const SizedBox(height: 8),
                Text(b.errorText ?? 'Build gagal.', style: AppFonts.ui(size: 13.5, height: 1.45)),
                if (b.logExcerpt != null) ...[
                  const SizedBox(height: 12),
                  Container(
                    width: double.infinity,
                    constraints: const BoxConstraints(maxHeight: 300),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.black.withAlpha(110),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white.withAlpha(24)),
                    ),
                    child: SingleChildScrollView(
                      child: SelectableText(b.logExcerpt!, style: AppFonts.code(size: 11, height: 1.4, color: Colors.white70)),
                    ),
                  ),
                ],
                if (b.logPath != null) ...[
                  const SizedBox(height: 12),
                  GlassButton(
                    label: 'Unduh log error',
                    icon: Icons.download_rounded,
                    filled: false,
                    onPressed: () async {
                      final bytes = await File(b.logPath!).readAsBytes();
                      await _saveFile('build-log.txt', bytes, 'Simpan log build');
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
        if (ok)
          for (final f in b.files) ...[
            const SizedBox(height: 14),
            GlassCard(
              tone: GlassTone.charcoal,
              radius: 24,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    const Icon(Icons.android_rounded, color: AppColors.ok, size: 28),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(f.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: AppFonts.ui(size: 14.5, weight: FontWeight.w800)),
                          Text(_size(f.size), style: AppFonts.ui(size: 12, color: AppColors.dim)),
                        ],
                      ),
                    ),
                  ]),
                  const SizedBox(height: 12),
                  GlassButton(
                    label: 'Unduh APK',
                    icon: Icons.download_rounded,
                    expand: true,
                    onPressed: () async {
                      final bytes = await File(f.path).readAsBytes();
                      await _saveFile(f.name, bytes, 'Simpan APK');
                    },
                  ),
                ],
              ),
            ),
          ],
        const SizedBox(height: 18),
        if (b.busy)
          GlassButton(label: 'Batalkan pemantauan', icon: Icons.close_rounded, filled: false, expand: true, onPressed: b.cancel)
        else
          GlassButton(
            label: failed ? 'Kembali & coba lagi' : 'Build baru',
            icon: Icons.refresh_rounded,
            expand: true,
            onPressed: b.reset,
          ),
      ],
    );
  }

  String _size(int n) {
    if (n >= 1048576) return '${(n / 1048576).toStringAsFixed(1)} MB';
    if (n >= 1024) return '${(n / 1024).toStringAsFixed(0)} KB';
    return '$n B';
  }

  Widget _stepRow(BuildStep st) {
    Widget icon;
    if (st.status == 'completed') {
      if (st.conclusion == 'success') {
        icon = const Icon(Icons.check_circle_rounded, size: 18, color: AppColors.ok);
      } else if (st.conclusion == 'skipped') {
        icon = const Icon(Icons.remove_circle_outline_rounded, size: 18, color: Colors.white38);
      } else {
        icon = const Icon(Icons.cancel_rounded, size: 18, color: AppColors.danger);
      }
    } else if (st.status == 'in_progress') {
      icon = const SizedBox(width: 18, height: 18, child: Padding(padding: EdgeInsets.all(2), child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)));
    } else {
      icon = const Icon(Icons.radio_button_unchecked_rounded, size: 18, color: Colors.white30);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          icon,
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              st.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppFonts.ui(
                size: 13,
                weight: st.status == 'in_progress' ? FontWeight.w800 : FontWeight.w600,
                color: st.status == 'queued' ? Colors.white54 : Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Pengaturan akun GitHub: token → validasi otomatis → pilih repository → unggah build.yml → Simpan.
class _GhSettingsBody extends StatefulWidget {
  const _GhSettingsBody();

  @override
  State<_GhSettingsBody> createState() => _GhSettingsBodyState();
}

enum _Tok { idle, checking, ok, bad }

class _GhSettingsBodyState extends State<_GhSettingsBody> {
  final AppSettings s = AppSettings.instance;
  late final TextEditingController _tok = TextEditingController(text: s.ghToken);
  _Tok _state = _Tok.idle;
  String _login = '';
  String _error = '';
  List<GhRepo> _repos = const [];
  String? _repo;
  String _yml = '';
  String _ymlName = '';
  bool _saving = false;
  bool _show = false;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    _repo = s.ghRepo.isEmpty ? null : s.ghRepo;
    _yml = s.buildYml;
    _ymlName = s.buildYml.isEmpty ? '' : 'build.yml (tersimpan)';
    if (_tok.text.trim().isNotEmpty) _validate();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _tok.dispose();
    super.dispose();
  }

  void _onChanged(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 700), _validate);
  }

  Future<void> _validate() async {
    final t = _tok.text.trim();
    if (t.length < 20) {
      setState(() {
        _state = _Tok.idle;
        _repos = const [];
        _error = '';
      });
      return;
    }
    setState(() {
      _state = _Tok.checking;
      _error = '';
    });
    try {
      final api = GhApi(t);
      final u = await api.user();
      final repos = await api.repos();
      if (!mounted || _tok.text.trim() != t) return;
      setState(() {
        _state = _Tok.ok;
        _login = u.login;
        _repos = repos;
        if (_repo != null && !repos.any((r) => r.fullName == _repo)) _repo = null;
      });
    } on GhException catch (e) {
      if (!mounted || _tok.text.trim() != t) return;
      setState(() {
        _state = _Tok.bad;
        _error = e.message;
        _repos = const [];
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _state = _Tok.bad;
        _error = 'Gagal memvalidasi: $e';
      });
    }
  }

  Future<void> _paste() async {
    final d = await Clipboard.getData('text/plain');
    final t = d?.text?.trim();
    if (t != null && t.isNotEmpty) {
      _tok.text = t;
      _validate();
    }
  }

  Future<void> _pickYml() async {
    try {
      final r = await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
      final f = r?.files.single;
      if (f == null) return;
      final n = f.name.toLowerCase();
      if (!n.endsWith('.yml') && !n.endsWith('.yaml')) {
        if (mounted) toast(context, 'Pilih file .yml atau .yaml');
        return;
      }
      final bytes = f.bytes ?? await File(f.path!).readAsBytes();
      setState(() {
        _yml = utf8.decode(bytes, allowMalformed: true);
        _ymlName = f.name;
      });
    } catch (e) {
      if (mounted) toast(context, 'Gagal membaca file: $e');
    }
  }

  Future<void> _save() async {
    if (_state != _Tok.ok) {
      toast(context, 'Token belum valid');
      return;
    }
    if (_repo == null) {
      toast(context, 'Pilih repository dulu');
      return;
    }
    if (_yml.trim().isEmpty) {
      toast(context, 'Upload file build.yml dulu');
      return;
    }
    setState(() => _saving = true);
    try {
      final api = GhApi(_tok.text.trim());
      final branch = await api.defaultBranch(_repo!);
      await api.commitFiles(_repo!, branch, {GhApi.workflowPath: GhFile(_yml)}, 'CodeGlass: tambah workflow build.yml');
      s.ghToken = _tok.text.trim();
      s.ghLogin = _login;
      s.ghRepo = _repo!;
      s.buildYml = _yml;
      await s.save();
      if (mounted) {
        toast(context, 'Tersimpan di $_repo/.github/workflows/build.yml');
        Navigator.pop(context);
      }
    } on GhException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'Gagal menyimpan: $e');
    }
    if (mounted) setState(() => _saving = false);
  }

  Widget _statusLine() {
    switch (_state) {
      case _Tok.idle:
        return Text('Gunakan token classic (ghp_…) dengan izin repo & workflow.',
            style: AppFonts.ui(size: 12, color: AppColors.dim, height: 1.4));
      case _Tok.checking:
        return Row(children: [
          const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 10),
          Text('Memvalidasi token…', style: AppFonts.ui(size: 12.5, color: Colors.white70)),
        ]);
      case _Tok.ok:
        return Row(children: [
          const Icon(Icons.check_circle_rounded, size: 18, color: AppColors.ok),
          const SizedBox(width: 8),
          Expanded(child: Text('Terhubung sebagai @$_login · ${_repos.length} repository', style: AppFonts.ui(size: 12.5, weight: FontWeight.w700, color: AppColors.ok))),
        ]);
      case _Tok.bad:
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.error_rounded, size: 18, color: AppColors.danger),
          const SizedBox(width: 8),
          Expanded(child: Text(_error, style: AppFonts.ui(size: 12.5, color: AppColors.danger, height: 1.4))),
        ]);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Pengaturan GitHub', style: AppFonts.ui(size: 22, weight: FontWeight.w800)),
        const SizedBox(height: 14),
        GlassField(
          controller: _tok,
          label: 'Token GitHub',
          hint: 'ghp_…',
          icon: Icons.key_rounded,
          obscure: !_show,
          mono: true,
          onChanged: _onChanged,
          suffix: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(_show ? Icons.visibility_off_rounded : Icons.visibility_rounded, size: 20),
              onPressed: () => setState(() => _show = !_show),
            ),
            IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.content_paste_rounded, size: 20), onPressed: _paste),
          ]),
        ),
        const SizedBox(height: 10),
        _statusLine(),
        if (_state == _Tok.ok) ...[
          const SizedBox(height: 16),
          Text('Pilih repository', style: AppFonts.ui(size: 12, weight: FontWeight.w700, color: AppColors.dim)),
          const SizedBox(height: 6),
          if (_repos.isEmpty)
            Text('Tidak ada repository yang bisa ditulis oleh token ini.', style: AppFonts.ui(size: 12.5, color: AppColors.warn))
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 230),
              child: ListView(
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                children: [
                  for (final r in _repos)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: GlassCard(
                        tone: GlassTone.charcoal,
                        radius: 16,
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        onTap: () => setState(() => _repo = r.fullName),
                        child: Row(children: [
                          Icon(r.private ? Icons.lock_rounded : Icons.public_rounded, size: 18, color: Colors.white54),
                          const SizedBox(width: 10),
                          Expanded(child: Text(r.fullName, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppFonts.ui(size: 13.5, weight: FontWeight.w700))),
                          Icon(_repo == r.fullName ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                              size: 20, color: _repo == r.fullName ? Colors.white : Colors.white38),
                        ]),
                      ),
                    ),
                ],
              ),
            ),
        ],
        const SizedBox(height: 16),
        Text('Workflow build', style: AppFonts.ui(size: 12, weight: FontWeight.w700, color: AppColors.dim)),
        const SizedBox(height: 6),
        GlassCard(
          tone: GlassTone.charcoal,
          radius: 18,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          onTap: _pickYml,
          child: Row(children: [
            Icon(_yml.isEmpty ? Icons.upload_file_rounded : Icons.description_rounded, size: 22, color: _yml.isEmpty ? Colors.white60 : AppColors.ok),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_yml.isEmpty ? 'Upload build.yml' : _ymlName, maxLines: 1, overflow: TextOverflow.ellipsis, style: AppFonts.ui(size: 14, weight: FontWeight.w800)),
                Text('Disimpan ke .github/workflows/build.yml', style: AppFonts.ui(size: 11.5, color: AppColors.dim)),
              ]),
            ),
            const Icon(Icons.chevron_right_rounded),
          ]),
        ),
        const SizedBox(height: 20),
        GlassButton(
          label: _saving ? 'Menyimpan…' : 'Simpan',
          icon: _saving ? null : Icons.check_rounded,
          expand: true,
          onPressed: _saving ? null : _save,
        ),
      ],
    );
  }
}
