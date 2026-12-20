import 'dart:convert';
import 'dart:io';

import 'package:beneficiaries/banks.dart';
import 'package:beneficiaries/custom_banks.dart';
import 'package:beneficiaries/models.dart';
import 'package:beneficiaries/schema.dart';
import 'package:beneficiaries/store.dart';
import 'package:flutter_test/flutter_test.dart';

CustomBankDef def(String id, String name, {String prefix = '999', int width = 7, String suffix = '0001', bool verified = true}) =>
    CustomBankDef(id: id, name: name, prefix: prefix, width: width, suffix: suffix, verified: verified);

Person person(String name, List<Account> accounts) => Person(newId(), name, accounts);

void main() {
  late Directory dir, dir2;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('sijil_a');
    dir2 = Directory.systemTemp.createTempSync('sijil_b');
    setCustomBanks([]);
  });
  tearDown(() {
    dir.deleteSync(recursive: true);
    dir2.deleteSync(recursive: true);
    setCustomBanks([]);
  });

  Future<Store> openStore([Directory? d, DateTime Function()? clock]) async {
    final s = Store(d ?? dir, clock);
    await s.load();
    return s;
  }

  test('a saved bank works at once, survives a restart and is registered for the whole app', () async {
    final s = await openStore();
    expect(await s.saveCustomBank(def('c1', 'بنك')), isNull);
    expect(bankById('c1')!.bban('1234'), '99900012340001');
    setCustomBanks([]); // forget, as a fresh start would
    final again = await openStore();
    expect(again.customBanks.length, 1);
    expect(bankById('c1')!.label, 'بنك (مخصص)');
    expect(bankById('c1')!.bban('1234'), '99900012340001');
  });

  test('editing replaces the bank, and the same name is allowed for itself only', () async {
    final s = await openStore();
    await s.saveCustomBank(def('c1', 'بنك'));
    expect(await s.saveCustomBank(def('c1', 'بنك', prefix: '888')), isNull);
    expect(s.customBanks.length, 1);
    expect(bankById('c1')!.prefix, '888');
    expect(await s.saveCustomBank(def('c2', 'بنك', prefix: '777')), 'يوجد بنك بهذا الاسم');
    expect(await s.saveCustomBank(def('c3', 'بنكك', prefix: '777')), 'يوجد بنك بهذا الاسم');
  });

  test('bad formats, built-in ids and the limit are refused', () async {
    final s = await openStore();
    expect((await s.saveCustomBank(def('c1', 'بنك', width: 6)))!.startsWith('المجموع'), isTrue);
    expect(await s.saveCustomBank(def('bankak', 'اسم آخر')), 'معرّف غير صالح');
    expect(s.customBanks, isEmpty);
    for (var i = 0; i < kMaxCustomBanks; i++) {
      expect(await s.saveCustomBank(def('c$i', 'بنك $i')), isNull);
    }
    expect(await s.saveCustomBank(def('extra', 'زائد')), 'وصلت إلى الحد الأقصى للبنوك المخصصة');
  });

  test('a bank in use cannot be deleted; an unused one can', () async {
    final s = await openStore();
    await s.saveCustomBank(def('c1', 'بنك'));
    final p = person('أحمد', [Account('c1', '1234')]);
    await s.upsert(p);
    expect(s.accountsUsing('c1'), 1);
    expect((await s.deleteCustomBank('c1'))!.startsWith('لا يمكن حذفه'), isTrue);
    expect(s.customBanks.length, 1);
    await s.delete(p.id);
    expect(await s.deleteCustomBank('c1'), isNull);
    expect(bankById('c1'), isNull);
    expect((await openStore()).customBanks, isEmpty);
  });

  test('a custom bank change counts for the backup reminder', () async {
    var now = DateTime(2026, 3, 1);
    final s = await openStore(dir, () => now);
    await s.upsert(person('أحمد', [Account('bankak', '1234567')]));
    await s.markExported();
    now = now.add(const Duration(days: 1));
    await s.saveCustomBank(def('c1', 'بنك'));
    now = now.add(const Duration(days: 14));
    expect(s.backupDue(), isTrue);
  });

  group('export and import between two phones', () {
    test('an export carries only the custom banks it uses and says version 2; without them it stays version 1', () async {
      final s = await openStore();
      await s.saveCustomBank(def('c1', 'بنك أ'));
      await s.saveCustomBank(def('c2', 'بنك ب', prefix: '888'));
      final withC1 = person('أحمد', [Account('c1', '1234')]);
      final plain = person('سارة', [Account('bankak', '1234567')]);
      final j = jsonDecode(s.exportFor([withC1, plain])) as Map<String, dynamic>;
      expect(j['version'], 2);
      expect([for (final b in j['customBanks'] as List) (b as Map)['id']], ['c1']);
      expect((j['customBanks'] as List).first.containsKey('verified'), isFalse);
      final j2 = jsonDecode(s.exportFor([plain])) as Map<String, dynamic>;
      expect(j2['version'], 1);
      expect(j2.containsKey('customBanks'), isFalse);
    });

    test('the other phone gets the bank unverified and the same BBAN for the same account', () async {
      final a = await openStore(dir);
      await a.saveCustomBank(def('c1', 'بنك جديد', prefix: '555', width: 6, suffix: '00001'));
      final p = person('أحمد', [Account('c1', '1234')]);
      await a.upsert(p);
      final text = a.exportFor([p]);
      final bbanOnA = bankById('c1')!.bban('1234');

      setCustomBanks([]);
      final b = await openStore(dir2);
      final parsed = Store.parseExportFull(text)!;
      final plan = await b.importCustomBanks(parsed.customBanks);
      applyBankRemap(parsed.people, plan.remap);
      await b.importPeople(parsed.people, (i, l) async => (Resolution.skip, false));
      expect(b.customBanks.length, 1);
      expect(b.customBanks.first.verified, isFalse);
      expect(bankById('c1')!.label, 'بنك جديد (مخصص، غير مؤكد)');
      expect(b.people.first.accounts.first.bankId, 'c1');
      expect(bankById(b.people.first.accounts.first.bankId)!.bban('1234'), bbanOnA);
    });

    test('a file cannot make a bank verified', () async {
      final s = await openStore();
      final text = jsonEncode({
        'app': 'sijil',
        'version': 2,
        'people': [
          {'name': 'أحمد', 'accounts': [{'bank': 'c1', 'number': '1234'}]},
        ],
        'customBanks': [
          {'id': 'c1', 'name': 'بنك', 'prefix': '999', 'width': 7, 'suffix': '0001', 'verified': true},
        ],
      });
      final parsed = Store.parseExportFull(text)!;
      await s.importCustomBanks(parsed.customBanks);
      expect(s.customBanks.first.verified, isFalse);
    });

    test('a local bank with the same id but another format is not touched; the incoming one gets a new id', () async {
      final text = jsonEncode({
        'app': 'sijil',
        'version': 2,
        'people': [
          {'name': 'أحمد', 'accounts': [{'bank': 'c1', 'number': '1234'}]},
        ],
        'customBanks': [
          {'id': 'c1', 'name': 'بنك مستورد', 'prefix': '888', 'width': 7, 'suffix': '0001'},
        ],
      });
      final s = await openStore(dir2);
      await s.saveCustomBank(def('c1', 'بنك محلي', prefix: '999'));
      final parsed = Store.parseExportFull(text)!;
      final plan = await s.importCustomBanks(parsed.customBanks);
      applyBankRemap(parsed.people, plan.remap);
      await s.importPeople(parsed.people, (i, l) async => (Resolution.skip, false));
      expect(bankById('c1')!.prefix, '999');
      final newId = s.people.first.accounts.first.bankId;
      expect(newId != 'c1', isTrue);
      expect(bankById(newId)!.bban('1234'), '88800012340001');
    });

    test('the old parseExport still works and a file without banks imports as before', () async {
      final s = await openStore();
      final text = Store.exportJson([person('أحمد', [Account('bankak', '1234567')])]);
      expect(Store.parseExport(text)!.length, 1);
      final parsed = Store.parseExportFull(text)!;
      expect(parsed.customBanks, isEmpty);
      final plan = await s.importCustomBanks(parsed.customBanks);
      expect(plan.toAdd, isEmpty);
    });
  });

  group('the data file', () {
    test('a version 2 file is migrated to 3, backed up first, and saved with the bank list', () async {
      final original = jsonEncode({
        'version': 2,
        'people': [
          {'id': 'p1', 'name': 'أحمد', 'accounts': [{'bank': 'bankak', 'number': '1234567'}]},
        ],
      });
      File('${dir.path}/data.json').writeAsStringSync(original);
      final s = await openStore();
      expect(File('${dir.path}/data.json.premigrate.bak').readAsStringSync(), original);
      await s.saveCustomBank(def('c1', 'بنك'));
      final saved = jsonDecode(File('${dir.path}/data.json').readAsStringSync()) as Map<String, dynamic>;
      expect(saved['version'], kSchemaVersion);
      expect((saved['customBanks'] as List).length, 1);
      expect((saved['customBanks'] as List).first['verified'], isTrue);
    });

    test('unusable bank entries in the file are ignored, good ones kept', () async {
      File('${dir.path}/data.json').writeAsStringSync(jsonEncode({
        'version': 3,
        'people': [],
        'customBanks': [
          {'id': 'good', 'name': 'بنك', 'prefix': '999', 'width': 7, 'suffix': '0001', 'verified': true},
          {'id': 'bad', 'name': 'بنك سيئ', 'prefix': '999', 'width': 3, 'suffix': '0001'},
          'junk',
        ],
      }));
      final s = await openStore();
      expect([for (final d in s.customBanks) d.id], ['good']);
      expect(bankById('good'), isNotNull);
      expect(bankById('bad'), isNull);
    });

    test('migrate adds the empty list', () {
      expect(migrate({'version': 2, 'people': []})['customBanks'], equals([]));
      expect(migrate({'version': 3, 'customBanks': [1]})['customBanks'], equals([1]));
    });
  });
}
