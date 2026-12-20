import 'banks.dart';
import 'models.dart';

/// Every BBAN in Sudan has exactly this many digits.
const kBbanLength = 14;
const kMaxCustomBanks = 100;
const kMaxImportedBanks = 50;

/// A bank added by the user, as it is saved in data.json and (without [verified]) in export files.
class CustomBankDef {
  final String id, name, prefix, suffix;
  final int width;
  final bool verified;
  const CustomBankDef({
    required this.id,
    required this.name,
    required this.prefix,
    required this.width,
    required this.suffix,
    this.verified = false,
  });

  /// `shared: true` is the form for export files: whether a format was checked is a personal fact, so it is left out.
  Map<String, dynamic> toJson({bool shared = false}) => {
    'id': id,
    'name': name,
    'prefix': prefix,
    'width': width,
    'suffix': suffix,
    if (!shared) 'verified': verified,
  };

  factory CustomBankDef.fromJson(Map<String, dynamic> j) => CustomBankDef(
    id: '${j['id'] ?? ''}',
    name: '${j['name'] ?? ''}'.trim(),
    prefix: '${j['prefix'] ?? ''}',
    width: _intOrZero(j['width']),
    suffix: '${j['suffix'] ?? ''}',
    verified: j['verified'] == true,
  );

  CustomBankDef copyWith({String? name, bool? verified}) => CustomBankDef(
    id: id,
    name: name ?? this.name,
    prefix: prefix,
    width: width,
    suffix: suffix,
    verified: verified ?? this.verified,
  );

  /// The Bank used by the converter and the lists. The label says "مخصص", and "غير مؤكد" until confirmed.
  Bank toBank() => Bank(
    id,
    name,
    verified ? 'مخصص' : 'مخصص، غير مؤكد',
    prefix,
    width,
    suffix,
    custom: true,
    verified: verified,
  );
}

int _intOrZero(Object? value) {
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value.trim()) ?? 0;
  return 0;
}

final _digits = RegExp(r'^[0-9]+$');
final _idPattern = RegExp(r'^[A-Za-z0-9_\-]{1,40}$');

/// Checks the form fields of a custom bank. Returns an Arabic error text, or null when everything is fine.
/// [existing] are the banks whose names must not be repeated (built-in and custom); [ignoreId] is the bank being edited.
String? validateCustomBank({
  required String name,
  required String prefix,
  required String widthText,
  required String suffix,
  String? ignoreId,
  Iterable<Bank> existing = const [],
}) {
  final n = name.trim();
  if (n.isEmpty) return 'اكتب اسم البنك';
  if (n.length > 40) return 'الاسم طويل (الحد الأقصى 40 حرفاً)';
  for (final b in existing) {
    if (b.id != ignoreId && normName(b.name) == normName(n))
      return 'يوجد بنك بهذا الاسم';
  }
  if (prefix.isEmpty) return 'اكتب بداية الرقم (رمز البنك)';
  if (!_digits.hasMatch(prefix)) return 'بداية الرقم أرقام فقط';
  if (suffix.isNotEmpty && !_digits.hasMatch(suffix))
    return 'نهاية الرقم أرقام فقط';
  final width = int.tryParse(widthText.trim());
  if (width == null || width < 1) return 'اكتب عدد خانات رقم الحساب';
  final total = prefix.length + width + suffix.length;
  if (total != kBbanLength) {
    return 'المجموع $total وليس $kBbanLength: بداية الرقم (${prefix.length}) + خانات الحساب ($width) + نهاية الرقم (${suffix.length})';
  }
  return null;
}

bool isValidCustomBank(CustomBankDef d) =>
    _idPattern.hasMatch(d.id) &&
    validateCustomBank(
          name: d.name,
          prefix: d.prefix,
          widthText: '${d.width}',
          suffix: d.suffix,
        ) ==
        null;

/// Cleans a definition that came from a file made by someone else: it is never verified here.
/// Returns null when it cannot be used.
CustomBankDef? sanitizeImportedBank(CustomBankDef d) {
  if (!isValidCustomBank(d)) return null;
  return CustomBankDef(
    id: d.id,
    name: d.name.trim(),
    prefix: d.prefix,
    width: d.width,
    suffix: d.suffix,
    verified: false,
  );
}

bool _sameFormat(CustomBankDef a, CustomBankDef b) =>
    a.prefix == b.prefix && a.width == b.width && a.suffix == b.suffix;

/// What to do with the custom banks found in an imported file.
class BankImportPlan {
  final List<CustomBankDef> toAdd;

  /// Incoming bank id -> the id to use on this phone, for the banks whose id changes or that already exist here.
  final Map<String, String> remap;
  final int rejected;
  BankImportPlan(this.toAdd, this.remap, this.rejected);
}

/// Decides how imported custom banks fit in. The rule that matters: an id is never shared by two different formats,
/// because that would make saved accounts produce the wrong BBAN.
///  - same id and same format: already here, nothing to do
///  - same format and name under another id: the same bank made on another phone, use the local one
///  - same id but another format (or an id of a built-in bank): the incoming bank gets a new id
///  - a name that is taken gets " (مستورد)" added
/// Everything added is unverified.
BankImportPlan planBankImport(
  List<CustomBankDef> incoming,
  List<CustomBankDef> local, {
  required String Function() newId,
}) {
  final builtinIds = {for (final b in banks) b.id};
  final names = <String>{
    for (final b in banks) normName(b.name),
    for (final d in local) normName(d.name),
  };
  final all = [...local];
  final toAdd = <CustomBankDef>[];
  final remap = <String, String>{};
  var rejected = 0;

  for (final raw in incoming.take(kMaxImportedBanks)) {
    final d = sanitizeImportedBank(raw);
    if (d == null) {
      rejected++;
      continue;
    }
    final sameId = all.where((x) => x.id == d.id).firstOrNull;
    if (sameId != null && _sameFormat(sameId, d)) continue;
    final twin = all
        .where((x) => _sameFormat(x, d) && normName(x.name) == normName(d.name))
        .firstOrNull;
    if (twin != null) {
      remap[d.id] = twin.id;
      continue;
    }
    if (all.length >= kMaxCustomBanks) {
      rejected++;
      continue;
    }
    final id = (sameId != null || builtinIds.contains(d.id)) ? newId() : d.id;
    var name = d.name;
    while (names.contains(normName(name))) {
      name = '$name (مستورد)';
    }
    names.add(normName(name));
    final added = CustomBankDef(
      id: id,
      name: name,
      prefix: d.prefix,
      width: d.width,
      suffix: d.suffix,
      verified: false,
    );
    toAdd.add(added);
    all.add(added);
    if (id != d.id) remap[d.id] = id;
  }
  return BankImportPlan(toAdd, remap, rejected);
}

/// Points the imported accounts at the ids chosen by [planBankImport].
void applyBankRemap(Iterable<Person> people, Map<String, String> remap) {
  if (remap.isEmpty) return;
  for (final p in people) {
    for (final a in p.accounts) {
      final to = remap[a.bankId];
      if (to != null) a.bankId = to;
    }
  }
}

/// The custom banks that the given records use (the ones an export file has to carry).
List<CustomBankDef> neededCustomBanks(
  Iterable<Person> people,
  Iterable<CustomBankDef> custom,
) {
  final used = {
    for (final p in people)
      for (final a in p.accounts) a.bankId,
  };
  return [
    for (final d in custom)
      if (used.contains(d.id)) d,
  ];
}
