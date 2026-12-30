import 'dart:async';
import '../../shared/widgets/ui.dart';
import 'study_engine.dart';
import 'focus_interruption_controller.dart';
import 'study_store.dart' show StudyStore;

final focusController = Provider.autoDispose((ref) {
  final source = ref.watch(api);
  final controller = StudyController(
    source is AppDatabase ? StudyStore(source) : null,
    ref.watch(interruptions),
  );
  ref.onDispose(controller.dispose);
  return controller;
});

class StudyController extends ChangeNotifier {
  StudyController(this.store, this.platform) {
    lifecycle = AppLifecycleListener(
      onPause: () {
        timer?.cancel();
        checkpoint(persist: true);
      },
      onResume: resume,
    );
    if (store != null) run(restore);
  }
  final FocusInterruptionController platform;
  InterruptionStatus status = const InterruptionStatus();
  int request = 0;
  Future<void> effects({
    bool invalidate = false,
    bool? enabled,
    bool? repeat,
    bool clear = false,
  }) async {
    final current = ++request;
    try {
      final next = await platform.reconcile(
        invalidate: invalidate,
        enabled: enabled,
        repeat: repeat,
        clear: clear,
      );
      if (current == request) status = next;
    } catch (_) {
      if (current == request) status = const InterruptionStatus();
    }
    if (!closed) notifyListeners();
  }

  final StudyStore? store;
  late final AppLifecycleListener lifecycle;
  Timer? timer;
  bool closed = false, busy = false;
  String? error;
  StudySession? saved, display;
  List<Map<String, Object?>> questions = [];
  int xp = 0, earned = 0;
  Set<String> unlocked = {};
  Set<String> celebration = {};
  String? lastScene;
  Future<void> run(Future<void> Function() body) async {
    if (busy || closed) return;
    busy = true;
    error = null;
    try {
      await body();
    } catch (_) {
      error =
          'Could not save or restore focus. Retry to reload your last checkpoint.';
    } finally {
      busy = false;
      if (!closed) notifyListeners();
    }
  }

  Future<void> restore() async {
    saved = await store!.latest();
    lastScene = saved?.plan.scene;
    if (saved?.active == true) {
      saved = await store!.reconcile(saved!);
    }
    display = saved;
    await effects();
    await summary();
    schedule();
  }

  Future<void> summary() async {
    xp = await store!.xp();
    final next = await store!.unlocked();
    if (unlocked.isNotEmpty) {
      celebration = next.difference(unlocked);
    }
    unlocked = next;
    if (saved != null && !saved!.active) {
      questions = await store!.questions(saved!.id);
      earned = await store!.xp(saved!.id);
    }
  }

  void schedule() {
    timer?.cancel();
    if (!closed && saved?.active == true) {
      timer = Timer.periodic(const Duration(seconds: 1), (_) => checkpoint());
    }
  }

  void resume() {
    if (store == null) return;
    effects();
    if (saved?.active == true) {
      checkpoint();
      schedule();
    }
  }

  Future<void> checkpoint({bool exit = false, bool persist = false}) async {
    while (exit && busy && !closed) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    final old = saved;
    if (old == null || !old.active) return;
    await run(() async {
      try {
        final sample = await store!.clock(old);
        final preview = old.advance(sample, abandon: exit);
        if (persist ||
            !preview.active ||
            preview.elapsed - old.elapsed >= 10000 ||
            preview.status != old.status ||
            preview.resting != old.resting ||
            exit) {
          saved = await store!.reconcile(old, abandon: exit);
          display = saved;
          await effects(
            invalidate: !saved!.active || saved!.resting != old.resting,
          );
          if (!saved!.active) {
            timer?.cancel();
            await summary();
          }
        } else {
          display = preview;
        }
      } on StateError {
        // Android may have committed a strike or a hold-to-exit in the meantime.
        await restore();
        if (exit && saved?.active == true && saved?.id == old.id) {
          saved = await store!.reconcile(saved!, abandon: true);
          display = saved;
          timer?.cancel();
          await effects(invalidate: true);
          await summary();
        }
      }
    });
  }

  Future<void> begin(StudyPlan plan) => run(() async {
    celebration = {};
    saved = await store!.start(plan, tracking: status.blocking == 'Ready');
    display = saved;
    lastScene = plan.scene;
    questions = [];
    earned = 0;
    schedule();
    await effects(invalidate: true);
  });
  Future<void> answer(int slot, String option) => run(() async {
    await store!.answer(saved!.id, slot, option);
    await summary();
  });
  Future<void> reset() async {
    if (!busy && saved != null && !saved!.active && store != null) {
      await run(() async {
        await (await store!.app.database).update(
          'study_sessions',
          {
            'recall_count': questions
                .where((q) => q['selected_option'] != null)
                .length,
          },
          where: "id=? AND sync_status='PENDING'",
          whereArgs: [saved!.id],
        );
      });
      if (error != null || closed) return;
    }
    if (!busy && saved?.active != true) {
      celebration = {};
      saved = null;
      display = null;
      questions = [];
      notifyListeners();
    }
  }

  @override
  void dispose() {
    closed = true;
    timer?.cancel();
    lifecycle.dispose();
    super.dispose();
  }
}
