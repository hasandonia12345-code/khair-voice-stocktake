import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../services/gemini_voice_service.dart';
import '../services/groq_voice_service.dart';
import '../services/number_parser.dart';
import '../state/stocktake_controller.dart';

class SettingsScreen extends StatefulWidget {
  final StocktakeController controller;

  const SettingsScreen({super.key, required this.controller});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late VoiceAiProvider _selectedProvider;

  late final TextEditingController _apiKeyCtrl;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _fallbackModelCtrl;
  late final TextEditingController _endpointCtrl;

  late final TextEditingController _groqApiKeyCtrl;
  late final TextEditingController _groqWhisperCtrl;
  late final TextEditingController _groqLlmCtrl;
  late final TextEditingController _groqEndpointCtrl;

  late final TextEditingController _rateCtrl;
  late final TextEditingController _minSypCtrl;
  late final TextEditingController _retentionDaysCtrl;

  bool _obscureGeminiKey = true;
  bool _obscureGroqKey = true;
  bool _busyAction = false;
  int? _storageBytes;

  @override
  void initState() {
    super.initState();
    _selectedProvider = widget.controller.aiProvider;
    _apiKeyCtrl = TextEditingController(text: widget.controller.geminiApiKey);
    _modelCtrl = TextEditingController(text: widget.controller.geminiModel);
    _fallbackModelCtrl = TextEditingController(
      text: widget.controller.geminiFallbackModel,
    );
    _endpointCtrl =
        TextEditingController(text: widget.controller.geminiEndpoint);

    _groqApiKeyCtrl = TextEditingController(text: widget.controller.groqApiKey);
    _groqWhisperCtrl =
        TextEditingController(text: widget.controller.groqWhisperModel);
    _groqLlmCtrl = TextEditingController(text: widget.controller.groqLlmModel);
    _groqEndpointCtrl =
        TextEditingController(text: widget.controller.groqEndpoint);

    _rateCtrl = TextEditingController(
      text: widget.controller.exchangeRate.toStringAsFixed(0),
    );
    _minSypCtrl = TextEditingController(
      text: widget.controller.minSuspiciousSypPrice.toStringAsFixed(0),
    );
    _retentionDaysCtrl = TextEditingController(
      text: widget.controller.audioRetentionDays.toString(),
    );

    _refreshStorageSize();
  }

  @override
  void dispose() {
    _apiKeyCtrl.dispose();
    _modelCtrl.dispose();
    _fallbackModelCtrl.dispose();
    _endpointCtrl.dispose();
    _groqApiKeyCtrl.dispose();
    _groqWhisperCtrl.dispose();
    _groqLlmCtrl.dispose();
    _groqEndpointCtrl.dispose();
    _rateCtrl.dispose();
    _minSypCtrl.dispose();
    _retentionDaysCtrl.dispose();
    super.dispose();
  }

  Future<void> _refreshStorageSize() async {
    try {
      final bytes = await widget.controller.computeStorageUsageBytes();
      if (mounted) setState(() => _storageBytes = bytes);
    } catch (_) {}
  }

  Future<void> _saveSettings() async {
    final rate = parseLocalizedDouble(_rateCtrl.text) ?? 15000;
    final minSyp = parseLocalizedDouble(_minSypCtrl.text) ?? 500;
    final retDays =
        (parseLocalizedDouble(_retentionDaysCtrl.text)?.round() ?? 14)
            .clamp(1, 365);

    await widget.controller.updateSettings(
      aiProvider: _selectedProvider,
      geminiApiKey: _apiKeyCtrl.text,
      geminiModel: _modelCtrl.text,
      geminiFallbackModel: _fallbackModelCtrl.text,
      geminiEndpoint: _endpointCtrl.text,
      groqApiKey: _groqApiKeyCtrl.text,
      groqWhisperModel: _groqWhisperCtrl.text,
      groqLlmModel: _groqLlmCtrl.text,
      groqEndpoint: _groqEndpointCtrl.text,
      exchangeRate: rate > 0 ? rate : 15000,
      minSuspiciousSypPrice: minSyp >= 0 ? minSyp : 500,
      audioRetentionDays: retDays,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'تم حفظ الإعدادات — المزوّد الفعّال: ${widget.controller.activeProviderLabel}',
        ),
      ),
    );
  }

  Future<void> _importCatalogJson() async {
    if (_busyAction) return;
    setState(() => _busyAction = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['json'],
        dialogTitle: 'اختر ملف مواد خير الشام (JSON)',
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.first;
      final bytes = picked.bytes ??
          (picked.path != null ? await File(picked.path!).readAsBytes() : null);
      if (bytes == null || bytes.isEmpty) {
        throw const FormatException('تعذّرت قراءة محتوى الملف.');
      }
      final text = utf8.decode(bytes);
      final count = await widget.controller.importKhairCatalogJson(text);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم استيراد $count مادة إلى كتالوج البحث السريع.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر استيراد الكتالوج: $e')),
      );
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _shareBackupZip() async {
    if (_busyAction) return;
    setState(() => _busyAction = true);
    try {
      final file = await widget.controller.createAndShareBackup();
      await _refreshStorageSize();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('تم إنشاء النسخة الاحتياطية: ${file.path.split('/').last}'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذّر إنشاء النسخة الاحتياطية: $e')),
      );
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _restoreBackupZip() async {
    if (_busyAction) return;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('استعادة نسخة احتياطية'),
        content: const Text(
          'ستؤدي الاستعادة إلى استبدال جميع الأقسام والمواد الحالية بمحتوى ملف النسخة الاحتياطية (مع الإبقاء على مفاتيح الـ API). هل تريد المتابعة؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('اختيار ملف ZIP'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _busyAction = true);
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['zip'],
        dialogTitle: 'اختر ملف النسخة الاحتياطية (ZIP)',
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.first;
      final bytes = picked.bytes ??
          (picked.path != null ? await File(picked.path!).readAsBytes() : null);
      if (bytes == null || bytes.isEmpty) {
        throw const FormatException('تعذّرت قراءة ملف ZIP.');
      }
      final restored = await widget.controller.restoreBackupFromBytes(bytes);
      await _refreshStorageSize();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'تمت الاستعادة بنجاح: ${restored.zones.length} أقسام، ${restored.items.length} مادة، ${restored.restoredAudioCount} تسجيل صوتي.',
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('فشلت الاستعادة (لم تتغيّر بياناتك): $e')),
      );
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _runStorageCleanup() async {
    if (_busyAction) return;
    setState(() => _busyAction = true);
    try {
      final report = await widget.controller.runStorageCleanup();
      await _refreshStorageSize();
      if (!mounted) return;
      final kb = (report.freedBytes / 1024).toStringAsFixed(1);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'تم التنظيف: حُذف ${report.totalDeletedFiles} ملف وتوفير $kb كيلوبايت.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final isGroq = _selectedProvider == VoiceAiProvider.groqSmart ||
            _selectedProvider == VoiceAiProvider.groqLocal;

        return Scaffold(
          appBar: AppBar(
            title: const Text('إعدادات جرد خير الشام'),
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'محرك التفريغ الصوتي الذكي',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              SegmentedButton<VoiceAiProvider>(
                segments: const [
                  ButtonSegment(
                    value: VoiceAiProvider.groqSmart,
                    label: Text('Groq ذكي'),
                    icon: Icon(Icons.graphic_eq_rounded),
                  ),
                  ButtonSegment(
                    value: VoiceAiProvider.groqLocal,
                    label: Text('Groq + محلي'),
                    icon: Icon(Icons.bolt_rounded),
                  ),
                  ButtonSegment(
                    value: VoiceAiProvider.gemini,
                    label: Text('Gemini'),
                    icon: Icon(Icons.auto_awesome_rounded),
                  ),
                ],
                selected: {_selectedProvider},
                onSelectionChanged: (s) {
                  setState(() => _selectedProvider = s.first);
                },
              ),
              const SizedBox(height: 8),
              Text(
                _providerDescription(_selectedProvider),
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
              const SizedBox(height: 14),
              if (isGroq) ...[
                TextField(
                  controller: _groqApiKeyCtrl,
                  obscureText: _obscureGroqKey,
                  decoration: InputDecoration(
                    labelText: 'مفتاح Groq API (محفوظ مشفّراً)',
                    hintText: 'gsk_...',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscureGroqKey
                            ? Icons.visibility
                            : Icons.visibility_off,
                      ),
                      onPressed: () =>
                          setState(() => _obscureGroqKey = !_obscureGroqKey),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _groqWhisperCtrl,
                  decoration: const InputDecoration(
                    labelText: 'نموذج تحويل الصوت إلى نص (Whisper)',
                    hintText: GroqVoiceService.defaultWhisperModel,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    ActionChip(
                      label: const Text('whisper-large-v3 (أدق)'),
                      onPressed: () =>
                          _groqWhisperCtrl.text = 'whisper-large-v3',
                    ),
                    ActionChip(
                      label: const Text('whisper-large-v3-turbo (أسرع)'),
                      onPressed: () =>
                          _groqWhisperCtrl.text = 'whisper-large-v3-turbo',
                    ),
                  ],
                ),
                if (_selectedProvider == VoiceAiProvider.groqSmart) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _groqLlmCtrl,
                    decoration: const InputDecoration(
                      labelText: 'نموذج استخراج الحقول الذكي (LLM)',
                      hintText: GroqVoiceService.defaultLlmModel,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      ActionChip(
                        label: const Text('openai/gpt-oss-120b'),
                        onPressed: () =>
                            _groqLlmCtrl.text = 'openai/gpt-oss-120b',
                      ),
                      ActionChip(
                        label: const Text('openai/gpt-oss-20b'),
                        onPressed: () =>
                            _groqLlmCtrl.text = 'openai/gpt-oss-20b',
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: _groqEndpointCtrl,
                  decoration: const InputDecoration(
                    labelText: 'رابط Groq Endpoint (اختياري للـ Proxy)',
                    hintText: GroqVoiceService.defaultEndpoint,
                    border: OutlineInputBorder(),
                  ),
                ),
              ] else ...[
                TextField(
                  controller: _apiKeyCtrl,
                  obscureText: _obscureGeminiKey,
                  decoration: InputDecoration(
                    labelText: 'مفتاح Gemini API (محفوظ مشفّراً)',
                    hintText: 'AIza...',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscureGeminiKey
                            ? Icons.visibility
                            : Icons.visibility_off,
                      ),
                      onPressed: () => setState(
                        () => _obscureGeminiKey = !_obscureGeminiKey,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _modelCtrl,
                  decoration: const InputDecoration(
                    labelText: 'النموذج الأساسي (الأكثر دقة)',
                    hintText: GeminiVoiceService.defaultModel,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  children: [
                    ActionChip(
                      label: const Text('gemini-3.6-flash'),
                      onPressed: () => _modelCtrl.text = 'gemini-3.6-flash',
                    ),
                    ActionChip(
                      label: const Text('gemini-3.5-flash-lite'),
                      onPressed: () =>
                          _modelCtrl.text = 'gemini-3.5-flash-lite',
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _fallbackModelCtrl,
                  decoration: const InputDecoration(
                    labelText: 'النموذج الاحتياطي عند الضغط العالي (Fallback)',
                    hintText: GeminiVoiceService.defaultFallbackModel,
                    helperText:
                        'يُستخدم تلقائياً فقط إذا كان النموذج الأساسي مزدحماً بعد إعادة المحاولة (اتركه فارغاً للتعطيل)',
                    helperMaxLines: 2,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _endpointCtrl,
                  decoration: const InputDecoration(
                    labelText: 'رابط Gemini Endpoint (اختياري للـ Proxy)',
                    hintText: GeminiVoiceService.defaultEndpoint,
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
              const Divider(height: 32),
              const Text(
                'إعدادات العملة والجرد الميداني',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _rateCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'سعر الصرف (ل.س مقابل 1 دولار)',
                  hintText: '15000',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _minSypCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'أدنى سعر منطقي (ل.س)',
                        hintText: '500',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _retentionDaysCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'حذف صوت المحفوظ بعد (يوم)',
                        hintText: '14',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('الإرسال السريع بالخلفية (بدون انتظار الرد)'),
                subtitle: const Text(
                  'سجّل الصوت وانتقل للمادة التالية فوراً بينما يُفرَّغ الصوت بالخلفية للمراجعة لاحقاً',
                ),
                value: widget.controller.backgroundVoiceUpload,
                onChanged: (v) =>
                    widget.controller.updateSettings(backgroundVoiceUpload: v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('الحفظ التلقائي عند مسح الباركود التالي'),
                subtitle: const Text(
                  'يحفظ المادة المكتملة والخالية من التنبيهات تلقائياً فور مسح باركود جديد',
                ),
                value: widget.controller.autoSaveOnNextScan,
                onChanged: (v) =>
                    widget.controller.updateSettings(autoSaveOnNextScan: v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('إبقاء الشاشة مضاءة أثناء الجرد'),
                value: widget.controller.keepScreenAwake,
                onChanged: (v) =>
                    widget.controller.updateSettings(keepScreenAwake: v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('النغمات الصوتية للباركود والحفظ'),
                value: widget.controller.soundEnabled,
                onChanged: (v) =>
                    widget.controller.updateSettings(soundEnabled: v),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: _saveSettings,
                icon: const Icon(Icons.save_rounded),
                label: const Text('حفظ الإعدادات'),
              ),
              const Divider(height: 32),
              const Text(
                'كتالوج مواد «خير الشام» (للتعبئة السريعة)',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Text(
                widget.controller.catalogCount > 0
                    ? 'المواد المستوردة حالياً: ${widget.controller.catalogCount} مادة (تُعبّأ تلقائياً عند مسح الباركود).'
                    : 'استورد ملف JSON من «خير الشام» لتعبئة الاسم والسعر تلقائياً عند المسح وتكتفي بنطق الكمية.',
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _busyAction ? null : _importCatalogJson,
                      icon: const Icon(Icons.upload_file_rounded),
                      label: const Text('استيراد ملف خير الشام'),
                    ),
                  ),
                  if (widget.controller.catalogCount > 0) ...[
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _busyAction
                          ? null
                          : () => widget.controller.clearCatalog(),
                      child: const Text('مسح'),
                    ),
                  ],
                ],
              ),
              const Divider(height: 32),
              const Text(
                'النسخ الاحتياطي والاستعادة (ZIP)',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              const Text(
                'يُحفظ الجرد بالكامل مع التسجيلات غير المعتمدة (بدون مفاتيح API)، كما تُؤخذ نسخة تلقائية محلياً كل 50 مادة.',
                style: TextStyle(fontSize: 12, color: Colors.black54),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _busyAction ? null : _shareBackupZip,
                      icon: const Icon(Icons.backup_rounded),
                      label: const Text('مشاركة نسخة احتياطية'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _busyAction ? null : _restoreBackupZip,
                      icon: const Icon(Icons.restore_page_rounded),
                      label: const Text('استعادة نسخة'),
                    ),
                  ),
                ],
              ),
              const Divider(height: 32),
              const Text(
                'إدارة مساحة التخزين',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Text(
                _storageBytes == null
                    ? 'جاري حساب المساحة...'
                    : 'المساحة المستخدمة للتسجيلات والتصدير: ${_formatBytes(_storageBytes!)}',
                style: const TextStyle(fontSize: 13, color: Colors.black87),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _busyAction ? null : _runStorageCleanup,
                icon: const Icon(Icons.cleaning_services_rounded),
                label: const Text('تنظيف التسجيلات القديمة والملفات اليتيمة'),
              ),
              const Divider(height: 36),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.red.shade700,
                  side: BorderSide(color: Colors.red.shade300),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: _confirmClearAllData,
                icon: const Icon(Icons.delete_forever_rounded),
                label: const Text('إفراغ بيانات الجرد بالكامل (بدء جرد جديد)'),
              ),
            ],
          ),
        );
      },
    );
  }

  Future<void> _confirmClearAllData() async {
    final firstOk = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('إفراغ بيانات الجرد'),
        content: const Text(
          'سيؤدي هذا إلى حذف جميع الأقسام والمواد والتسجيلات الصوتية المحلية (مع الإبقاء على مفاتيح الـ API والإعدادات والكتالوج). هل تريد المتابعة؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade700),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('متابعة'),
          ),
        ],
      ),
    );
    if (firstOk != true || !mounted) return;

    final secondOk = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تأكيد نهائي'),
        content: const Text(
          'تأكد أنك قمت بتصدير ملف JSON أو أخذ نسخة احتياطية قبل الحذف. هل أنت متأكد 100% من مسح الجرد بالكامل؟',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('تراجع'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red.shade800),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('نعم، امسح الكل'),
          ),
        ],
      ),
    );
    if (secondOk == true) {
      await widget.controller.clearAllStocktakeData();
      await _refreshStorageSize();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم مسح بيانات الجرد بنجاح لبدء جرد جديد')),
      );
    }
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes بايت';
    if (bytes < 1024 * 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} كيلوبايت';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} ميغابايت';
  }

  String _providerDescription(VoiceAiProvider provider) {
    switch (provider) {
      case VoiceAiProvider.groqSmart:
        return 'يحوّل الصوت لنص عربي بدقة عالية عبر Whisper Large V3 ثم يستخرج الحقول عبر نموذج لغوي بنفس المفتاح (مع احتياطي محلي تلقائي).';
      case VoiceAiProvider.groqLocal:
        return 'يحوّل الصوت لنص عبر Groq Whisper ثم يستخرج الحقول فوراً عبر المحلّل العربي المحلي على الهاتف بدون طلب ثانٍ.';
      case VoiceAiProvider.gemini:
        return 'يرسل الصوت مباشرةً إلى Gemini Flash بخطوة واحدة مع إعادة المحاولة التلقائية والنموذج الاحتياطي عند الضغط العالي.';
    }
  }
}
