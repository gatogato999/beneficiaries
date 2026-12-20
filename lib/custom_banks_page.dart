import 'package:flutter/material.dart';

import 'bank_badge.dart';
import 'banks.dart';
import 'common.dart';
import 'custom_banks.dart';
import 'digits_input.dart';
import 'duplicates.dart';
import 'models.dart';

/// The list of the banks the user added, with edit and delete.
class CustomBanksPage extends StatelessWidget {
  const CustomBanksPage({super.key});

  Future<void> _delete(BuildContext context, CustomBankDef d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('حذف «${d.name}»؟'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('حذف')),
        ],
      ),
    );
    if (ok != true) return;
    final error = await store.deleteCustomBank(d.id);
    if (error != null && context.mounted) toast(context, error);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('بنوك مخصصة')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const CustomBankForm())),
        icon: const Icon(Icons.add),
        label: const Text('إضافة بنك'),
      ),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) {
          final list = store.customBanks;
          return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 88), children: [
            const Card(
              child: ListTile(
                leading: Icon(Icons.warning_amber_outlined),
                title: Text('أضف بنكاً أو محفظة غير موجودة في القائمة. صيغة خاطئة قد تحوّل المبلغ إلى حساب آخر، '
                    'لذلك قارن النتيجة دائماً مع رقم BBAN حقيقي من البنك.'),
              ),
            ),
            if (list.isEmpty)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('لا توجد بنوك مخصصة'))),
            for (final d in list)
              Card(
                child: ListTile(
                  leading: BankBadge(bankId: d.id, name: d.name, size: 32),
                  title: Text(d.name),
                  subtitle: Text(
                    '${d.toBank().pattern}\n${accountsCountText(store.accountsUsing(d.id))} تستخدمه'
                    '${d.verified ? '' : '\nغير مؤكد: راجع الصيغة ثم أكّدها من التعديل'}',
                    textDirection: TextDirection.ltr,
                  ),
                  isThreeLine: true,
                  trailing: PopupMenuButton<String>(
                    tooltip: 'خيارات',
                    onSelected: (v) {
                      if (v == 'edit') {
                        Navigator.push(context, MaterialPageRoute(builder: (_) => CustomBankForm(bank: d)));
                      } else {
                        _delete(context, d);
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'edit', child: Text('تعديل')),
                      PopupMenuItem(value: 'delete', child: Text('حذف')),
                    ],
                  ),
                ),
              ),
          ]);
        },
      ),
    );
  }
}

/// Add or edit a custom bank. Saving needs a valid format AND the confirmation that it was checked against a real BBAN.
class CustomBankForm extends StatefulWidget {
  final CustomBankDef? bank;
  const CustomBankForm({super.key, this.bank});

  @override
  State<CustomBankForm> createState() => _CustomBankFormState();
}

class _CustomBankFormState extends State<CustomBankForm> {
  late final TextEditingController name, prefix, width, suffix;
  bool confirmed = false;

  @override
  void initState() {
    super.initState();
    final b = widget.bank;
    name = TextEditingController(text: b?.name ?? '');
    prefix = TextEditingController(text: b?.prefix ?? '');
    width = TextEditingController(text: b == null ? '' : '${b.width}');
    suffix = TextEditingController(text: b?.suffix ?? '');
  }

  @override
  void dispose() {
    for (final c in [name, prefix, width, suffix]) {
      c.dispose();
    }
    super.dispose();
  }

  String? _error() => validateCustomBank(
        name: name.text,
        prefix: prefix.text,
        widthText: width.text,
        suffix: suffix.text,
        ignoreId: widget.bank?.id,
        existing: allBanks(),
      );

  bool get _untouched => name.text.isEmpty && prefix.text.isEmpty && width.text.isEmpty && suffix.text.isEmpty;

  Future<void> _save() async {
    final d = CustomBankDef(
      id: widget.bank?.id ?? 'custom_${newId()}',
      name: name.text.trim(),
      prefix: prefix.text,
      width: int.parse(width.text),
      suffix: suffix.text,
      verified: true,
    );
    final error = await store.saveCustomBank(d);
    if (!mounted) return;
    if (error != null) {
      toast(context, error);
      return;
    }
    Navigator.pop(context);
  }

  Widget _digitsField(TextEditingController c, String label, {String? helper}) => TextField(
        controller: c,
        keyboardType: TextInputType.number,
        inputFormatters: [AsciiDigitsFormatter()],
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(border: const OutlineInputBorder(), labelText: label, helperText: helper),
        onChanged: (_) => setState(() {}),
      );

  @override
  Widget build(BuildContext context) {
    final error = _error();
    final cs = Theme.of(context).colorScheme;
    final used = widget.bank == null ? 0 : store.accountsUsing(widget.bank!.id);
    String? example;
    if (error == null) {
      final w = int.parse(width.text);
      final sample = '1234567890123'.substring(0, w);
      final bank = Bank('preview', name.text.trim(), '', prefix.text, w, suffix.text);
      example = 'مثال: رقم الحساب $sample يعطي ${bank.bban(sample)}';
    }
    return Scaffold(
      appBar: AppBar(title: Text(widget.bank == null ? 'بنك مخصص جديد' : 'تعديل البنك')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        if (used > 0)
          Card(
            color: cs.errorContainer,
            child: ListTile(
              leading: Icon(Icons.warning_amber_outlined, color: cs.onErrorContainer),
              title: Text('${accountsCountText(used)} تستخدم هذا البنك. تغيير الصيغة يغيّر أرقام BBAN لها.',
                  style: TextStyle(color: cs.onErrorContainer)),
            ),
          ),
        TextField(
          controller: name,
          decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'اسم البنك أو المحفظة'),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 12),
        _digitsField(prefix, 'بداية الرقم (رمز البنك)', helper: 'مثال: 040'),
        const SizedBox(height: 12),
        _digitsField(width, 'عدد خانات رقم الحساب', helper: 'مثال: 7'),
        const SizedBox(height: 12),
        _digitsField(suffix, 'نهاية الرقم (اتركها فارغة إن لم توجد)', helper: 'مثال: 0001'),
        const SizedBox(height: 12),
        Text('الرقم الكامل (BBAN) يتكوّن دائماً من $kBbanLength رقماً: بداية + حساب + نهاية.'),
        const SizedBox(height: 8),
        if (!_untouched && error != null) Text(error, style: TextStyle(color: cs.error)),
        if (example != null)
          Card(
            color: cs.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(example, textDirection: TextDirection.ltr, style: TextStyle(color: cs.onPrimaryContainer)),
            ),
          ),
        const SizedBox(height: 8),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: confirmed,
          onChanged: (v) => setState(() => confirmed = v ?? false),
          title: const Text('قارنت هذه الصيغة برقم BBAN حقيقي من البنك وهي مطابقة'),
        ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: error == null && confirmed ? _save : null,
          child: const Text('حفظ'),
        ),
      ]),
    );
  }
}
