import 'dart:async';
import '../../shared/widgets/ui.dart';
import 'study_engine.dart';
import 'study_store.dart' show StudyStore;

final focusController = Provider.autoDispose((ref) {
  final source = ref.watch(api);
  final controller = StudyController(
    source is AppDatabase ? StudyStore(source) : null,
  );
  ref.onDispose(controller.dispose);
  return controller;
});

class StudyController extends ChangeNotifier {
  StudyController(this.store) {
    lifecycle = AppLifecycleListener(
      onPause: () {
        timer?.cancel();
        checkpoint(persist: true);
      },
      onResume: resume,
    );
    if (store != null) run(restore);
  }
  final StudyStore? store;
  late final AppLifecycleListener lifecycle;
  Timer? timer;
  bool closed = false, busy = false;
  String? error;
  StudySession? saved, display;
  List<Map<String, Object?>> questions = [];
  int xp = 0, earned = 0;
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
    await summary();
    schedule();
  }

  Future<void> summary() async {
    xp = await store!.xp();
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
        if (!saved!.active) {
          timer?.cancel();
          await summary();
        }
      } else {
        display = preview;
      }
    });
  }

  Future<void> begin(StudyPlan plan) => run(() async {
    saved = await store!.start(plan);
    display = saved;
    lastScene = plan.scene;
    questions = [];
    earned = 0;
    schedule();
  });
  Future<void> answer(int slot, String option) => run(() async {
    await store!.answer(saved!.id, slot, option);
    await summary();
  });
  void reset() {
    if (!busy && saved?.active != true) {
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
