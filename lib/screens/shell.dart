import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../services/settings.dart';
import '../services/storage_access.dart';
import '../widgets/glass.dart';
import '../widgets/liquid_tab_bar.dart';
import '../services/notifier.dart';
import 'assistant.dart';
import 'build.dart';
import 'home.dart';
import 'projects.dart';

/// Kerangka utama: halaman tab + tab bar liquid glass melayang di bawah.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  final AppState app = AppState.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _boot());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _boot() async {
    final s = AppSettings.instance;
    if (!mounted) return;
    if (Platform.isAndroid && !s.permAsked && !s.useShared) {
      await StorageAccess.promptAndRequest(context);
      app.touchFs();
    }
    await Notifier.requestPermission();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && Platform.isAndroid) {
      StorageAccess.refresh().then((_) => app.touchFs());
    }
  }

  void _onSelect(int i) {
    if (i == 4) {
      app.closeProject();
      if (mounted) toast(context, 'Proyek ditutup');
      return;
    }
    app.setTab(i);
  }

  void _back() {
    if (app.projectBack?.call() == true) return;
    if (app.tab == 1 && app.openProject != null) {
      app.closeProject();
      return;
    }
    if (app.tab != 0) {
      app.setTab(0);
      return;
    }
    SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final keyboard = mq.viewInsets.bottom > 0;
    final bottomGap = math.max(mq.padding.bottom, 10.0);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _back();
      },
      child: LiquidBackground(
        child: Scaffold(
          backgroundColor: Colors.transparent,
          resizeToAvoidBottomInset: true,
          body: ListenableBuilder(
            listenable: Listenable.merge([app, app.navHidden]),
            builder: (context, _) {
              final hasProject = app.openProject != null;
              final hidden = keyboard || app.navHidden.value;
              final space = hidden ? 0.0 : bottomGap + LiquidTabBar.height + 10;
              final items = <TabItem>[
                const TabItem(Icons.home_outlined, Icons.home_rounded, 'Home'),
                const TabItem(Icons.folder_outlined, Icons.folder_rounded, 'Proyek'),
                const TabItem(Icons.smart_toy_outlined, Icons.smart_toy_rounded, 'Asisten AI'),
                const TabItem(Icons.build_circle_outlined, Icons.build_circle_rounded, 'Build'),
                if (hasProject)
                  const TabItem(Icons.logout_rounded, Icons.logout_rounded, 'Keluar', action: true, color: Color(0xFFFF8A8A)),
              ];
              return Stack(
                children: [
                  Positioned.fill(
                    child: NavInset(
                      bottom: space,
                      child: _FadeOnChange(
                        value: app.tab,
                        child: IndexedStack(
                          index: app.tab,
                          children: const [HomePage(), ProjectsTab(), AssistantPage(), BuildPage()],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 18,
                    right: 18,
                    bottom: bottomGap,
                    child: IgnorePointer(
                      ignoring: hidden,
                      child: AnimatedSlide(
                        offset: hidden ? const Offset(0, 1.6) : Offset.zero,
                        duration: const Duration(milliseconds: 300),
                        curve: Curves.easeOutCubic,
                        child: AnimatedOpacity(
                          opacity: hidden ? 0 : 1,
                          duration: const Duration(milliseconds: 220),
                          child: LiquidTabBar(items: items, selected: app.tab, onSelect: _onSelect),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}


/// Memudarkan konten sebentar setiap [value] berubah (pindah tab terasa halus).
class _FadeOnChange extends StatefulWidget {
  final int value;
  final Widget child;
  const _FadeOnChange({required this.value, required this.child});

  @override
  State<_FadeOnChange> createState() => _FadeOnChangeState();
}

class _FadeOnChangeState extends State<_FadeOnChange> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 220), value: 1);
  late final Animation<double> _a = CurvedAnimation(parent: _c, curve: Curves.easeOutCubic);

  @override
  void didUpdateWidget(_FadeOnChange old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) _c.forward(from: 0.25);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => FadeTransition(opacity: _a, child: widget.child);
}
