import 'models.dart';

enum DupReason { sameAccount, sameName }

/// Records that probably belong to one person.
class DuplicateGroup {
  final List<Person> people;
  final Set<DupReason> reasons;
  DuplicateGroup(this.people, this.reasons);

  /// Identifies the group by its members, so "not the same person" is forgotten if the members change.
  String get signature => groupSignature(people);
}

String groupSignature(Iterable<Person> people) => (people.map((p) => p.id).toList()..sort()).join('|');

bool _hasNumber(Account a) => a.number.replaceFirst(RegExp(r'^0+'), '').isNotEmpty;

/// Groups the records that share a bank + account number (leading zeros ignored) or a name (spelling tolerant).
/// The links are followed all the way: A shares an account with B and B has the same name as C gives one group of three.
/// Groups in [ignored] (see [groupSignature]) are left out. Groups that share an account come first.
List<DuplicateGroup> findDuplicates(Iterable<Person> people, {Set<String> ignored = const {}}) {
  final list = people.toList();
  final parent = List<int>.generate(list.length, (i) => i);
  int find(int x) {
    while (parent[x] != x) {
      parent[x] = parent[parent[x]];
      x = parent[x];
    }
    return x;
  }

  void union(int a, int b) {
    final ra = find(a), rb = find(b);
    if (ra != rb) parent[rb] = ra;
  }

  final byAccount = <String, int>{};
  final byName = <String, int>{};
  for (var i = 0; i < list.length; i++) {
    final name = normName(list[i].name);
    if (name.isNotEmpty) {
      final j = byName.putIfAbsent(name, () => i);
      if (j != i) union(i, j);
    }
    for (final a in list[i].accounts) {
      if (!_hasNumber(a)) continue;
      final j = byAccount.putIfAbsent(a.key, () => i);
      if (j != i) union(i, j);
    }
  }

  final clusters = <int, List<Person>>{};
  for (var i = 0; i < list.length; i++) {
    clusters.putIfAbsent(find(i), () => []).add(list[i]);
  }

  int byNameThenId(Person a, Person b) {
    final c = normName(a.name).compareTo(normName(b.name));
    return c != 0 ? c : a.id.compareTo(b.id);
  }

  final groups = <DuplicateGroup>[];
  for (final members in clusters.values) {
    if (members.length < 2) continue;
    final accountCount = <String, int>{};
    final nameCount = <String, int>{};
    for (final p in members) {
      for (final k in {for (final a in p.accounts) if (_hasNumber(a)) a.key}) {
        accountCount[k] = (accountCount[k] ?? 0) + 1;
      }
      final n = normName(p.name);
      if (n.isNotEmpty) nameCount[n] = (nameCount[n] ?? 0) + 1;
    }
    final reasons = <DupReason>{
      if (accountCount.values.any((c) => c > 1)) DupReason.sameAccount,
      if (nameCount.values.any((c) => c > 1)) DupReason.sameName,
    };
    members.sort(byNameThenId);
    final g = DuplicateGroup(members, reasons);
    if (!ignored.contains(g.signature)) groups.add(g);
  }

  groups.sort((a, b) {
    final sa = a.reasons.contains(DupReason.sameAccount) ? 0 : 1;
    final sb = b.reasons.contains(DupReason.sameAccount) ? 0 : 1;
    if (sa != sb) return sa.compareTo(sb);
    final c = byNameThenId(a.people.first, b.people.first);
    return c != 0 ? c : a.signature.compareTo(b.signature);
  });
  return groups;
}

/// The record to offer as the one to keep: pinned first, then the most accounts, then the most used.
Person defaultKeep(List<Person> group) {
  var best = group.first;
  for (final p in group.skip(1)) {
    final a = [p.pinned ? 1 : 0, p.accounts.length, p.useCount];
    final b = [best.pinned ? 1 : 0, best.accounts.length, best.useCount];
    for (var i = 0; i < 3; i++) {
      if (a[i] != b[i]) {
        if (a[i] > b[i]) best = p;
        break;
      }
    }
  }
  return best;
}

/// The record that results from merging [others] into [keep]: the kept id and name, all accounts once
/// (the kept record's first), pinned if any was pinned, usage added up. The inputs are not changed.
Person mergedPerson(Person keep, Iterable<Person> others) {
  final all = [keep, ...others];
  final accounts = <Account>[];
  final seen = <String>{};
  for (final p in all) {
    for (final a in p.accounts) {
      if (seen.add(a.key)) accounts.add(Account(a.bankId, a.number));
    }
  }
  var lastUsed = 0;
  for (final p in all) {
    if (p.lastUsed > lastUsed) lastUsed = p.lastUsed;
  }
  return Person(
    keep.id,
    keep.name,
    accounts,
    pinned: all.any((p) => p.pinned),
    useCount: all.fold(0, (sum, p) => sum + p.useCount),
    lastUsed: lastUsed,
  );
}

/// "حساب واحد", "حسابان", "5 حسابات", "12 حساباً".
String accountsCountText(int n) {
  if (n == 1) return 'حساب واحد';
  if (n == 2) return 'حسابان';
  return n <= 10 ? '$n حسابات' : '$n حساباً';
}
