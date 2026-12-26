# جرد خير الشام الصوتي (Khair Al-Sham Voice Stocktake)

تطبيق **Flutter Android** مستقل ومصمّم للعمل **أوفلاين أولاً (Offline-First)** باللغة العربية بالكامل (`RTL`) لجرد السوبرماركت والمستودعات بأعلى سرعة وأقل أخطاء، عبر دمج:
- **مسح الباركود السريع** بالكاميرا (`mobile_scanner` / Google ML Kit) أو بقارئ الباركود الخارجي **USB / Bluetooth HID**.
- **التسجيل الصوتي بيد واحدة (Push-to-Talk)** مع مؤشر موجة صوتية وخاصية السحب للإلغاء.
- **المحرك الهجين الذكي:** تفريغ فوري عبر **Gemini Flash API**، وطابور أوفلاين (`SQLite`) عند انقطاع الإنترنت، بالإضافة إلى محلّل عربي/سوري محلي احتياطي.
- **تصدير مباشر متوافق 100% مع تطبيق «خير الشام» (`schemaVersion: 4`)** مع دمج الباركود المكرر بين الأقسام واحترام قواعد العملة (`ل.س` الثابت مقابل `$`).

---

## هيكلة المشروع
- `lib/models/` — النماذج (`zone.dart`, `stocktake_item.dart`, `parsed_voice_result.dart`)
- `lib/data/` — قاعدة البيانات المحلية (`stocktake_db.dart` عبر SQLite)
- `lib/services/` — خدمات الذكاء الاصطناعي والصوت والباركود والتصدير (`gemini_voice_service.dart`, `local_arabic_parser.dart`, `audio_recorder_service.dart`, `beep_service.dart`, `khair_exporter.dart`)
- `lib/state/` — إدارة الحالة والطابور (`stocktake_controller.dart`)
- `lib/screens/` — الشاشات (`zones_screen.dart`, `scan_screen.dart`, `audio_queue_screen.dart`, `settings_screen.dart`)
- `test/` — اختبارات وحدات شاملة للمحلّل العربي، قواعد العملات والتصدير، الطابور الأوفلاين، واستجابة Gemini API
- `.github/workflows/build-apk.yml` — بناء APK تلقائياً عبر GitHub Actions

---

## التشغيل والبناء محلياً
```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```
ستجد ملف التطبيق الجاهز للتثبيت في المسار:
`build/app/outputs/flutter-apk/app-release.apk`
