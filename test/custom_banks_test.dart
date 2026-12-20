import 'package:beneficiaries/banks.dart';
import 'package:beneficiaries/custom_banks.dart';
import 'package:beneficiaries/models.dart';
import 'package:flutter_test/flutter_test.dart';

CustomBankDef def(
  String id,
  String name, {
  String prefix = '999',
  int width = 7,
  String suffix = '0001',
  bool verified = false,
}) => CustomBankDef(
  id: id,
  name: name,
  prefix: prefix,
  width: width,
  suffix: suffix,
  verified: verified,
);

String? check({
  String name = 'بنك جديد',
  String prefix = '999',
  String width = '7',
  String suffix = '0001',
  String? ignoreId,
  Iterable<Bank> existing = const [],
}) => validateCustomBank(
  name: name,
  prefix: prefix,
  widthText: width,
  suffix: suffix,
  ignoreId: ignoreId,
  existing: existing,
);

int n = 0;
String nextId() => 'new_${n++}';

void main() {
  setUp(() => setCustomBanks([]));

  group('validateCustomBank', () {
    test('a good format passes, with or without a suffix', () {
      expect(check(), isNull);
      expect(check(prefix: '999', width: '11', suffix: ''), isNull);
    });
    test('the name is required, trimmed and limited to 40 characters', () {
      expect(check(name: ''), 'اكتب اسم البنك');
      expect(check(name: '   '), 'اكتب اسم البنك');
      expect(check(name: 'ا' * 41) != null, isTrue);
      expect(check(name: 'ا' * 40), isNull);
    });
    test('a name that exists is refused, spelling tolerant, except for the bank being edited', () {
      final existing = [
        const Bank('bankak', 'بنكك', '', '040', 7, '0001'),
        def('c1', 'أمان').toBank(),
      ];
      expect(check(name: 'بنكك', existing: existing), 'يوجد بنك بهذا الاسم');
      expect(check(name: 'امان', existing: existing), 'يوجد بنك بهذا الاسم');
      expect(check(name: 'امان', existing: existing, ignoreId: 'c1'), isNull);
    });
    test('prefix and suffix are digits only; the prefix is required', () {
      expect(check(prefix: ''), 'اكتب بداية الرقم (رمز البنك)');
      expect(check(prefix: '04a')!.contains('أرقام فقط'), isTrue);
      expect(check(suffix: '00x1')!.contains('أرقام فقط'), isTrue);
    });
    test('the number of account digits must be a positive number', () {
      expect(check(width: ''), 'اكتب عدد خانات رقم الحساب');
      expect(check(width: 'x'), 'اكتب عدد خانات رقم الحساب');
      expect(check(width: '0'), 'اكتب عدد خانات رقم الحساب');
      expect(check(width: '-3'), 'اكتب عدد خانات رقم الحساب');
    });
    test('prefix + account digits + suffix must be exactly 14 and the message says the sum', () {
      expect(check(width: '6')!.startsWith('المجموع 13 وليس 14'), isTrue);
      expect(check(width: '8')!.startsWith('المجموع 15 وليس 14'), isTrue);
      expect(check(prefix: '99', width: '8', suffix: '0001'), isNull);
    });
  });

  group('CustomBankDef', () {
    test('the bank converts like a built-in one: zero padded, leading zeros ignored, too long refused', () {
      final b = def(
        'c1',
        'بنك',
        prefix: '999',
        width: 7,
        suffix: '0001',
      ).toBank();
      expect(b.bban('1234'), '99900012340001');
      expect(b.bban('0001234'), '99900012340001');
      expect(b.bban('12345678'), isNull);
      expect(b.custom, isTrue);
    });
    test('the label says custom, and unverified until confirmed', () {
      expect(def('c1', 'بنك').toBank().label, 'بنك (مخصص، غير مؤكد)');
      expect(def('c1', 'بنك', verified: true).toBank().label, 'بنك (مخصص)');
      expect(def('c1', 'بنك', verified: true).toBank().verified, isTrue);
      expect(banks.every((b) => !b.custom && b.verified), isTrue);
    });
    test(
      'json round trip keeps everything; the shared form leaves out verified',
      () {
        final d = def('c1', 'بنك', verified: true);
        final back = CustomBankDef.fromJson(d.toJson());
        expect(
          [
            back.id,
            back.name,
            back.prefix,
            back.width,
            back.suffix,
            back.verified,
          ],
          ['c1', 'بنك', '999', 7, '0001', true],
        );
        expect(d.toJson(shared: true).containsKey('verified'), isFalse);
      },
    );
    test('junk json does not crash', () {
      final d = CustomBankDef.fromJson({'id': 5, 'width': 'x', 'prefix': null});
      expect(d.width, 0);
      expect(isValidCustomBank(d), isFalse);
    });
  });

  group('registry', () {
    test(
      'bankById and allBanks include the custom banks, built-in ones first',
      () {
        expect(bankById('c1'), isNull);
        setCustomBanks([def('c1', 'بنك').toBank()]);
        expect(bankById('c1')!.name, 'بنك');
        expect(allBanks().length, banks.length + 1);
        expect(allBanks().last.id, 'c1');
        expect(allBanks().first.id, banks.first.id);
        setCustomBanks([]);
        expect(bankById('c1'), isNull);
        expect(bankById('bankak')!.verified, isTrue);
      },
    );
  });

  group('sanitizeImportedBank', () {
    test('keeps a good bank but never verified, trims the name', () {
      final d = sanitizeImportedBank(def('c1', '  بنك  ', verified: true))!;
      expect(d.verified, isFalse);
      expect(d.name, 'بنك');
    });
    test('refuses bad ids and bad formats', () {
      expect(sanitizeImportedBank(def('bad id!', 'بنك')), isNull);
      expect(sanitizeImportedBank(def('', 'بنك')), isNull);
      expect(sanitizeImportedBank(def('c' * 41, 'بنك')), isNull);
      expect(sanitizeImportedBank(def('c1', 'بنك', width: 6)), isNull);
      expect(sanitizeImportedBank(def('c1', '')), isNull);
    });
  });

  group('planBankImport', () {
    test(
      'a new bank is added under its own id, unverified, nothing to remap',
      () {
        final p = planBankImport([def('c1', 'بنك')], [], newId: nextId);
        expect(p.toAdd.map((d) => d.id), ['c1']);
        expect(p.toAdd.first.verified, isFalse);
        expect(p.remap, isEmpty);
        expect(p.rejected, 0);
      },
    );
    test('the same id and the same format is already here', () {
      final p = planBankImport(
        [def('c1', 'بنك')],
        [def('c1', 'بنك', verified: true)],
        newId: nextId,
      );
      expect(p.toAdd, isEmpty);
      expect(p.remap, isEmpty);
    });
    test('the same id with another format gets a new id and the accounts are redirected', () {
      final p = planBankImport(
        [def('c1', 'بنك آخر', prefix: '888')],
        [def('c1', 'بنك')],
        newId: nextId,
      );
      expect(p.toAdd.length, 1);
      expect(p.toAdd.first.id != 'c1', isTrue);
      expect(p.toAdd.first.prefix, '888');
      expect(p.remap['c1'], p.toAdd.first.id);
    });
    test('the same format and name under another id is the same bank: use the local one', () {
      final p = planBankImport(
        [def('zz', 'بنك')],
        [def('c1', 'بنك', verified: true)],
        newId: nextId,
      );
      expect(p.toAdd, isEmpty);
      expect(p.remap['zz'], 'c1');
    });
    test('an id that belongs to a built-in bank is never reused', () {
      final p = planBankImport([def('bankak', 'بنك مختلف')], [], newId: nextId);
      expect(p.toAdd.first.id != 'bankak', isTrue);
      expect(p.remap['bankak'], p.toAdd.first.id);
    });
    test('a name that is taken gets a marker', () {
      final p = planBankImport(
        [def('c2', 'بنكك', prefix: '888')],
        [],
        newId: nextId,
      );
      expect(p.toAdd.first.name, 'بنكك (مستورد)');
    });
    test('two imported banks with the same name and format become one', () {
      final p = planBankImport(
        [def('a', 'بنك'), def('b', 'بنك')],
        [],
        newId: nextId,
      );
      expect(p.toAdd.length, 1);
      expect(p.remap['b'], 'a');
    });
    test('unusable banks are counted and skipped', () {
      final p = planBankImport(
        [def('bad id', 'بنك'), def('c1', 'بنك', width: 3)],
        [],
        newId: nextId,
      );
      expect(p.toAdd, isEmpty);
      expect(p.rejected, 2);
    });
    test(
      'limits: at most 50 banks are read from a file and 100 are kept in total',
      () {
        final many = [
          for (var i = 0; i < 80; i++)
            def('m$i', 'بنك رقم $i', prefix: '9${i % 10}${i ~/ 10}'),
        ];
        expect(
          planBankImport(many, [], newId: nextId).toAdd.length,
          lessThanOrEqualTo(50),
        );
        final local = [for (var i = 0; i < 100; i++) def('l$i', 'محلي $i')];
        final p = planBankImport(
          [def('x', 'جديد', prefix: '777')],
          local,
          newId: nextId,
        );
        expect(p.toAdd, isEmpty);
        expect(p.rejected, 1);
      },
    );
  });

  test(
    'applyBankRemap points the accounts at the new ids and leaves the others',
    () {
      final people = [
        Person('1', 'أ', [Account('c1', '111'), Account('bankak', '222')]),
        Person('2', 'ب', [Account('c1', '333'), Account('c9', '444')]),
      ];
      applyBankRemap(people, {'c1': 'c1x'});
      expect(
        [
          for (final p in people)
            for (final a in p.accounts) a.bankId,
        ],
        ['c1x', 'bankak', 'c1x', 'c9'],
      );
      applyBankRemap(people, {});
      expect(people.first.accounts.first.bankId, 'c1x');
    },
  );

  test('neededCustomBanks returns only the banks the records use', () {
    final custom = [def('c1', 'بنك أ'), def('c2', 'بنك ب', prefix: '888')];
    final people = [
      Person('1', 'أ', [Account('c2', '111'), Account('bankak', '222')]),
    ];
    expect([for (final d in neededCustomBanks(people, custom)) d.id], ['c2']);
    expect(neededCustomBanks([], custom), isEmpty);
  });
  test('width handles different JSON types safely', () {
    expect(CustomBankDef.fromJson({'width': 7}).width, 7);
    expect(CustomBankDef.fromJson({'width': 7.0}).width, 7);
    expect(CustomBankDef.fromJson({'width': '7'}).width, 7);
    expect(CustomBankDef.fromJson({'width': 'x'}).width, 0);
    expect(CustomBankDef.fromJson({'width': null}).width, 0);
    expect(CustomBankDef.fromJson({'width': true}).width, 0);
  });
}
