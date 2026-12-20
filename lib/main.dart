import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:path/path.dart' as pth;
import 'package:sqflite/sqflite.dart';

/// الإمبراطوريات (Empires) — ملف واحد يحوي كل النظام:
/// قاعدة البيانات، البذور، القواعد والعمليات، المحرك، وكل الواجهات.

// ============================ DB ============================
typedef Rec = Map<String, Object?>;

class Db {
  static late Database d;
  static String path = '';
  static final ValueNotifier<int> tick = ValueNotifier<int>(0);
  static bool _pend = false;

  static int now() => DateTime.now().millisecondsSinceEpoch;

  static void bump() {
    if (_pend) return;
    _pend = true;
    Future.delayed(const Duration(milliseconds: 350), () {
      _pend = false;
      tick.value++;
    });
  }

  static Future<void> init() async {
    path = pth.join(await getDatabasesPath(), 'empires_world.db');
    d = await openDatabase(path, version: 1, onCreate: (db, v) async {
      for (final s in _schema) {
        await db.execute(s);
      }
    });
    await Seed.ensure();
  }

  static Future<void> reset() async {
    await d.close();
    await deleteDatabase(path);
    await init();
    bump();
  }

  static Future<String> backup() async {
    final dest = pth.join(pth.dirname(path), 'backup_${now()}.db');
    await File(path).copy(dest);
    return dest;
  }

  static Future<List<Rec>> q(String sql, [List<Object?>? a]) => d.rawQuery(sql, a);

  static Future<Rec?> one(String sql, [List<Object?>? a]) async {
    final r = await d.rawQuery(sql, a);
    return r.isEmpty ? null : r.first;
  }

  static Future<int> ex(String sql, [List<Object?>? a]) => d.rawUpdate(sql, a);

  static Future<int> ins(String t, Rec v) => d.insert(t, v);

  static Future<int> cnt(String sql, [List<Object?>? a]) async {
    final r = await one(sql, a);
    if (r == null) return 0;
    final v = r.values.first;
    return v is int ? v : 0;
  }

  static Future<String> gs(String k, String def) async {
    final r = await one('SELECT v FROM settings WHERE k=?', [k]);
    return r == null ? def : (r['v'] as String);
  }

  static Future<void> ss(String k, String v) async {
    await d.rawInsert('INSERT OR REPLACE INTO settings(k,v) VALUES(?,?)', [k, v]);
  }

  static Future<void> audit(String action, String detail, {String actor = 'الإمبراطور'}) async {
    await ins('audit', {'ts': now(), 'actor': actor, 'action': action, 'detail': detail});
  }

  static Future<void> note(String kind, String text) async {
    await ins('notes', {'ts': now(), 'kind': kind, 'text': text, 'seen': 0});
  }

  static Future<void> log(String kind, String msg) async {
    await ins('logs', {'ts': now(), 'kind': kind, 'msg': msg});
  }

  static Future<void> memory(int bot, String text) async {
    await ins('memories', {'bot_id': bot, 'ts': now(), 'text': text});
    await ex('DELETE FROM memories WHERE bot_id=? AND id NOT IN (SELECT id FROM memories WHERE bot_id=? ORDER BY id DESC LIMIT 20)', [bot, bot]);
  }

  static Future<int> roomId(String kind, int ref) async {
    final r = await one('SELECT id FROM rooms WHERE kind=? AND ref_id=?', [kind, ref]);
    return r == null ? 0 : (r['id'] as int);
  }

  /// sender: >0 بوت، 0 الإمبراطور، -1 النظام
  static Future<int> say(int room, int sender, String text, {String kind = 'text', int ref = 0}) async {
    if (room == 0) return 0;
    final id = await d.insert('messages', {'room_id': room, 'sender_id': sender, 'text': text, 'ts': now(), 'kind': kind, 'ref': ref});
    String who = '';
    if (sender > 0) {
      final b = await one('SELECT name FROM bots WHERE id=?', [sender]);
      who = b == null ? '' : '${b['name']}: ';
    } else if (sender == 0) {
      who = 'أنت: ';
    }
    final short = text.replaceAll('\n', ' ');
    await ex('UPDATE rooms SET last_msg=?, last_at=? WHERE id=?', ['$who${short.length > 60 ? short.substring(0, 60) : short}', now(), room]);
    bump();
    return id;
  }

  static const List<String> _schema = [
    "CREATE TABLE empires(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, emblem TEXT, emperor_name TEXT, is_mine INTEGER DEFAULT 0, recruiting INTEGER DEFAULT 1, active INTEGER DEFAULT 1, description TEXT DEFAULT '', emergency INTEGER DEFAULT 0)",
    "CREATE TABLE regions(id INTEGER PRIMARY KEY AUTOINCREMENT, empire_id INTEGER, name TEXT, frozen INTEGER DEFAULT 0, recruiting INTEGER DEFAULT 1, head_id INTEGER DEFAULT 0)",
    "CREATE TABLE teams(id INTEGER PRIMARY KEY AUTOINCREMENT, region_id INTEGER, empire_id INTEGER, name TEXT, emblem TEXT, frozen INTEGER DEFAULT 0, recruiting INTEGER DEFAULT 1, silent INTEGER DEFAULT 0, created_at INTEGER)",
    "CREATE TABLE ranks(id INTEGER PRIMARY KEY, name TEXT, min_stars INTEGER, scope TEXT, auto INTEGER)",
    "CREATE TABLE bots(id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT, avatar TEXT, style INTEGER, rank_id INTEGER DEFAULT 1, stars INTEGER DEFAULT 0, empire_id INTEGER DEFAULT 0, team_id INTEGER DEFAULT 0, status TEXT DEFAULT 'نشط', locked INTEGER DEFAULT 0, banned INTEGER DEFAULT 0, joined_at INTEGER, tasks_done INTEGER DEFAULT 0, tasks_failed INTEGER DEFAULT 0, answers INTEGER DEFAULT 0, correct INTEGER DEFAULT 0, is_marketing INTEGER DEFAULT 0)",
    "CREATE INDEX idx_bots_team ON bots(team_id)",
    "CREATE TABLE memories(id INTEGER PRIMARY KEY AUTOINCREMENT, bot_id INTEGER, ts INTEGER, text TEXT)",
    "CREATE TABLE rooms(id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT, ref_id INTEGER, empire_id INTEGER, name TEXT, secret INTEGER DEFAULT 0, last_msg TEXT DEFAULT '', last_at INTEGER DEFAULT 0)",
    "CREATE TABLE room_members(room_id INTEGER, bot_id INTEGER, role TEXT)",
    "CREATE TABLE messages(id INTEGER PRIMARY KEY AUTOINCREMENT, room_id INTEGER, sender_id INTEGER, text TEXT, ts INTEGER, kind TEXT DEFAULT 'text', ref INTEGER DEFAULT 0)",
    "CREATE INDEX idx_msg_room ON messages(room_id, id)",
    "CREATE TABLE reactions(id INTEGER PRIMARY KEY AUTOINCREMENT, msg_id INTEGER, bot_id INTEGER, emoji TEXT)",
    "CREATE INDEX idx_react_msg ON reactions(msg_id)",
    "CREATE TABLE tasks(id INTEGER PRIMARY KEY AUTOINCREMENT, kind TEXT, descr TEXT, team_id INTEGER, assignee_id INTEGER, status TEXT, result TEXT DEFAULT '', attempts INTEGER DEFAULT 0, created_at INTEGER, ref INTEGER DEFAULT 0)",
    "CREATE TABLE quizzes(id INTEGER PRIMARY KEY AUTOINCREMENT, team_id INTEGER, comp_id INTEGER DEFAULT 0, q TEXT, a TEXT, opts TEXT, status TEXT, asker_id INTEGER, started INTEGER, answered TEXT, correct_cnt INTEGER DEFAULT 0, emp_wait INTEGER DEFAULT 0, emp_answer INTEGER DEFAULT -1, msg_id INTEGER DEFAULT 0)",
    "CREATE TABLE questions(id INTEGER PRIMARY KEY AUTOINCREMENT, q TEXT UNIQUE, a TEXT, opts TEXT, used INTEGER DEFAULT 0)",
    "CREATE TABLE decisions(id INTEGER PRIMARY KEY AUTOINCREMENT, text TEXT, scope TEXT, status TEXT, assignee_id INTEGER DEFAULT 0, result TEXT DEFAULT '', created_at INTEGER, start_at INTEGER, acks INTEGER DEFAULT 0, targets INTEGER DEFAULT 0)",
    "CREATE TABLE laws(id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT, body TEXT, rule_key TEXT DEFAULT '', status TEXT, version INTEGER DEFAULT 1, start_ts INTEGER DEFAULT 0, end_ts INTEGER DEFAULT 0, scope TEXT DEFAULT 'الجميع', created_at INTEGER)",
    "CREATE TABLE law_versions(id INTEGER PRIMARY KEY AUTOINCREMENT, law_id INTEGER, version INTEGER, body TEXT, ts INTEGER)",
    "CREATE TABLE violations(id INTEGER PRIMARY KEY AUTOINCREMENT, bot_id INTEGER, law_id INTEGER, law_version INTEGER, kind TEXT, ts INTEGER, penalty INTEGER DEFAULT 0, status TEXT, reviewer TEXT DEFAULT '')",
    "CREATE TABLE audit(id INTEGER PRIMARY KEY AUTOINCREMENT, ts INTEGER, actor TEXT, action TEXT, detail TEXT)",
    "CREATE TABLE notes(id INTEGER PRIMARY KEY AUTOINCREMENT, ts INTEGER, kind TEXT, text TEXT, seen INTEGER DEFAULT 0)",
    "CREATE TABLE transfers(id INTEGER PRIMARY KEY AUTOINCREMENT, bot_id INTEGER, from_team INTEGER, to_team INTEGER, ts INTEGER, by_who TEXT, reason TEXT)",
    "CREATE TABLE comps(id INTEGER PRIMARY KEY AUTOINCREMENT, team_a INTEGER, team_b INTEGER, remaining_ms INTEGER, total_ms INTEGER, status TEXT, score_a INTEGER DEFAULT 0, score_b INTEGER DEFAULT 0, created_at INTEGER, winner INTEGER DEFAULT 0)",
    "CREATE TABLE archive(id INTEGER PRIMARY KEY AUTOINCREMENT, period TEXT, label TEXT, data TEXT, ts INTEGER)",
    "CREATE TABLE settings(k TEXT PRIMARY KEY, v TEXT)",
    "CREATE TABLE logs(id INTEGER PRIMARY KEY AUTOINCREMENT, ts INTEGER, kind TEXT, msg TEXT)",
  ];
}

// ============================ AI ============================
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

// ============================ SEED ============================
class Seed {
  static final Random _r = Random();

  static const ladderNames = ['عضو', 'عضو نشيط', 'عضو متميز', 'مساعد', 'مشرف', 'مشرف أول', 'نائب مشرف', 'مستشار مساعد', 'مستشار 1', 'مستشار 2', 'مستشار متقدم', 'مستشار خبير', 'مستشار كبير', 'نائب إمبراطور'];
  static const ladderStars = [0, 10, 25, 45, 75, 110, 150, 190, 240, 300, 400, 550, 750, 1000];

  static const _first = ['خالد', 'سعد', 'نور', 'ليث', 'هادي', 'مازن', 'رامي', 'سيف', 'عمر', 'يزن', 'فارس', 'جاد', 'كريم', 'أمين', 'طارق', 'بدر', 'وليد', 'حمزة', 'زياد', 'ماهر', 'سلمان', 'إياد', 'نبيل', 'صالح', 'عادل', 'غسان', 'مراد', 'باسل', 'ريان', 'أنس', 'هيثم', 'جمال', 'شادي', 'منذر', 'وائل', 'سامر', 'رشيد', 'تميم', 'لؤي', 'حاتم'];
  static const _last = ['الصقر', 'الأسد', 'الفهد', 'الذئب', 'النمر', 'العقاب', 'الصحراوي', 'الجبلي', 'الفارس', 'الحكيم', 'المقدام', 'الشجاع', 'الماهر', 'البحار', 'الرامي', 'المحارب', 'السريع', 'الهادئ', 'القوي', 'الأمير', 'الصامد', 'الحارس', 'الباسل', 'الوفي', 'الجريء', 'اللامع', 'الخبير', 'النبيل', 'الساطع', 'الثاقب', 'المنير', 'العادل', 'الأمين', 'الحاذق', 'المغوار', 'الملهم', 'الضارب', 'المتين', 'الواثق', 'اليقظ'];
  static const avatars = ['🦅', '🐺', '🦁', '🐯', '🐉', '🦂', '🐍', '🦊', '🐻', '🦈', '🐎', '🦉', '🐆', '🐘', '🦍', '🐲', '⚔️', '🛡️', '🏹', '👑'];
  static const emblems = ['🛡️', '🦅', '⚔️', '👑', '🐉', '🐺', '🦁', '🐍', '🏹', '🔥', '🌙', '⭐'];

  static const _qs = [
    ['ما عاصمة ليبيا؟', 'طرابلس', 'بنغازي', 'سبها', 'مصراتة'],
    ['ما أكبر كوكب في المجموعة الشمسية؟', 'المشتري', 'زحل', 'الأرض', 'المريخ'],
    ['كم عدد أيام الأسبوع؟', '7', '5', '6', '8'],
    ['ما أطول نهر في أفريقيا؟', 'النيل', 'الكونغو', 'النيجر', 'الزامبيزي'],
    ['ما أكبر محيط في العالم؟', 'الهادئ', 'الأطلسي', 'الهندي', 'المتجمد الشمالي'],
    ['ما الغاز الذي نتنفسه ليبقينا أحياء؟', 'الأكسجين', 'الهيدروجين', 'النيتروجين', 'الهيليوم'],
    ['كم عدد قارات العالم؟', '7', '5', '6', '8'],
    ['ما عاصمة مصر؟', 'القاهرة', 'الإسكندرية', 'الجيزة', 'أسوان'],
    ['ما عاصمة السعودية؟', 'الرياض', 'جدة', 'مكة', 'الدمام'],
    ['ما أصغر عدد أولي؟', '2', '1', '3', '0'],
    ['كم ضلعاً للمثلث؟', '3', '4', '5', '6'],
    ['ما أسرع حيوان بري؟', 'الفهد', 'الأسد', 'الحصان', 'النمر'],
    ['ما الكوكب الأحمر؟', 'المريخ', 'الزهرة', 'عطارد', 'نبتون'],
    ['ما عاصمة تونس؟', 'تونس', 'صفاقس', 'سوسة', 'القيروان'],
    ['ما عاصمة الجزائر؟', 'الجزائر', 'وهران', 'قسنطينة', 'عنابة'],
    ['ما عاصمة المغرب؟', 'الرباط', 'الدار البيضاء', 'فاس', 'مراكش'],
    ['ما عاصمة فرنسا؟', 'باريس', 'ليون', 'مرسيليا', 'نيس'],
    ['ما عاصمة اليابان؟', 'طوكيو', 'أوساكا', 'كيوتو', 'ناغويا'],
    ['كم عدد أشهر السنة؟', '12', '10', '11', '13'],
    ['كم ساعة في اليوم؟', '24', '12', '48', '36'],
    ['ما أكبر دولة عربية مساحة؟', 'الجزائر', 'السعودية', 'السودان', 'ليبيا'],
    ['ما الحيوان المعروف بسفينة الصحراء؟', 'الجمل', 'الحصان', 'الفيل', 'الحمار'],
    ['ما أكبر عضو في جسم الإنسان؟', 'الجلد', 'الكبد', 'القلب', 'الرئة'],
    ['كم ضلعاً للمربع؟', '4', '3', '5', '6'],
    ['ما أقرب نجم إلى الأرض؟', 'الشمس', 'القمر', 'سيريوس', 'القطب'],
    ['في أي قارة تقع ليبيا؟', 'أفريقيا', 'آسيا', 'أوروبا', 'أمريكا'],
    ['ما اسم البحر شمال ليبيا؟', 'البحر المتوسط', 'البحر الأحمر', 'بحر العرب', 'بحر قزوين'],
    ['ما اللغة التي يستخدمها فلاتر؟', 'Dart', 'Python', 'Ruby', 'COBOL'],
    ['ما اللغة المستخدمة لتنسيق صفحات الويب؟', 'CSS', 'SQL', 'C', 'Bash'],
    ['ما قاعدة البيانات المحلية الشائعة في الهواتف؟', 'SQLite', 'Oracle', 'Redis', 'Cassandra'],
    ['ما أكبر حيوان في العالم؟', 'الحوت الأزرق', 'الفيل', 'الزرافة', 'القرش'],
    ['كم عدد ألوان قوس قزح؟', '7', '5', '6', '8'],
    ['ما العملة الليبية؟', 'الدينار', 'الجنيه', 'الريال', 'الدرهم'],
    ['ما أعلى قمة جبلية في العالم؟', 'إيفرست', 'كيليمنجارو', 'إلبروس', 'مون بلان'],
    ['ما الكوكب الأقرب للشمس؟', 'عطارد', 'الزهرة', 'الأرض', 'المريخ'],
    ['ما عاصمة تركيا؟', 'أنقرة', 'إسطنبول', 'إزمير', 'بورصة'],
    ['ما اسم أكبر صحراء حارة في العالم؟', 'الصحراء الكبرى', 'الربع الخالي', 'النفود', 'غوبي'],
  ];

  static Future<void> ensure() async {
    if (await Db.cnt('SELECT COUNT(*) FROM empires') > 0) return;
    await Db.d.transaction((t) => _build(t));
    final b = Db.d.batch();
    for (final e in _qs) {
      b.insert('questions', {'q': e[0], 'a': e[1], 'opts': jsonEncode([e[1], e[2], e[3], e[4]]), 'used': 0}, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    await b.commit(noResult: true);
    await generate(Db.d, 60);
  }

  /// توليد أسئلة محلياً مع فحص التكرار (قيد UNIQUE) قبل الاعتماد
  static Future<int> generate(DatabaseExecutor x, int n) async {
    var added = 0;
    var tries = 0;
    while (added < n && tries < n * 8) {
      tries++;
      String q;
      String a;
      List<String> wrong;
      final kind = _r.nextInt(4);
      if (kind == 0) {
        final x1 = _r.nextInt(90) + 10, y = _r.nextInt(90) + 10;
        q = 'ما ناتج $x1 + $y؟';
        final v = x1 + y;
        a = '$v';
        wrong = _near(v);
      } else if (kind == 1) {
        final x1 = _r.nextInt(80) + 20, y = _r.nextInt(15) + 1;
        q = 'ما ناتج $x1 - $y؟';
        final v = x1 - y;
        a = '$v';
        wrong = _near(v);
      } else if (kind == 2) {
        final x1 = _r.nextInt(11) + 2, y = _r.nextInt(11) + 2;
        q = 'ما ناتج $x1 × $y؟';
        final v = x1 * y;
        a = '$v';
        wrong = _near(v);
      } else {
        final s = _r.nextInt(20) + 1, st = _r.nextInt(7) + 2;
        q = 'أكمل المتتالية: $s, ${s + st}, ${s + 2 * st}, ${s + 3 * st}, ؟';
        final v = s + 4 * st;
        a = '$v';
        wrong = _near(v);
      }
      final opts = [a, ...wrong];
      final id = await x.insert('questions', {'q': q, 'a': a, 'opts': jsonEncode(opts), 'used': 0}, conflictAlgorithm: ConflictAlgorithm.ignore);
      if (id > 0) added++;
    }
    return added;
  }

  static List<String> _near(int v) {
    final s = <int>{};
    while (s.length < 3) {
      final d = _r.nextInt(9) + 1;
      final c = _r.nextBool() ? v + d : v - d;
      if (c != v && c >= 0) s.add(c);
    }
    return s.map((e) => '$e').toList();
  }

  static Future<int> makeBot(DatabaseExecutor x, int empire, int team, int rank, {bool marketing = false}) async {
    var name = '';
    for (var i = 0; i < 12; i++) {
      final n = '${_first[_r.nextInt(_first.length)]} ${_last[_r.nextInt(_last.length)]}';
      final e = await x.rawQuery('SELECT 1 FROM bots WHERE name=? LIMIT 1', [n]);
      if (e.isEmpty) {
        name = n;
        break;
      }
    }
    if (name.isEmpty) name = '${_first[_r.nextInt(_first.length)]} ${_last[_r.nextInt(_last.length)]} ${_r.nextInt(900) + 100}';
    return x.insert('bots', {
      'name': name,
      'avatar': avatars[_r.nextInt(avatars.length)],
      'style': _r.nextInt(6),
      'rank_id': rank,
      'empire_id': empire,
      'team_id': team,
      'status': 'نشط',
      'joined_at': Db.now(),
      'is_marketing': marketing ? 1 : 0,
    });
  }

  static Future<int> makeRoom(DatabaseExecutor x, String kind, int ref, int empire, String name, {bool secret = false}) {
    return x.insert('rooms', {'kind': kind, 'ref_id': ref, 'empire_id': empire, 'name': name, 'secret': secret ? 1 : 0, 'last_msg': '', 'last_at': 0});
  }

  static Future<int> makeRegion(DatabaseExecutor x, int empire, String name) async {
    final id = await x.insert('regions', {'empire_id': empire, 'name': name});
    await makeRoom(x, 'region', id, empire, 'إدارة إقليم $name');
    return id;
  }

  static Future<int> makeTeam(DatabaseExecutor x, int region, int empire, String name, String emblem) async {
    final id = await x.insert('teams', {'region_id': region, 'empire_id': empire, 'name': name, 'emblem': emblem, 'created_at': Db.now()});
    await makeRoom(x, 'team', id, empire, '$emblem $name');
    return id;
  }

  static Future<List<int>> _fill(DatabaseExecutor x, int empire, int team, int size) async {
    final ids = <int>[];
    ids.add(await makeBot(x, empire, team, 16));
    ids.add(await makeBot(x, empire, team, 15));
    final sup = size >= 8 ? 2 : 1;
    for (var i = 0; i < sup; i++) {
      ids.add(await makeBot(x, empire, team, 5));
    }
    while (ids.length < size) {
      ids.add(await makeBot(x, empire, team, 1));
    }
    return ids;
  }

  static Future<void> _build(Transaction t) async {
    for (var i = 0; i < ladderNames.length; i++) {
      await t.insert('ranks', {'id': i + 1, 'name': ladderNames[i], 'min_stars': ladderStars[i], 'scope': (i + 1 == 9 || i + 1 == 10) ? 'empire' : '', 'auto': 1});
    }
    await t.insert('ranks', {'id': 15, 'name': 'نائب رئيس الفريق', 'min_stars': 0, 'scope': 'team', 'auto': 0});
    await t.insert('ranks', {'id': 16, 'name': 'رئيس الفريق', 'min_stars': 0, 'scope': 'team', 'auto': 0});
    await t.insert('ranks', {'id': 17, 'name': 'رئيس إقليم', 'min_stars': 0, 'scope': '', 'auto': 0});
    await t.insert('ranks', {'id': 18, 'name': 'الإدارة العليا', 'min_stars': 0, 'scope': '', 'auto': 0});
    await t.insert('ranks', {'id': 19, 'name': 'إمبراطور', 'min_stars': 0, 'scope': '', 'auto': 0});

    // إمبراطوريتي
    final mine = await t.insert('empires', {'name': 'إمبراطوريتي', 'emblem': '👑', 'emperor_name': 'الإمبراطور (أنت)', 'is_mine': 1, 'description': 'إمبراطورية الإمبراطور'});
    await makeRoom(t, 'empire', mine, mine, '👑 إمبراطوريتي');
    final cfg = [
      ['المماليك', 'الفرسان', 'الصقور', 'الحرس', 'النخبة'],
      ['الأساطير', 'التنين', 'العمالقة', 'الظلال', 'الأبطال'],
      ['الصحراء', 'النمور', 'الذئاب', 'العقبان'],
    ];
    var ei = 0;
    for (final c in cfg) {
      final rg = await makeRegion(t, mine, c[0]);
      for (var i = 1; i < c.length; i++) {
        final tm = await makeTeam(t, rg, mine, c[i], emblems[ei++ % emblems.length]);
        final ids = await _fill(t, mine, tm, 12);
        if (i == 1) {
          final head = ids[3];
          await t.update('bots', {'rank_id': 17}, where: 'id=?', whereArgs: [head]);
          await t.update('regions', {'head_id': head}, where: 'id=?', whereArgs: [rg]);
        }
      }
    }
    final central = await makeRegion(t, mine, 'الإدارة المركزية');
    final dv = await makeTeam(t, central, mine, 'الديوان', '🏛️');
    for (final r in [16, 15, 14, 14, 14, 9, 10, 18, 18, 5]) {
      await makeBot(t, mine, dv, r);
    }
    await makeRoom(t, 'decisions', 0, mine, '📜 الديوان الإمبراطوري للقرارات');
    await makeRoom(t, 'council', 0, mine, '🏛️ مجلس النواب والمستشارين');
    await makeRoom(t, 'senate', 0, mine, '🔒 مجلس الشيوخ السري', secret: true);
    await makeRoom(t, 'marketing_emp', 0, 0, '📣 تسويق الإمبراطوريات');
    await makeRoom(t, 'marketing_team', 0, 0, '📣 تسويق الفرق');

    // إمبراطوريات أخرى
    final others = [
      ['إمبراطورية الشرق', '🌅', [['الشمالي', 'الشمس', 'الفجر'], ['الجنوبي', 'الرياح', 'النار']]],
      ['إمبراطورية الغرب', '🌊', [['الساحلي', 'الأمواج', 'المنارة'], ['الداخلي', 'الرمال', 'الواحة']]],
      ['إمبراطورية الجنوب', '⛰️', [['الجبال', 'الصخور', 'القمم'], ['الأودية', 'الوديان', 'الغيوم']]],
    ];
    for (final o in others) {
      final e = await t.insert('empires', {'name': o[0] as String, 'emblem': o[1] as String, 'emperor_name': '', 'is_mine': 0, 'description': 'إمبراطورية يديرها الذكاء الاصطناعي'});
      final em = await makeBot(t, e, 0, 19);
      final nm = (await t.rawQuery('SELECT name FROM bots WHERE id=?', [em])).first['name'];
      await t.update('empires', {'emperor_name': '$nm'}, where: 'id=?', whereArgs: [e]);
      await makeRoom(t, 'empire', e, e, '${o[1]} ${o[0]}');
      for (final rgc in (o[2] as List)) {
        final rl = rgc as List;
        final rg = await makeRegion(t, e, rl[0] as String);
        for (var i = 1; i < rl.length; i++) {
          final tm = await makeTeam(t, rg, e, rl[i] as String, emblems[_r.nextInt(emblems.length)]);
          final ids = await _fill(t, e, tm, 6);
          if (i == 1) {
            await t.update('bots', {'rank_id': 17}, where: 'id=?', whereArgs: [ids[2]]);
            await t.update('regions', {'head_id': ids[2]}, where: 'id=?', whereArgs: [rg]);
          }
        }
      }
    }
    final lawId = await t.insert('laws', {'title': 'قانون الإتقان في المهام', 'body': 'على كل عضو إنجاز مهامه المكلف بها؛ تكرار الإخفاق في تنفيذ المهام مخالفة تُرفع للمراجعة.', 'rule_key': 'failed_tasks', 'status': 'active', 'version': 1, 'created_at': Db.now()});
    await t.insert('law_versions', {'law_id': lawId, 'version': 1, 'body': 'على كل عضو إنجاز مهامه المكلف بها؛ تكرار الإخفاق في تنفيذ المهام مخالفة تُرفع للمراجعة.', 'ts': Db.now()});
    await t.insert('notes', {'ts': Db.now(), 'kind': 'نظام', 'text': 'تم إنشاء العالم. شغّل العالم من زر التشغيل أعلى الشاشة.', 'seen': 0});
  }
}

// ============================ OPS ============================
class W {
  final String sql;
  final List<Object?> args;
  W(this.sql, this.args);
}

class Rooms {
  static Future<W> where(Rec r) async {
    final kind = r['kind'] as String;
    final ref = r['ref_id'] as int;
    final emp = r['empire_id'] as int;
    switch (kind) {
      case 'team':
        return W('(b.team_id=?)', [ref]);
      case 'region':
        return W('((b.team_id IN (SELECT id FROM teams WHERE region_id=?) AND b.rank_id IN (5,6,7,15,16,17)) OR (b.empire_id=? AND b.rank_id=18))', [ref, emp]);
      case 'empire':
      case 'decisions':
        return W('(b.empire_id=?)', [emp]);
      case 'council':
        return W('(b.empire_id=? AND b.rank_id IN (9,10,11,12,13,14,18))', [emp]);
      case 'senate':
        return W('(b.id IN (SELECT bot_id FROM room_members WHERE room_id=?))', [r['id']]);
      case 'marketing_emp':
        return W('(b.rank_id=19)', []);
      default:
        return W('(b.rank_id=16)', []);
    }
  }

  static Future<int> count(Rec r) async {
    final w = await where(r);
    return Db.cnt('SELECT COUNT(*) FROM bots b WHERE b.banned=0 AND ${w.sql}', w.args);
  }

  static Future<List<Rec>> members(Rec r, {int limit = 300}) async {
    final w = await where(r);
    return Db.q('SELECT b.*, k.name AS rname FROM bots b JOIN ranks k ON k.id=b.rank_id WHERE b.banned=0 AND ${w.sql} ORDER BY b.rank_id DESC, b.stars DESC LIMIT $limit', w.args);
  }
}

class Rules {
  static Future<String> rankName(int id) async => ((await Db.one('SELECT name FROM ranks WHERE id=?', [id]))?['name'] ?? '') as String;

  static Future<bool> seatFree(int rankId, int empireId, int teamId, {int exceptBot = 0}) async {
    final r = await Db.one('SELECT scope FROM ranks WHERE id=?', [rankId]);
    final sc = (r?['scope'] ?? '') as String;
    if (sc == 'empire') {
      return (await Db.cnt('SELECT COUNT(*) FROM bots WHERE empire_id=? AND rank_id=? AND id<>?', [empireId, rankId, exceptBot])) == 0;
    }
    if (sc == 'team') {
      return (await Db.cnt('SELECT COUNT(*) FROM bots WHERE team_id=? AND rank_id=? AND id<>?', [teamId, rankId, exceptBot])) == 0;
    }
    return true;
  }

  static Future<int> rankForStars(int stars) async {
    final r = await Db.one("SELECT id FROM ranks WHERE auto=1 AND scope='' AND min_stars<=? ORDER BY id DESC LIMIT 1", [stars]);
    return (r?['id'] ?? 1) as int;
  }

  /// ترقية تلقائية: نجوم + مهام + تقييم + مقعد متاح
  static Future<String?> tryPromote(int botId) async {
    final b = await Db.one('SELECT * FROM bots WHERE id=?', [botId]);
    if (b == null || b['team_id'] == 0 || b['locked'] == 1) return null;
    final cur = b['rank_id'] as int;
    if (cur >= 14) return null;
    final curR = await Db.one('SELECT auto FROM ranks WHERE id=?', [cur]);
    if (curR == null || curR['auto'] != 1) return null;
    final nx = await Db.one('SELECT * FROM ranks WHERE id=? AND auto=1', [cur + 1]);
    if (nx == null) return null;
    final need = nx['min_stars'] as int;
    if ((b['stars'] as int) < need) return null;
    if ((b['tasks_done'] as int) * 4 < need) return null;
    final ans = b['answers'] as int;
    if (ans >= 10 && (b['correct'] as int) * 2 < ans) return null;
    if (!await seatFree(cur + 1, b['empire_id'] as int, b['team_id'] as int, exceptBot: botId)) return null;
    await Db.ex('UPDATE bots SET rank_id=? WHERE id=?', [cur + 1, botId]);
    final rn = nx['name'] as String;
    final msg = '🎉 ترقية: ${b['name']} أصبح $rn';
    final room = await Db.roomId('team', b['team_id'] as int);
    final lead = await Db.one('SELECT id FROM bots WHERE team_id=? AND rank_id=16', [b['team_id']]);
    await Db.say(room, (lead?['id'] ?? -1) as int, msg);
    await Db.memory(botId, 'رُقّيت إلى $rn');
    await Db.audit('ترقية تلقائية', '${b['name']} → $rn', actor: 'النظام');
    final mine = await Db.cnt('SELECT is_mine FROM empires WHERE id=?', [b['empire_id']]);
    if (mine == 1) await Db.note('ترقية', msg);
    return msg;
  }
}

class Ops {
  static Future<int> myEmpire() async => (await Db.one('SELECT id FROM empires WHERE is_mine=1'))!['id'] as int;

  static Future<String?> _done(String action, String detail) async {
    await Db.audit(action, detail);
    Db.bump();
    return null;
  }

  // ===== الإمبراطورية =====
  static Future<String?> updateEmpire(String field, Object? value) async {
    const ok = ['name', 'emblem', 'description', 'recruiting', 'active', 'emergency'];
    if (!ok.contains(field)) return 'حقل غير مسموح';
    final id = await myEmpire();
    await Db.ex('UPDATE empires SET $field=? WHERE id=?', [value, id]);
    if (field == 'name') await Db.ex('UPDATE rooms SET name=? WHERE kind=? AND ref_id=?', ['👑 $value', 'empire', id]);
    return _done('تعديل الإمبراطورية', '$field = $value');
  }

  static Future<String?> emergency(bool on, String reason) async {
    await updateEmpire('emergency', on ? 1 : 0);
    final room = await Db.roomId('empire', await myEmpire());
    await Db.say(room, -1, on ? '🚨 أُعلنت حالة الطوارئ: $reason' : '✅ رُفعت حالة الطوارئ');
    return _done(on ? 'إعلان طوارئ' : 'رفع الطوارئ', reason);
  }

  // ===== الأقاليم =====
  static Future<String?> createRegion(String name) async {
    final e = await myEmpire();
    final id = await Db.ins('regions', {'empire_id': e, 'name': name});
    await Db.ins('rooms', {'kind': 'region', 'ref_id': id, 'empire_id': e, 'name': 'إدارة إقليم $name', 'secret': 0, 'last_msg': '', 'last_at': 0});
    return _done('إنشاء إقليم', name);
  }

  static Future<String?> renameRegion(int id, String name) async {
    await Db.ex('UPDATE regions SET name=? WHERE id=?', [name, id]);
    await Db.ex('UPDATE rooms SET name=? WHERE kind=? AND ref_id=?', ['إدارة إقليم $name', 'region', id]);
    return _done('تعديل إقليم', name);
  }

  static Future<String?> setRegionFlag(int id, String field, int v) async {
    if (field != 'frozen' && field != 'recruiting') return 'حقل غير مسموح';
    await Db.ex('UPDATE regions SET $field=? WHERE id=?', [v, id]);
    return _done('تغيير حالة إقليم', '#$id $field=$v');
  }

  static Future<String?> deleteRegion(int id, String reason) async {
    if (await Db.cnt('SELECT COUNT(*) FROM teams WHERE region_id=?', [id]) > 0) return 'الإقليم يحتوي فرقاً. انقلها أو احذفها أولاً';
    await Db.ex('DELETE FROM rooms WHERE kind=? AND ref_id=?', ['region', id]);
    await Db.ex('DELETE FROM regions WHERE id=?', [id]);
    return _done('حذف إقليم', '#$id — $reason');
  }

  static Future<String?> setRegionHead(int regionId, int botId) async {
    final b = await Db.one('SELECT * FROM bots WHERE id=?', [botId]);
    if (b == null) return 'البوت غير موجود';
    final old = await Db.one('SELECT head_id FROM regions WHERE id=?', [regionId]);
    final oldId = (old?['head_id'] ?? 0) as int;
    if (oldId > 0) {
      final ob = await Db.one('SELECT stars FROM bots WHERE id=?', [oldId]);
      if (ob != null) await Db.ex('UPDATE bots SET rank_id=? WHERE id=? AND rank_id=17', [await Rules.rankForStars(ob['stars'] as int), oldId]);
    }
    await Db.ex('UPDATE bots SET rank_id=17 WHERE id=?', [botId]);
    await Db.ex('UPDATE regions SET head_id=? WHERE id=?', [botId, regionId]);
    return _done('تعيين رئيس إقليم', '${b['name']} → إقليم #$regionId');
  }

  // ===== الفرق =====
  static Future<String?> createTeam(int regionId, String name, String emblem) async {
    final e = await myEmpire();
    final id = await Db.ins('teams', {'region_id': regionId, 'empire_id': e, 'name': name, 'emblem': emblem, 'created_at': Db.now()});
    await Db.ins('rooms', {'kind': 'team', 'ref_id': id, 'empire_id': e, 'name': '$emblem $name', 'secret': 0, 'last_msg': '', 'last_at': 0});
    return _done('إنشاء فريق', name);
  }

  static Future<String?> editTeam(int id, String name, String emblem) async {
    await Db.ex('UPDATE teams SET name=?, emblem=? WHERE id=?', [name, emblem, id]);
    await Db.ex('UPDATE rooms SET name=? WHERE kind=? AND ref_id=?', ['$emblem $name', 'team', id]);
    return _done('تعديل فريق', '#$id → $name');
  }

  static Future<String?> setTeamFlag(int id, String field, int v) async {
    if (field != 'frozen' && field != 'recruiting') return 'حقل غير مسموح';
    await Db.ex('UPDATE teams SET $field=? WHERE id=?', [v, id]);
    return _done('تغيير حالة فريق', '#$id $field=$v');
  }

  static Future<void> _moveAll(int from, int to, String reason, String by) async {
    final t = await Db.one('SELECT empire_id FROM teams WHERE id=?', [to]);
    final bots = await Db.q('SELECT id, stars, rank_id FROM bots WHERE team_id=?', [from]);
    for (final b in bots) {
      var rank = b['rank_id'] as int;
      if (rank == 15 || rank == 16) rank = await Rules.rankForStars(b['stars'] as int);
      await Db.ex('UPDATE bots SET team_id=?, empire_id=?, rank_id=? WHERE id=?', [to, t!['empire_id'], rank, b['id']]);
      await Db.ins('transfers', {'bot_id': b['id'], 'from_team': from, 'to_team': to, 'ts': Db.now(), 'by_who': by, 'reason': reason});
    }
  }

  static Future<void> _dropTeam(int id) async {
    final room = await Db.roomId('team', id);
    await Db.ex('DELETE FROM reactions WHERE msg_id IN (SELECT id FROM messages WHERE room_id=?)', [room]);
    await Db.ex('DELETE FROM messages WHERE room_id=?', [room]);
    await Db.ex('DELETE FROM rooms WHERE id=?', [room]);
    await Db.ex("UPDATE quizzes SET status='closed' WHERE team_id=?", [id]);
    await Db.ex("UPDATE comps SET status='stopped' WHERE status='running' AND (team_a=? OR team_b=?)", [id, id]);
    await Db.ex('DELETE FROM teams WHERE id=?', [id]);
  }

  static Future<String?> dissolveTeam(int id, int dest, String reason) async {
    if (id == dest) return 'اختر فريقاً مختلفاً';
    await _moveAll(id, dest, reason, 'الإمبراطور');
    await _dropTeam(id);
    return _done('حل فريق', '#$id → #$dest — $reason');
  }

  static Future<String?> mergeTeams(int a, int b, String reason) async {
    if (a == b) return 'اختر فريقين مختلفين';
    await _moveAll(a, b, reason, 'الإمبراطور');
    await _dropTeam(a);
    return _done('دمج فرق', '#$a ← في #$b — $reason');
  }

  static Future<String?> splitTeam(int id, String newName) async {
    final t = await Db.one('SELECT * FROM teams WHERE id=?', [id]);
    if (t == null) return 'الفريق غير موجود';
    final members = await Db.q('SELECT id FROM bots WHERE team_id=? AND rank_id NOT IN (15,16,17,18) ORDER BY RANDOM()', [id]);
    if (members.length < 4) return 'عدد الأعضاء غير كاف للتقسيم';
    final nid = await Db.ins('teams', {'region_id': t['region_id'], 'empire_id': t['empire_id'], 'name': newName, 'emblem': t['emblem'], 'created_at': Db.now()});
    await Db.ins('rooms', {'kind': 'team', 'ref_id': nid, 'empire_id': t['empire_id'], 'name': '${t['emblem']} $newName', 'secret': 0, 'last_msg': '', 'last_at': 0});
    final half = members.length ~/ 2;
    for (var i = 0; i < half; i++) {
      final bid = members[i]['id'] as int;
      await Db.ex('UPDATE bots SET team_id=? WHERE id=?', [nid, bid]);
      await Db.ins('transfers', {'bot_id': bid, 'from_team': id, 'to_team': nid, 'ts': Db.now(), 'by_who': 'الإمبراطور', 'reason': 'تقسيم فريق'});
    }
    return _done('تقسيم فريق', '#$id → جديد $newName ($half عضواً)');
  }

  // ===== الرتب والأعضاء =====
  static Future<String?> setRank(int botId, int rankId, String reason) async {
    final b = await Db.one('SELECT * FROM bots WHERE id=?', [botId]);
    if (b == null) return 'البوت غير موجود';
    if (b['team_id'] == 0) return 'البوت ليس عضواً في فريق';
    if (!await Rules.seatFree(rankId, b['empire_id'] as int, b['team_id'] as int, exceptBot: botId)) {
      return 'المقعد مشغول. أخلِه أولاً بإجراء إداري';
    }
    final rn = await Rules.rankName(rankId);
    await Db.ex('UPDATE bots SET rank_id=? WHERE id=?', [rankId, botId]);
    await Db.memory(botId, 'عُيّن/نُقل إلى رتبة $rn ($reason)');
    final room = await Db.roomId('team', b['team_id'] as int);
    await Db.say(room, -1, '📌 ${b['name']} أصبح الآن: $rn');
    return _done('تغيير رتبة', '${b['name']} → $rn — $reason');
  }

  static Future<String?> promote(int botId) async {
    final b = await Db.one('SELECT rank_id FROM bots WHERE id=?', [botId]);
    if (b == null) return 'غير موجود';
    final cur = b['rank_id'] as int;
    if (cur >= 14) return 'لا يوجد ترقية تلقائية أعلى من هذه الرتبة';
    final curR = await Db.one('SELECT auto FROM ranks WHERE id=?', [cur]);
    if (curR == null || curR['auto'] != 1) return 'رتبة خاصة. استخدم «تعيين رتبة»';
    return setRank(botId, cur + 1, 'ترقية يدوية من الإمبراطور');
  }

  static Future<String?> demote(int botId) async {
    final b = await Db.one('SELECT rank_id FROM bots WHERE id=?', [botId]);
    if (b == null) return 'غير موجود';
    final cur = b['rank_id'] as int;
    if (cur <= 1) return 'أدنى رتبة';
    if (cur > 14) return 'رتبة خاصة. استخدم «تعيين رتبة»';
    return setRank(botId, cur - 1, 'تخفيض رتبة');
  }

  static Future<String?> vacateSeat(int rankId, int botId) async {
    final b = await Db.one('SELECT stars FROM bots WHERE id=?', [botId]);
    if (b == null) return 'غير موجود';
    return setRank(botId, await Rules.rankForStars(b['stars'] as int), 'إخلاء مقعد');
  }

  static Future<String?> addStars(int botId, int n, String reason) async {
    final b = await Db.one('SELECT stars, name FROM bots WHERE id=?', [botId]);
    if (b == null) return 'غير موجود';
    final ns = (b['stars'] as int) + n;
    await Db.ex('UPDATE bots SET stars=? WHERE id=?', [ns < 0 ? 0 : ns, botId]);
    await Db.memory(botId, '${n >= 0 ? 'أُضيف' : 'خُصم'} ${n.abs()} نجمة ($reason)');
    if (n > 0) await Rules.tryPromote(botId);
    return _done('تعديل نجوم', '${b['name']} ${n >= 0 ? '+' : ''}$n — $reason');
  }

  static Future<String?> kick(int botId, String reason, {bool ban = false}) async {
    final b = await Db.one('SELECT name FROM bots WHERE id=?', [botId]);
    if (b == null) return 'غير موجود';
    await Db.ex("UPDATE bots SET team_id=0, empire_id=0, rank_id=1, is_marketing=0, status=?, banned=? WHERE id=?", [ban ? 'محظور' : 'خارج', ban ? 1 : 0, botId]);
    await Db.ex('DELETE FROM room_members WHERE bot_id=?', [botId]);
    return _done(ban ? 'حظر عضو' : 'طرد عضو', '${b['name']} — $reason');
  }

  static Future<String?> unban(int botId) async {
    await Db.ex("UPDATE bots SET banned=0, status='خارج' WHERE id=?", [botId]);
    return _done('رفع حظر', '#$botId');
  }

  static Future<String?> reinstate(int botId, int teamId) async {
    final t = await Db.one('SELECT empire_id FROM teams WHERE id=?', [teamId]);
    if (t == null) return 'الفريق غير موجود';
    await Db.ex("UPDATE bots SET team_id=?, empire_id=?, rank_id=1, status='نشط', banned=0, joined_at=? WHERE id=?", [teamId, t['empire_id'], Db.now(), botId]);
    await Db.ins('transfers', {'bot_id': botId, 'from_team': 0, 'to_team': teamId, 'ts': Db.now(), 'by_who': 'الإمبراطور', 'reason': 'إعادة عضو'});
    return _done('إعادة عضو', '#$botId → فريق #$teamId');
  }

  static Future<String?> transferBot(int botId, int teamId, String reason) async {
    final b = await Db.one('SELECT * FROM bots WHERE id=?', [botId]);
    final t = await Db.one('SELECT * FROM teams WHERE id=?', [teamId]);
    if (b == null || t == null) return 'بيانات غير صحيحة';
    if (b['team_id'] == teamId) return 'هو في هذا الفريق أصلاً';
    if (b['empire_id'] != t['empire_id']) return 'لا يمكن النقل بين إمبراطوريتين';
    var rank = b['rank_id'] as int;
    if (rank == 15 || rank == 16) rank = await Rules.rankForStars(b['stars'] as int);
    await Db.ex('UPDATE bots SET team_id=?, rank_id=? WHERE id=?', [teamId, rank, botId]);
    await Db.ins('transfers', {'bot_id': botId, 'from_team': b['team_id'], 'to_team': teamId, 'ts': Db.now(), 'by_who': 'الإمبراطور', 'reason': reason});
    await Db.memory(botId, 'نُقل إلى فريق ${t['name']} ($reason)');
    return _done('نقل عضو', '${b['name']} → ${t['name']} — $reason');
  }

  static Future<String?> lockBot(int botId, bool lock) async {
    await Db.ex('UPDATE bots SET locked=?, status=? WHERE id=?', [lock ? 1 : 0, lock ? 'مقفل' : 'نشط', botId]);
    return _done(lock ? 'إقفال بوت' : 'إيقاظ بوت', '#$botId');
  }

  // ===== المهام =====
  static Future<String?> assignTask(int botId, String desc) async {
    final b = await Db.one('SELECT * FROM bots WHERE id=?', [botId]);
    if (b == null || b['team_id'] == 0) return 'المنفذ غير متاح';
    if (b['locked'] == 1) return 'البوت مقفل';
    await Db.ins('tasks', {'kind': 'manual', 'descr': desc, 'team_id': b['team_id'], 'assignee_id': botId, 'status': 'new', 'attempts': 0, 'created_at': Db.now()});
    return _done('تكليف بمهمة', '${b['name']}: $desc');
  }

  static Future<String?> retryTask(int id) async {
    await Db.ex("UPDATE tasks SET status='new' WHERE id=? AND status IN ('failed','cancelled')", [id]);
    return _done('إعادة محاولة مهمة', '#$id');
  }

  static Future<String?> cancelTask(int id) async {
    await Db.ex("UPDATE tasks SET status='cancelled' WHERE id=? AND status IN ('new','failed')", [id]);
    return _done('إعفاء من مهمة', '#$id');
  }

  static Future<String?> reassignTask(int id, int botId) async {
    final t = await Db.one('SELECT * FROM tasks WHERE id=?', [id]);
    final b = await Db.one('SELECT * FROM bots WHERE id=?', [botId]);
    if (t == null || b == null) return 'غير موجود';
    if (b['team_id'] != t['team_id'] || b['locked'] == 1 || b['banned'] == 1) return 'المنفذ غير مؤهل';
    await Db.ex("UPDATE tasks SET assignee_id=?, status='new' WHERE id=? AND status<>'running'", [botId, id]);
    return _done('نقل مهمة', '#$id → ${b['name']}');
  }

  // ===== المجالس =====
  static Future<String?> addSenator(int botId, String role) async {
    final room = await Db.roomId('senate', 0);
    final b = await Db.one('SELECT empire_id, banned FROM bots WHERE id=?', [botId]);
    final e = await myEmpire();
    if (b == null || b['empire_id'] != e) return 'يجب أن يكون من إمبراطوريتك';
    await Db.ex('DELETE FROM room_members WHERE room_id=? AND bot_id=?', [room, botId]);
    if (role == 'قائد مجلس الشيوخ') {
      if (await Db.cnt("SELECT COUNT(*) FROM room_members WHERE room_id=? AND role='قائد مجلس الشيوخ'", [room]) > 0) return 'للمجلس قائد بالفعل';
    }
    await Db.ins('room_members', {'room_id': room, 'bot_id': botId, 'role': role});
    return _done('إضافة لمجلس الشيوخ', '#$botId — $role');
  }

  static Future<String?> removeSenator(int botId) async {
    final room = await Db.roomId('senate', 0);
    await Db.ex('DELETE FROM room_members WHERE room_id=? AND bot_id=?', [room, botId]);
    return _done('إزالة من مجلس الشيوخ', '#$botId');
  }

  // ===== القرارات =====
  static Future<String?> issueDecision(String text, String scope, {int delayMin = 0}) async {
    final id = await Db.ins('decisions', {'text': text, 'scope': scope, 'status': 'جديد', 'created_at': Db.now(), 'start_at': Db.now() + delayMin * 60000});
    final room = await Db.roomId('decisions', 0);
    await Db.say(room, 0, '📜 قرار #$id: $text');
    return _done('إصدار قرار', '#$id $text');
  }

  static Future<String?> setDecision(int id, String status) async {
    const ok = ['جديد', 'قيد التنفيذ', 'مكتمل', 'متعثر', 'مرفوض', 'ملغى'];
    if (!ok.contains(status)) return 'حالة غير صحيحة';
    await Db.ex('UPDATE decisions SET status=? WHERE id=?', [status, id]);
    return _done('تغيير حالة قرار', '#$id → $status');
  }

  static Future<String?> editDecision(int id, String text) async {
    await Db.ex("UPDATE decisions SET text=? WHERE id=? AND status IN ('جديد','متعثر')", [text, id]);
    return _done('تعديل قرار', '#$id');
  }

  // ===== القوانين =====
  static Future<String?> addLaw(String title, String body, {String ruleKey = '', int start = 0, int end = 0, String scope = 'الجميع'}) async {
    final id = await Db.ins('laws', {'title': title, 'body': body, 'rule_key': ruleKey, 'status': 'active', 'version': 1, 'start_ts': start, 'end_ts': end, 'scope': scope, 'created_at': Db.now()});
    await Db.ins('law_versions', {'law_id': id, 'version': 1, 'body': body, 'ts': Db.now()});
    return _done('إضافة قانون', title);
  }

  static Future<String?> editLaw(int id, String body) async {
    final l = await Db.one('SELECT version FROM laws WHERE id=?', [id]);
    if (l == null) return 'غير موجود';
    final v = (l['version'] as int) + 1;
    await Db.ex('UPDATE laws SET body=?, version=? WHERE id=?', [body, v, id]);
    await Db.ins('law_versions', {'law_id': id, 'version': v, 'body': body, 'ts': Db.now()});
    return _done('تعديل قانون', '#$id → إصدار $v');
  }

  static Future<String?> setLawStatus(int id, String status) async {
    const ok = ['active', 'suspended', 'cancelled', 'archived'];
    if (!ok.contains(status)) return 'حالة غير صحيحة';
    await Db.ex('UPDATE laws SET status=? WHERE id=?', [status, id]);
    return _done('تغيير حالة قانون', '#$id → $status');
  }

  static Future<String?> setLawDates(int id, int start, int end) async {
    await Db.ex('UPDATE laws SET start_ts=?, end_ts=? WHERE id=?', [start, end, id]);
    return _done('تحديد سريان قانون', '#$id');
  }

  static Future<Rec?> activeLaw({String ruleKey = ''}) async {
    final n = Db.now();
    final q = ruleKey.isEmpty
        ? "SELECT * FROM laws WHERE status='active' AND (start_ts=0 OR start_ts<=?) AND (end_ts=0 OR end_ts>=?) ORDER BY id LIMIT 1"
        : "SELECT * FROM laws WHERE status='active' AND rule_key='$ruleKey' AND (start_ts=0 OR start_ts<=?) AND (end_ts=0 OR end_ts>=?) ORDER BY id LIMIT 1";
    return Db.one(q, [n, n]);
  }

  // ===== المخالفات =====
  static Future<String?> recordViolation(int botId, String kind, {String ruleKey = '', int penalty = 3, String by = 'الإمبراطور'}) async {
    final law = await activeLaw(ruleKey: ruleKey);
    if (law == null) return 'لا يوجد قانون ساري مرتبط بهذه المخالفة';
    await Db.ins('violations', {'bot_id': botId, 'law_id': law['id'], 'law_version': law['version'], 'kind': kind, 'ts': Db.now(), 'penalty': penalty, 'status': 'بانتظار المراجعة', 'reviewer': by});
    await Db.note('مخالفة', 'مخالفة بانتظار قرارك: $kind (القانون: ${law['title']} إصدار ${law['version']})');
    return _done('تسجيل مخالفة', '#$botId $kind');
  }

  static Future<String?> resolveViolation(int id, bool apply) async {
    final v = await Db.one('SELECT * FROM violations WHERE id=?', [id]);
    if (v == null || v['status'] != 'بانتظار المراجعة') return 'غير متاحة للمراجعة';
    if (apply) {
      final r = await addStars(v['bot_id'] as int, -(v['penalty'] as int), 'عقوبة مخالفة #$id');
      if (r != null) return r;
    }
    await Db.ex('UPDATE violations SET status=? WHERE id=?', [apply ? 'مطبقة' : 'مرفوضة', id]);
    return _done(apply ? 'تطبيق عقوبة' : 'رفض مخالفة', '#$id');
  }

  // ===== المسابقات =====
  static Future<String?> createComp(int a, int b, int minutes) async {
    if (a == b) return 'اختر فريقين مختلفين';
    if (await Db.cnt("SELECT COUNT(*) FROM comps WHERE status='running' AND (team_a IN (?,?) OR team_b IN (?,?))", [a, b, a, b]) > 0) return 'أحد الفريقين في مسابقة جارية';
    var opp = b;
    if (b == 0) {
      final r = await Db.one('SELECT id FROM teams WHERE empire_id<>(SELECT empire_id FROM teams WHERE id=?) AND frozen=0 ORDER BY RANDOM() LIMIT 1', [a]);
      if (r == null) return 'لا يوجد منافس متاح';
      opp = r['id'] as int;
    }
    await Db.ins('comps', {'team_a': a, 'team_b': opp, 'remaining_ms': minutes * 60000, 'total_ms': minutes * 60000, 'status': 'running', 'created_at': Db.now()});
    return _done('بدء مسابقة', '#$a ضد #$opp — $minutes دقيقة');
  }

  static Future<String?> stopComp(int id) async {
    await Db.ex("UPDATE comps SET status='stopped' WHERE id=? AND status='running'", [id]);
    await Db.ex("UPDATE quizzes SET status='closed' WHERE comp_id=?", [id]);
    return _done('إيقاف مسابقة', '#$id');
  }

  // ===== وضع الفريق =====
  static Future<String?> enterTeam(int teamId) async {
    final t = await Db.one('SELECT * FROM teams WHERE id=?', [teamId]);
    if (t == null) return 'غير موجود';
    await Db.ss('emp_team', '$teamId');
    await Db.ex("UPDATE bots SET status='نشط' WHERE team_id=? AND locked=0", [teamId]);
    await Db.ex("UPDATE bots SET status='مشارك' WHERE team_id=? AND rank_id IN (15,16) AND locked=0", [teamId]);
    await Db.ex('UPDATE teams SET silent=0 WHERE id=?', [teamId]);
    final council = await Db.roomId('council', 0);
    await Db.say(council, -1, '👑 دخل الإمبراطور فريق ${t['name']}. جرى إيقاظ المسؤولين المعنيين.');
    final room = await Db.roomId('team', teamId);
    await Db.say(room, -1, '👑 دخل الإمبراطور الفريق. حضر الرئيس ونائبه، وبقية الأعضاء يتابعون.');
    return _done('دخول فريق', t['name'] as String);
  }

  static Future<String?> leaveTeam() async {
    await Db.ss('emp_team', '0');
    return _done('خروج من فريق', '');
  }

  static Future<String?> silence(int teamId, {int minutes = 0}) async {
    await Db.ex('UPDATE teams SET silent=? WHERE id=?', [minutes > 0 ? Db.now() + minutes * 60000 : -1, teamId]);
    await Db.ex("UPDATE bots SET status='ساكت' WHERE team_id=? AND locked=0", [teamId]);
    final room = await Db.roomId('team', teamId);
    await Db.say(room, -1, '🤫 دخل الفريق في وضع الصمت');
    return _done('صمت فريق', '#$teamId');
  }

  static Future<String?> allowTalk(int teamId) async {
    await Db.ex('UPDATE teams SET silent=0 WHERE id=?', [teamId]);
    await Db.ex("UPDATE bots SET status='نشط' WHERE team_id=? AND locked=0", [teamId]);
    final room = await Db.roomId('team', teamId);
    await Db.say(room, -1, '🔊 سُمح بالكلام');
    return _done('السماح بالكلام', '#$teamId');
  }

  static Future<String?> wakeTeam(int teamId) async {
    await Db.ex("UPDATE bots SET status='نشط' WHERE team_id=? AND locked=0 AND banned=0", [teamId]);
    await Db.ex('UPDATE teams SET silent=0 WHERE id=?', [teamId]);
    return _done('إيقاظ البوتات', '#$teamId');
  }

  static Future<String> teamStatus(int teamId) async {
    final t = await Db.one('SELECT * FROM teams WHERE id=?', [teamId]);
    if (t == null) return '';
    final n = await Db.cnt('SELECT COUNT(*) FROM bots WHERE team_id=?', [teamId]);
    final s = (await Db.one('SELECT COALESCE(SUM(stars),0) s FROM bots WHERE team_id=?', [teamId]))!['s'];
    final sil = (t['silent'] as int) != 0;
    final open = await Db.cnt("SELECT COUNT(*) FROM quizzes WHERE team_id=? AND status='open'", [teamId]);
    final locked = await Db.cnt('SELECT COUNT(*) FROM bots WHERE team_id=? AND locked=1', [teamId]);
    final tasks = await Db.cnt("SELECT COUNT(*) FROM tasks WHERE team_id=? AND status IN ('new','running')", [teamId]);
    return 'الأعضاء: $n\nمجموع النجوم: $s\nالحالة: ${sil ? 'صامت' : 'يتحدث'}${(t['frozen'] as int) == 1 ? ' (مجمّد)' : ''}\nالتجنيد: ${(t['recruiting'] as int) == 1 ? 'مفتوح' : 'مغلق'}\nأسئلة مفتوحة: $open\nمهام معلقة: $tasks\nبوتات مقفلة: $locked';
  }

  static Future<String?> codeJson(Object o) async => jsonEncode(o);
}

// ============================ ENGINE ============================
class Engine extends ChangeNotifier {
  static final Engine i = Engine._();
  Engine._();

  bool running = false;
  bool _looping = false;
  int openRoom = 0;
  int tickNo = 0;
  final Random _r = Random();
  final Map<int, int> _lastAsker = {};
  final LocalAiEngine ai = RuleAi();

  // ===== التحكم =====
  Future<void> start() async {
    await Db.ss('running', '1');
    _go();
  }

  Future<void> stopUser() async {
    await Db.ss('running', '0');
    running = false;
    notifyListeners();
  }

  /// عند خروج التطبيق للخلفية: يتوقف العالم دون تغيير نية المستخدم
  void pause() {
    running = false;
    notifyListeners();
  }

  Future<void> resumeIfWanted() async {
    if ((await Db.gs('running', '0')) == '1') _go();
  }

  void _go() {
    running = true;
    notifyListeners();
    if (_looping) return;
    _looping = true;
    _loop().whenComplete(() {
      _looping = false;
    });
  }

  Future<void> _loop() async {
    while (running) {
      try {
        await tick();
      } catch (e) {
        await Db.log('خطأ المحرك', '$e');
      }
      final ms = await _delay();
      await Future.delayed(Duration(milliseconds: ms));
      if (!running) break;
      await Db.ex("UPDATE comps SET remaining_ms=remaining_ms-? WHERE status='running'", [ms]);
    }
  }

  Future<int> _delay() async {
    const sp = [9000, 6000, 4000, 2500, 1500, 700];
    final s = int.tryParse(await Db.gs('speed', '3')) ?? 3;
    final es = int.tryParse(await Db.gs('emp_speed', '1')) ?? 1;
    final emp = int.tryParse(await Db.gs('emp_team', '0')) ?? 0;
    if (emp > 0) {
      final n = await Db.cnt("SELECT COUNT(*) FROM quizzes WHERE team_id=? AND status='open'", [emp]);
      if (n > 0) return sp[es.clamp(0, 5)];
    }
    return sp[s.clamp(0, 5)];
  }

  // ===== دورة العمل =====
  Future<void> tick() async {
    tickNo++;
    if (tickNo % 20 == 1) await _archiveIfNeeded();
    if (await _decisions()) return;
    final t = await Db.one("SELECT * FROM tasks WHERE status='new' ORDER BY id LIMIT 1");
    if (t != null) {
      await _runTask(t);
      return;
    }
    if (tickNo % 15 == 0 && await _recruit()) return;
    if (tickNo % 12 == 6 && await _autoTask()) return;
    if (tickNo % 30 == 10 && await _marketingTalk()) return;
    if (tickNo % 45 == 0 && await _autoComp()) return;
    if (tickNo % 2 == 0 && await _compStep()) return;
    await _quizStep();
  }

  Future<Rec?> _bot(int id) => Db.one('SELECT * FROM bots WHERE id=?', [id]);

  // ===== الأسئلة =====
  Future<Rec?> _nextQuestion() async {
    var q = await Db.one('SELECT * FROM questions WHERE used=0 ORDER BY RANDOM() LIMIT 1');
    if (q == null) {
      await Seed.generate(Db.d, 40);
      q = await Db.one('SELECT * FROM questions WHERE used=0 ORDER BY RANDOM() LIMIT 1');
    }
    if (q == null) return null;
    await Db.ex('UPDATE questions SET used=1 WHERE id=?', [q['id']]);
    return q;
  }

  Future<int> _startQuiz(Rec team, {int comp = 0}) async {
    final tid = team['id'] as int;
    if (await Db.cnt('SELECT COUNT(*) FROM bots WHERE team_id=? AND locked=0 AND banned=0', [tid]) < 2) return 0;
    var pool = await Db.q('SELECT * FROM bots WHERE team_id=? AND locked=0 AND banned=0 AND rank_id IN (5,6,7,8,15,16)', [tid]);
    if (team['empire_id'] == await Ops.myEmpire() && _r.nextInt(100) < 35) {
      final vis = await Db.q('SELECT * FROM bots WHERE empire_id=? AND banned=0 AND locked=0 AND team_id<>? AND rank_id IN (9,10,11,12,13,14,18) ORDER BY RANDOM() LIMIT 3', [team['empire_id'], tid]);
      if (vis.isNotEmpty) pool = vis;
    }
    if (pool.isEmpty) pool = await Db.q('SELECT * FROM bots WHERE team_id=? AND locked=0 AND banned=0 ORDER BY rank_id DESC LIMIT 2', [tid]);
    var cand = pool.where((b) => b['id'] != _lastAsker[tid]).toList();
    if (cand.isEmpty) cand = pool;
    final asker = cand[_r.nextInt(cand.length)];
    _lastAsker[tid] = asker['id'] as int;
    final qr = await _nextQuestion();
    if (qr == null) return 0;
    final opts = (jsonDecode(qr['opts'] as String) as List).map((e) => '$e').toList()..shuffle(_r);
    final emp = await Db.gs('emp_team', '0');
    final wait = (comp == 0 && emp == '$tid') ? 1 : 0;
    final room = await Db.roomId('team', tid);
    final lead = await ai.compose('ask', {'bot': asker});
    const letters = ['أ', 'ب', 'ج', 'د'];
    final body = StringBuffer('$lead\n❓ ${qr['q']}');
    for (var i = 0; i < opts.length && i < 4; i++) {
      body.write('\n${letters[i]}) ${opts[i]}');
    }
    final zid = await Db.ins('quizzes', {'team_id': tid, 'comp_id': comp, 'q': qr['q'], 'a': qr['a'], 'opts': jsonEncode(opts), 'status': 'open', 'asker_id': asker['id'], 'started': Db.now(), 'answered': '[]', 'correct_cnt': 0, 'emp_wait': wait, 'emp_answer': -1});
    final mid = await Db.say(room, asker['id'] as int, body.toString(), kind: 'quiz', ref: zid);
    await Db.ex('UPDATE quizzes SET msg_id=? WHERE id=?', [mid, zid]);
    await Db.ins('tasks', {'kind': 'quiz', 'descr': 'طرح سؤال', 'team_id': tid, 'assignee_id': asker['id'], 'status': 'running', 'result': '', 'attempts': 1, 'created_at': Db.now(), 'ref': zid});
    await Db.ex("UPDATE bots SET status='مشغول' WHERE id=?", [asker['id']]);
    return zid;
  }

  Future<void> _answer(Rec z) async {
    final zid = z['id'] as int;
    final tid = z['team_id'] as int;
    final answered = (jsonDecode(z['answered'] as String) as List).map((e) => e as int).toList();
    final cands = await Db.q('SELECT * FROM bots WHERE team_id=? AND locked=0 AND banned=0 AND id<>? ORDER BY RANDOM()', [tid, z['asker_id']]);
    final avail = cands.where((b) => !answered.contains(b['id'])).toList();
    final cap = min(cands.length, 6);
    if (avail.isEmpty || answered.length >= cap) {
      await _close(z);
      return;
    }
    final b = avail.first;
    final bid = b['id'] as int;
    final p = 0.45 + min(0.35, (b['rank_id'] as int) * 0.025);
    final ok = _r.nextDouble() < p;
    final opts = (jsonDecode(z['opts'] as String) as List).map((e) => '$e').toList();
    final right = z['a'] as String;
    final wrong = opts.where((o) => o != right).toList();
    final choice = (ok || wrong.isEmpty) ? right : wrong[_r.nextInt(wrong.length)];
    final okFinal = choice == right;
    final room = await Db.roomId('team', tid);
    final text = await ai.compose('answer', {'bot': b, 'a': choice});
    final mid = await Db.say(room, bid, text);
    answered.add(bid);
    await Db.ex('UPDATE quizzes SET answered=?, correct_cnt=correct_cnt+? WHERE id=?', [jsonEncode(answered), okFinal ? 1 : 0, zid]);
    await Db.ex('UPDATE bots SET answers=answers+1, correct=correct+?, stars=stars+?, tasks_done=tasks_done+1, status=? WHERE id=?', [okFinal ? 1 : 0, okFinal ? 3 : 1, 'مشارك', bid]);
    final comp = z['comp_id'] as int;
    if (comp > 0) {
      final c = await Db.one('SELECT * FROM comps WHERE id=?', [comp]);
      if (c != null) {
        final side = c['team_a'] == tid ? 'score_a' : 'score_b';
        final pts = okFinal ? (answered.length == 1 ? 15 : 10) : 1;
        await Db.ex('UPDATE comps SET $side=$side+? WHERE id=?', [pts, comp]);
      }
    }
    await Db.ins('reactions', {'msg_id': mid, 'bot_id': z['asker_id'], 'emoji': okFinal ? '✅' : '🤔'});
    for (final o in cands.where((x) => x['id'] != bid).take(_r.nextInt(3))) {
      final em = okFinal ? ['👏', '🔥', '👍'] : ['😅', '🤔'];
      await Db.ins('reactions', {'msg_id': mid, 'bot_id': o['id'], 'emoji': em[_r.nextInt(em.length)]});
    }
    await Rules.tryPromote(bid);
    if (answered.length >= cap) await _close(z);
  }

  Future<void> _close(Rec z) async {
    final zid = z['id'] as int;
    final f = await Db.one('SELECT * FROM quizzes WHERE id=?', [zid]);
    if (f == null || f['status'] != 'open') return;
    await Db.ex("UPDATE quizzes SET status='closed' WHERE id=?", [zid]);
    final tid = f['team_id'] as int;
    final answered = (jsonDecode(f['answered'] as String) as List).map((e) => e as int).toList();
    final asker = await _bot(f['asker_id'] as int);
    final room = await Db.roomId('team', tid);
    if (asker != null) {
      var text = await ai.compose('result', {'bot': asker, 'a': f['a'], 'c': f['correct_cnt'], 'm': answered.length});
      if (f['emp_answer'] == 1) text += ' وأصاب الإمبراطور أيضاً 👑';
      await Db.say(room, asker['id'] as int, text);
      await Db.ex('UPDATE bots SET tasks_done=tasks_done+1, stars=stars+2 WHERE id=?', [asker['id']]);
      await Rules.tryPromote(asker['id'] as int);
    }
    await Db.ex("UPDATE tasks SET status='done', result=? WHERE kind='quiz' AND ref=?", ['أجاب ${answered.length}، صحيح ${f['correct_cnt']}', zid]);
    await Db.ex("UPDATE bots SET status='نشط' WHERE team_id=? AND status IN ('مشارك','مشغول') AND locked=0", [tid]);
    for (final id in answered) {
      await Rules.tryPromote(id);
    }
  }

  Future<void> emperorAnswer(int quizId, String choice) async {
    final z = await Db.one('SELECT * FROM quizzes WHERE id=?', [quizId]);
    if (z == null || z['status'] != 'open') return;
    final tid = z['team_id'] as int;
    final room = await Db.roomId('team', tid);
    final ok = choice == z['a'];
    final mid = await Db.say(room, 0, 'إجابتي: $choice');
    await Db.ex('UPDATE quizzes SET emp_answer=?, emp_wait=0 WHERE id=?', [ok ? 1 : 0, quizId]);
    final asker = await _bot(z['asker_id'] as int);
    if (asker != null) {
      await Db.ins('reactions', {'msg_id': mid, 'bot_id': asker['id'], 'emoji': ok ? '👏' : '😅'});
      final t = ok ? 'إجابة موفقة يا إمبراطور 👑' : 'الإجابة الصحيحة هي: ${z['a']}';
      await Db.say(room, asker['id'] as int, t);
    }
    Db.bump();
  }

  Future<void> _quizStep() async {
    final now = Db.now();
    final expired = await Db.q('SELECT id FROM teams WHERE silent>0 AND silent<?', [now]);
    for (final t in expired) {
      await Db.ex('UPDATE teams SET silent=0 WHERE id=?', [t['id']]);
      await Db.ex("UPDATE bots SET status='نشط' WHERE team_id=? AND locked=0 AND status='ساكت'", [t['id']]);
    }
    final timeout = (int.tryParse(await Db.gs('emp_wait', '90')) ?? 90) * 1000;
    int pref = 0;
    if (openRoom > 0) {
      final r = await Db.one('SELECT kind, ref_id FROM rooms WHERE id=?', [openRoom]);
      if (r != null && r['kind'] == 'team') pref = r['ref_id'] as int;
    }
    final qs = await Db.q("SELECT z.* FROM quizzes z JOIN teams t ON t.id=z.team_id WHERE z.status='open' AND z.comp_id=0 AND t.silent=0 AND t.frozen=0");
    final eligible = <Rec>[];
    for (final z in qs) {
      if (z['emp_wait'] == 1) {
        if (now - (z['started'] as int) < timeout) continue;
        await Db.ex('UPDATE quizzes SET emp_wait=0 WHERE id=?', [z['id']]);
      }
      eligible.add(z);
    }
    final canStart = eligible.length < 10;
    final doStart = eligible.isEmpty || (canStart && _r.nextDouble() < 0.35);
    if (!doStart && eligible.isNotEmpty) {
      final inPref = eligible.where((z) => z['team_id'] == pref).toList();
      final z = inPref.isNotEmpty ? inPref[_r.nextInt(inPref.length)] : eligible[_r.nextInt(eligible.length)];
      await _answer(z);
      return;
    }
    Rec? team;
    if (pref > 0) {
      team = await Db.one('SELECT t.* FROM teams t JOIN empires e ON e.id=t.empire_id WHERE t.id=? AND t.silent=0 AND t.frozen=0 AND e.active=1 AND e.emergency=0', [pref]);
      if (team != null && await Db.cnt("SELECT COUNT(*) FROM quizzes WHERE team_id=? AND status='open'", [pref]) > 0) team = null;
    }
    team ??= await Db.one("SELECT t.* FROM teams t JOIN empires e ON e.id=t.empire_id JOIN regions g ON g.id=t.region_id WHERE t.silent=0 AND t.frozen=0 AND g.frozen=0 AND e.active=1 AND e.emergency=0 AND (SELECT COUNT(*) FROM quizzes q WHERE q.team_id=t.id AND q.status='open')=0 AND (SELECT COUNT(*) FROM comps c WHERE c.status='running' AND (c.team_a=t.id OR c.team_b=t.id))=0 AND (SELECT COUNT(*) FROM bots b WHERE b.team_id=t.id AND b.locked=0)>=2 ORDER BY RANDOM() LIMIT 1");
    if (team != null) await _startQuiz(team);
  }

  // ===== المسابقات =====
  Future<bool> _autoComp() async {
    if (await Db.cnt("SELECT COUNT(*) FROM comps WHERE status='running'") >= 2) return false;
    final a = await Db.one("SELECT t.* FROM teams t JOIN empires e ON e.id=t.empire_id WHERE t.frozen=0 AND e.active=1 AND (SELECT COUNT(*) FROM comps c WHERE c.status='running' AND (c.team_a=t.id OR c.team_b=t.id))=0 AND (SELECT COUNT(*) FROM bots b WHERE b.team_id=t.id AND b.rank_id=16 AND b.locked=0)>0 ORDER BY RANDOM() LIMIT 1");
    if (a == null) return false;
    final aid = a['id'] as int;
    Rec? b;
    final mode = _r.nextInt(3);
    if (mode == 0) {
      b = await Db.one("SELECT t.* FROM teams t WHERE t.empire_id=? AND t.id<>? AND t.frozen=0 AND (SELECT COUNT(*) FROM comps c WHERE c.status='running' AND (c.team_a=t.id OR c.team_b=t.id))=0 ORDER BY RANDOM() LIMIT 1", [a['empire_id'], aid]);
    }
    b ??= await Db.one("SELECT t.* FROM teams t WHERE t.empire_id<>? AND t.frozen=0 AND (SELECT COUNT(*) FROM comps c WHERE c.status='running' AND (c.team_a=t.id OR c.team_b=t.id))=0 ORDER BY RANDOM() LIMIT 1", [a['empire_id']]);
    if (b == null) return false;
    final minutes = int.tryParse(await Db.gs('comp_min', '5')) ?? 5;
    final cid = await Db.ins('comps', {'team_a': aid, 'team_b': b['id'], 'remaining_ms': minutes * 60000, 'total_ms': minutes * 60000, 'status': 'running', 'created_at': Db.now()});
    for (final t in [a, b]) {
      final lead = await Db.one('SELECT id FROM bots WHERE team_id=? AND rank_id=16', [t['id']]);
      final room = await Db.roomId('team', t['id'] as int);
      await Db.say(room, (lead?['id'] ?? -1) as int, '🏆 مسابقة #$cid: ${a['name']} ضد ${b['name']} لمدة $minutes دقيقة. بالتوفيق!');
    }
    return true;
  }

  Future<bool> _compStep() async {
    final c = await Db.one("SELECT * FROM comps WHERE status='running' ORDER BY RANDOM() LIMIT 1");
    if (c == null) return false;
    if ((c['remaining_ms'] as int) <= 0) {
      await _finishComp(c);
      return true;
    }
    final side = _r.nextBool() ? c['team_a'] as int : c['team_b'] as int;
    final team = await Db.one('SELECT * FROM teams WHERE id=?', [side]);
    if (team == null) {
      await Db.ex("UPDATE comps SET status='stopped' WHERE id=?", [c['id']]);
      return true;
    }
    final z = await Db.one("SELECT * FROM quizzes WHERE team_id=? AND comp_id=? AND status='open'", [side, c['id']]);
    if (z != null) {
      await _answer(z);
    } else {
      await _startQuiz(team, comp: c['id'] as int);
    }
    return true;
  }

  Future<void> _finishComp(Rec c) async {
    final cid = c['id'] as int;
    final a = c['team_a'] as int, b = c['team_b'] as int;
    final sa = c['score_a'] as int, sb = c['score_b'] as int;
    final win = sa == sb ? 0 : (sa > sb ? a : b);
    await Db.ex("UPDATE comps SET status='done', winner=? WHERE id=?", [win, cid]);
    await Db.ex("UPDATE quizzes SET status='closed' WHERE comp_id=?", [cid]);
    final ta = await Db.one('SELECT name FROM teams WHERE id=?', [a]);
    final tb = await Db.one('SELECT name FROM teams WHERE id=?', [b]);
    final res = win == 0 ? 'تعادل' : 'الفائز: ${win == a ? ta?['name'] : tb?['name']}';
    final txt = '🏁 انتهت المسابقة #$cid — ${ta?['name']} $sa : $sb ${tb?['name']} — $res';
    for (final t in [a, b]) {
      final bonus = win == 0 ? 3 : (win == t ? 5 : 2);
      await Db.ex('UPDATE bots SET stars=stars+? WHERE team_id=? AND banned=0 AND locked=0', [bonus, t]);
      final room = await Db.roomId('team', t);
      await Db.say(room, -1, txt);
    }
    final mine = await Db.cnt('SELECT COUNT(*) FROM teams t JOIN empires e ON e.id=t.empire_id WHERE e.is_mine=1 AND t.id IN (?,?)', [a, b]);
    if (mine > 0) await Db.note('مسابقة', txt);
    final members = await Db.q('SELECT id FROM bots WHERE team_id IN (?,?) AND answers>0 LIMIT 40', [a, b]);
    for (final m in members) {
      await Rules.tryPromote(m['id'] as int);
    }
  }

  // ===== المهام =====
  static const _autoDescs = ['إعداد تقرير نشاط الفريق', 'متابعة الأعضاء الجدد', 'مراجعة سجل الأسئلة', 'تنظيم أنشطة الفريق', 'جرد حضور الأعضاء'];

  Future<bool> _autoTask() async {
    final b = await Db.one("SELECT b.*, t.name tname FROM bots b JOIN teams t ON t.id=b.team_id JOIN empires e ON e.id=b.empire_id WHERE b.rank_id BETWEEN 4 AND 8 AND b.locked=0 AND b.banned=0 AND e.active=1 AND (SELECT COUNT(*) FROM tasks k WHERE k.assignee_id=b.id AND k.status IN ('new','running') AND k.kind='auto')=0 ORDER BY RANDOM() LIMIT 1");
    if (b == null) return false;
    await Db.ins('tasks', {'kind': 'auto', 'descr': _autoDescs[_r.nextInt(_autoDescs.length)], 'team_id': b['team_id'], 'assignee_id': b['id'], 'status': 'new', 'attempts': 0, 'created_at': Db.now()});
    return true;
  }

  Future<void> _runTask(Rec t) async {
    final id = t['id'] as int;
    final b = await _bot(t['assignee_id'] as int);
    final att = (t['attempts'] as int) + 1;
    if (b == null || b['locked'] == 1 || b['banned'] == 1 || b['team_id'] == 0) {
      await Db.ex("UPDATE tasks SET status='failed', result='المنفذ غير متاح', attempts=? WHERE id=?", [att, id]);
      await Db.note('مهمة', 'تعثرت مهمة #$id: المنفذ غير متاح');
      return;
    }
    await Db.ex("UPDATE tasks SET status='running', attempts=? WHERE id=?", [att, id]);
    final bid = b['id'] as int;
    if (_r.nextDouble() < 0.9) {
      await Db.ex("UPDATE tasks SET status='done', result='نُفذت بنجاح' WHERE id=?", [id]);
      await Db.ex('UPDATE bots SET tasks_done=tasks_done+1, stars=stars+5 WHERE id=?', [bid]);
      await Db.memory(bid, 'أنجزت مهمة: ${t['descr']}');
      await Rules.tryPromote(bid);
    } else {
      await Db.ex("UPDATE tasks SET status='failed', result='تعثر التنفيذ' WHERE id=?", [id]);
      await Db.ex('UPDATE bots SET tasks_failed=tasks_failed+1 WHERE id=?', [bid]);
      await Db.memory(bid, 'تعثرت في مهمة: ${t['descr']}');
      final mine = await Db.cnt('SELECT is_mine FROM empires WHERE id=?', [b['empire_id']]);
      if (mine == 1) await Db.note('مهمة', 'فشلت مهمة #$id (${t['descr']}) للبوت ${b['name']}');
      final fails = (await Db.one('SELECT tasks_failed f FROM bots WHERE id=?', [bid]))!['f'] as int;
      if (fails >= 2 && fails % 2 == 0 && mine == 1) {
        await Ops.recordViolation(bid, 'تكرار الإخفاق في المهام', ruleKey: 'failed_tasks', by: 'النظام');
      }
    }
  }

  // ===== القرارات =====
  Future<List<int>> _targetTeams(String scope) async {
    final e = await Ops.myEmpire();
    List<Rec> rows;
    if (scope.startsWith('region:')) {
      rows = await Db.q('SELECT id FROM teams WHERE region_id=? AND frozen=0', [int.tryParse(scope.substring(7)) ?? 0]);
    } else if (scope.startsWith('team:')) {
      rows = await Db.q('SELECT id FROM teams WHERE id=? AND frozen=0', [int.tryParse(scope.substring(5)) ?? 0]);
    } else {
      rows = await Db.q('SELECT id FROM teams WHERE empire_id=? AND frozen=0', [e]);
    }
    return rows.map((r) => r['id'] as int).toList();
  }

  Future<bool> _decisions() async {
    final d = await Db.one("SELECT * FROM decisions WHERE status='جديد' AND start_at<=? ORDER BY id LIMIT 1", [Db.now()]);
    if (d != null) {
      final did = d['id'] as int;
      final teams = await _targetTeams(d['scope'] as String);
      var acks = 0;
      for (final t in teams) {
        final lead = await Db.one('SELECT id FROM bots WHERE team_id=? AND locked=0 AND banned=0 ORDER BY rank_id DESC LIMIT 1', [t]);
        if (lead == null) continue;
        final room = await Db.roomId('team', t);
        final mid = await Db.say(room, -1, '📜 قرار إمبراطوري #$did: ${d['text']}', kind: 'decision', ref: did);
        await Db.ins('reactions', {'msg_id': mid, 'bot_id': lead['id'], 'emoji': '✅'});
        await Db.say(room, lead['id'] as int, await ai.compose('ack', {'bot': lead}));
        acks++;
      }
      final owner = await Db.one('SELECT id FROM bots WHERE empire_id=? AND rank_id IN (14,18) AND locked=0 ORDER BY rank_id LIMIT 1', [await Ops.myEmpire()]);
      if (acks == 0) {
        await Db.ex("UPDATE decisions SET status='متعثر', result='لا توجد جهة منفذة', targets=?, acks=0 WHERE id=?", [teams.length, did]);
        await Db.note('قرار', 'تعثر القرار #$did: لا توجد جهة منفذة');
      } else {
        await Db.ex("UPDATE decisions SET status='قيد التنفيذ', assignee_id=?, targets=?, acks=? WHERE id=?", [owner?['id'] ?? 0, teams.length, acks, did]);
      }
      return true;
    }
    final run = await Db.one("SELECT * FROM decisions WHERE status='قيد التنفيذ' ORDER BY id LIMIT 1");
    if (run != null && run['acks'] != null && (run['acks'] as int) > 0 && _r.nextDouble() < 0.5) {
      await Db.ex("UPDATE decisions SET status='مكتمل', result=? WHERE id=?", ['نُفذ في ${run['acks']} جهة', run['id']]);
      await Db.note('قرار', 'اكتمل القرار #${run['id']}: ${run['text']}');
      final room = await Db.roomId('decisions', 0);
      await Db.say(room, -1, '✅ اكتمل تنفيذ القرار #${run['id']}');
      return true;
    }
    return false;
  }

  // ===== التجنيد =====
  Future<bool> _recruit() async {
    final emps = await Db.q('SELECT * FROM empires WHERE active=1 AND recruiting=1 AND emergency=0 ORDER BY RANDOM() LIMIT 1');
    if (emps.isEmpty) return false;
    final e = emps.first;
    final teams = await Db.q('SELECT t.* FROM teams t JOIN regions g ON g.id=t.region_id WHERE t.empire_id=? AND t.frozen=0 AND t.recruiting=1 AND g.frozen=0 AND g.recruiting=1 ORDER BY RANDOM() LIMIT 1', [e['id']]);
    if (teams.isEmpty) return false;
    var pool = await Db.one('SELECT * FROM bots WHERE empire_id=0 AND team_id=0 AND banned=0 AND is_marketing=1 LIMIT 1');
    if (pool == null) {
      final id = await Seed.makeBot(Db.d, 0, 0, 1, marketing: true);
      pool = await _bot(id);
    }
    if (_r.nextDouble() > 0.7) return true; // لم يوافق هذه المرة
    final t = teams.first;
    final bid = pool!['id'] as int;
    await Db.ex("UPDATE bots SET empire_id=?, team_id=?, joined_at=?, status='نشط' WHERE id=?", [e['id'], t['id'], Db.now(), bid]);
    await Db.ins('transfers', {'bot_id': bid, 'from_team': 0, 'to_team': t['id'], 'ts': Db.now(), 'by_who': 'نظام التجنيد', 'reason': 'توزيع عشوائي لبوت تسويق'});
    final lead = await Db.one('SELECT id FROM bots WHERE team_id=? AND rank_id=16', [t['id']]);
    final room = await Db.roomId('team', t['id'] as int);
    await Db.say(room, (lead?['id'] ?? -1) as int, await ai.compose('welcome', {'bot': lead, 'n': pool['name']}));
    await Db.memory(bid, 'انضممت إلى فريق ${t['name']} عبر التسويق');
    if (e['is_mine'] == 1) await Db.note('انضمام', '${pool['name']} انضم إلى فريق ${t['name']}');
    return true;
  }

  // ===== تقارير المجالس والتسويق =====
  Future<bool> _councilReport() async {
    final e = await Ops.myEmpire();
    final spk = await Db.one('SELECT * FROM bots WHERE empire_id=? AND rank_id IN (14,18) AND locked=0 ORDER BY RANDOM() LIMIT 1', [e]);
    if (spk == null) return false;
    final dec = await Db.cnt("SELECT COUNT(*) FROM decisions WHERE status='قيد التنفيذ'");
    final stuck = await Db.cnt("SELECT COUNT(*) FROM decisions WHERE status='متعثر'");
    final vio = await Db.cnt("SELECT COUNT(*) FROM violations WHERE status='بانتظار المراجعة'");
    final fail = await Db.cnt("SELECT COUNT(*) FROM tasks WHERE status='failed'");
    final room = await Db.roomId('council', 0);
    await Db.say(room, spk['id'] as int, 'تقرير المجلس: قرارات قيد التنفيذ $dec، متعثرة $stuck، مخالفات بانتظار مراجعة الإمبراطور $vio، مهام فاشلة $fail.');
    return true;
  }

  Future<List<Rec>> teamScores(int empireId) {
    return Db.q('SELECT t.id, t.name, COUNT(b.id) n, COALESCE(SUM(b.stars),0) s, COALESCE(SUM(b.tasks_done),0) k FROM teams t LEFT JOIN bots b ON b.team_id=t.id WHERE t.empire_id=? GROUP BY t.id HAVING n>0 ORDER BY (COALESCE(SUM(b.stars),0)+5.0*COALESCE(SUM(b.tasks_done),0))/COUNT(b.id) DESC', [empireId]);
  }

  Future<bool> _senateReport() async {
    final room = await Db.roomId('senate', 0);
    final lead = await Db.one("SELECT bot_id FROM room_members WHERE room_id=? AND role='قائد مجلس الشيوخ'", [room]);
    if (lead == null) return false;
    final sc = await teamScores(await Ops.myEmpire());
    if (sc.length < 2) return false;
    await Db.say(room, lead['bot_id'] as int, 'تقييم سري: أفضل أداء فريق ${sc.first['name']}، وأضعفه فريق ${sc.last['name']}. أوصي بمتابعة قيادة الأخير.');
    return true;
  }

  Future<bool> _marketingTalk() async {
    if (_r.nextBool()) {
      final e = await Db.one('SELECT * FROM empires WHERE active=1 ORDER BY RANDOM() LIMIT 1');
      if (e == null) return false;
      final em = await Db.one('SELECT id FROM bots WHERE rank_id=19 AND empire_id=?', [e['id']]);
      final n = await Db.cnt('SELECT COUNT(*) FROM bots WHERE empire_id=? AND banned=0', [e['id']]);
      final tm = await Db.cnt('SELECT COUNT(*) FROM teams WHERE empire_id=?', [e['id']]);
      final k = (await Db.one('SELECT COALESCE(SUM(tasks_done),0) k FROM bots WHERE empire_id=?', [e['id']]))!['k'];
      final room = await Db.roomId('marketing_emp', 0);
      final who = em == null ? -1 : em['id'] as int;
      await Db.say(room, who, '${e['name']}: لدينا $n عضواً في $tm فريقاً، وأنجزنا $k مهمة ومشاركة. التجنيد ${e['recruiting'] == 1 ? 'مفتوح' : 'مغلق'}.');
      return true;
    }
    final lead = await Db.one("SELECT b.id, t.name tname, t.recruiting rc, (SELECT COUNT(*) FROM bots x WHERE x.team_id=t.id) n, (SELECT COALESCE(SUM(stars),0) FROM bots x WHERE x.team_id=t.id) s FROM bots b JOIN teams t ON t.id=b.team_id WHERE b.rank_id=16 AND t.frozen=0 ORDER BY RANDOM() LIMIT 1");
    if (lead == null) return false;
    final room = await Db.roomId('marketing_team', 0);
    await Db.say(room, lead['id'] as int, 'فريق ${lead['tname']}: ${lead['n']} عضواً، ومجموع نجومنا ${lead['s']}. التجنيد ${lead['rc'] == 1 ? 'مفتوح' : 'مغلق'}.');
    return true;
  }

  // ===== الأرشيف =====
  Future<void> _archiveIfNeeded() async {
    final n = DateTime.now();
    final day = '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
    final week = '${n.year}-W${((n.difference(DateTime(n.year, 1, 1)).inDays) ~/ 7 + 1).toString().padLeft(2, '0')}';
    final month = '${n.year}-${n.month.toString().padLeft(2, '0')}';
    for (final p in [['day', day], ['week', week], ['month', month]]) {
      if (await Db.cnt('SELECT COUNT(*) FROM archive WHERE period=? AND label=?', [p[0], p[1]]) == 0) {
        final sc = await teamScores(await Ops.myEmpire());
        final data = {
          'top_teams': sc.take(3).map((e) => '${e['name']}').toList(),
          'members': await Db.cnt('SELECT COUNT(*) FROM bots WHERE empire_id=(SELECT id FROM empires WHERE is_mine=1)'),
          'tasks': await Db.cnt("SELECT COUNT(*) FROM tasks WHERE status='done'"),
        };
        await Db.ins('archive', {'period': p[0], 'label': p[1], 'data': jsonEncode(data), 'ts': Db.now()});
      }
    }
  }

  // ===== رسائل الإمبراطور =====
  Future<void> emperorSay(int roomId, String text) async {
    final room = await Db.one('SELECT * FROM rooms WHERE id=?', [roomId]);
    if (room == null) return;
    final kind = room['kind'] as String;
    if (kind == 'decisions') {
      await Ops.issueDecision(text, 'all');
      return;
    }
    final ref = room['ref_id'] as int;
    if (kind == 'team') {
      final t = text.trim();
      if (t == 'صمت') {
        await Ops.silence(ref);
        return;
      }
      if (t == 'اسمح بالكلام') {
        await Ops.allowTalk(ref);
        return;
      }
      if (t == 'انتهاء الحديث') {
        await Ops.silence(ref);
        return;
      }
    }
    final mid = await Db.say(roomId, 0, text);
    final mem = List<Rec>.of(await Rooms.members(room, limit: 40));
    if (mem.isEmpty) return;
    mem.shuffle(_r);
    const emojis = ['👍', '❤️', '🔥', '👏', '🙏', '😮', '👑', '💯'];
    final n = min(mem.length, 3 + _r.nextInt(4));
    for (var i = 0; i < n; i++) {
      final b = mem[i];
      final e = emojis[_r.nextInt(emojis.length)];
      Future.delayed(Duration(milliseconds: 700 + i * 900 + _r.nextInt(600)), () async {
        await Db.ins('reactions', {'msg_id': mid, 'bot_id': b['id'], 'emoji': e});
        Db.bump();
      });
    }
    final silent = kind == 'team' && (await Db.one('SELECT silent FROM teams WHERE id=?', [ref]))?['silent'] != 0;
    if (kind == 'team' && !silent) {
      final lead = mem.firstWhere((b) => (b['rank_id'] as int) >= 14 || b['rank_id'] == 16, orElse: () => mem.first);
      Future.delayed(const Duration(milliseconds: 2500), () async {
        await Db.say(roomId, lead['id'] as int, await ai.compose('ack', {'bot': lead}));
      });
    }
  }
}

// ============================ UI_COMMON ============================
String hm(int ts) {
  if (ts == 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(ts);
  final h = d.hour.toString().padLeft(2, '0');
  final m = d.minute.toString().padLeft(2, '0');
  final n = DateTime.now();
  if (d.year == n.year && d.month == n.month && d.day == n.day) return '$h:$m';
  return '${d.month}/${d.day} $h:$m';
}

void toast(BuildContext c, String m) {
  ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(m)));
}

Future<void> run(BuildContext c, Future<String?> f, {String ok = 'تم التنفيذ'}) async {
  final e = await f;
  if (c.mounted) toast(c, e ?? ok);
}

Future<String?> askText(BuildContext c, String title, {String init = '', int lines = 1}) async {
  final ctl = TextEditingController(text: init);
  final r = await showDialog<String>(
    context: c,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: TextField(controller: ctl, maxLines: lines, autofocus: true),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(d, ctl.text.trim()), child: const Text('موافق')),
      ],
    ),
  );
  if (r == null || r.isEmpty) return null;
  return r;
}

Future<int?> askInt(BuildContext c, String title, {String init = ''}) async {
  final s = await askText(c, title, init: init);
  if (s == null) return null;
  return int.tryParse(s.trim());
}

Future<String?> askReason(BuildContext c, String title) => askText(c, '$title\nاكتب السبب (إلزامي)');

Future<bool> confirm(BuildContext c, String msg) async {
  final r = await showDialog<bool>(
    context: c,
    builder: (d) => AlertDialog(
      title: const Text('تأكيد'),
      content: Text(msg),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('إلغاء')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('تأكيد')),
      ],
    ),
  );
  return r == true;
}

Future<T?> pick<T>(BuildContext c, String title, List<MapEntry<String, T>> items) {
  return showDialog<T>(
    context: c,
    builder: (d) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: double.maxFinite,
        child: items.isEmpty
            ? const Text('لا توجد خيارات')
            : ListView(shrinkWrap: true, children: [for (final e in items) ListTile(dense: true, title: Text(e.key), onTap: () => Navigator.pop(d, e.value))]),
      ),
    ),
  );
}

Future<int?> pickBot(BuildContext c, String title, String where, [List<Object?> args = const []]) async {
  final rows = await Db.q('SELECT b.id, b.name, b.avatar, k.name rn FROM bots b JOIN ranks k ON k.id=b.rank_id WHERE $where ORDER BY b.rank_id DESC, b.stars DESC LIMIT 100', args);
  if (!c.mounted) return null;
  return pick<int>(c, title, [for (final r in rows) MapEntry('${r['avatar']} ${r['name']} — ${r['rn']}', r['id'] as int)]);
}

Future<int?> pickTeam(BuildContext c, {bool mine = true, String title = 'اختر الفريق', int except = 0}) async {
  final rows = await Db.q('SELECT t.id, t.name, t.emblem, e.name en FROM teams t JOIN empires e ON e.id=t.empire_id ${mine ? 'WHERE e.is_mine=1' : ''} ORDER BY e.is_mine DESC, t.name');
  if (!c.mounted) return null;
  return pick<int>(c, title, [for (final r in rows) if (r['id'] != except) MapEntry('${r['emblem']} ${r['name']}${mine ? '' : ' (${r['en']})'}', r['id'] as int)]);
}

Future<int?> pickRegion(BuildContext c, {String title = 'اختر الإقليم'}) async {
  final rows = await Db.q('SELECT g.id, g.name FROM regions g JOIN empires e ON e.id=g.empire_id WHERE e.is_mine=1');
  if (!c.mounted) return null;
  return pick<int>(c, title, [for (final r in rows) MapEntry('${r['name']}', r['id'] as int)]);
}

class Live<T> extends StatelessWidget {
  final Future<T> Function() loader;
  final Widget Function(BuildContext, T) builder;
  const Live({super.key, required this.loader, required this.builder});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Db.tick,
      builder: (c, _) => FutureBuilder<T>(
        future: loader(),
        builder: (c, s) {
          if (!s.hasData) return const Center(child: CircularProgressIndicator());
          return builder(c, s.data as T);
        },
      ),
    );
  }
}

class Section extends StatelessWidget {
  final String text;
  const Section(this.text, {super.key});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
        child: Text(text, style: TextStyle(fontWeight: FontWeight.bold, color: Theme.of(context).colorScheme.primary)),
      );
}

// ============================ UI_ROOM ============================
class RoomScreen extends StatefulWidget {
  final int roomId;
  const RoomScreen({super.key, required this.roomId});
  @override
  State<RoomScreen> createState() => _RoomState();
}

class _RoomState extends State<RoomScreen> {
  final ctl = TextEditingController();
  final scroll = ScrollController();
  int limit = 40;
  bool _more = false;

  @override
  void initState() {
    super.initState();
    Engine.i.openRoom = widget.roomId;
    scroll.addListener(() {
      if (!_more && limit < 4000 && scroll.position.pixels >= scroll.position.maxScrollExtent - 80) {
        _more = true;
        setState(() => limit += 40);
        Future.delayed(const Duration(milliseconds: 700), () => _more = false);
      }
    });
  }

  @override
  void dispose() {
    if (Engine.i.openRoom == widget.roomId) Engine.i.openRoom = 0;
    ctl.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<Map<String, Object?>> _load() async {
    final room = (await Db.one('SELECT * FROM rooms WHERE id=?', [widget.roomId]))!;
    final msgs = await Db.q(
        "SELECT m.*, b.name bname, b.avatar bav, COALESCE(rm.role, k.name) rname, t.name tname FROM messages m LEFT JOIN bots b ON b.id=m.sender_id LEFT JOIN ranks k ON k.id=b.rank_id LEFT JOIN room_members rm ON rm.room_id=m.room_id AND rm.bot_id=m.sender_id LEFT JOIN teams t ON t.id=b.team_id WHERE m.room_id=? ORDER BY m.id DESC LIMIT ?",
        [widget.roomId, limit]);
    final ids = msgs.map((e) => e['id']).toList();
    final reacts = <int, Map<String, int>>{};
    if (ids.isNotEmpty) {
      final rr = await Db.q('SELECT msg_id, emoji, COUNT(*) c FROM reactions WHERE msg_id IN (${ids.join(',')}) GROUP BY msg_id, emoji');
      for (final r in rr) {
        reacts.putIfAbsent(r['msg_id'] as int, () => {})['${r['emoji']}'] = r['c'] as int;
      }
    }
    Rec? quiz;
    final emp = await Db.gs('emp_team', '0');
    if (room['kind'] == 'team' && emp == '${room['ref_id']}') {
      quiz = await Db.one("SELECT * FROM quizzes WHERE team_id=? AND status='open' AND emp_wait=1 AND emp_answer=-1 ORDER BY id DESC LIMIT 1", [room['ref_id']]);
    }
    return {'room': room, 'msgs': msgs, 'reacts': reacts, 'quiz': quiz, 'emp': emp, 'cnt': await Rooms.count(room)};
  }

  Future<void> _send() async {
    final t = ctl.text.trim();
    if (t.isEmpty) return;
    ctl.clear();
    await Engine.i.emperorSay(widget.roomId, t);
  }

  Future<void> _react(int msgId) async {
    final e = await pick<String>(context, 'تفاعل', [for (final x in ['👍', '❤️', '🔥', '👏', '😂', '😮', '🙏']) MapEntry(x, x)]);
    if (e == null) return;
    await Db.ins('reactions', {'msg_id': msgId, 'bot_id': 0, 'emoji': e});
    Db.bump();
  }

  Future<void> _menu(String v, Rec room) async {
    final ref = room['ref_id'] as int;
    switch (v) {
      case 'members':
        Navigator.push(context, MaterialPageRoute(builder: (_) => MembersScreen(room: room)));
        break;
      case 'search':
        final q = await askText(context, 'بحث داخل المحادثة');
        if (q == null || !mounted) break;
        final rows = await Db.q('SELECT text, ts FROM messages WHERE room_id=? AND text LIKE ? ORDER BY id DESC LIMIT 40', [widget.roomId, '%$q%']);
        if (!mounted) break;
        showDialog<void>(
            context: context,
            builder: (d) => AlertDialog(
                  title: Text('نتائج: ${rows.length}'),
                  content: SizedBox(width: double.maxFinite, child: ListView(shrinkWrap: true, children: [for (final r in rows) ListTile(dense: true, title: Text('${r['text']}', maxLines: 3), subtitle: Text(hm(r['ts'] as int)))])),
                ));
        break;
      case 'enter':
        await run(context, Ops.enterTeam(ref));
        break;
      case 'leave':
        await run(context, Ops.leaveTeam());
        break;
      case 'silence':
        await run(context, Ops.silence(ref));
        break;
      case 'allow':
        await run(context, Ops.allowTalk(ref));
        break;
      case 'end':
        await run(context, Ops.silence(ref));
        break;
      case 'status':
        final s = await Ops.teamStatus(ref);
        if (!mounted) break;
        showDialog<void>(context: context, builder: (d) => AlertDialog(title: const Text('حالة الفريق'), content: Text(s)));
        break;
      case 'wake':
        await run(context, Ops.wakeTeam(ref));
        break;
      case 'lock':
        final b = await pickBot(context, 'إقفال بوت', 'b.team_id=? AND b.locked=0', [ref]);
        if (b != null && mounted) await run(context, Ops.lockBot(b, true));
        break;
      case 'exec':
        final b = await pickBot(context, 'تكليف بمهمة', 'b.team_id=? AND b.locked=0', [ref]);
        if (b == null || !mounted) break;
        final d = await askText(context, 'وصف المهمة');
        if (d != null && mounted) await run(context, Ops.assignTask(b, d));
        break;
      case 'log':
        final rows = await Db.q('SELECT t.*, b.name bname FROM tasks t LEFT JOIN bots b ON b.id=t.assignee_id WHERE t.team_id=? ORDER BY t.id DESC LIMIT 50', [ref]);
        if (!mounted) break;
        showDialog<void>(
            context: context,
            builder: (d) => AlertDialog(
                  title: const Text('سجل التنفيذ'),
                  content: SizedBox(
                      width: double.maxFinite,
                      child: ListView(shrinkWrap: true, children: [
                        for (final r in rows) ListTile(dense: true, title: Text('${r['descr']} — ${r['bname']}'), subtitle: Text('${r['status']} • ${r['result']} • محاولات ${r['attempts']}')),
                      ])),
                ));
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Live<Map<String, Object?>>(
      loader: _load,
      builder: (c, d) {
        final room = d['room'] as Rec;
        final msgs = d['msgs'] as List<Rec>;
        final reacts = d['reacts'] as Map<int, Map<String, int>>;
        final quiz = d['quiz'] as Rec?;
        final isTeam = room['kind'] == 'team';
        final inTeam = d['emp'] == '${room['ref_id']}' && isTeam;
        return Scaffold(
          appBar: AppBar(
            title: ListTile(contentPadding: EdgeInsets.zero, title: Text('${room['name']}', maxLines: 1, overflow: TextOverflow.ellipsis), subtitle: Text('${d['cnt']} عضو${inTeam ? ' • 👑 أنت داخل الفريق' : ''}')),
            actions: [
              PopupMenuButton<String>(
                onSelected: (v) => _menu(v, room),
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'members', child: Text('الأعضاء')),
                  const PopupMenuItem(value: 'search', child: Text('بحث في المحادثة')),
                  if (isTeam) ...[
                    PopupMenuItem(value: inTeam ? 'leave' : 'enter', child: Text(inTeam ? 'الخروج من الفريق' : 'دخول الفريق')),
                    const PopupMenuItem(value: 'silence', child: Text('صمت')),
                    const PopupMenuItem(value: 'allow', child: Text('اسمح بالكلام')),
                    const PopupMenuItem(value: 'end', child: Text('انتهاء الحديث')),
                    const PopupMenuItem(value: 'status', child: Text('حالة الفريق')),
                    const PopupMenuItem(value: 'wake', child: Text('إيقاظ البوتات')),
                    const PopupMenuItem(value: 'lock', child: Text('إقفال بوت')),
                    const PopupMenuItem(value: 'exec', child: Text('تنفيذ (تكليف بمهمة)')),
                    const PopupMenuItem(value: 'log', child: Text('سجل التنفيذ')),
                  ],
                ],
              ),
            ],
          ),
          body: Column(children: [
            Expanded(
              child: msgs.isEmpty
                  ? const Center(child: Text('لا رسائل بعد. شغّل العالم أو اكتب رسالة.'))
                  : ListView.builder(
                      controller: scroll,
                      reverse: true,
                      padding: const EdgeInsets.all(8),
                      itemCount: msgs.length,
                      itemBuilder: (c, i) => _bubble(c, msgs[i], reacts[msgs[i]['id'] as int] ?? const {}),
                    ),
            ),
            if (quiz != null) _quizBar(quiz),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                child: Row(children: [
                  Expanded(child: TextField(controller: ctl, minLines: 1, maxLines: 4, decoration: InputDecoration(hintText: room['kind'] == 'decisions' ? 'اكتب قراراً رسمياً…' : 'اكتب رسالة…', border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(24))), contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8)), onSubmitted: (_) => _send())),
                  const SizedBox(width: 6),
                  IconButton.filled(onPressed: _send, icon: const Icon(Icons.send)),
                ]),
              ),
            ),
          ]),
        );
      },
    );
  }

  Widget _quizBar(Rec quiz) {
    final opts = (jsonDecode(quiz['opts'] as String) as List).map((e) => '$e').toList();
    return Container(
      width: double.infinity,
      color: Theme.of(context).colorScheme.secondaryContainer,
      padding: const EdgeInsets.all(8),
      child: Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
        const Text('دورك للإجابة 👑:'),
        for (final o in opts) ActionChip(label: Text(o), onPressed: () => Engine.i.emperorAnswer(quiz['id'] as int, o)),
      ]),
    );
  }

  Widget _bubble(BuildContext c, Rec m, Map<String, int> rx) {
    final sender = m['sender_id'] as int;
    final cs = Theme.of(c).colorScheme;
    if (sender < 0) {
      return Center(child: Container(margin: const EdgeInsets.symmetric(vertical: 4), padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6), decoration: BoxDecoration(color: cs.surfaceVariant, borderRadius: BorderRadius.circular(12)), child: Text('${m['text']}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 12))));
    }
    final me = sender == 0;
    final body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(me ? 'الإمبراطور 👑' : '${m['bname']} • ${m['rname'] ?? ''}${m['tname'] != null ? ' • ${m['tname']}' : ''}', style: TextStyle(fontSize: 11, color: cs.primary, fontWeight: FontWeight.bold)),
      const SizedBox(height: 2),
      Text('${m['text']}'),
      const SizedBox(height: 2),
      Row(mainAxisSize: MainAxisSize.min, children: [
        Text(hm(m['ts'] as int), style: const TextStyle(fontSize: 10)),
        const SizedBox(width: 6),
        for (final e in rx.entries) Padding(padding: const EdgeInsets.only(left: 4), child: Text('${e.key}${e.value > 1 ? e.value : ''}', style: const TextStyle(fontSize: 12))),
      ]),
    ]);
    final bubble = GestureDetector(
      onLongPress: () => _react(m['id'] as int),
      onTap: sender > 0 ? () => Navigator.push(c, MaterialPageRoute(builder: (_) => BotProfile(botId: sender))) : null,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.of(c).size.width * 0.75),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: me ? cs.primaryContainer : cs.surfaceVariant, borderRadius: BorderRadius.circular(14)),
        child: body,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(mainAxisAlignment: me ? MainAxisAlignment.end : MainAxisAlignment.start, crossAxisAlignment: CrossAxisAlignment.end, children: [
        if (!me) Padding(padding: const EdgeInsets.only(left: 6), child: CircleAvatar(radius: 16, child: Text('${m['bav'] ?? '🤖'}'))),
        bubble,
      ]),
    );
  }
}

class MembersScreen extends StatelessWidget {
  final Rec room;
  const MembersScreen({super.key, required this.room});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('أعضاء ${room['name']}')),
      body: Live<List<Rec>>(
        loader: () => Rooms.members(room),
        builder: (c, rows) => ListView.builder(
          itemCount: rows.length,
          itemBuilder: (c, i) {
            final b = rows[i];
            return ListTile(
              leading: CircleAvatar(child: Text('${b['avatar']}')),
              title: Text('${b['name']}'),
              subtitle: Text('${b['rname']} • ⭐ ${b['stars']} • ${b['status']}'),
              onTap: () => Navigator.push(c, MaterialPageRoute(builder: (_) => BotProfile(botId: b['id'] as int))),
            );
          },
        ),
      ),
    );
  }
}

class BotProfile extends StatelessWidget {
  final int botId;
  const BotProfile({super.key, required this.botId});

  Future<Map<String, Object?>> _load() async {
    final b = await Db.one('SELECT b.*, k.name rname, t.name tname, g.name gname, e.name ename, e.is_mine mine FROM bots b JOIN ranks k ON k.id=b.rank_id LEFT JOIN teams t ON t.id=b.team_id LEFT JOIN regions g ON g.id=t.region_id LEFT JOIN empires e ON e.id=b.empire_id WHERE b.id=?', [botId]);
    return {
      'b': b,
      'mem': await Db.q('SELECT * FROM memories WHERE bot_id=? ORDER BY id DESC LIMIT 10', [botId]),
      'tasks': await Db.q('SELECT * FROM tasks WHERE assignee_id=? AND kind<>? ORDER BY id DESC LIMIT 8', [botId, 'quiz']),
      'vio': await Db.q('SELECT * FROM violations WHERE bot_id=? ORDER BY id DESC LIMIT 5', [botId]),
    };
  }

  @override
  Widget build(BuildContext context) {
    return Live<Map<String, Object?>>(
      loader: _load,
      builder: (c, d) {
        final b = d['b'] as Rec?;
        if (b == null) return const Scaffold(body: Center(child: Text('غير موجود')));
        final mine = b['mine'] == 1;
        return Scaffold(
          appBar: AppBar(title: Text('${b['avatar']} ${b['name']}')),
          body: ListView(padding: const EdgeInsets.all(12), children: [
            ListTile(title: const Text('الرتبة'), trailing: Text('${b['rname']}')),
            ListTile(title: const Text('النجوم'), trailing: Text('⭐ ${b['stars']}')),
            ListTile(title: const Text('الفريق / الإقليم'), trailing: Text('${b['tname'] ?? '—'} / ${b['gname'] ?? '—'}')),
            ListTile(title: const Text('الإمبراطورية'), trailing: Text('${b['ename'] ?? '—'}')),
            ListTile(title: const Text('الحالة'), trailing: Text('${b['status']}')),
            ListTile(title: const Text('المهام المنجزة / الفاشلة'), trailing: Text('${b['tasks_done']} / ${b['tasks_failed']}')),
            ListTile(title: const Text('الإجابات (صحيحة/كل)'), trailing: Text('${b['correct']} / ${b['answers']}')),
            if (mine) ...[
              const Section('إجراءات'),
              Wrap(spacing: 8, runSpacing: 4, children: [
                ActionChip(label: const Text('ترقية'), onPressed: () => run(c, Ops.promote(botId))),
                ActionChip(label: const Text('تخفيض'), onPressed: () => run(c, Ops.demote(botId))),
                ActionChip(
                    label: const Text('إضافة نجوم'),
                    onPressed: () async {
                      final n = await askInt(c, 'عدد النجوم');
                      if (n != null && n > 0 && c.mounted) await run(c, Ops.addStars(botId, n, 'من الإمبراطور'));
                    }),
                ActionChip(
                    label: const Text('خصم نجوم'),
                    onPressed: () async {
                      final n = await askInt(c, 'عدد النجوم');
                      if (n != null && n > 0 && c.mounted) await run(c, Ops.addStars(botId, -n, 'من الإمبراطور'));
                    }),
                ActionChip(
                    label: const Text('تكليف بمهمة'),
                    onPressed: () async {
                      final t = await askText(c, 'وصف المهمة');
                      if (t != null && c.mounted) await run(c, Ops.assignTask(botId, t));
                    }),
                ActionChip(
                    label: const Text('نقل لفريق'),
                    onPressed: () async {
                      final t = await pickTeam(c);
                      if (t == null || !c.mounted) return;
                      final r = await askReason(c, 'نقل عضو');
                      if (r != null && c.mounted) await run(c, Ops.transferBot(botId, t, r));
                    }),
                ActionChip(label: Text(b['locked'] == 1 ? 'إيقاظ' : 'إقفال'), onPressed: () => run(c, Ops.lockBot(botId, b['locked'] != 1))),
                ActionChip(
                    label: const Text('طرد'),
                    onPressed: () async {
                      final r = await askReason(c, 'طرد عضو');
                      if (r != null && c.mounted) await run(c, Ops.kick(botId, r));
                    }),
                ActionChip(
                    label: const Text('حظر'),
                    onPressed: () async {
                      final r = await askReason(c, 'حظر عضو');
                      if (r != null && c.mounted && await confirm(c, 'حظر نهائي؟')) await run(c, Ops.kick(botId, r, ban: true));
                    }),
                if (b['team_id'] == 0) ActionChip(label: const Text('إعادة لفريق'), onPressed: () async {
                      final t = await pickTeam(c);
                      if (t != null && c.mounted) await run(c, b['banned'] == 1 ? Ops.unban(botId) : Ops.reinstate(botId, t));
                    }),
                ActionChip(
                    label: const Text('تسجيل مخالفة'),
                    onPressed: () async {
                      final k = await askText(c, 'نوع المخالفة');
                      if (k != null && c.mounted) await run(c, Ops.recordViolation(botId, k));
                    }),
              ]),
            ],
            const Section('الذاكرة (آخر الأحداث)'),
            for (final m in d['mem'] as List<Rec>) ListTile(dense: true, title: Text('${m['text']}'), subtitle: Text(hm(m['ts'] as int))),
            const Section('آخر المهام'),
            for (final t in d['tasks'] as List<Rec>) ListTile(dense: true, title: Text('${t['descr']}'), subtitle: Text('${t['status']} • ${t['result']}')),
            const Section('المخالفات'),
            for (final v in d['vio'] as List<Rec>) ListTile(dense: true, title: Text('${v['kind']}'), subtitle: Text('قانون #${v['law_id']} إصدار ${v['law_version']} • ${v['status']}')),
          ]),
        );
      },
    );
  }
}

// ============================ UI_WORLD ============================
class EmpireScreen extends StatelessWidget {
  final int empireId;
  final bool mine;
  const EmpireScreen({super.key, required this.empireId, required this.mine});

  Future<Map<String, Object?>> _load() async {
    final e = (await Db.one('SELECT * FROM empires WHERE id=?', [empireId]))!;
    final regions = await Db.q('SELECT * FROM regions WHERE empire_id=?', [empireId]);
    final teams = await Db.q('SELECT t.*, (SELECT COUNT(*) FROM bots b WHERE b.team_id=t.id) n FROM teams t WHERE t.empire_id=? ORDER BY t.name', [empireId]);
    final members = await Db.cnt('SELECT COUNT(*) FROM bots WHERE empire_id=? AND banned=0', [empireId]);
    final all = await Db.q('SELECT id FROM empires ORDER BY id');
    final sc = await Db.q('SELECT e.id, (COALESCE(SUM(b.stars),0)+5.0*COALESCE(SUM(b.tasks_done),0))/MAX(COUNT(b.id),1) s FROM empires e LEFT JOIN bots b ON b.empire_id=e.id GROUP BY e.id ORDER BY s DESC');
    final rank = sc.indexWhere((r) => r['id'] == empireId) + 1;
    return {'e': e, 'regions': regions, 'teams': teams, 'members': members, 'rank': rank, 'total': all.length};
  }

  @override
  Widget build(BuildContext context) {
    return Live<Map<String, Object?>>(
      loader: _load,
      builder: (c, d) {
        final e = d['e'] as Rec;
        final regions = d['regions'] as List<Rec>;
        final teams = d['teams'] as List<Rec>;
        return Scaffold(
          appBar: AppBar(title: Text('${e['emblem']} ${e['name']}')),
          body: ListView(children: [
            ListTile(title: const Text('الإمبراطور'), trailing: Text('${e['emperor_name']}')),
            ListTile(title: const Text('الوصف'), subtitle: Text('${e['description']}')),
            ListTile(title: const Text('عدد الأقاليم / الفرق / الأعضاء'), trailing: Text('${regions.length} / ${teams.length} / ${d['members']}')),
            ListTile(title: const Text('ترتيب الإمبراطورية'), trailing: Text('${d['rank']} من ${d['total']}')),
            ListTile(title: const Text('التجنيد'), trailing: Text(e['recruiting'] == 1 ? 'مفتوح' : 'مغلق')),
            ListTile(title: const Text('الحالة'), trailing: Text(e['emergency'] == 1 ? 'طوارئ' : (e['active'] == 1 ? 'نشطة' : 'موقوفة'))),
            for (final r in regions) ...[
              Section('إقليم ${r['name']}${r['frozen'] == 1 ? ' (مجمّد)' : ''}'),
              for (final t in teams.where((t) => t['region_id'] == r['id']))
                ListTile(
                  leading: Text('${t['emblem']}', style: const TextStyle(fontSize: 24)),
                  title: Text('${t['name']}'),
                  trailing: Text('${t['n']} عضو'),
                  onTap: mine ? () => Navigator.push(c, MaterialPageRoute(builder: (_) => TeamScreen(teamId: t['id'] as int))) : null,
                ),
            ],
            if (!mine) const Padding(padding: EdgeInsets.all(16), child: Text('معلومات عامة فقط. الغرف السرية والبيانات الخاصة غير متاحة.')),
          ]),
        );
      },
    );
  }
}

class OtherEmpiresScreen extends StatelessWidget {
  const OtherEmpiresScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الإمبراطوريات الأخرى')),
      body: Live<List<Rec>>(
        loader: () => Db.q('SELECT e.*, (SELECT COUNT(*) FROM bots b WHERE b.empire_id=e.id AND b.banned=0) n, (SELECT COUNT(*) FROM teams t WHERE t.empire_id=e.id) tc, (SELECT COUNT(*) FROM regions g WHERE g.empire_id=e.id) rc FROM empires e WHERE e.is_mine=0 ORDER BY n DESC'),
        builder: (c, rows) => ListView(children: [
          for (final e in rows)
            ListTile(
              leading: Text('${e['emblem']}', style: const TextStyle(fontSize: 28)),
              title: Text('${e['name']}'),
              subtitle: Text('الإمبراطور: ${e['emperor_name']}\n${e['rc']} أقاليم • ${e['tc']} فرق • ${e['n']} عضو'),
              isThreeLine: true,
              onTap: () => Navigator.push(c, MaterialPageRoute(builder: (_) => EmpireScreen(empireId: e['id'] as int, mine: false))),
            ),
        ]),
      ),
    );
  }
}

class TeamScreen extends StatelessWidget {
  final int teamId;
  const TeamScreen({super.key, required this.teamId});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الفريق'), actions: [
        IconButton(
            icon: const Icon(Icons.chat),
            onPressed: () async {
              final r = await Db.roomId('team', teamId);
              if (r != 0 && context.mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => RoomScreen(roomId: r)));
            }),
      ]),
      body: Live<List<Rec>>(
        loader: () => Db.q('SELECT b.*, k.name rname FROM bots b JOIN ranks k ON k.id=b.rank_id WHERE b.team_id=? ORDER BY b.rank_id DESC, b.stars DESC', [teamId]),
        builder: (c, rows) => ListView(children: [
          for (final b in rows)
            ListTile(
              leading: CircleAvatar(child: Text('${b['avatar']}')),
              title: Text('${b['name']}'),
              subtitle: Text('${b['rname']} • ⭐ ${b['stars']} • ${b['status']}'),
              onTap: () => Navigator.push(c, MaterialPageRoute(builder: (_) => BotProfile(botId: b['id'] as int))),
            ),
        ]),
      ),
    );
  }
}

class RegionsScreen extends StatelessWidget {
  const RegionsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الأقاليم')),
      body: Live<List<Rec>>(
        loader: () => Db.q('SELECT g.*, (SELECT COUNT(*) FROM teams t WHERE t.region_id=g.id) tc, (SELECT name FROM bots b WHERE b.id=g.head_id) head FROM regions g JOIN empires e ON e.id=g.empire_id WHERE e.is_mine=1'),
        builder: (c, rows) => ListView(children: [
          for (final g in rows)
            ListTile(
              leading: const Icon(Icons.map),
              title: Text('${g['name']}${g['frozen'] == 1 ? ' (مجمّد)' : ''}'),
              subtitle: Text('الرئيس: ${g['head'] ?? '—'} • ${g['tc']} فرق • التجنيد ${g['recruiting'] == 1 ? 'مفتوح' : 'مغلق'}'),
              onTap: () async {
                final r = await Db.roomId('region', g['id'] as int);
                if (r != 0 && c.mounted) Navigator.push(c, MaterialPageRoute(builder: (_) => RoomScreen(roomId: r)));
              },
            ),
        ]),
      ),
    );
  }
}

class TeamsScreen extends StatelessWidget {
  const TeamsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الفرق')),
      body: Live<List<Rec>>(
        loader: () => Db.q('SELECT t.*, g.name gname, (SELECT COUNT(*) FROM bots b WHERE b.team_id=t.id) n FROM teams t JOIN regions g ON g.id=t.region_id JOIN empires e ON e.id=t.empire_id WHERE e.is_mine=1 ORDER BY g.name, t.name'),
        builder: (c, rows) => ListView(children: [
          for (final t in rows)
            ListTile(
              leading: Text('${t['emblem']}', style: const TextStyle(fontSize: 26)),
              title: Text('${t['name']}${t['frozen'] == 1 ? ' (مجمّد)' : ''}'),
              subtitle: Text('${t['gname']} • ${t['n']} عضو • ${t['silent'] != 0 ? 'صامت' : 'يتحدث'}'),
              trailing: IconButton(icon: const Icon(Icons.people), onPressed: () => Navigator.push(c, MaterialPageRoute(builder: (_) => TeamScreen(teamId: t['id'] as int)))),
              onTap: () async {
                final r = await Db.roomId('team', t['id'] as int);
                if (r != 0 && c.mounted) Navigator.push(c, MaterialPageRoute(builder: (_) => RoomScreen(roomId: r)));
              },
            ),
        ]),
      ),
    );
  }
}

class DecisionsScreen extends StatelessWidget {
  const DecisionsScreen({super.key});

  Future<void> _issue(BuildContext c) async {
    final t = await askText(c, 'نص القرار الرسمي', lines: 3);
    if (t == null || !c.mounted) return;
    final scope = await pick<String>(c, 'نطاق التنفيذ', [const MapEntry('كل الإمبراطورية', 'all'), const MapEntry('إقليم محدد', 'region'), const MapEntry('فريق محدد', 'team')]);
    if (scope == null || !c.mounted) return;
    var s = 'all';
    if (scope == 'region') {
      final r = await pickRegion(c);
      if (r == null) return;
      s = 'region:$r';
    } else if (scope == 'team') {
      final t2 = await pickTeam(c);
      if (t2 == null) return;
      s = 'team:$t2';
    }
    if (!c.mounted) return;
    final delay = await askInt(c, 'جدولة: بعد كم دقيقة؟ (0 = فوراً)', init: '0');
    if (!c.mounted) return;
    await run(c, Ops.issueDecision(t, s, delayMin: delay ?? 0));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الديوان الإمبراطوري'), actions: [
        IconButton(
            icon: const Icon(Icons.chat),
            onPressed: () async {
              final r = await Db.roomId('decisions', 0);
              if (context.mounted) Navigator.push(context, MaterialPageRoute(builder: (_) => RoomScreen(roomId: r)));
            }),
      ]),
      floatingActionButton: FloatingActionButton.extended(onPressed: () => _issue(context), icon: const Icon(Icons.add), label: const Text('قرار جديد')),
      body: Live<List<Rec>>(
        loader: () => Db.q('SELECT * FROM decisions ORDER BY id DESC LIMIT 100'),
        builder: (c, rows) => rows.isEmpty
            ? const Center(child: Text('لا قرارات بعد'))
            : ListView(children: [
                for (final d in rows)
                  ListTile(
                    title: Text('#${d['id']} ${d['text']}'),
                    subtitle: Text('${d['status']} • ${d['result']} • ${d['acks']}/${d['targets']} جهة'),
                    onTap: () async {
                      final s = await pick<String>(c, 'تغيير الحالة', [for (final x in ['جديد', 'قيد التنفيذ', 'مكتمل', 'متعثر', 'مرفوض', 'ملغى']) MapEntry(x, x)]);
                      if (s != null && c.mounted) await run(c, Ops.setDecision(d['id'] as int, s));
                    },
                  ),
              ]),
      ),
    );
  }
}

class StatsScreen extends StatelessWidget {
  const StatsScreen({super.key});

  Future<Map<String, Object?>> _load() async {
    final teams = await Db.q('''SELECT t.id, t.name, e.name en,
      (SELECT COUNT(*) FROM bots b WHERE b.team_id=t.id) n,
      (SELECT COALESCE(SUM(stars),0) FROM bots b WHERE b.team_id=t.id) stars,
      (SELECT COALESCE(SUM(tasks_done),0) FROM bots b WHERE b.team_id=t.id) tasks,
      (SELECT COUNT(*) FROM bots b WHERE b.team_id=t.id AND b.is_marketing=1) recruits,
      (SELECT COUNT(*) FROM messages m JOIN rooms r ON r.id=m.room_id WHERE r.kind='team' AND r.ref_id=t.id) msgs,
      (SELECT COUNT(*) FROM reactions x JOIN messages m ON m.id=x.msg_id JOIN rooms r ON r.id=m.room_id WHERE r.kind='team' AND r.ref_id=t.id) reacts,
      (SELECT COUNT(*) FROM violations v JOIN bots b ON b.id=v.bot_id WHERE b.team_id=t.id) vio
      FROM teams t JOIN empires e ON e.id=t.empire_id''');
    final emps = await Db.q('''SELECT e.id, e.name,
      (SELECT COUNT(*) FROM bots b WHERE b.empire_id=e.id AND b.banned=0) n,
      (SELECT COALESCE(SUM(stars),0) FROM bots b WHERE b.empire_id=e.id) stars,
      (SELECT COALESCE(SUM(tasks_done),0) FROM bots b WHERE b.empire_id=e.id) tasks
      FROM empires e''');
    final members = await Db.q('SELECT b.name, b.stars, k.name rn FROM bots b JOIN ranks k ON k.id=b.rank_id WHERE b.team_id>0 ORDER BY b.stars DESC LIMIT 10');
    final leaders = await Db.q('SELECT b.name, b.stars, t.name tn FROM bots b JOIN teams t ON t.id=b.team_id WHERE b.rank_id=16 ORDER BY b.stars DESC LIMIT 5');
    final arch = await Db.q('SELECT * FROM archive ORDER BY id DESC LIMIT 15');
    final comps = await Db.q('SELECT c.*, a.name an, b.name bn FROM comps c LEFT JOIN teams a ON a.id=c.team_a LEFT JOIN teams b ON b.id=c.team_b ORDER BY c.id DESC LIMIT 10');
    return {'teams': teams, 'emps': emps, 'members': members, 'leaders': leaders, 'arch': arch, 'comps': comps};
  }

  double _score(Rec t) {
    final n = (t['n'] as int) < 1 ? 1 : (t['n'] as int);
    return ((t['stars'] as int) + 5.0 * (t['tasks'] as int)) / n;
  }

  Widget _top(String title, List<Rec> teams, num Function(Rec) f, {bool asc = false, String unit = ''}) {
    final l = [...teams.where((t) => (t['n'] as int) > 0)];
    l.sort((a, b) => asc ? f(a).compareTo(f(b)) : f(b).compareTo(f(a)));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Section(title),
      for (final t in l.take(3)) ListTile(dense: true, title: Text('${t['name']}'), trailing: Text('${f(t) is double ? (f(t) as double).toStringAsFixed(1) : f(t)}$unit')),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الإحصائيات والتصنيفات')),
      body: Live<Map<String, Object?>>(
        loader: _load,
        builder: (c, d) {
          final teams = d['teams'] as List<Rec>;
          final emps = [...(d['emps'] as List<Rec>)];
          double es(Rec e) => (((e['stars'] as int) + 5.0 * (e['tasks'] as int)) / ((e['n'] as int) < 1 ? 1 : (e['n'] as int)));
          emps.sort((a, b) => es(b).compareTo(es(a)));
          return ListView(children: [
            const Section('أفضل إمبراطورية (الأداء لكل عضو لا العدد)'),
            for (final e in emps) ListTile(dense: true, title: Text('${e['name']}'), subtitle: Text('${e['n']} عضو'), trailing: Text(es(e).toStringAsFixed(1))),
            _top('أفضل فريق', teams, _score),
            _top('أكثر فريق نشاطاً (رسائل)', teams, (t) => t['msgs'] as int),
            _top('أكثر فريق تجنيداً', teams, (t) => t['recruits'] as int),
            _top('أكثر فريق إنجازاً للمهام', teams, (t) => t['tasks'] as int),
            _top('أكثر فريق انضباطاً (أقل مخالفات)', teams, (t) => t['vio'] as int, asc: true),
            _top('أكثر فريق تفاعلاً (تفاعلات)', teams, (t) => t['reacts'] as int),
            const Section('أفضل قائد'),
            for (final l in d['leaders'] as List<Rec>) ListTile(dense: true, title: Text('${l['name']}'), subtitle: Text('فريق ${l['tn']}'), trailing: Text('⭐ ${l['stars']}')),
            const Section('أفضل الأعضاء'),
            for (final m in d['members'] as List<Rec>) ListTile(dense: true, title: Text('${m['name']}'), subtitle: Text('${m['rn']}'), trailing: Text('⭐ ${m['stars']}')),
            const Section('المسابقات الأخيرة'),
            for (final m in d['comps'] as List<Rec>) ListTile(dense: true, title: Text('${m['an']} ${m['score_a']} : ${m['score_b']} ${m['bn']}'), subtitle: Text('${m['status']}')),
            const Section('الأرشيف (يومي/أسبوعي/شهري)'),
            for (final a in d['arch'] as List<Rec>) ListTile(dense: true, title: Text('${a['period']} ${a['label']}'), subtitle: Text('${a['data']}')),
          ]);
        },
      ),
    );
  }
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsScreen> {
  static const names = ['بطيء جداً', 'بطيء', 'متوسط', 'عادي', 'سريع', 'سريع جداً'];

  Future<Map<String, String>> _load() async => {
        'speed': await Db.gs('speed', '3'),
        'emp_speed': await Db.gs('emp_speed', '1'),
        'comp_min': await Db.gs('comp_min', '5'),
        'emp_wait': await Db.gs('emp_wait', '90'),
      };

  Future<void> _setSpeed(String key, String title) async {
    final v = await pick<int>(context, title, [for (var i = 0; i < names.length; i++) MapEntry(names[i], i)]);
    if (v != null) {
      await Db.ss(key, '$v');
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الإعدادات')),
      body: FutureBuilder<Map<String, String>>(
        future: _load(),
        builder: (c, s) {
          if (!s.hasData) return const SizedBox();
          final d = s.data!;
          return ListView(children: [
            AnimatedBuilder(
              animation: Engine.i,
              builder: (c, _) => SwitchListTile(title: const Text('تشغيل العالم'), subtitle: const Text('يتوقف تلقائياً عند إغلاق التطبيق ويستأنف عند فتحه'), value: Engine.i.running, onChanged: (v) => v ? Engine.i.start() : Engine.i.stopUser()),
            ),
            ListTile(title: const Text('سرعة نشاط البوتات'), subtitle: Text(names[int.parse(d['speed']!)]), onTap: () => _setSpeed('speed', 'السرعة العادية')),
            ListTile(title: const Text('سرعة البوتات عند مشاركتي'), subtitle: Text(names[int.parse(d['emp_speed']!)]), onTap: () => _setSpeed('emp_speed', 'السرعة أثناء مشاركتي')),
            ListTile(
                title: const Text('مدة المسابقة الافتراضية (دقائق)'),
                subtitle: Text(d['comp_min']!),
                onTap: () async {
                  final v = await pick<int>(c, 'المدة', [for (final x in [5, 15, 30, 60]) MapEntry('$x دقيقة', x)]);
                  if (v != null) {
                    await Db.ss('comp_min', '$v');
                    setState(() {});
                  }
                }),
            ListTile(
                title: const Text('مهلة انتظار إجابتي (ثوانٍ)'),
                subtitle: Text(d['emp_wait']!),
                onTap: () async {
                  final v = await askInt(c, 'عدد الثواني', init: d['emp_wait']!);
                  if (v != null && v >= 10) {
                    await Db.ss('emp_wait', '$v');
                    setState(() {});
                  }
                }),
            ListTile(title: const Text('محرك اللغة'), subtitle: Text(Engine.i.ai.name)),
            const Divider(),
            ListTile(
                leading: const Icon(Icons.backup),
                title: const Text('نسخة احتياطية'),
                onTap: () async {
                  try {
                    final p = await Db.backup();
                    if (c.mounted) toast(c, 'حُفظت النسخة: $p');
                  } catch (e) {
                    if (c.mounted) toast(c, 'تعذر النسخ: $e');
                  }
                }),
            ListTile(
                leading: const Icon(Icons.bug_report),
                title: const Text('سجل الأخطاء'),
                onTap: () => Navigator.push(c, MaterialPageRoute(builder: (_) => const LogsScreen()))),
            ListTile(
                leading: const Icon(Icons.delete_forever, color: Colors.redAccent),
                title: const Text('إعادة ضبط البيانات', style: TextStyle(color: Colors.redAccent)),
                subtitle: const Text('يحذف كل شيء ويعيد العالم لحالته الأولى (يختلف عن إيقاف العالم)'),
                onTap: () async {
                  if (!await confirm(c, 'سيتم حذف الإمبراطوريات والفرق والبوتات والرسائل والنجوم والقوانين والقرارات والسجلات نهائياً. متابعة؟')) return;
                  if (!c.mounted) return;
                  final t = await askText(c, 'اكتب كلمة «تأكيد» للمتابعة');
                  if (t != 'تأكيد' || !c.mounted) return;
                  if (await confirm(c, 'هل تريد نسخة احتياطية قبل الحذف؟')) {
                    try {
                      await Db.backup();
                    } catch (_) {}
                  }
                  Engine.i.pause();
                  await Db.ss('running', '0');
                  await Db.reset();
                  if (c.mounted) toast(c, 'أُعيد ضبط العالم');
                }),
          ]);
        },
      ),
    );
  }
}

class LogsScreen extends StatelessWidget {
  const LogsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('سجل الأخطاء')),
      body: Live<List<Rec>>(
        loader: () => Db.q('SELECT * FROM logs ORDER BY id DESC LIMIT 100'),
        builder: (c, rows) => rows.isEmpty ? const Center(child: Text('لا أخطاء')) : ListView(children: [for (final r in rows) ListTile(dense: true, title: Text('${r['msg']}'), subtitle: Text('${r['kind']} • ${hm(r['ts'] as int)}'))]),
      ),
    );
  }
}

// ============================ UI_HOME ============================
Future<void> openRoomByKind(BuildContext c, String kind) async {
  final r = await Db.one('SELECT id FROM rooms WHERE kind=? ORDER BY id LIMIT 1', [kind]);
  if (r != null && c.mounted) Navigator.push(c, MaterialPageRoute(builder: (_) => RoomScreen(roomId: r['id'] as int)));
}

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  Future<List<Map<String, Object?>>> _load() async {
    final e = await Ops.myEmpire();
    final rooms = await Db.q("SELECT * FROM rooms WHERE empire_id=? OR kind LIKE 'marketing%' ORDER BY CASE kind WHEN 'empire' THEN 0 ELSE 1 END, last_at DESC, id", [e]);
    final out = <Map<String, Object?>>[];
    for (final r in rooms) {
      out.add({...r, 'cnt': await Rooms.count(r)});
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      drawer: const AppDrawer(),
      appBar: AppBar(
        title: const Text('الإمبراطوريات'),
        actions: [
          IconButton(icon: const Icon(Icons.search), onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SearchScreen()))),
          Live<int>(
            loader: () => Db.cnt('SELECT COUNT(*) FROM notes WHERE seen=0'),
            builder: (c, n) => IconButton(
              icon: Badge(isLabelVisible: n > 0, label: Text('$n'), child: const Icon(Icons.notifications_outlined)),
              onPressed: () => Navigator.push(c, MaterialPageRoute(builder: (_) => const NotesScreen())),
            ),
          ),
          AnimatedBuilder(
            animation: Engine.i,
            builder: (c, _) => IconButton(
              tooltip: Engine.i.running ? 'إيقاف العالم' : 'تشغيل العالم',
              icon: Icon(Engine.i.running ? Icons.pause_circle : Icons.play_circle, color: Engine.i.running ? Colors.greenAccent : null, size: 30),
              onPressed: () => Engine.i.running ? Engine.i.stopUser() : Engine.i.start(),
            ),
          ),
        ],
      ),
      body: Live<List<Map<String, Object?>>>(
        loader: _load,
        builder: (c, rooms) => ListView.builder(
          itemCount: rooms.length,
          itemBuilder: (c, i) {
            final r = rooms[i];
            final last = '${r['last_msg']}';
            return ListTile(
              leading: CircleAvatar(child: Text(_icon('${r['kind']}'))),
              title: Text('${r['name']}', maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(last.isEmpty ? 'لا رسائل بعد' : last, maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(hm(r['last_at'] as int), style: const TextStyle(fontSize: 11)),
                Text('${r['cnt']} عضو', style: const TextStyle(fontSize: 11)),
              ]),
              onTap: () => Navigator.push(c, MaterialPageRoute(builder: (_) => RoomScreen(roomId: r['id'] as int))),
            );
          },
        ),
      ),
    );
  }

  String _icon(String kind) {
    switch (kind) {
      case 'empire':
        return '👑';
      case 'decisions':
        return '📜';
      case 'council':
        return '🏛️';
      case 'senate':
        return '🔒';
      case 'region':
        return '🗺️';
      case 'team':
        return '🛡️';
      default:
        return '📣';
    }
  }
}

class AppDrawer extends StatelessWidget {
  const AppDrawer({super.key});

  void _go(BuildContext c, Widget w) {
    Navigator.pop(c);
    Navigator.push(c, MaterialPageRoute(builder: (_) => w));
  }

  Widget _t(BuildContext c, IconData i, String s, VoidCallback f) => ListTile(leading: Icon(i), title: Text(s), onTap: f);

  @override
  Widget build(BuildContext context) {
    final c = context;
    return Drawer(
      child: SafeArea(
        child: ListView(children: [
          const DrawerHeader(child: Align(alignment: Alignment.bottomRight, child: Text('👑 الإمبراطوريات', style: TextStyle(fontSize: 24)))),
          _t(c, Icons.castle, 'إمبراطوريتي', () async {
            final e = await Ops.myEmpire();
            if (c.mounted) _go(c, EmpireScreen(empireId: e, mine: true));
          }),
          _t(c, Icons.public, 'الإمبراطوريات الأخرى', () => _go(c, const OtherEmpiresScreen())),
          _t(c, Icons.account_balance, 'مجلس النواب والمستشارون', () {
            Navigator.pop(c);
            openRoomByKind(c, 'council');
          }),
          _t(c, Icons.lock, 'مجلس الشيوخ السري', () {
            Navigator.pop(c);
            openRoomByKind(c, 'senate');
          }),
          _t(c, Icons.gavel, 'الديوان الإمبراطوري للقرارات', () => _go(c, const DecisionsScreen())),
          _t(c, Icons.map, 'الأقاليم', () => _go(c, const RegionsScreen())),
          _t(c, Icons.groups, 'الفرق', () => _go(c, const TeamsScreen())),
          _t(c, Icons.campaign, 'مجموعات التسويق', () => _go(c, const MarketingScreen())),
          _t(c, Icons.military_tech, 'مركز القيادة', () => _go(c, const CommandCenter())),
          _t(c, Icons.leaderboard, 'الإحصائيات والتصنيفات', () => _go(c, const StatsScreen())),
          _t(c, Icons.settings, 'الإعدادات', () => _go(c, const SettingsScreen())),
        ]),
      ),
    );
  }
}

class MarketingScreen extends StatelessWidget {
  const MarketingScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('مجموعات التسويق')),
      body: ListView(children: [
        ListTile(leading: const Icon(Icons.campaign), title: const Text('مجموعة تسويق الإمبراطوريات'), subtitle: const Text('رؤساء الإمبراطوريات'), onTap: () => openRoomByKind(context, 'marketing_emp')),
        ListTile(leading: const Icon(Icons.campaign_outlined), title: const Text('مجموعة تسويق الفرق'), subtitle: const Text('قادة الفرق'), onTap: () => openRoomByKind(context, 'marketing_team')),
      ]),
    );
  }
}

class NotesScreen extends StatelessWidget {
  const NotesScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('إشعارات الإمبراطور'), actions: [
        TextButton(
            onPressed: () async {
              await Db.ex('UPDATE notes SET seen=1');
              Db.bump();
            },
            child: const Text('تعليم الكل كمقروء')),
      ]),
      body: Live<List<Rec>>(
        loader: () => Db.q('SELECT * FROM notes ORDER BY id DESC LIMIT 200'),
        builder: (c, rows) => rows.isEmpty
            ? const Center(child: Text('لا إشعارات'))
            : ListView(children: [
                for (final n in rows)
                  ListTile(
                    leading: Icon(n['seen'] == 1 ? Icons.notifications_none : Icons.notifications_active),
                    title: Text('${n['text']}'),
                    subtitle: Text('${n['kind']} • ${hm(n['ts'] as int)}'),
                  ),
              ]),
      ),
    );
  }
}

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});
  @override
  State<SearchScreen> createState() => _SearchState();
}

class _SearchState extends State<SearchScreen> {
  String q = '';

  Future<Map<String, List<Rec>>> _go() async {
    if (q.trim().length < 2) return {'rooms': [], 'bots': [], 'msgs': []};
    final e = await Ops.myEmpire();
    final like = '%${q.trim()}%';
    return {
      'rooms': await Db.q("SELECT * FROM rooms WHERE (empire_id=? OR kind LIKE 'marketing%') AND name LIKE ? LIMIT 20", [e, like]),
      'bots': await Db.q('SELECT b.id, b.name, b.avatar, k.name rn FROM bots b JOIN ranks k ON k.id=b.rank_id WHERE b.empire_id=? AND b.name LIKE ? LIMIT 30', [e, like]),
      'msgs': await Db.q("SELECT m.room_id, m.text, m.ts, r.name rname FROM messages m JOIN rooms r ON r.id=m.room_id WHERE (r.empire_id=? OR r.kind LIKE 'marketing%') AND m.text LIKE ? ORDER BY m.id DESC LIMIT 30", [e, like]),
    };
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: TextField(autofocus: true, decoration: const InputDecoration(hintText: 'ابحث عن غرفة أو عضو أو رسالة', border: InputBorder.none), onChanged: (v) => setState(() => q = v))),
      body: FutureBuilder<Map<String, List<Rec>>>(
        future: _go(),
        builder: (c, s) {
          if (!s.hasData) return const SizedBox();
          final d = s.data!;
          return ListView(children: [
            if (d['rooms']!.isNotEmpty) const Section('الغرف'),
            for (final r in d['rooms']!) ListTile(title: Text('${r['name']}'), onTap: () => Navigator.push(c, MaterialPageRoute(builder: (_) => RoomScreen(roomId: r['id'] as int)))),
            if (d['bots']!.isNotEmpty) const Section('الأعضاء'),
            for (final b in d['bots']!) ListTile(leading: Text('${b['avatar']}', style: const TextStyle(fontSize: 24)), title: Text('${b['name']}'), subtitle: Text('${b['rn']}'), onTap: () => Navigator.push(c, MaterialPageRoute(builder: (_) => BotProfile(botId: b['id'] as int)))),
            if (d['msgs']!.isNotEmpty) const Section('الرسائل'),
            for (final m in d['msgs']!) ListTile(title: Text('${m['text']}', maxLines: 2, overflow: TextOverflow.ellipsis), subtitle: Text('${m['rname']} • ${hm(m['ts'] as int)}'), onTap: () => Navigator.push(c, MaterialPageRoute(builder: (_) => RoomScreen(roomId: m['room_id'] as int)))),
          ]);
        },
      ),
    );
  }
}

// ============================ UI_COMMAND ============================
class _A {
  final String title;
  final IconData icon;
  final Future<void> Function(BuildContext) go;
  _A(this.title, this.icon, this.go);
}

void _push(BuildContext c, Widget w) => Navigator.push(c, MaterialPageRoute(builder: (_) => w));

const _mineBots = 'b.empire_id=(SELECT id FROM empires WHERE is_mine=1) AND b.banned=0';

// ================= أ. الإمبراطورية =================
Future<void> _empireField(BuildContext c, String field, String title) async {
  final e = await Db.one('SELECT * FROM empires WHERE is_mine=1');
  if (!c.mounted) return;
  final v = await askText(c, title, init: '${e?[field] ?? ''}', lines: field == 'description' ? 3 : 1);
  if (v == null || !c.mounted) return;
  await run(c, Ops.updateEmpire(field, v));
}

Future<void> _emergency(BuildContext c, bool on) async {
  final r = await askReason(c, on ? 'إعلان الطوارئ (يوقف التجنيد والمسابقات والأسئلة)' : 'رفع الطوارئ');
  if (r == null || !c.mounted) return;
  await run(c, Ops.emergency(on, r));
}

Future<void> _empireFlag(BuildContext c, String field, String yes, String no) async {
  final v = await pick<int>(c, 'اختر', [MapEntry(yes, 1), MapEntry(no, 0)]);
  if (v == null || !c.mounted) return;
  if (field == 'active' && v == 0 && !await confirm(c, 'سيتوقف نشاط الإمبراطورية بالكامل حتى إعادة التشغيل.')) return;
  if (!c.mounted) return;
  await run(c, Ops.updateEmpire(field, v));
}

// ================= ب. الأقاليم =================
Future<void> _regionCreate(BuildContext c) async {
  final n = await askText(c, 'اسم الإقليم الجديد');
  if (n == null || !c.mounted) return;
  await run(c, Ops.createRegion(n));
}

Future<void> _regionRename(BuildContext c) async {
  final id = await pickRegion(c);
  if (id == null || !c.mounted) return;
  final g = await Db.one('SELECT name FROM regions WHERE id=?', [id]);
  if (!c.mounted) return;
  final n = await askText(c, 'الاسم الجديد', init: '${g?['name'] ?? ''}');
  if (n == null || !c.mounted) return;
  await run(c, Ops.renameRegion(id, n));
}

Future<void> _regionFlag(BuildContext c, String field, String yes, String no) async {
  final id = await pickRegion(c);
  if (id == null || !c.mounted) return;
  final v = await pick<int>(c, 'اختر', [MapEntry(yes, 1), MapEntry(no, 0)]);
  if (v == null || !c.mounted) return;
  await run(c, Ops.setRegionFlag(id, field, v));
}

Future<void> _regionHead(BuildContext c) async {
  final id = await pickRegion(c, title: 'إقليم التعيين');
  if (id == null || !c.mounted) return;
  final b = await pickBot(c, 'اختر رئيس الإقليم', 'b.team_id IN (SELECT id FROM teams WHERE region_id=?) AND b.banned=0 AND b.locked=0', [id]);
  if (b == null || !c.mounted) return;
  await run(c, Ops.setRegionHead(id, b));
}

Future<void> _regionDelete(BuildContext c) async {
  final id = await pickRegion(c, title: 'الإقليم المراد حذفه');
  if (id == null || !c.mounted) return;
  final r = await askReason(c, 'حذف إقليم');
  if (r == null || !c.mounted) return;
  if (!await confirm(c, 'تأكيد حذف الإقليم نهائياً؟')) return;
  if (!c.mounted) return;
  await run(c, Ops.deleteRegion(id, r));
}

// ================= ج. الفرق =================
Future<void> _teamCreate(BuildContext c) async {
  final rg = await pickRegion(c, title: 'الإقليم');
  if (rg == null || !c.mounted) return;
  final n = await askText(c, 'اسم الفريق');
  if (n == null || !c.mounted) return;
  final e = await askText(c, 'شعار الفريق (إيموجي)', init: '🛡️');
  if (!c.mounted) return;
  await run(c, Ops.createTeam(rg, n, e ?? '🛡️'));
}

Future<void> _teamEdit(BuildContext c) async {
  final id = await pickTeam(c);
  if (id == null || !c.mounted) return;
  final t = await Db.one('SELECT name, emblem FROM teams WHERE id=?', [id]);
  if (!c.mounted) return;
  final n = await askText(c, 'الاسم', init: '${t?['name'] ?? ''}');
  if (n == null || !c.mounted) return;
  final e = await askText(c, 'الشعار', init: '${t?['emblem'] ?? ''}');
  if (!c.mounted) return;
  await run(c, Ops.editTeam(id, n, e ?? '${t?['emblem'] ?? ''}'));
}

Future<void> _teamFlag(BuildContext c, String field, String yes, String no) async {
  final id = await pickTeam(c);
  if (id == null || !c.mounted) return;
  final v = await pick<int>(c, 'اختر', [MapEntry(yes, 1), MapEntry(no, 0)]);
  if (v == null || !c.mounted) return;
  await run(c, Ops.setTeamFlag(id, field, v));
}

Future<void> _appoint(BuildContext c, int rank, String label) async {
  final t = await pickTeam(c);
  if (t == null || !c.mounted) return;
  final b = await pickBot(c, 'اختر $label', 'b.team_id=? AND b.banned=0 AND b.locked=0', [t]);
  if (b == null || !c.mounted) return;
  await run(c, Ops.setRank(b, rank, 'تعيين من الإمبراطور'));
}

Future<void> _vacate(BuildContext c) async {
  final t = await pickTeam(c);
  if (t == null || !c.mounted) return;
  final rank = await pick<int>(c, 'أي مقعد؟', [const MapEntry('رئيس الفريق', 16), const MapEntry('نائب رئيس الفريق', 15)]);
  if (rank == null || !c.mounted) return;
  final o = await Db.one('SELECT id, name FROM bots WHERE team_id=? AND rank_id=?', [t, rank]);
  if (o == null) {
    toast(c, 'المقعد شاغر أصلاً');
    return;
  }
  final r = await askReason(c, 'إخلاء مقعد ${o['name']}');
  if (r == null || !c.mounted) return;
  await run(c, Ops.vacateSeat(rank, o['id'] as int));
}

Future<void> _merge(BuildContext c) async {
  final a = await pickTeam(c, title: 'الفريق الذي سيُدمج (سيُحذف)');
  if (a == null || !c.mounted) return;
  final b = await pickTeam(c, title: 'الفريق الذي سيستقبل', except: a);
  if (b == null || !c.mounted) return;
  final r = await askReason(c, 'دمج فريقين');
  if (r == null || !c.mounted) return;
  await run(c, Ops.mergeTeams(a, b, r));
}

Future<void> _dissolve(BuildContext c) async {
  final a = await pickTeam(c, title: 'الفريق المراد حله');
  if (a == null || !c.mounted) return;
  final b = await pickTeam(c, title: 'إلى أي فريق يُنقل أعضاؤه؟', except: a);
  if (b == null || !c.mounted) return;
  final r = await askReason(c, 'حل الفريق');
  if (r == null || !c.mounted) return;
  if (!await confirm(c, 'سيُحذف الفريق وغرفته ورسائلها نهائياً. متابعة؟')) return;
  if (!c.mounted) return;
  await run(c, Ops.dissolveTeam(a, b, r));
}

Future<void> _split(BuildContext c) async {
  final a = await pickTeam(c);
  if (a == null || !c.mounted) return;
  final n = await askText(c, 'اسم الفريق الجديد');
  if (n == null || !c.mounted) return;
  await run(c, Ops.splitTeam(a, n));
}

// ================= د. الأعضاء =================
Future<void> _allMembers(BuildContext c) async {
  final r = await Db.one("SELECT * FROM rooms WHERE kind='empire' AND empire_id=(SELECT id FROM empires WHERE is_mine=1)");
  if (r == null || !c.mounted) return;
  _push(c, MembersScreen(room: r));
}

Future<void> _assignTask(BuildContext c) async {
  final t = await pickTeam(c);
  if (t == null || !c.mounted) return;
  final b = await pickBot(c, 'المنفّذ', 'b.team_id=? AND b.banned=0 AND b.locked=0', [t]);
  if (b == null || !c.mounted) return;
  final d = await askText(c, 'وصف المهمة');
  if (d == null || !c.mounted) return;
  await run(c, Ops.assignTask(b, d));
}

Future<void> _reinstate(BuildContext c) async {
  final b = await pickBot(c, 'عضو خارج الفرق', 'b.team_id=0 AND b.is_marketing=0 AND b.banned=0');
  if (b == null || !c.mounted) return;
  final t = await pickTeam(c, title: 'إلى أي فريق؟');
  if (t == null || !c.mounted) return;
  await run(c, Ops.reinstate(b, t));
}

Future<void> _unban(BuildContext c) async {
  final b = await pickBot(c, 'المحظورون', 'b.banned=1');
  if (b == null || !c.mounted) return;
  await run(c, Ops.unban(b));
}

// ================= هـ. المجالس =================
Future<void> _addSenator(BuildContext c) async {
  final b = await pickBot(c, 'اختر العضو', _mineBots);
  if (b == null || !c.mounted) return;
  final role = await pick<String>(c, 'الرتبة في المجلس', [for (final r in ['قائد مجلس الشيوخ', 'عضو مجلس شيوخ 1', 'عضو مجلس شيوخ 2', 'عضو مجلس شيوخ 3']) MapEntry(r, r)]);
  if (role == null || !c.mounted) return;
  await run(c, Ops.addSenator(b, role));
}

Future<void> _removeSenator(BuildContext c) async {
  final b = await pickBot(c, 'أعضاء مجلس الشيوخ', 'b.id IN (SELECT bot_id FROM room_members)');
  if (b == null || !c.mounted) return;
  await run(c, Ops.removeSenator(b));
}

// ================= ز. المسابقات =================
Future<void> _createComp(BuildContext c) async {
  final a = await pickTeam(c, title: 'الفريق الأول (من إمبراطوريتك)');
  if (a == null || !c.mounted) return;
  final mode = await pick<String>(c, 'المنافس', [const MapEntry('فريق من إمبراطورية أخرى', 'pick'), const MapEntry('منافس عشوائي من إمبراطورية أخرى', 'rand'), const MapEntry('فريق من إمبراطوريتي', 'mine')]);
  if (mode == null || !c.mounted) return;
  var b = 0;
  if (mode == 'pick') {
    final x = await pickTeam(c, mine: false, title: 'اختر المنافس', except: a);
    if (x == null) return;
    b = x;
  } else if (mode == 'mine') {
    final x = await pickTeam(c, title: 'اختر المنافس', except: a);
    if (x == null) return;
    b = x;
  }
  if (!c.mounted) return;
  final m = await pick<int>(c, 'المدة', [for (final x in [5, 15, 30, 60]) MapEntry('$x دقيقة', x)]);
  if (m == null || !c.mounted) return;
  await run(c, Ops.createComp(a, b, m));
}

Future<void> _stopComp(BuildContext c) async {
  final rows = await Db.q("SELECT c.id, (SELECT name FROM teams WHERE id=c.team_a) an, (SELECT name FROM teams WHERE id=c.team_b) bn FROM comps c WHERE c.status='running'");
  if (!c.mounted) return;
  final id = await pick<int>(c, 'مسابقات جارية', [for (final r in rows) MapEntry('#${r['id']} ${r['an']} ضد ${r['bn']}', r['id'] as int)]);
  if (id == null || !c.mounted) return;
  await run(c, Ops.stopComp(id));
}

// ================= ط. الأمن =================
Future<void> _conflicts(BuildContext c) async {
  final out = <String>[];
  for (final r in await Db.q('SELECT team_id, rank_id, COUNT(*) n FROM bots WHERE rank_id IN (15,16) AND team_id>0 GROUP BY team_id, rank_id HAVING n>1')) {
    out.add('مقعد فريد مكرر في الفريق #${r['team_id']} (رتبة ${r['rank_id']})');
  }
  for (final r in await Db.q('SELECT empire_id, rank_id, COUNT(*) n FROM bots WHERE rank_id IN (9,10) AND empire_id>0 GROUP BY empire_id, rank_id HAVING n>1')) {
    out.add('مقعد مستشار مكرر في الإمبراطورية #${r['empire_id']} (رتبة ${r['rank_id']})');
  }
  final cross = await Db.cnt('SELECT COUNT(*) FROM bots b JOIN teams t ON t.id=b.team_id WHERE b.empire_id<>t.empire_id');
  if (cross > 0) out.add('$cross بوت عضو في فريق خارج إمبراطوريته');
  for (final r in await Db.q('SELECT t.name FROM teams t JOIN empires e ON e.id=t.empire_id WHERE e.is_mine=1 AND (SELECT COUNT(*) FROM bots b WHERE b.team_id=t.id AND b.rank_id=16)=0')) {
    out.add('فريق بلا رئيس: ${r['name']}');
  }
  if (!c.mounted) return;
  await showDialog<void>(
    context: c,
    builder: (d) => AlertDialog(
      title: const Text('فحص التضارب'),
      content: Text(out.isEmpty ? 'لا يوجد تضارب في العضويات أو المقاعد.' : out.join('\n')),
      actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('حسناً'))],
    ),
  );
}

// ================= ي. التحكم بالبوتات =================
Future<void> _lockBot(BuildContext c) async {
  final t = await pickTeam(c);
  if (t == null || !c.mounted) return;
  final b = await pickBot(c, 'اختر البوت', 'b.team_id=? AND b.banned=0', [t]);
  if (b == null || !c.mounted) return;
  final v = await pick<int>(c, 'الإجراء', [const MapEntry('إقفال (لا يعود للطابور)', 1), const MapEntry('إيقاظ / إعادة تفعيل', 0)]);
  if (v == null || !c.mounted) return;
  await run(c, Ops.lockBot(b, v == 1));
}

Future<void> _teamAction(BuildContext c, String what) async {
  final t = await pickTeam(c);
  if (t == null || !c.mounted) return;
  switch (what) {
    case 'enter':
      await run(c, Ops.enterTeam(t));
      break;
    case 'silence':
      await run(c, Ops.silence(t));
      break;
    case 'allow':
      await run(c, Ops.allowTalk(t));
      break;
    case 'wake':
      await run(c, Ops.wakeTeam(t));
      break;
    case 'status':
      final s = await Ops.teamStatus(t);
      if (!c.mounted) return;
      await showDialog<void>(context: c, builder: (d) => AlertDialog(title: const Text('حالة الفريق'), content: Text(s), actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('حسناً'))]));
      break;
  }
}

// ================= مركز القيادة =================
class CommandCenter extends StatelessWidget {
  const CommandCenter({super.key});

  @override
  Widget build(BuildContext context) {
    final sections = <String, List<_A>>{
      'أ. إدارة الإمبراطورية': [
        _A('تغيير الاسم', Icons.edit, (c) => _empireField(c, 'name', 'اسم الإمبراطورية')),
        _A('تغيير الشعار', Icons.emoji_emotions, (c) => _empireField(c, 'emblem', 'الشعار (إيموجي)')),
        _A('تعديل الوصف', Icons.description, (c) => _empireField(c, 'description', 'الوصف')),
        _A('القوانين', Icons.gavel, (c) async => _push(c, const LawsScreen())),
        _A('إعلان الطوارئ', Icons.warning_amber, (c) => _emergency(c, true)),
        _A('رفع الطوارئ', Icons.check_circle_outline, (c) => _emergency(c, false)),
        _A('إيقاف / إعادة تشغيل نشاط الإمبراطورية', Icons.power_settings_new, (c) => _empireFlag(c, 'active', 'إعادة تشغيل النشاط', 'إيقاف النشاط')),
        _A('فتح / إغلاق التجنيد للإمبراطورية', Icons.how_to_reg, (c) => _empireFlag(c, 'recruiting', 'فتح التجنيد', 'إغلاق التجنيد')),
      ],
      'ب. إدارة الأقاليم': [
        _A('إنشاء إقليم', Icons.add_location, _regionCreate),
        _A('تعديل اسم إقليم', Icons.edit_location, _regionRename),
        _A('تجميد / إعادة تفعيل إقليم', Icons.ac_unit, (c) => _regionFlag(c, 'frozen', 'تجميد', 'إعادة تفعيل')),
        _A('فتح / إغلاق التجنيد لإقليم', Icons.how_to_reg, (c) => _regionFlag(c, 'recruiting', 'فتح التجنيد', 'إغلاق التجنيد')),
        _A('تعيين رئيس إقليم', Icons.person_pin, _regionHead),
        _A('حذف إقليم', Icons.delete, _regionDelete),
        _A('عرض الأقاليم والتقارير', Icons.map, (c) async => _push(c, const RegionsScreen())),
      ],
      'ج. إدارة الفرق': [
        _A('إنشاء فريق', Icons.group_add, _teamCreate),
        _A('تغيير الاسم والشعار', Icons.edit, _teamEdit),
        _A('تجميد / إعادة تفعيل فريق', Icons.ac_unit, (c) => _teamFlag(c, 'frozen', 'تجميد', 'إعادة تفعيل')),
        _A('فتح / إغلاق التجنيد لفريق', Icons.how_to_reg, (c) => _teamFlag(c, 'recruiting', 'فتح التجنيد', 'إغلاق التجنيد')),
        _A('تعيين رئيس فريق', Icons.star, (c) => _appoint(c, 16, 'رئيس الفريق')),
        _A('تعيين نائب رئيس فريق', Icons.star_half, (c) => _appoint(c, 15, 'نائب الرئيس')),
        _A('تعيين مشرف', Icons.supervisor_account, (c) => _appoint(c, 5, 'المشرف')),
        _A('إخلاء مقعد رئيس / نائب', Icons.event_seat, _vacate),
        _A('دمج فريقين', Icons.merge_type, _merge),
        _A('تقسيم فريق', Icons.call_split, _split),
        _A('حل فريق', Icons.delete_forever, _dissolve),
        _A('عرض الفرق', Icons.groups, (c) async => _push(c, const TeamsScreen())),
      ],
      'د. إدارة الأعضاء': [
        _A('عرض جميع الأعضاء', Icons.people, _allMembers),
        _A('البحث عن عضو / رسالة / غرفة', Icons.search, (c) async => _push(c, const SearchScreen())),
        _A('تكليف بمهمة', Icons.assignment, _assignTask),
        _A('إعادة عضو خارج الفرق', Icons.undo, _reinstate),
        _A('رفع حظر', Icons.lock_open, _unban),
        _A('ملاحظة: الترقية والتخفيض والنجوم والنقل والطرد والحظر من ملف العضو', Icons.info_outline, (c) async => toast(c, 'افتح أي عضو من القوائم لتظهر أزرار الإدارة')),
      ],
      'هـ. إدارة المجالس': [
        _A('إضافة عضو لمجلس الشيوخ', Icons.person_add, _addSenator),
        _A('إزالة عضو من مجلس الشيوخ', Icons.person_remove, _removeSenator),
        _A('فتح مجلس الشيوخ', Icons.lock, (c) => openRoomByKind(c, 'senate')),
        _A('فتح مجلس النواب والمستشارين', Icons.account_balance, (c) => openRoomByKind(c, 'council')),
      ],
      'و. القرارات والأوامر': [
        _A('الديوان الإمبراطوري (إصدار / جدولة / تغيير حالة)', Icons.gavel, (c) async => _push(c, const DecisionsScreen())),
      ],
      'ز. البطولات والمسابقات': [
        _A('إنشاء مسابقة', Icons.emoji_events, _createComp),
        _A('إيقاف مسابقة جارية', Icons.stop_circle, _stopComp),
        _A('نتائج المسابقات', Icons.scoreboard, (c) async => _push(c, const CompsScreen())),
      ],
      'ح. الإحصائيات والتقارير': [
        _A('التقارير (يومي / أسبوعي / شهري)', Icons.assessment, (c) async => _push(c, const ReportScreen())),
        _A('التصنيفات والأرشيف', Icons.leaderboard, (c) async => _push(c, const StatsScreen())),
      ],
      'ط. الأمن والرقابة': [
        _A('سجل التغييرات (التدقيق)', Icons.history, (c) async => _push(c, const AuditScreen())),
        _A('سجل المخالفات والعقوبات', Icons.report, (c) async => _push(c, const ViolationsScreen())),
        _A('سجل النقل والتوزيع', Icons.swap_horiz, (c) async => _push(c, const TransfersScreen())),
        _A('فحص التضارب', Icons.rule, _conflicts),
      ],
      'ي. التحكم بالبوتات': [
        _A('دخول الفريق', Icons.login, (c) => _teamAction(c, 'enter')),
        _A('صمت', Icons.volume_off, (c) => _teamAction(c, 'silence')),
        _A('اسمح بالكلام', Icons.volume_up, (c) => _teamAction(c, 'allow')),
        _A('إيقاظ البوتات', Icons.alarm, (c) => _teamAction(c, 'wake')),
        _A('حالة الفريق', Icons.info, (c) => _teamAction(c, 'status')),
        _A('إقفال / إيقاظ بوت', Icons.lock_clock, _lockBot),
        _A('سجل التنفيذ والمهام (إعادة محاولة / نقل / إعفاء)', Icons.checklist, (c) async => _push(c, const TasksScreen())),
        _A('خروج من الفريق', Icons.logout, (c) async => run(c, Ops.leaveTeam())),
      ],
    };
    return Scaffold(
      appBar: AppBar(title: const Text('مركز القيادة')),
      body: ListView(children: [
        for (final e in sections.entries)
          ExpansionTile(
            title: Text(e.key, style: const TextStyle(fontWeight: FontWeight.bold)),
            children: [for (final a in e.value) ListTile(leading: Icon(a.icon), title: Text(a.title), onTap: () => a.go(context))],
          ),
      ]),
    );
  }
}

// ================= القوانين =================
class LawsScreen extends StatelessWidget {
  const LawsScreen({super.key});

  Future<void> _add(BuildContext c) async {
    final t = await askText(c, 'عنوان القانون');
    if (t == null || !c.mounted) return;
    final b = await askText(c, 'نص القانون', lines: 4);
    if (b == null || !c.mounted) return;
    final sh = await askInt(c, 'يبدأ بعد كم ساعة؟ (0 = فوراً)', init: '0');
    if (!c.mounted) return;
    final eh = await askInt(c, 'ينتهي بعد كم ساعة؟ (0 = بلا نهاية)', init: '0');
    if (!c.mounted) return;
    final now = Db.now();
    await run(c, Ops.addLaw(t, b, start: (sh ?? 0) > 0 ? now + sh! * 3600000 : 0, end: (eh ?? 0) > 0 ? now + eh! * 3600000 : 0));
  }

  Future<void> _manage(BuildContext c, Rec l) async {
    final id = l['id'] as int;
    final a = await pick<String>(c, 'القانون: ${l['title']}', [
      const MapEntry('تعديل النص (إصدار جديد)', 'edit'),
      const MapEntry('إيقاف مؤقت', 'suspended'),
      const MapEntry('استعادة / تفعيل', 'active'),
      const MapEntry('إلغاء', 'cancelled'),
      const MapEntry('أرشفة', 'archived'),
      const MapEntry('تحديد فترة السريان', 'dates'),
      const MapEntry('عرض الإصدارات', 'versions'),
    ]);
    if (a == null || !c.mounted) return;
    if (a == 'edit') {
      final b = await askText(c, 'النص الجديد', init: '${l['body']}', lines: 4);
      if (b == null || !c.mounted) return;
      await run(c, Ops.editLaw(id, b));
    } else if (a == 'dates') {
      final sh = await askInt(c, 'يبدأ بعد كم ساعة؟ (0 = بلا تحديد)', init: '0');
      if (!c.mounted) return;
      final eh = await askInt(c, 'ينتهي بعد كم ساعة؟ (0 = بلا نهاية)', init: '0');
      if (!c.mounted) return;
      final now = Db.now();
      await run(c, Ops.setLawDates(id, (sh ?? 0) > 0 ? now + sh! * 3600000 : 0, (eh ?? 0) > 0 ? now + eh! * 3600000 : 0));
    } else if (a == 'versions') {
      final vs = await Db.q('SELECT * FROM law_versions WHERE law_id=? ORDER BY version DESC', [id]);
      if (!c.mounted) return;
      await showDialog<void>(
        context: c,
        builder: (d) => AlertDialog(
          title: const Text('إصدارات القانون'),
          content: SizedBox(width: double.maxFinite, child: ListView(shrinkWrap: true, children: [for (final v in vs) ListTile(dense: true, title: Text('إصدار ${v['version']} • ${hm(v['ts'] as int)}'), subtitle: Text('${v['body']}'))])),
          actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('حسناً'))],
        ),
      );
    } else {
      if ((a == 'cancelled' || a == 'archived') && !await confirm(c, 'تأكيد التغيير؟')) return;
      if (!c.mounted) return;
      await run(c, Ops.setLawStatus(id, a));
    }
  }

  String _st(String s) => {'active': 'ساري', 'suspended': 'موقوف مؤقتاً', 'cancelled': 'ملغى', 'archived': 'مؤرشف'}[s] ?? s;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('القوانين')),
      floatingActionButton: FloatingActionButton.extended(onPressed: () => _add(context), icon: const Icon(Icons.add), label: const Text('قانون جديد')),
      body: Live<List<Rec>>(
        loader: () => Db.q('SELECT * FROM laws ORDER BY id DESC'),
        builder: (c, rows) => rows.isEmpty
            ? const Center(child: Text('لا قوانين'))
            : ListView(children: [
                for (final l in rows)
                  ListTile(
                    leading: const Icon(Icons.gavel),
                    title: Text('${l['title']}  (إصدار ${l['version']})'),
                    subtitle: Text('${_st('${l['status']}')}\n${l['body']}'),
                    isThreeLine: true,
                    onTap: () => _manage(c, l),
                  ),
              ]),
      ),
    );
  }
}

// ================= المخالفات =================
class ViolationsScreen extends StatelessWidget {
  const ViolationsScreen({super.key});

  Future<void> _record(BuildContext c) async {
    final t = await pickTeam(c);
    if (t == null || !c.mounted) return;
    final b = await pickBot(c, 'العضو المخالف', 'b.team_id=?', [t]);
    if (b == null || !c.mounted) return;
    final k = await askText(c, 'نوع المخالفة');
    if (k == null || !c.mounted) return;
    await run(c, Ops.recordViolation(b, k));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('المخالفات والعقوبات')),
      floatingActionButton: FloatingActionButton.extended(onPressed: () => _record(context), icon: const Icon(Icons.add), label: const Text('تسجيل مخالفة')),
      body: Live<List<Rec>>(
        loader: () => Db.q('SELECT v.*, b.name bname, l.title ltitle FROM violations v LEFT JOIN bots b ON b.id=v.bot_id LEFT JOIN laws l ON l.id=v.law_id ORDER BY v.id DESC LIMIT 150'),
        builder: (c, rows) => rows.isEmpty
            ? const Center(child: Text('لا مخالفات'))
            : ListView(children: [
                for (final v in rows)
                  ListTile(
                    title: Text('${v['bname']} — ${v['kind']}'),
                    subtitle: Text('القانون: ${v['ltitle']} (إصدار ${v['law_version']}) • ${v['status']} • العقوبة المقترحة: خصم ${v['penalty']} نجوم • ${hm(v['ts'] as int)}'),
                    onTap: () async {
                      if (v['status'] != 'بانتظار المراجعة') return;
                      final a = await pick<bool>(c, 'قرارك', [const MapEntry('تطبيق العقوبة المقترحة', true), const MapEntry('رفض المخالفة', false)]);
                      if (a != null && c.mounted) await run(c, Ops.resolveViolation(v['id'] as int, a));
                    },
                  ),
              ]),
      ),
    );
  }
}

// ================= المهام =================
class TasksScreen extends StatelessWidget {
  const TasksScreen({super.key});

  static const _st = {'new': 'جديدة', 'running': 'قيد التنفيذ', 'done': 'مكتملة', 'failed': 'فاشلة', 'cancelled': 'ملغاة'};

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('سجل المهام والتنفيذ')),
      body: Live<List<Rec>>(
        loader: () => Db.q("SELECT k.*, b.name bname, t.name tname FROM tasks k LEFT JOIN bots b ON b.id=k.assignee_id LEFT JOIN teams t ON t.id=k.team_id WHERE k.kind<>'quiz' ORDER BY k.id DESC LIMIT 150"),
        builder: (c, rows) => rows.isEmpty
            ? const Center(child: Text('لا مهام بعد'))
            : ListView(children: [
                for (final k in rows)
                  ListTile(
                    title: Text('#${k['id']} ${k['descr']}'),
                    subtitle: Text('${_st['${k['status']}'] ?? k['status']} • ${k['bname']} • ${k['tname']} • محاولات ${k['attempts']} ${k['result']}'),
                    onTap: () async {
                      final a = await pick<String>(c, 'مهمة #${k['id']}', [const MapEntry('إعادة محاولة', 'retry'), const MapEntry('إعفاء / إلغاء', 'cancel'), const MapEntry('نقل إلى بوت آخر', 'move')]);
                      if (a == null || !c.mounted) return;
                      if (a == 'retry') {
                        await run(c, Ops.retryTask(k['id'] as int));
                      } else if (a == 'cancel') {
                        await run(c, Ops.cancelTask(k['id'] as int));
                      } else {
                        final b = await pickBot(c, 'المنفّذ الجديد', 'b.team_id=? AND b.locked=0 AND b.banned=0', [k['team_id']]);
                        if (b != null && c.mounted) await run(c, Ops.reassignTask(k['id'] as int, b));
                      }
                    },
                  ),
              ]),
      ),
    );
  }
}

// ================= المسابقات =================
class CompsScreen extends StatelessWidget {
  const CompsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('المسابقات')),
      body: Live<List<Rec>>(
        loader: () => Db.q('SELECT c.*, (SELECT name FROM teams WHERE id=c.team_a) an, (SELECT name FROM teams WHERE id=c.team_b) bn, (SELECT name FROM teams WHERE id=c.winner) wn FROM comps c ORDER BY c.id DESC LIMIT 100'),
        builder: (c, rows) => rows.isEmpty
            ? const Center(child: Text('لا مسابقات بعد'))
            : ListView(children: [
                for (final k in rows)
                  ListTile(
                    leading: const Icon(Icons.emoji_events),
                    title: Text('${k['an']} ${k['score_a']} : ${k['score_b']} ${k['bn']}'),
                    subtitle: Text('${k['status']} • ${k['status'] == 'done' ? (k['winner'] == 0 ? 'تعادل' : 'الفائز: ${k['wn']}') : 'المتبقي ${((k['remaining_ms'] as int) / 60000).ceil()} دقيقة'} • ${hm(k['created_at'] as int)}'),
                  ),
              ]),
      ),
    );
  }
}

// ================= سجلات =================
class AuditScreen extends StatelessWidget {
  const AuditScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('سجل التغييرات')),
      body: Live<List<Rec>>(
        loader: () => Db.q('SELECT * FROM audit ORDER BY id DESC LIMIT 300'),
        builder: (c, rows) => rows.isEmpty ? const Center(child: Text('لا سجلات')) : ListView(children: [for (final a in rows) ListTile(dense: true, title: Text('${a['action']}: ${a['detail']}'), subtitle: Text('${a['actor']} • ${hm(a['ts'] as int)}'))]),
      ),
    );
  }
}

class TransfersScreen extends StatelessWidget {
  const TransfersScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('سجل النقل والتوزيع')),
      body: Live<List<Rec>>(
        loader: () => Db.q('SELECT x.*, b.name bname, (SELECT name FROM teams WHERE id=x.from_team) fn, (SELECT name FROM teams WHERE id=x.to_team) tn FROM transfers x LEFT JOIN bots b ON b.id=x.bot_id ORDER BY x.id DESC LIMIT 300'),
        builder: (c, rows) => rows.isEmpty
            ? const Center(child: Text('لا عمليات نقل'))
            : ListView(children: [for (final t in rows) ListTile(dense: true, title: Text('${t['bname']}: ${t['fn'] ?? 'خارج الفرق'} ← ${t['tn'] ?? '—'}'), subtitle: Text('${t['by_who']} • ${t['reason']} • ${hm(t['ts'] as int)}'))]),
      ),
    );
  }
}

// ================= التقارير =================
class ReportScreen extends StatefulWidget {
  const ReportScreen({super.key});
  @override
  State<ReportScreen> createState() => _ReportState();
}

class _ReportState extends State<ReportScreen> {
  int hours = 24;

  Future<List<MapEntry<String, int>>> _load() async {
    final since = Db.now() - hours * 3600000;
    final e = await Ops.myEmpire();
    return [
      MapEntry('ترقيات', await Db.cnt("SELECT COUNT(*) FROM audit WHERE ts>=? AND (action LIKE 'ترقية%' OR action='تغيير رتبة')", [since])),
      MapEntry('رسائل في إمبراطوريتي', await Db.cnt('SELECT COUNT(*) FROM messages m JOIN rooms r ON r.id=m.room_id WHERE r.empire_id=? AND m.ts>=?', [e, since])),
      MapEntry('مهام أُنشئت', await Db.cnt("SELECT COUNT(*) FROM tasks WHERE kind<>'quiz' AND created_at>=?", [since])),
      MapEntry('مهام مكتملة (من المنشأة)', await Db.cnt("SELECT COUNT(*) FROM tasks WHERE kind<>'quiz' AND status='done' AND created_at>=?", [since])),
      MapEntry('مهام فاشلة (من المنشأة)', await Db.cnt("SELECT COUNT(*) FROM tasks WHERE kind<>'quiz' AND status='failed' AND created_at>=?", [since])),
      MapEntry('أسئلة طُرحت', await Db.cnt("SELECT COUNT(*) FROM quizzes WHERE started>=?", [since])),
      MapEntry('مخالفات', await Db.cnt('SELECT COUNT(*) FROM violations WHERE ts>=?', [since])),
      MapEntry('انضمام عبر التسويق/نقل', await Db.cnt('SELECT COUNT(*) FROM transfers WHERE ts>=?', [since])),
      MapEntry('قرارات صدرت', await Db.cnt('SELECT COUNT(*) FROM decisions WHERE created_at>=?', [since])),
      MapEntry('قرارات مكتملة', await Db.cnt("SELECT COUNT(*) FROM decisions WHERE status='مكتمل' AND created_at>=?", [since])),
      MapEntry('مسابقات', await Db.cnt('SELECT COUNT(*) FROM comps WHERE created_at>=?', [since])),
      MapEntry('تغييرات إدارية مسجلة', await Db.cnt('SELECT COUNT(*) FROM audit WHERE ts>=?', [since])),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('التقارير')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: SegmentedButton<int>(
            segments: const [ButtonSegment(value: 24, label: Text('يومي')), ButtonSegment(value: 168, label: Text('أسبوعي')), ButtonSegment(value: 720, label: Text('شهري'))],
            selected: {hours},
            onSelectionChanged: (s) => setState(() => hours = s.first),
          ),
        ),
        const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: Text('الأرقام تحسب من سجلات حقيقية خلال الفترة، والعالم لا يعمل أثناء إغلاق التطبيق.', style: TextStyle(fontSize: 12))),
        Expanded(
          child: FutureBuilder<List<MapEntry<String, int>>>(
            future: _load(),
            builder: (c, s) {
              if (!s.hasData) return const Center(child: CircularProgressIndicator());
              return ListView(children: [for (final r in s.data!) ListTile(title: Text(r.key), trailing: Text('${r.value}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)))]);
            },
          ),
        ),
      ]),
    );
  }
}

// ============================ MAIN ============================
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Db.init();
  runApp(const EmpiresApp());
}

class EmpiresApp extends StatelessWidget {
  const EmpiresApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'الإمبراطوريات',
      debugShowCheckedModeBanner: false,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: const Color(0xFF6A4BC4), brightness: Brightness.dark),
      home: const Shell(),
    );
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Engine.i.resumeIfWanted();
    WidgetsBinding.instance.addPostFrameCallback((_) => _summary());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      Engine.i.pause();
    } else if (state == AppLifecycleState.resumed) {
      Engine.i.resumeIfWanted();
    }
  }

  Future<void> _summary() async {
    final notes = await Db.q('SELECT * FROM notes WHERE seen=0 ORDER BY id DESC LIMIT 12');
    if (notes.isEmpty || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('ملخص آخر جلسة تشغيل'),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(shrinkWrap: true, children: [for (final n in notes) ListTile(dense: true, title: Text('${n['text']}'), subtitle: Text('${n['kind']}'))]),
        ),
        actions: [FilledButton(onPressed: () => Navigator.pop(d), child: const Text('حسناً'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => const HomeScreen();
}
