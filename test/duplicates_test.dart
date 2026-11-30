import 'package:beneficiaries/duplicates.dart';
import 'package:beneficiaries/models.dart';
import 'package:flutter_test/flutter_test.dart';

Person p(String id, String name, List<Account> accounts, {bool pinned = false, int uses = 0, int last = 0}) =>
    Person(id, name, accounts, pinned: pinned, useCount: uses, lastUsed: last);

List<List<String>> ids(List<DuplicateGroup> gs) => [for (final g in gs) [for (final x in g.people) x.id]];

void main() {
  group('findDuplicates', () {
    test('the same bank and number is a duplicate, whatever the leading zeros', () {
      final gs = findDuplicates([
        p('1', 'أحمد', [Account('bankak', '1234567')]),
        p('2', 'محمد', [Account('bankak', '0001234567')]),
        p('3', 'سارة', [Account('okash', '9999999')]),
      ]);
      expect(ids(gs), [['1', '2']]);
      expect(gs.first.reasons, equals({DupReason.sameAccount}));
    });

    test('the same number at a different bank is not a duplicate', () {
      expect(findDuplicates([
        p('1', 'أحمد', [Account('bankak', '1234567')]),
        p('2', 'محمد', [Account('okash', '1234567')]),
      ]), isEmpty);
    });

    test('the same name is a duplicate, across alef and hamza spellings', () {
      final gs = findDuplicates([
        p('1', 'أحمد', [Account('bankak', '1111111')]),
        p('2', 'احمد', [Account('okash', '2222222')]),
      ]);
      expect(ids(gs), [['1', '2']]);
      expect(gs.first.reasons, equals({DupReason.sameName}));
    });

    test('links are followed: same account, then same name, gives one group of three', () {
      final gs = findDuplicates([
        p('1', 'أحمد', [Account('bankak', '1111111')]),
        p('2', 'علي', [Account('bankak', '1111111')]),
        p('3', 'علي', [Account('okash', '3333333')]),
      ]);
      expect(ids(gs), [['1', '2', '3']]);
      expect(gs.first.reasons, equals({DupReason.sameAccount, DupReason.sameName}));
    });

    test('nothing in common gives no groups; empty names and empty numbers prove nothing', () {
      expect(findDuplicates([
        p('1', 'أحمد', [Account('bankak', '1111111')]),
        p('2', 'سارة', [Account('okash', '2222222')]),
      ]), isEmpty);
      expect(findDuplicates([
        p('1', '', [Account('bankak', '')]),
        p('2', '  ', [Account('bankak', '000')]),
      ]), isEmpty);
    });

    test('one record with the same account twice is not its own duplicate', () {
      expect(findDuplicates([
        p('1', 'أحمد', [Account('bankak', '1111111'), Account('bankak', '01111111')]),
      ]), isEmpty);
    });

    test('groups that share an account come before name-only groups', () {
      final gs = findDuplicates([
        p('1', 'أبو بكر', [Account('bankak', '1111111')]),
        p('2', 'أبو بكر', [Account('okash', '2222222')]),
        p('3', 'زيد', [Account('fawry', '33333333')]),
        p('4', 'يزن', [Account('fawry', '33333333')]),
      ]);
      expect(ids(gs), [['3', '4'], ['1', '2']]);
    });

    test('an ignored group is left out, and comes back when its members change', () {
      final a = p('1', 'أحمد', [Account('bankak', '1111111')]);
      final b = p('2', 'أحمد', [Account('okash', '2222222')]);
      final sig = groupSignature([a, b]);
      expect(sig, groupSignature([b, a]));
      expect(findDuplicates([a, b], ignored: {sig}), isEmpty);
      final c = p('3', 'أحمد', [Account('fawry', '33333333')]);
      expect(ids(findDuplicates([a, b, c], ignored: {sig})), [['1', '2', '3']]);
    });

    test('the input list is not modified', () {
      final input = [
        p('2', 'ب', [Account('bankak', '1111111')]),
        p('1', 'أ', [Account('bankak', '1111111')]),
      ];
      findDuplicates(input);
      expect([for (final x in input) x.id], ['2', '1']);
    });
  });

  group('defaultKeep', () {
    test('pinned wins, then the most accounts, then the most used, then the first', () {
      expect(defaultKeep([p('1', 'أ', []), p('2', 'ب', [], pinned: true)]).id, '2');
      expect(defaultKeep([p('1', 'أ', [Account('bankak', '1')]), p('2', 'ب', [Account('bankak', '1'), Account('okash', '2')])]).id, '2');
      expect(defaultKeep([p('1', 'أ', [], uses: 1), p('2', 'ب', [], uses: 5)]).id, '2');
      expect(defaultKeep([p('1', 'أ', []), p('2', 'ب', [])]).id, '1');
    });
  });

  group('mergedPerson', () {
    test('keeps the id and name, combines the accounts once, kept record first', () {
      final keep = p('1', 'أحمد', [Account('bankak', '1111111'), Account('okash', '2222222')]);
      final other = p('2', 'احمد علي', [Account('okash', '0002222222'), Account('fawry', '33333333')]);
      final m = mergedPerson(keep, [other]);
      expect(m.id, '1');
      expect(m.name, 'أحمد');
      expect([for (final a in m.accounts) '${a.bankId}:${a.number}'], ['bankak:1111111', 'okash:2222222', 'fawry:33333333']);
    });

    test('pin if any was pinned, usage added, newest last use', () {
      final m = mergedPerson(
        p('1', 'أ', [], uses: 2, last: 100),
        [p('2', 'ب', [], pinned: true, uses: 3, last: 900), p('3', 'ج', [], uses: 1, last: 50)],
      );
      expect(m.pinned, isTrue);
      expect(m.useCount, 6);
      expect(m.lastUsed, 900);
    });

    test('the inputs are not changed and the accounts are copies', () {
      final keep = p('1', 'أ', [Account('bankak', '1111111')]);
      final other = p('2', 'ب', [Account('okash', '2222222')]);
      final m = mergedPerson(keep, [other]);
      expect(keep.accounts.length, 1);
      expect(other.accounts.length, 1);
      m.accounts.first.number = '9';
      expect(keep.accounts.first.number, '1111111');
    });
  });

  test('accountsCountText', () {
    expect(accountsCountText(1), 'حساب واحد');
    expect(accountsCountText(2), 'حسابان');
    expect(accountsCountText(3), '3 حسابات');
    expect(accountsCountText(10), '10 حسابات');
    expect(accountsCountText(11), '11 حساباً');
  });
}
