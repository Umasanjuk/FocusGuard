import 'features/splash/brand_intro.dart';
import 'features/wellbeing/overview.dart';
import 'dart:async';
import 'shared/widgets/ui.dart';
import 'features/onboarding/onboarding.dart';
import 'features/permissions/permissions.dart';
import 'features/dashboard/home.dart';
import 'features/app_limits/limits.dart';
import 'features/app_limits/windows.dart';

void main() => runApp(const ProviderScope(child: FocusGuard()));

final routes = Provider<GoRouter>((ref) {
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const Root()),
      GoRoute(path: '/setup', builder: (_, _) => const Permissions()),
      GoRoute(path: '/picker', builder: (_, _) => const Picker()),
      GoRoute(
        path: '/window',
        builder: (_, s) => WindowEditor(rule: s.extra as WindowRule?),
      ),
    ],
  );
  ref.onDispose(router.dispose);
  return router;
});

class FocusGuard extends ConsumerStatefulWidget {
  const FocusGuard({super.key});
  @override
  ConsumerState<FocusGuard> createState() => _FocusGuardState();
}

class _FocusGuardState extends ConsumerState<FocusGuard>
    with WidgetsBindingObserver {
  Timer? _midnight;

  void _watchDate() {
    _midnight?.cancel();
    final now = DateTime.now();
    final tomorrow = DateTime(now.year, now.month, now.day + 1);
    _midnight = Timer(
      tomorrow.difference(now) + const Duration(milliseconds: 100),
      () {
        ref.invalidate(reports);
        ref.invalidate(today);
        _watchDate();
      },
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _watchDate();
  }

  @override
  void dispose() {
    _midnight?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _watchDate();
      ref.invalidate(reports);
      ref.invalidate(today);
      ref.invalidate(installed);
    }
  }

  @override
  Widget build(BuildContext context) => MaterialApp.router(
    title: 'FocusGuard',
    builder: (_, child) => BrandIntro(child: child!),
    theme: theme(Brightness.light),
    darkTheme: theme(Brightness.dark),
    debugShowCheckedModeBanner: false,
    routerConfig: ref.watch(routes),
  );
}

class Root extends ConsumerWidget {
  const Root({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref
      .watch(today)
      .when(
        loading: () =>
            const Scaffold(body: Center(child: CircularProgressIndicator())),
        error: (_, _) => Scaffold(
          body: Body([
            const Heading('FocusGuard', 'Unable to open your data'),
            const Text(
              'Your information has not been removed. Unlock your phone and try again.',
            ),
            space,
            AppButton(
              variant: AppButtonVariant.primary,
              onPressed: () => ref.invalidate(today),
              child: const Text('Retry'),
            ),
            AppButton(
              variant: AppButtonVariant.destructive,
              onPressed: () async {
                if (await confirm(
                      context,
                      'Erase private storage?',
                      'This permanently removes the profile, usage history and settings from this phone.',
                      'Erase',
                      destructive: true,
                    ) &&
                    context.mounted) {
                  await commit(context, ref, (a) => a.erase());
                }
              },
              child: const Text('Erase local data'),
            ),
          ]),
        ),
        data: (state) =>
            state.profile == null ? const Onboarding() : Home(state: state),
      );
}
