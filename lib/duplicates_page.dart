import 'package:flutter/material.dart';

import 'bank_badge.dart';
import 'banks.dart';
import 'common.dart';
import 'duplicates.dart';
import 'models.dart';

class DuplicatesPage extends StatefulWidget {
  const DuplicatesPage({super.key});

  @override
  State<DuplicatesPage> createState() => _DuplicatesPageState();
}

class _DuplicatesPageState extends State<DuplicatesPage> {
  /// For each group (by signature): the id of the record whose name and id are kept.
  final Map<String, String> _keep = {};

  String _keepIdFor(DuplicateGroup g) {
    final chosen = _keep[g.signature];
    if (chosen != null && g.people.any((p) => p.id == chosen)) return chosen;
    return defaultKeep(g.people).id;
  }

  Future<void> _merge(DuplicateGroup g) async {
    final keepId = _keepIdFor(g);
    final keep = g.people.firstWhere((p) => p.id == keepId);
    final others = g.people.where((p) => p.id != keepId).toList();
    final result = mergedPerson(keep, others);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('دمج السجلات؟'),
        content: Text(
          'ستُدمج هذه السجلات في «${keep.name}» ويصبح لديه ${accountsCountText(result.accounts.length)}. '
          'يمكنك التراجع بعد الدمج.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('دمج')),
        ],
      ),
    );
    if (ok != true) return;
    final undo = await store.mergePeople([for (final p in g.people) p.id], keepId: keepId);
    if (undo == null || !mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('تم دمج السجلات في «${keep.name}»'),
        duration: const Duration(seconds: 6),
        action: SnackBarAction(label: 'تراجع', onPressed: () => store.undoMerge(undo)),
      ));
  }

  void _ignore(DuplicateGroup g) {
    final signature = g.signature;
    store.ignoreDuplicateGroup(signature);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: const Text('لن تظهر هذه المجموعة مرة أخرى'),
        action: SnackBarAction(label: 'تراجع', onPressed: () => store.unignoreDuplicateGroup(signature)),
      ));
  }

  Widget _personRow(DuplicateGroup g, Person p, String keepId) {
    final selected = p.id == keepId;
    final cs = Theme.of(context).colorScheme;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      selected: selected,
      child: InkWell(
        onTap: () => setState(() => _keep[g.signature] = p.id),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                color: selected ? cs.primary : null),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(p.name, style: TextStyle(fontWeight: selected ? FontWeight.bold : FontWeight.normal)),
                for (final a in p.accounts)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Row(children: [
                      BankBadge(bankId: a.bankId, name: bankById(a.bankId)?.name ?? a.bankId, size: 18),
                      const SizedBox(width: 6),
                      Text(a.number, textDirection: TextDirection.ltr),
                    ]),
                  ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _groupCard(DuplicateGroup g) {
    final keepId = _keepIdFor(g);
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(spacing: 8, children: [
            if (g.reasons.contains(DupReason.sameAccount))
              const Chip(visualDensity: VisualDensity.compact, label: Text('نفس الحساب')),
            if (g.reasons.contains(DupReason.sameName))
              const Chip(visualDensity: VisualDensity.compact, label: Text('نفس الاسم')),
          ]),
          const SizedBox(height: 4),
          const Text('الاسم الذي سيبقى:'),
          for (final p in g.people) _personRow(g, p, keepId),
          const SizedBox(height: 4),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Wrap(spacing: 8, children: [
              TextButton(onPressed: () => _ignore(g), child: const Text('ليسوا نفس الشخص')),
              FilledButton(onPressed: () => _merge(g), child: const Text('دمج')),
            ]),
          ),
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('سجلات مكررة')),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final groups = findDuplicates(store.people, ignored: store.dupIgnored.toSet());
          if (groups.isEmpty) return const Center(child: Text('لا توجد سجلات مكررة'));
          return ListView(padding: const EdgeInsets.all(12), children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text('يبدو أن هذه السجلات لشخص واحد. اختر السجل الذي تريد الاحتفاظ باسمه ثم ادمجها، '
                  'أو أخبرنا أنهم أشخاص مختلفون.'),
            ),
            for (final g in groups) _groupCard(g),
          ]);
        },
      ),
    );
  }
}
