import 'removal.dart';
import 'dart:io';
import '../../core/platform/native_bridge.dart';
import '../../shared/widgets/ui.dart';

final actionBridge = Provider((ref) => const NativeBridge());
final _icon = FutureProvider.autoDispose.family<String?, String>(
  (ref, pkg) => ref.watch(actionBridge).iconPath(pkg),
);

bool isLocked(Budget budget) => const {
  'STUDY',
  'WAIT',
  'EXHAUSTED',
  'CHALLENGE',
  'CALM',
}.contains(budget.gate);

class LauncherIcon extends ConsumerWidget {
  const LauncherIcon(this.pkg, {super.key, required this.locked});
  final String pkg;
  final bool locked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final path = ref.watch(_icon(pkg)).valueOrNull;
    const fallback = Icon(Icons.apps_rounded, size: 36);
    final image = path == null
        ? fallback
        : Image.file(
            File(path),
            width: 44,
            height: 44,
            errorBuilder: (_, _, _) => fallback,
          );
    return SizedBox.square(
      dimension: 48,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (!locked)
            image
          else
            ColorFiltered(
              colorFilter: const ColorFilter.matrix([
                .213,
                .715,
                .072,
                0,
                0,
                .213,
                .715,
                .072,
                0,
                0,
                .213,
                .715,
                .072,
                0,
                0,
                0,
                0,
                0,
                1,
                0,
              ]),
              child: image,
            ),
          if (locked)
            Align(
              alignment: Alignment.bottomRight,
              child: CircleAvatar(
                radius: 10,
                backgroundColor: Theme.of(context).colorScheme.surface,
                child: Icon(
                  Icons.lock,
                  size: 14,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> lockedActions(BuildContext context, Budget budget) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => _Actions(budget),
    );

class _Actions extends ConsumerStatefulWidget {
  const _Actions(this.budget);
  final Budget budget;
  @override
  ConsumerState<_Actions> createState() => _ActionsState();
}

class _ActionsState extends ConsumerState<_Actions> {
  Map<String, Object?>? offer;
  bool busy = false;
  int? pendingSlot;
  String? error;
  String get pkg => widget.budget.app.packageId;

  Future<void> act({bool info = false, int? slot}) async {
    if (busy) return;
    setState(() {
      pendingSlot = info ? -1 : slot;
      busy = true;
      error = null;
    });
    final bridge = ref.read(actionBridge);
    try {
      if (info) {
        final ok = await bridge.appInfo(pkg);
        if (!mounted) return;
        if (ok) {
          Navigator.pop(context);
        } else {
          error = 'App info is unavailable.';
        }
        return;
      }
      final response = await bridge.challenge(
        pkg,
        offer: offer?['id'] as String?,
        slot: slot,
      );
      if (!mounted) return;
      if (response == null) throw StateError('Expired');
      if (slot == null) {
        offer = response;
        return;
      }
      final minutes = response['minutes'] as int;
      final messenger = ScaffoldMessenger.of(context);
      Navigator.pop(context);
      ref.invalidate(today);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            minutes > 0
                ? 'Added $minutes minutes'
                : 'Incorrect answer. One life used.',
          ),
        ),
      );
    } catch (_) {
      if (mounted) {
        error = info
            ? 'App info is unavailable.'
            : 'Unable to use this offer. Close and refresh your limits.';
        ref.invalidate(today);
      }
    } finally {
      if (mounted) {
        setState(() {
          busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = ref
        .watch(today)
        .valueOrNull
        ?.budgets
        .where((item) => item.app.packageId == pkg)
        .firstOrNull;
    final available = b?.gate == 'CHALLENGE';
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              widget.budget.app.label,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            space,
            if (available && offer == null)
              AppButton(
                variant: AppButtonVariant.primary,
                status: busy && pendingSlot == null
                    ? AppButtonStatus.loading
                    : AppButtonStatus.idle,
                onPressed: busy ? null : () => act(),
                child: const Text('Request Extension'),
              ),
            if (available && offer != null) ...[
              Text(
                offer!['prompt'] as String,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              space,
              for (final option in (offer!['options'] as List<Object?>).indexed)
                AppButton(
                  variant: AppButtonVariant.outlined,
                  status: busy && pendingSlot == option.$1 + 1
                      ? AppButtonStatus.loading
                      : AppButtonStatus.idle,
                  onPressed: busy ? null : () => act(slot: option.$1 + 1),
                  child: Text(option.$2 as String),
                ),
            ],
            if (error != null) Text(error!),
            if (!busy && b != null) ...[
              if (b.lives == 0)
                const Text('0 of 3 lives left. Need this app urgently?'),
              RemoveButton(b),
            ],
            AppButton(
              variant: AppButtonVariant.outlined,
              status: busy && pendingSlot == -1
                  ? AppButtonStatus.loading
                  : AppButtonStatus.idle,
              onPressed: busy ? null : () => act(info: true),
              icon: const Icon(Icons.info_outline),
              child: const Text('Open App Info'),
            ),
          ],
        ),
      ),
    );
  }
}
