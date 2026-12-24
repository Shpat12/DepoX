import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../core/session.dart';
import '../core/update.dart';
import '../ui.dart';

/// Njoftimi në krye të faqes kur ka version të ri; nuk shfaqet te arka, që të mos e ndërpresë shitjen.
class UpdateNote extends StatelessWidget {
  const UpdateNote({super.key});
  @override
  Widget build(BuildContext context) => ListenableBuilder(listenable: updater, builder: (context, _) => updater.quiet
      ? const SizedBox.shrink()
      : Note('Ka version të ri: ${updater.newest!.version}. Të dhënat e kësaj pajisjeje mbeten.', trailing: Wrap(spacing: 6, runSpacing: 6, children: [
          Btn('Përditëso', () => updateNow(context, updater.newest!), small: true, kind: K.primary),
          Btn('Më vonë', updater.later, small: true),
        ])));
}

Future<void> updateNow(BuildContext context, Release r) => modal<void>(context, 'Versioni ${r.version}', (_) => _Update(r));

class _Update extends StatefulWidget {
  const _Update(this.r);
  final Release r;
  @override
  State<_Update> createState() => _UpdateState();
}

class _UpdateState extends State<_Update> with Busy {
  double done = 0;
  bool stop = false;
  @override
  void dispose() {
    stop = true;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final blocked = busy ? null : updater.blocker(), mb = widget.r.size / 1048576;
    return Gap([
      Text(updater.platform == 'android'
          ? 'Shkarkohen ${mb.toStringAsFixed(0)} MB, pastaj Android-i ju pyet nëse doni ta instaloni. Shtypni «Përditëso» ose «Instalo», dhe në fund hapeni përsëri aplikacionin.'
          : 'Shkarkohen ${mb.toStringAsFixed(0)} MB. Pastaj programi mbyllet, përditësohet dhe hapet përsëri vetë, zakonisht brenda një minute.'),
      const Muted('Kyçja, cilësimet dhe të dhënat në këtë pajisje mbeten.', small: false),
      if (blocked != null) Note(blocked, bad: true),
      if (busy) ...[
        LinearProgressIndicator(value: done == 0 || done >= 1 ? null : done),
        Muted(done >= 1 ? 'Po instalohet…' : done == 0 ? 'Po fillon…' : 'Po shkarkohet: ${(done * 100).floor()}%', small: false),
      ],
      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        Btn(busy ? 'Ndërprite' : 'Mbyll', () => Navigator.pop(context)),
        const SizedBox(width: 8),
        Btn('Përditëso tani', blocked != null ? null : () => run(() async {
              done = 0;
              await updater.install(widget.r, stop: () => stop, progress: (p) {
                if (mounted && (p >= 1 || p - done > .01)) setState(() => done = p);
              });
            }), busy: busy, kind: K.primary, icon: LucideIcons.download),
      ]),
    ]);
  }
}
