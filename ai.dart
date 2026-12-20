import 'dart:math';

/// واجهة محرك اللغة المحلي. يمكن استبدال التنفيذ بنموذج GGUF/MediaPipe دون المساس ببقية النظام.
abstract class LocalAiEngine {
  String get name;
  Future<String> compose(String intent, Map<String, Object?> ctx);
}

class RuleAi implements LocalAiEngine {
  final Random _r = Random();

  @override
  String get name => 'محرك القواعد المحلي (بدون إنترنت)';

  static const _wrap = [
    ['بعون الله، ', ''],
    ['', ' 😊'],
    ['', '! 🔥'],
    ['', ' 🌿'],
    ['يا جماعة ', ' 😄'],
    ['', ''],
  ];

  static const Map<String, List<String>> _core = {
    'ask': ['سؤال جديد للفريق:', 'جاهزون؟ إليكم السؤال:', 'تحدٍّ صغير، من يجيب؟', 'ركّزوا معي في هذا السؤال:'],
    'answer': ['أرى أن الإجابة هي {a}', 'إجابتي: {a}', 'على الأرجح {a}', '{a} هو جوابي', 'أظن أنها {a}'],
    'result': ['انتهى السؤال، الإجابة الصحيحة: {a}. أجاب {c} من {m} إجابة صحيحة.', 'الجواب الصحيح هو {a}، وأصاب {c} من أصل {m}.', 'أغلقنا السؤال. الإجابة {a}، والصحيح {c} من {m}.'],
    'promo': ['مبروك {n}، ترقيت إلى رتبة {r}', 'ترقية مستحقة لـ{n} إلى {r}', 'تهانينا {n}، أصبحت {r}'],
    'welcome': ['أهلاً بـ{n} في فريقنا', 'نرحّب بالعضو الجديد {n}', 'انضم إلينا {n}، حياك الله'],
    'taskdone': ['أنهيت المهمة: {t}', 'تم تنفيذ المهمة ({t}) بنجاح', 'المهمة ({t}) اكتملت'],
    'ack': ['حاضر يا إمبراطور', 'أمرك يا مولاي', 'تم الاطلاع على كلامك', 'علم وينفذ', 'سمعاً وطاعة'],
    'text': ['{t}'],
  };

  @override
  Future<String> compose(String intent, Map<String, Object?> ctx) async {
    final bot = ctx['bot'] as Map<String, Object?>?;
    final style = bot == null ? 5 : ((bot['style'] as int?) ?? 5) % _wrap.length;
    final list = _core[intent] ?? const ['{t}'];
    var s = list[_r.nextInt(list.length)];
    ctx.forEach((k, v) {
      if (k != 'bot') s = s.replaceAll('{$k}', '$v');
    });
    if (intent == 'text' || intent == 'result' || intent == 'ask') {
      return intent == 'ask' ? '${_wrap[style][0]}$s' : s;
    }
    return '${_wrap[style][0]}$s${_wrap[style][1]}';
  }
}
