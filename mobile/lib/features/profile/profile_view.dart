import 'package:flutter/services.dart' show MissingPluginException;
import 'dart:typed_data';
import '../../shared/widgets/ui.dart';
import '../wellbeing/charts.dart';
import '../wellbeing/overview.dart';
import '../wellbeing/wellbeing_repository.dart';
import 'personal.dart';
import 'portrait.dart';

const options = {
  'Gender': ['Woman', 'Man', 'Non-binary', 'Prefer not to say'],
  'Occupation': ['Student', 'Employee', 'Freelancer', 'Other'],
  'Personal Goal': [
    'Reduce screen time',
    'Improve focus',
    'Build healthy habits',
  ],
};

class ProfileDetails extends ConsumerWidget {
  const ProfileDetails(this.person, this.local, {super.key});
  final Person person;
  final Personal local;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stats = ref.watch(reports(Period.today));
    final p = stats.valueOrNull?.progress;
    final saved = p == null
        ? null
        : savedTime(p, DateTime.now().millisecondsSinceEpoch);
    final style = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Sheet([
          Portrait(local.name(person), local.photo),
          space,
          Text('Personal information', style: style.titleLarge),
          for (final e in {
            'Full Name': person.fullName,
            'Email Address': person.email,
            ...local.fields,
            'Member Since (local profile)': MaterialLocalizations.of(
              context,
            ).formatMediumDate(local.since),
          }.entries) ...[
            smallSpace,
            Text(
              e.key == 'Age' ? 'Display age' : e.key,
              style: style.labelMedium?.copyWith(
                color: AppColors.of(context).textSecondary,
              ),
            ),
            Text(e.value),
          ],
          space,
          AppButton(
            onPressed: () async {
              final saved = await Navigator.push<bool>(
                context,
                MaterialPageRoute(
                  builder: (_) =>
                      EditProfile(person, local, recoverCamera: true),
                ),
              );
              if (saved == true && context.mounted) ref.invalidate(personal);
            },
            icon: const Icon(Icons.edit_outlined),
            child: const Text('Edit Profile'),
          ),
        ]),
        space,
        Sheet([
          Text('Profile Statistics', style: style.titleLarge),
          if (p == null)
            Text(stats.hasError ? 'Statistics unavailable' : 'Reading history…')
          else ...[
            smallSpace,
            for (final entry in {
              'Consistency': p.visits,
              'Discipline': p.goals,
            }.entries) ...[
              Text(entry.key, style: style.titleMedium),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 12,
                runSpacing: 6,
                children: [
                  for (final metric in {
                    'Current Streak': entry.value.current,
                    'Longest Streak': entry.value.best,
                  }.entries)
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          metric.key,
                          style: style.labelMedium?.copyWith(
                            color: AppColors.of(context).textSecondary,
                          ),
                        ),
                        Text(
                          '${metric.value} ${metric.value == 1 ? 'day' : 'days'}',
                          style: style.titleMedium,
                        ),
                      ],
                    ),
                ],
              ),
              smallSpace,
            ],
            const Divider(),
            Text(
              'Total Time Saved · ${saved == null ? "Building baseline" : reading(saved)}',
            ),
            Text(
              'Sum of decreases across consecutive complete days.',
              style: style.bodySmall,
            ),
            smallSpace,
            Text(
              'Goals Achieved · ${p.days.values.where((d) => d["discipline_result"] == 1).length}',
            ),
            Text('Badges Earned · ${p.awards.length} / 14'),
            Text('Active Days · ${p.visits.total}'),
            Text(
              'Activity history covers up to 730 days.',
              style: style.bodySmall,
            ),
          ],
        ]),
        space,
      ],
    );
  }
}

class EditProfile extends StatefulWidget {
  const EditProfile(
    this.person,
    this.local, {
    super.key,
    this.recoverCamera = false,
  });
  final Person person;
  final Personal local;
  final bool recoverCamera;
  @override
  State<EditProfile> createState() => _EditProfileState();
}

class _EditProfileState extends State<EditProfile> {
  final form = GlobalKey<FormState>();
  late final draft = {
    'Full Name': widget.person.fullName,
    'Email Address': widget.person.email,
    ...widget.local.fields,
  };
  late Uint8List? image = widget.local.photo;
  bool saving = false;
  String get portraitName => [draft['Preferred Name'], draft['Full Name']]
      .map((value) => value?.trim() ?? '')
      .firstWhere((value) => value.isNotEmpty, orElse: () => '');
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.recoverCamera) pick(null);
    });
  }

  Future<void> pick(bool? camera) async {
    try {
      if (camera == null &&
          await profileChannel.invokeMethod<bool>('hasPendingCapture') !=
              true) {
        return;
      }
      if (!mounted) return;
      final source = await profileChannel.invokeMapMethod<String, Object?>(
        camera == null ? 'recoverPhoto' : 'profilePhoto',
        camera,
      );
      if (source == null || !mounted || saving) return;
      final bytes = await Navigator.push<Uint8List>(
        context,
        MaterialPageRoute(builder: (_) => CropPortrait(source)),
      );
      if (mounted && bytes != null) setState(() => image = bytes);
    } on MissingPluginException {
      if (camera == null) return;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Photo picker unavailable.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Cannot open photo. Retake it or choose a smaller image.',
            ),
          ),
        );
      }
    }
  }

  Future<void> save() async {
    if (saving) return;
    FocusScope.of(context).unfocus();
    final invalid = form.currentState!.validateGranularly();
    if (invalid.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && invalid.first.mounted) {
          Scrollable.ensureVisible(
            invalid.first.context,
            alignment: .25,
            duration: AppMotion.duration(context, AppMotion.page),
          );
        }
      });
      return;
    }
    setState(() => saving = true);
    try {
      await widget.local.save(draft, image);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() => saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save changes. Please retry.')),
      );
    }
  }

  Widget field(String key, int length, {TextInputType? type, String? hint}) =>
      TextFormField(
        initialValue: draft[key],
        keyboardType: type,
        maxLength: length,
        maxLines: key == 'Bio' ? 3 : 1,
        readOnly: key == 'Email Address' && widget.local.linked,
        decoration: InputDecoration(
          labelText: key,
          helperText: hint,
          helperMaxLines: 5,
          errorMaxLines: 3,
        ),
        onChanged: (v) => setState(() => draft[key] = v.trim()),
        autovalidateMode: AutovalidateMode.onUserInteraction,
        validator: (value) {
          final s = value?.trim() ?? '';
          if (key == 'Full Name' && s.isEmpty) return 'Enter your full name';
          if (key == 'Age' &&
              s.isNotEmpty &&
              !RegExp(r'^(?:[5-9]|[1-9][0-9]|1[01][0-9]|120)$').hasMatch(s)) {
            return 'Enter an age from 5 to 120';
          }
          if (key == 'Email Address' &&
              !widget.local.linked &&
              !RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(s)) {
            return 'Enter a valid email';
          }
          return null;
        },
      );
  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !saving,
      child: Scaffold(
        appBar: AppBar(title: const Text('Edit Profile')),
        body: AbsorbPointer(
          absorbing: saving,
          child: Form(
            key: form,
            child: Body([
              Portrait(portraitName, image),
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  AppIconButton(
                    tooltip: 'Choose from gallery',
                    icon: const Icon(Icons.photo_library_outlined),
                    onPressed: () => pick(false),
                  ),
                  AppIconButton(
                    tooltip: 'Take photo',
                    icon: const Icon(Icons.photo_camera_outlined),
                    onPressed: () => pick(true),
                  ),
                  if (image != null)
                    AppIconButton(
                      tooltip: 'Remove photo',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => setState(() => image = null),
                    ),
                ],
              ),
              const Text(
                'Changes stay on this device. Your sign-in details, signup age and protection mode stay the same.',
              ),
              space,
              field('Full Name', 120),
              field('Preferred Name', 40),
              field(
                'Age',
                3,
                type: TextInputType.number,
                hint: 'Optional display age only',
              ),
              field(
                'Email Address',
                254,
                type: TextInputType.emailAddress,
                hint: widget.local.linked
                    ? 'Linked email · read-only'
                    : 'Local display only',
              ),
              field('Bio', 160),
              for (final group in options.entries) ...[
                Text(group.key, style: Theme.of(context).textTheme.titleMedium),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final value in group.value)
                      AppChip(
                        label: Text(value),
                        selected: draft[group.key] == value,
                        onSelected: (v) => setState(() {
                          if (v) {
                            draft[group.key] = value;
                          } else {
                            draft.remove(group.key);
                          }
                        }),
                      ),
                  ],
                ),
                space,
              ],
              Text(
                'Member Since (local profile) · ${MaterialLocalizations.of(context).formatMediumDate(widget.local.since)}',
              ),
              space,
              AppButton(
                status: saving ? AppButtonStatus.loading : AppButtonStatus.idle,
                onPressed: saving ? null : save,
                child: const Text('Save Changes'),
              ),
              AppButton(
                variant: AppButtonVariant.text,
                onPressed: saving ? null : () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
