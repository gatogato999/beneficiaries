import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'backup_reminder.dart';
import 'banks.dart';
import 'custom_banks.dart';
import 'duplicates.dart';
import 'models.dart';
import 'schema.dart';

class ImportReport {
  int added = 0, merged = 0, separate = 0, skipped = 0, later = 0;
}

/// What is needed to undo a merge of duplicate records.
class MergeUndo {
  final Person keptBefore; // a deep copy of the kept record as it was
  final List<Person> removed; // the records that were merged into it
  final List<(Pending, Pending)> repointed; // pending conflicts moved to the kept record: (now, before)
  MergeUndo(this.keptBefore, this.removed, this.repointed);
}

/// An export file after reading: the records and the custom banks they use.
class ParsedExport {
  final List<Person> people;
  final List<CustomBankDef> customBanks;
  ParsedExport(this.people, this.customBanks);
}

class Store extends ChangeNotifier {
  final List<Person> people = [];
  final List<Pending> pending = [];

  /// Small settings kept in data.json (for example the last bank chosen in the converter).
  final Map<String, dynamic> prefs = {};

  /// Banks the user added (or imported). Their formats are registered in banks.dart for the whole app.
  final List<CustomBankDef> customBanks = [];

  /// Increases on every change that listeners are told about (not on silent usage counting).
  int revision = 0;

  String? get sortModeName => prefs['sortMode'] as String?;

  Future<void> setSortMode(String name) {
    if (sortModeName == name) return Future.value();
    prefs['sortMode'] = name;
    return _save();
  }

  // ---- backup reminder -------------------------------------------------------------------------
  // `dirtySince`: when the first change after the last full backup was made (cleared by a backup).
  // Pins, usage counts and sort choices are personal and not part of a backup, so they never count as changes.

  int? _prefMs(String key) => (prefs[key] as num?)?.toInt();

  void _markDirty() {
    prefs['dirtySince'] ??= _clock().millisecondsSinceEpoch;
  }

  /// When a full backup (share all or save all) was last made on this phone, or null.
  DateTime? get lastExport {
    final ms = _prefMs('lastExport');
    return ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
  }

  /// True when the "save a backup" banner should be shown now.
  bool backupDue() => shouldRemindBackup(
        recordCount: people.length,
        dirtySinceMs: _prefMs('dirtySince'),
        snoozeUntilMs: _prefMs('snoozeUntil'),
        now: _clock(),
      );

  /// Days since the first change that is not in any backup (0 when there is none).
  int daysSinceUnsavedChange() {
    final ms = _prefMs('dirtySince');
    return ms == null ? 0 : daysBetween(DateTime.fromMillisecondsSinceEpoch(ms), _clock());
  }

  /// Call after a full backup was made.
  Future<void> markExported({DateTime? now}) {
    prefs['lastExport'] = (now ?? _clock()).millisecondsSinceEpoch;
    prefs.remove('dirtySince');
    prefs.remove('snoozeUntil');
    return _save();
  }

  /// "Later": hides the banner for [kSnoozeDays] days.
  Future<void> snoozeBackupReminder({DateTime? now}) {
    prefs['snoozeUntil'] = (now ?? _clock()).add(const Duration(days: kSnoozeDays)).millisecondsSinceEpoch;
    return _save();
  }

  // ---- custom banks ----------------------------------------------------------------------------
  void _applyCustomBanks() => setCustomBanks([for (final d in customBanks) d.toBank()]);

  /// How many saved accounts use this bank.
  int accountsUsing(String bankId) =>
      people.fold(0, (n, p) => n + p.accounts.where((a) => a.bankId == bankId).length);

  /// Adds a custom bank, or replaces the one with the same id. Returns an error text, or null when it was saved.
  Future<String?> saveCustomBank(CustomBankDef d) async {
    final isNew = !customBanks.any((x) => x.id == d.id);
    if (isNew && customBanks.length >= kMaxCustomBanks) return 'وصلت إلى الحد الأقصى للبنوك المخصصة';
    if (banks.any((b) => b.id == d.id)) return 'معرّف غير صالح';
    final error = validateCustomBank(
      name: d.name,
      prefix: d.prefix,
      widthText: '${d.width}',
      suffix: d.suffix,
      ignoreId: d.id,
      existing: allBanks(),
    );
    if (error != null) return error;
    final i = customBanks.indexWhere((x) => x.id == d.id);
    if (i >= 0) {
      customBanks[i] = d;
    } else {
      customBanks.add(d);
    }
    _applyCustomBanks();
    _markDirty();
    await _save();
    return null;
  }

  /// Deletes a custom bank that no saved account uses. Returns an error text, or null when it was deleted.
  Future<String?> deleteCustomBank(String id) async {
    final n = accountsUsing(id);
    if (n > 0) return 'لا يمكن حذفه: ${accountsCountText(n)} تستخدمه';
    customBanks.removeWhere((x) => x.id == id);
    _applyCustomBanks();
    _markDirty();
    await _save();
    return null;
  }

  /// Adds the custom banks of an import file as planned by [planBankImport]. Call [applyBankRemap] on the
  /// imported records with the returned plan before importing them.
  Future<BankImportPlan> importCustomBanks(List<CustomBankDef> incoming) async {
    final plan = planBankImport(incoming, customBanks, newId: () => 'custom_${newId()}');
    if (plan.toAdd.isNotEmpty) {
      customBanks.addAll(plan.toAdd);
      _applyCustomBanks();
      _markDirty();
      await _save();
    }
    return plan;
  }

  // ---- duplicates ------------------------------------------------------------------------------
  List<String> get dupIgnored => ((prefs['dupIgnored'] as List?) ?? const []).cast<String>();

  /// "These are different people": the group is not offered again unless its members change.
  Future<void> ignoreDuplicateGroup(String signature) {
    final list = [...dupIgnored];
    if (list.contains(signature)) return Future.value();
    list.add(signature);
    prefs['dupIgnored'] = list.length > 200 ? list.sublist(list.length - 200) : list;
    return _save();
  }

  Future<void> unignoreDuplicateGroup(String signature) {
    prefs['dupIgnored'] = [...dupIgnored]..remove(signature);
    return _save();
  }

  /// Merges the records in [ids] into [keepId] (its id and name stay, the accounts are combined, the others are
  /// removed). Pending import conflicts that pointed at a removed record now point at the kept one.
  /// Returns what is needed to undo it, or null when there was nothing to merge.
  Future<MergeUndo?> mergePeople(List<String> ids, {required String keepId}) async {
    final keep = byId(keepId);
    if (keep == null || !ids.contains(keepId)) return null;
    final others = <Person>[];
    for (final id in ids) {
      final p = id == keepId ? null : byId(id);
      if (p != null) others.add(p);
    }
    if (others.isEmpty) return null;

    final before = keep.copyWith(accounts: [for (final a in keep.accounts) Account(a.bankId, a.number)]);
    final merged = mergedPerson(keep, others);
    final removedIds = {for (final o in others) o.id};
    people.removeWhere((p) => removedIds.contains(p.id));
    keep.accounts = merged.accounts;
    keep.pinned = merged.pinned;
    keep.useCount = merged.useCount;
    keep.lastUsed = merged.lastUsed;

    final repointed = <(Pending, Pending)>[];
    for (var i = 0; i < pending.length; i++) {
      final old = pending[i];
      if (removedIds.contains(old.localId)) {
        final now = Pending(old.incoming, keepId);
        pending[i] = now;
        repointed.add((now, old));
      }
    }
    _markDirty();
    await _save();
    return MergeUndo(before, others, repointed);
  }

  Future<void> undoMerge(MergeUndo u) async {
    final keep = byId(u.keptBefore.id);
    if (keep == null) {
      people.add(u.keptBefore);
    } else {
      keep.name = u.keptBefore.name;
      keep.accounts = u.keptBefore.accounts;
      keep.pinned = u.keptBefore.pinned;
      keep.useCount = u.keptBefore.useCount;
      keep.lastUsed = u.keptBefore.lastUsed;
    }
    for (final p in u.removed) {
      if (byId(p.id) == null) people.add(p);
    }
    for (final (now, old) in u.repointed) {
      final i = pending.indexOf(now);
      if (i >= 0) pending[i] = old;
    }
    _markDirty();
    await _save();
  }

  String? get lastBank => prefs['lastBank'] as String?;

  Future<void> setLastBank(String id) {
    if (lastBank == id) return Future.value();
    prefs['lastBank'] = id;
    return _save();
  }
  late File _file;

  /// Folder that holds data.json. Null in the app (the documents folder is used); tests pass a temp folder.
  final Directory? _dir;
  final DateTime Function() _clock;
  Store([this._dir, DateTime Function()? clock]) : _clock = clock ?? DateTime.now;

  Future<void> load() async {
    final dir = _dir ?? await getApplicationDocumentsDirectory();
    _file = File('${dir.path}/data.json');
    if (await _file.exists()) {
      try {
        var j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
        final from = schemaVersionOf(j);
        if (from != kSchemaVersion) {
          // Keep the file as it was before its layout is touched: older files before the migration,
          // newer ones (made by a newer app) before this version overwrites them.
          await _backup(from < kSchemaVersion ? 'premigrate.bak' : 'newer.bak');
        }
        j = migrate(j);
        final loadedPeople = (j['people'] as List).map((e) => Person.fromJson(e)).toList();
        final loadedPending = ((j['pending'] ?? []) as List).map((e) => Pending.fromJson(e)).toList();
        final p = j['prefs'];
        final loadedBanks = _parseCustomBanks(j['customBanks']).where(isValidCustomBank).toList();
        people.addAll(loadedPeople);
        pending.addAll(loadedPending);
        if (p is Map) prefs.addAll(p.cast<String, dynamic>());
        customBanks.addAll(loadedBanks);
      } catch (_) {
        await _backup('bak'); // keep the unreadable file
      }
    }
    _sort();
    _applyCustomBanks();
    if (people.isNotEmpty && prefs['lastExport'] == null && prefs['dirtySince'] == null) {
      // Records from before the reminder existed: the 14 days start now (and are saved, so they are not restarted).
      _markDirty();
      await _save(notify: false);
    }
  }

  /// Copies data.json next to itself; a failing backup must never stop the app from starting.
  Future<void> _backup(String suffix) async {
    try {
      await _file.copy('${_file.path}.$suffix');
    } catch (_) {}
  }

  void _sort() => people.sort((a, b) => normName(a.name).compareTo(normName(b.name)));

  Future<void> _queue = Future.value();

  /// Writes are queued so two quick saves can never interleave on the temp file.
  Future<void> _save({bool notify = true}) {
    _sort();
    final data = jsonEncode({
      'version': kSchemaVersion,
      'people': people.map((p) => p.toJson()).toList(),
      'pending': pending.map((p) => p.toJson()).toList(),
      'prefs': prefs,
      'customBanks': customBanks.map((d) => d.toJson()).toList(),
    });
    final job = _queue.then((_) async {
      final tmp = File('${_file.path}.tmp');
      await tmp.writeAsString(data, flush: true);
      await tmp.rename(_file.path);
    });
    _queue = job.catchError((_) {});
    if (notify) {
      revision++;
      notifyListeners();
    }
    return job;
  }

  Person? byId(String id) {
    for (final p in people) {
      if (p.id == id) return p;
    }
    return null;
  }

  Future<void> upsert(Person p) async {
    final i = people.indexWhere((x) => x.id == p.id);
    if (i >= 0) {
      people[i] = p;
    } else {
      people.add(p);
    }
    _markDirty();
    await _save();
  }

  Future<void> delete(String id) async {
    people.removeWhere((p) => p.id == id);
    _markDirty();
    await _save();
  }

  /// Puts a deleted record back with its old id (used by "undo"). Does nothing if it is already there.
  Future<void> restore(Person p) async {
    if (byId(p.id) != null) return;
    await upsert(p);
  }

  /// Pins or unpins a record. Pins are personal: they are not exported or imported.
  Future<void> togglePin(String id) {
    final p = byId(id);
    if (p == null) return Future.value();
    p.pinned = !p.pinned;
    return _save();
  }

  /// Counts a copy of one of the record's numbers (used by the "recent" and "most used" sorting).
  /// Personal data: not exported. It saves without notifying listeners, so the list
  /// does not re-sort while you are still copying.
  Future<void> recordUse(String id, {DateTime? now}) {
    final p = byId(id);
    if (p == null) return Future.value();
    p.useCount++;
    p.lastUsed = (now ?? DateTime.now()).millisecondsSinceEpoch;
    return _save(notify: false);
  }

  // ---------- export / import file format ----------
  static String exportJson(List<Person> ps, {List<CustomBankDef> customBanks = const []}) => jsonEncode({
        'app': 'sijil',
        'version': customBanks.isEmpty ? 1 : 2,
        'people': ps.map((p) => p.toJson(shared: true)).toList(),
        if (customBanks.isNotEmpty) 'customBanks': customBanks.map((d) => d.toJson(shared: true)).toList(),
      });

  /// The export file for these records, with the definitions of the custom banks they use.
  String exportFor(List<Person> ps) => exportJson(ps, customBanks: neededCustomBanks(ps, customBanks));

  /// Reads a list of bank definitions without ever throwing; junk entries are skipped.
  static List<CustomBankDef> _parseCustomBanks(Object? raw) {
    if (raw is! List) return [];
    final out = <CustomBankDef>[];
    for (final e in raw.take(200)) {
      if (e is Map) {
        try {
          out.add(CustomBankDef.fromJson(e.cast<String, dynamic>()));
        } catch (_) {}
      }
    }
    return out;
  }

  static const kMaxImport = 5000;

  /// Clamp what comes from files made by other people (or other app versions).
  static Person _sanitize(Person p) {
    p.name = p.name.length > 120 ? p.name.substring(0, 120) : p.name;
    p.pinned = false; // a file made by someone else never pins anything here
    p.useCount = 0;
    p.lastUsed = 0;
    p.accounts = p.accounts
        .map((a) => Account(a.bankId.length > 40 ? '' : a.bankId, a.number.replaceAll(RegExp(r'\D'), '')))
        .where((a) => a.bankId.isNotEmpty && a.number.isNotEmpty && a.number.length <= 20)
        .take(50)
        .toList();
    return p;
  }

  static List<Person>? parseExport(String text) => parseExportFull(text)?.people;

  /// Reads an export file: the records and the custom banks they use (the banks are not checked against
  /// this phone yet; planBankImport does that).
  static ParsedExport? parseExportFull(String text) {
    try {
      final j = jsonDecode(text) as Map<String, dynamic>;
      if (j['app'] != 'sijil') return null;
      final list = j['people'] as List;
      if (list.length > kMaxImport) return null;
      final people = list
          .map((e) => Person.fromJson(e as Map<String, dynamic>))
          .map(_sanitize)
          .where((p) => p.name.isNotEmpty && p.accounts.isNotEmpty)
          .toList();
      return ParsedExport(people, _parseCustomBanks(j['customBanks']));
    } catch (_) {
      return null;
    }
  }

  // ---------- conflict handling ----------
  /// Same account (bank+number) wins over same name.
  Person? _findMatch(Person inc) {
    final keys = inc.accounts.map((a) => a.key).toSet();
    for (final p in people) {
      if (p.accounts.any((a) => keys.contains(a.key))) return p;
    }
    final n = normName(inc.name);
    for (final p in people) {
      if (normName(p.name) == n) return p;
    }
    return null;
  }

  bool _covers(Person local, Person inc) {
    if (normName(local.name) != normName(inc.name)) return false;
    final keys = local.accounts.map((a) => a.key).toSet();
    return inc.accounts.every((a) => keys.contains(a.key));
  }

  void _mergeInto(Person local, Person inc) {
    final keys = local.accounts.map((a) => a.key).toSet();
    for (final a in inc.accounts) {
      if (keys.add(a.key)) local.accounts.add(Account(a.bankId, a.number));
    }
  }

  Future<ImportReport> importPeople(
    List<Person> incoming,
    Future<(Resolution, bool)> Function(Person incoming, Person local) ask,
  ) async {
    final r = ImportReport();
    Resolution? bulk;
    for (final inc in incoming) {
      final local = _findMatch(inc);
      if (local == null) {
        inc.id = newId();
        people.add(inc);
        r.added++;
        continue;
      }
      if (_covers(local, inc)) {
        r.skipped++; // nothing new
        continue;
      }
      var res = bulk;
      if (res == null) {
        final (x, all) = await ask(inc, local);
        res = x;
        if (all) bulk = x;
      }
      switch (res) {
        case Resolution.merge:
          _mergeInto(local, inc);
          r.merged++;
        case Resolution.separate:
          inc.id = newId();
          people.add(inc);
          r.separate++;
        case Resolution.skip:
          r.skipped++;
        case Resolution.later:
          pending.add(Pending(inc, local.id));
          r.later++;
      }
    }
    if (r.added + r.merged + r.separate > 0) _markDirty();
    await _save();
    return r;
  }

  Future<void> resolvePending(Pending p, Resolution r) async {
    pending.remove(p);
    final local = byId(p.localId);
    if (r == Resolution.merge && local != null) {
      _mergeInto(local, p.incoming);
    } else if (r == Resolution.separate || (r == Resolution.merge && local == null)) {
      p.incoming.id = newId();
      people.add(p.incoming);
    }
    if (r == Resolution.merge || r == Resolution.separate) _markDirty();
    await _save();
  }

  Future<void> resolveAllPending(Resolution r) async {
    for (final p in List<Pending>.from(pending)) {
      await resolvePending(p, r);
    }
  }
}
