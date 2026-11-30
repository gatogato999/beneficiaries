import 'dart:io';

import 'package:beneficiaries/duplicates.dart';
import 'package:beneficiaries/models.dart';
import 'package:beneficiaries/store.dart';
import 'package:flutter_test/flutter_test.dart';

Future<Store> openStore(Directory dir, [DateTime Function()? clock]) async {
  final s = Store(dir, clock);
  await s.load();
  return s;
}

Person person(String name, List<Account> accounts) => Person(newId(), name, accounts);

List<String> accountsOf(Person p) => [for (final a in p.accounts) '${a.bankId}:${a.number}'];

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('sijil_test'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('merging combines the accounts into the kept record and removes the others, and it is saved', () async {
    final s = await openStore(dir);
    final a = person('أحمد', [Account('bankak', '1111111')]);
    final b = person('احمد علي', [Account('bankak', '1111111'), Account('okash', '2222222')]);
    final c = person('سارة', [Account('fawry', '33333333')]);
    for (final x in [a, b, c]) {
      await s.upsert(x);
    }
    final undo = await s.mergePeople([a.id, b.id], keepId: a.id);
    expect(undo != null, isTrue);
    expect(s.people.length, 2);
    expect(s.byId(b.id), isNull);
    expect(accountsOf(s.byId(a.id)!), ['bankak:1111111', 'okash:2222222']);
    expect(s.byId(a.id)!.name, 'أحمد');
    final again = await openStore(dir);
    expect(again.people.length, 2);
    expect(accountsOf(again.byId(a.id)!), ['bankak:1111111', 'okash:2222222']);
    expect(findDuplicates(again.people), isEmpty);
  });

  test('undo brings back every record exactly as it was', () async {
    final s = await openStore(dir);
    final a = Person(newId(), 'أحمد', [Account('bankak', '1111111')], pinned: false, useCount: 2, lastUsed: 100);
    final b = Person(newId(), 'احمد', [Account('okash', '2222222')], pinned: true, useCount: 5, lastUsed: 900);
    await s.upsert(a);
    await s.upsert(b);
    final undo = await s.mergePeople([a.id, b.id], keepId: a.id);
    expect(s.byId(a.id)!.pinned, isTrue);
    expect(s.byId(a.id)!.useCount, 7);
    await s.undoMerge(undo!);
    final back = await openStore(dir);
    expect(back.people.length, 2);
    final ra = back.byId(a.id)!, rb = back.byId(b.id)!;
    expect(accountsOf(ra), ['bankak:1111111']);
    expect([ra.pinned, ra.useCount, ra.lastUsed], [false, 2, 100]);
    expect(accountsOf(rb), ['okash:2222222']);
    expect([rb.pinned, rb.useCount, rb.lastUsed, rb.name], [true, 5, 900, 'احمد']);
  });

  test('undo still works if the kept record was deleted in the meantime', () async {
    final s = await openStore(dir);
    final a = person('أحمد', [Account('bankak', '1111111')]);
    final b = person('احمد', [Account('okash', '2222222')]);
    await s.upsert(a);
    await s.upsert(b);
    final undo = await s.mergePeople([a.id, b.id], keepId: a.id);
    await s.delete(a.id);
    await s.undoMerge(undo!);
    expect(s.people.length, 2);
    expect(accountsOf(s.byId(a.id)!), ['bankak:1111111']);
  });

  test('pending import conflicts follow the merge and go back on undo', () async {
    final s = await openStore(dir);
    final a = person('منى', [Account('bankak', '1111111')]);
    final b = person('منى', [Account('okash', '2222222')]);
    await s.upsert(a);
    await s.upsert(b);
    await s.importPeople(
      [person('منى', [Account('okash', '2222222'), Account('fawry', '33333333')])],
      (inc, loc) async => (Resolution.later, false),
    );
    expect(s.pending.length, 1);
    final pointedAt = s.pending.first.localId;
    final target = pointedAt == a.id ? a : b; // the record the conflict points at
    final kept = pointedAt == a.id ? b : a; // keep the other one, so the target is merged away
    final undo = await s.mergePeople([a.id, b.id], keepId: kept.id);
    expect(s.byId(target.id), isNull);
    expect(s.pending.first.localId, kept.id);
    await s.undoMerge(undo!);
    expect(s.pending.first.localId, pointedAt);
  });

  test('a merge is a change for the backup reminder', () async {
    var now = DateTime(2026, 3, 1);
    final s = await openStore(dir, () => now);
    final a = person('أحمد', [Account('bankak', '1111111')]);
    final b = person('احمد', [Account('okash', '2222222')]);
    await s.upsert(a);
    await s.upsert(b);
    await s.markExported();
    now = now.add(const Duration(days: 1));
    await s.mergePeople([a.id, b.id], keepId: a.id);
    now = now.add(const Duration(days: 14));
    expect(s.backupDue(), isTrue);
  });

  test('nothing to merge returns null and changes nothing', () async {
    final s = await openStore(dir);
    final a = person('أحمد', [Account('bankak', '1111111')]);
    final b = person('احمد', [Account('okash', '2222222')]);
    await s.upsert(a);
    await s.upsert(b);
    expect(await s.mergePeople([a.id, b.id], keepId: 'nope'), isNull);
    expect(await s.mergePeople([a.id], keepId: a.id), isNull);
    expect(await s.mergePeople([a.id, 'ghost'], keepId: a.id), isNull);
    expect(await s.mergePeople([b.id], keepId: a.id), isNull);
    expect(s.people.length, 2);
  });

  group('ignoring a group', () {
    test('is saved, can be undone, and keeps at most 200', () async {
      final s = await openStore(dir);
      await s.ignoreDuplicateGroup('a|b');
      await s.ignoreDuplicateGroup('a|b');
      expect(s.dupIgnored, ['a|b']);
      expect((await openStore(dir)).dupIgnored, ['a|b']);
      await s.unignoreDuplicateGroup('a|b');
      expect(s.dupIgnored, isEmpty);
      for (var i = 0; i < 205; i++) {
        await s.ignoreDuplicateGroup('g$i');
      }
      expect(s.dupIgnored.length, 200);
      expect(s.dupIgnored.last, 'g204');
      expect(s.dupIgnored.contains('g0'), isFalse);
    });

    test('hides the group in findDuplicates', () async {
      final s = await openStore(dir);
      final a = person('أحمد', [Account('bankak', '1111111')]);
      final b = person('احمد', [Account('okash', '2222222')]);
      await s.upsert(a);
      await s.upsert(b);
      expect(findDuplicates(s.people, ignored: s.dupIgnored.toSet()).length, 1);
      await s.ignoreDuplicateGroup(findDuplicates(s.people).first.signature);
      expect(findDuplicates(s.people, ignored: s.dupIgnored.toSet()), isEmpty);
    });
  });
}
