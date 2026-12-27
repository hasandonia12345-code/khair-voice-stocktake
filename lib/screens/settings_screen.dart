import 'package:flutter/material.dart';

import '../services/gemini_voice_service.dart';
import '../state/stocktake_controller.dart';

class SettingsScreen extends StatefulWidget {
  final StocktakeController controller;

  const SettingsScreen({super.key, required this.controller});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _apiKeyCtrl;
  late final TextEditingController _modelCtrl;
  late final TextEditingController _endpointCtrl;
  late final TextEditingController _rateCtrl;
  bool _obscureKey = true;

  @override
  void initState() {
    super.initState();
    _apiKeyCtrl = TextEditingController(text: widget.controller.geminiApiKey);
    _modelCtrl = TextEditingController(text: widget.controller.geminiModel);
    _endpointCtrl =
        TextEditingController(text: widget.controller.geminiEndpoint);
    _rateCtrl = TextEditingController(
      text: widget.controller.exchangeRate.toStringAsFixed(0),
    );
  }

  @override
  void dispose() {
    _apiKeyCtrl.dispose();
    _modelCtrl.dispose();
    _endpointCtrl.dispose();
    _rateCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveSettings() async {
    final rate = double.tryParse(_rateCtrl.text.trim()) ?? 15000;
    await widget.controller.updateSettings(
      geminiApiKey: _apiKeyCtrl.text,
      geminiModel: _modelCtrl.text,
      geminiEndpoint: _endpointCtrl.text,
      exchangeRate: rate > 0 ? rate : 15000,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم حفظ الإعدادات بنجاح')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: const Text('إعدادات جرد خير الشام'),
          ),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'إعدادات الذكاء الاصطناعي الصوتي (Gemini Flash)',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _apiKeyCtrl,
                obscureText: _obscureKey,
                decoration: InputDecoration(
                  labelText: 'مفتاح Gemini API',
                  hintText: 'AIza...',
                  border: const OutlineInputBorder(),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _obscureKey ? Icons.visibility : Icons.visibility_off,
                    ),
                    onPressed: () =>
                        setState(() => _obscureKey = !_obscureKey),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _modelCtrl,
                decoration: const InputDecoration(
                  labelText: 'اسم النموذج',
                  hintText: GeminiVoiceService.defaultModel,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _endpointCtrl,
                decoration: const InputDecoration(
                  labelText: 'رابط Endpoint (اختياري للـ Proxy)',
                  hintText: GeminiVoiceService.defaultEndpoint,
                  border: OutlineInputBorder(),
                ),
              ),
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
                  'سجّل الصوت وانتقل للمادة التالية فوراً بينما يفرّغ Gemini التسجيلات بالخلفية للمراجعة لاحقاً',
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
            ],
          ),
        );
      },
    );
  }
}
