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
          Text(
            local.name(person),
            textAlign: TextAlign.center,
            style: style.titleLarge,
          ),
          Text(
            'Member since · ${MaterialLocalizations.of(context).formatMediumDate(local.since)}',
            textAlign: TextAlign.center,
          ),
        ]),
        space,
        if (p == null)
          Text(stats.hasError ? 'Statistics unavailable' : 'Reading history…')
        else
          LayoutBuilder(
            builder: (context, box) {
              final tiles = <Widget>[
                for (final e in {
                  'Consistency': p.visits,
                  'Discipline': p.goals,
                }.entries)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(e.key, style: style.titleSmall),
                      Text(
                        '${e.value.current} ${e.value.current == 1 ? "day" : "days"}',
                        style: style.titleMedium,
                      ),
                      const Text('Best'),
                      Text(
                        '${e.value.best} ${e.value.best == 1 ? "day" : "days"}',
                      ),
                    ],
                  ),
                Text(
                  'Total Time Saved · ${saved == null ? "Building baseline" : reading(saved)}',
                ),
                Text(
                  'Goals Achieved · ${p.days.values.where((d) => d["discipline_result"] == 1).length}',
                ),
                Text('Badges Earned · ${p.awards.length} / 14'),
                Text('Active Days · ${p.visits.total}'),
              ];
              return Table(
                defaultVerticalAlignment:
                    TableCellVerticalAlignment.intrinsicHeight,
                children: [
                  for (var i = 0; i < 6; i += 2)
                    TableRow(
                      children: [
                        for (final tile in tiles.skip(i).take(2))
                          Padding(
                            padding: const EdgeInsets.all(3),
                            child: Sheet([tile], padding: 12),
                          ),
                      ],
                    ),
                ],
              );
            },
          ),
        ExpansionTile(
          title: const Text('Personal details'),
          leading: const Icon(Icons.person_outline),
          children: [
            for (final e in {
              'Full Name': person.fullName,
              'Email Address': person.email,
              'Phone': person.phone,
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
              Text(e.value.isEmpty ? 'Not provided' : e.value),
            ],
            const Text(
              'Time saved sums decreases across consecutive complete days. History covers up to 730 days.',
            ),
          ],
        ),
        AppButton(
          onPressed: () async {
            final saved = await Navigator.push<bool>(
              context,
              MaterialPageRoute(
                builder: (_) => EditProfile(person, local, recoverCamera: true),
              ),
            );
            if (saved == true && context.mounted) ref.invalidate(personal);
          },
          icon: const Icon(Icons.edit_outlined),
          child: const Text('Edit Profile'),
        ),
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
    'Phone': widget.person.phone,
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
          if (s == ProfileContacts.reserved) return 'This value is reserved';
          if (key == 'Full Name' && s.isEmpty) return 'Enter your full name';
          if (key == 'Age' &&
              s.isNotEmpty &&
              !RegExp(r'^(?:[5-9]|[1-9][0-9]|1[01][0-9]|120)$').hasMatch(s)) {
            return 'Enter an age from 5 to 120';
          }
          if (key == 'Email Address' &&
              !widget.local.linked &&
              s.isNotEmpty &&
              !ProfileContacts.validEmail(s)) {
            return 'Enter a valid email';
          }
          if (key == 'Phone' &&
              s.isNotEmpty &&
              !ProfileContacts.validPhone(s)) {
            return 'Include your country code, e.g. +91';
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
              field(
                'Phone',
                32,
                type: TextInputType.phone,
                hint: 'Optional · Local display only',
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
