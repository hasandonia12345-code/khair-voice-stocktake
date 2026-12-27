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

  // Gemini controllers
  late final TextEditingController _apiKeyCtrl;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _fallbackModelCtrl;
  late final TextEditingController _endpointCtrl;

  // Groq controllers
  late final TextEditingController _groqApiKeyCtrl;
  late final TextEditingController _groqWhisperCtrl;
  late final TextEditingController _groqLlmCtrl;
  late final TextEditingController _groqEndpointCtrl;

  late final TextEditingController _rateCtrl;
  bool _obscureGeminiKey = true;
  bool _obscureGroqKey = true;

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
    super.dispose();
  }

  Future<void> _saveSettings() async {
    final rate = parseLocalizedDouble(_rateCtrl.text) ?? 15000;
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
                    labelText: 'مفتاح Groq API (مجاني من console.groq.com)',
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
                        label: const Text('llama-3.3-70b-versatile'),
                        onPressed: () =>
                            _groqLlmCtrl.text = 'llama-3.3-70b-versatile',
                      ),
                      ActionChip(
                        label: const Text('llama-3.1-8b-instant'),
                        onPressed: () =>
                            _groqLlmCtrl.text = 'llama-3.1-8b-instant',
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
                    labelText: 'مفتاح Gemini API',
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
                      label: const Text('gemini-3.5-flash'),
                      onPressed: () => _modelCtrl.text = 'gemini-3.5-flash',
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
                'إعدادات العملة والجرد',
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
                  'يحفظ المادة المكتملة تلقائياً فور مسح باركود جديد',
                ),
                value: widget.controller.autoSaveOnNextScan,
                onChanged: (v) =>
                    widget.controller.updateSettings(autoSaveOnNextScan: v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('النغمات الصوتية للباركود والحفظ'),
                value: widget.controller.soundEnabled,
                onChanged: (v) =>
                    widget.controller.updateSettings(soundEnabled: v),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: _saveSettings,
                icon: const Icon(Icons.save_rounded),
                label: const Text('حفظ الإعدادات'),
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
          'سيؤدي هذا إلى حذف جميع الأقسام والمواد والتسجيلات الصوتية المحلية (مع الإبقاء على مفاتيح الـ API والإعدادات). هل تريد المتابعة؟',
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
          'تأكد أنك قمت بتصدير ملف JSON قبل الحذف. هل أنت متأكد 100% من مسح الجرد بالكامل؟',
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
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم مسح بيانات الجرد بنجاح لبدء جرد جديد')),
      );
    }
  }

  String _providerDescription(VoiceAiProvider provider) {
    switch (provider) {
      case VoiceAiProvider.groqSmart:
        return 'يحوّل الصوت لنص عربي بدقة عالية عبر Whisper Large V3 ثم يستخرج الحقول عبر Llama 3.3 بنفس المفتاح (مع احتياطي محلي تلقائي).';
      case VoiceAiProvider.groqLocal:
        return 'يحوّل الصوت لنص عبر Groq Whisper ثم يستخرج الحقول فوراً عبر المحلّل العربي المحلي على الهاتف بدون طلب ثانٍ.';
      case VoiceAiProvider.gemini:
        return 'يرسل الصوت مباشرةً إلى Gemini Flash بخطوة واحدة مع إعادة المحاولة التلقائية والنموذج الاحتياطي عند الضغط العالي.';
    }
  }
}
