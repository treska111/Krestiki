import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';

// Вставь сюда ссылку на свою Firebase Realtime Database (без / в конце),
// например: https://my-game-default-rtdb.firebaseio.com
const dbUrl = '';

final snowLevel = ValueNotifier<int>(2); // 0 выкл, 1-3 сила
final difficulty = ValueNotifier<int>(1);
const levels = ['Лёгкий', 'Средний', 'Непобедимый'];
const mistakes = [0.7, 0.3, 0.0]; // как часто ИИ ходит наугад
const names = ['Выключен', 'Слабый', 'Средний', 'Сильный'];
const blue = Color(0xFF1565C0);

void main() => runApp(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: blue),
      home: const Menu(),
    ));

/// Голубой фон со снегом, общий для всех экранов.
class Screen extends StatefulWidget {
  final Widget child;
  final int scene;
  const Screen({super.key, required this.child, required this.scene});
  @override
  State<Screen> createState() => _ScreenState();
}

class _ScreenState extends State<Screen> with SingleTickerProviderStateMixin {
  late final anim =
      AnimationController(vsync: this, duration: const Duration(seconds: 12))
        ..repeat();

  final clock = Stopwatch()..start();

  @override
  void initState() {
    super.initState();
    anim.addListener(regrow);
  }

  void regrow() {
    final dt = clock.elapsedMicroseconds / 1e6;
    clock.reset();
    moveIcicles(min(dt, 0.05));
    // за сколько секунд вырастает сугроб: выкл, слабый, средний, сильный
    final seconds = [0, 30, 12, 4][snowLevel.value];
    for (final side in dug[widget.scene]) {
      for (var i = 0; i <= cols; i++) {
        side[i] = seconds == 0 ? 1.0 : max(0.0, side[i] - dt / seconds);
      }
    }
  }

  void moveIcicles(double dt) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || snowLevel.value == 0) return;
    final size = box.size;
    for (final c in icicles[widget.scene]) {
      if (c.wait > 0) {
        c.wait -= dt;
        continue;
      }
      if (!c.falling) continue;
      c.speed += 1400 * dt;
      c.fall += c.speed * dt;
      final tip = icicleTop(widget.scene, c) + c.len + c.fall;
      final col = (c.x * cols).round();
      final drift =
          heights[widget.scene][1][col] * (1 - dug[widget.scene][1][col]);
      final hit = drift > 8 && tip >= size.height - drift;
      if (hit) hole(widget.scene, 1, c.x * size.width, size.width);
      if (hit || tip - c.len > size.height) {
        c.falling = false;
        c.fall = c.speed = 0;
        c.wait = 6; // через 6 секунд вырастет новая
      }
    }
  }

  void dig(Offset p) {
    final size = context.size!;
    if (snowLevel.value == 0) return;
    for (final c in icicles[widget.scene]) {
      final top = icicleTop(widget.scene, c);
      if (c.wait <= 0 &&
          !c.falling &&
          (p.dx - c.x * size.width).abs() < 22 &&
          p.dy > top - 10 &&
          p.dy < top + c.len + 15) {
        c.falling = true;
        return;
      }
    }
    for (var side = 0; side < 2; side++) {
      final y = side == 0 ? p.dy : size.height - p.dy; // расстояние от края
      final u = (p.dx / size.width).clamp(0.0, 1.0);
      if (y > driftHeight(widget.scene, side, u) * 1.25) continue;
      hole(widget.scene, side, p.dx, size.width);
    }
  }

  @override
  void dispose() {
    anim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) => dig(e.localPosition),
          onPointerMove: (e) => dig(e.localPosition),
          child: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFFB3E5FC), Color(0xFF29B6F6), blue],
            ),
          ),
          child: ValueListenableBuilder<int>(
            valueListenable: snowLevel,
            builder: (_, level, child) =>
                CustomPaint(painter: Snow(anim, level, widget.scene), child: child),
            child: RepaintBoundary(
                child: SafeArea(child: Center(child: widget.child))),
          ),
        ),
        ),
      );
}

const drifts = [
  [
    [[0.3, 125.0, 55.0], [0.48, 60.0, 50.0], [0.8, 100.0, 70.0], [1.0, 60.0, 45.0]],
    [[0.22, 70.0, 55.0], [0.64, 150.0, 60.0], [0.78, 55.0, 50.0], [1.0, 110.0, 80.0]],
  ],
  [
    [[0.12, 60.0, 40.0], [0.45, 105.0, 50.0], [0.6, 45.0, 40.0], [1.0, 95.0, 60.0]],
    [[0.4, 75.0, 45.0], [0.58, 105.0, 55.0], [0.7, 55.0, 45.0], [1.0, 90.0, 50.0]],
  ],
  [
    [[0.42, 70.0, 45.0], [0.58, 115.0, 75.0], [0.9, 60.0, 40.0], [1.0, 85.0, 70.0]],
    [[0.15, 120.0, 90.0], [0.35, 75.0, 60.0], [0.75, 135.0, 55.0], [1.0, 80.0, 65.0]],
  ],
];

const cols = 60;
final dug = List.generate(
    3, (_) => List.generate(2, (_) => List.filled(cols + 1, 0.0)));

/// Высота целого сугроба в точке u (0..1 по ширине).
double driftHeight(int scene, int side, double u) {
  var start = 0.0, y0 = 60.0;
  for (final h in drifts[scene][side]) {
    if (u <= h[0]) {
      final t = (u - start) / (h[0] - start);
      return (1 - t) * (1 - t) * y0 + 2 * (1 - t) * t * h[1] + t * t * h[2];
    }
    start = h[0];
    y0 = h[2];
  }
  return y0;
}

/// x, y, скорость, радиус каждой снежинки - считаются один раз.
final flakes = () {
  final r = Random(1);
  return List.generate(
      220,
      (_) => (r.nextDouble(), r.nextDouble(), 1 + r.nextInt(2),
          1.5 + r.nextDouble() * 2.5));
}();

final heights = List.generate(
    3,
    (scene) => List.generate(
        2,
        (side) => List.generate(
            cols + 1, (i) => driftHeight(scene, side, i / cols))));

final snowPaint = Paint()..color = Colors.white70;

class Icicle {
  final double x, len; // x - доля ширины экрана
  double fall = 0, speed = 0, wait = 0;
  bool falling = false;
  Icicle(this.x, this.len);
}

final icicles = [
  for (final xs in [
    [0.08, 0.27, 0.52, 0.71, 0.91],
    [0.15, 0.36, 0.63, 0.86],
    [0.06, 0.31, 0.48, 0.77, 0.94]
  ])
    [for (var i = 0; i < xs.length; i++) Icicle(xs[i], 62.0 + (i * 17) % 40)]
];

/// Где сосулька крепится к верхнему сугробу.
double icicleTop(int scene, Icicle c) =>
    heights[scene][0][(c.x * cols).round()] * 1.25 - 6;

/// Протапливает дырку в сугробе вокруг точки px.
void hole(int scene, int side, double px, double width) {
  final row = dug[scene][side];
  for (var i = 0; i <= cols; i++) {
    final d = (i / cols * width - px).abs() / 18;
    if (d < 1) row[i] = max(row[i], 1 - d * d);
  }
}

class Snow extends CustomPainter {
  final Animation<double> anim;
  final int level, scene;
  Snow(this.anim, this.level, this.scene) : super(repaint: anim);

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < const [0, 40, 100, 220][level]; i++) {
      final (x, start, speed, radius) = flakes[i];
      final y = (start + anim.value * speed) % 1;
      canvas.drawCircle(
          Offset(x * size.width, y * size.height), radius, snowPaint);
    }
    drift(canvas, size.width, 0, 1); // сугроб сверху
    drift(canvas, size.width, size.height, -1); // сугроб снизу
    if (level == 0) return;
    for (final c in icicles[scene]) {
      if (c.wait > 0) continue;
      final x = c.x * size.width;
      final top = icicleTop(scene, c) + c.fall;
      canvas.drawPath(
          Path()
            ..moveTo(x - 15, top)
            ..lineTo(x + 15, top)
            ..lineTo(x, top + c.len)
            ..close(),
          Paint()..color = const Color(0xFFE1F5FE));
    }
  }

  void drift(Canvas canvas, double w, double edge, int dir) {
    if (level == 0) return; // нет снега - нет сугробов
    final side = dir == 1 ? 0 : 1;
    // задний слой выше и голубоватый, передний белый
    for (final layer in [(1.25, const Color(0xFFD6F0FF)), (1.0, Colors.white)]) {
      final path = Path()..moveTo(0, edge);
      for (var i = 0; i <= cols; i++) {
        final u = i / cols;
        final h = heights[scene][side][i] * (1 - dug[scene][side][i]);
        path.lineTo(w * u, edge + dir * layer.$1 * h);
      }
      path.lineTo(w, edge);
      canvas.drawPath(path..close(), Paint()..color = layer.$2);
    }
  }

  @override
  bool shouldRepaint(Snow old) => old.level != level || old.scene != scene;
}

Widget button(String text, VoidCallback? onTap) => Padding(
      padding: const EdgeInsets.all(8),
      child: FilledButton(
        style: FilledButton.styleFrom(
          fixedSize: const Size(260, 58),
          backgroundColor: Colors.white,
          foregroundColor: blue,
          disabledBackgroundColor: const Color(0xFF9ECBE8),
          disabledForegroundColor: const Color(0xFF5B7F99),
          textStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
        ),
        onPressed: onTap,
        child: Text(text),
      ),
    );

const title = TextStyle(
    fontSize: 36, fontWeight: FontWeight.bold, color: Color(0xFF0D47A1));

void open(BuildContext c, Widget page) =>
    Navigator.push(c, MaterialPageRoute(builder: (_) => page));

class Menu extends StatelessWidget {
  const Menu({super.key});
  @override
  Widget build(BuildContext context) => Screen(
        scene: 0,
        child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Крестики-нолики', style: title),
          const SizedBox(height: 32),
          button('Играть с ИИ', () => open(context, const Game())),
          button('Вдвоём', () => open(context, const Game(friend: true))),
          button('Онлайн (скоро)', null),
          button('Друзья и чат', () => open(context, const Friends())),
          button('Профиль', () => open(context, const Profile())),
          button('Настройки', () => open(context, const Settings())),
        ])),
      );
}

class Settings extends StatelessWidget {
  const Settings({super.key});
  @override
  Widget build(BuildContext context) => Screen(
        scene: 2,
        child: ValueListenableBuilder<int>(
          valueListenable: snowLevel,
          builder: (_, level, __) =>
              SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('Снег', style: title),
            for (var i = 0; i < 4; i++)
              button('${i == level ? '✓ ' : ''}${names[i]}',
                  () => snowLevel.value = i),
            const SizedBox(height: 12),
            const Text('ИИ', style: title),
            ValueListenableBuilder<int>(
              valueListenable: difficulty,
              builder: (_, d, __) => Column(children: [
                for (var i = 0; i < 3; i++)
                  button('${i == d ? '✓ ' : ''}${levels[i]}',
                      () => difficulty.value = i),
              ]),
            ),
            button('Назад', () => Navigator.pop(context)),
          ])),
        ),
      );
}

class Game extends StatefulWidget {
  final bool friend; // игра вдвоём на одном устройстве
  const Game({super.key, this.friend = false});
  @override
  State<Game> createState() => _GameState();
}

class _GameState extends State<Game> {
  static const lines = [
    [0, 1, 2], [3, 4, 5], [6, 7, 8], [0, 3, 6],
    [1, 4, 7], [2, 5, 8], [0, 4, 8], [2, 4, 6]
  ];
  var b = List.filled(9, '');
  var me = 'X';
  String get ai => me == 'X' ? 'O' : 'X';

  @override
  void initState() {
    super.initState();
    restart();
  }

  void restart() {
    b = List.filled(9, '');
    if (widget.friend) {
      me = 'X'; // здесь me - тот, чей сейчас ход
      return;
    }
    me = Random().nextBool() ? 'X' : 'O';
    if (me == 'O') aiMove();
  }

  bool won(String p) => lines.any((l) => l.every((i) => b[i] == p));
  bool get over => won('X') || won('O') || !b.contains('');

  static final memo = <String, int>{};

  int score(String p, String other) {
    final key = '$p:${b.join(',')}';
    return memo[key] ??= solve(p, other);
  }

  int solve(String p, String other) {
    if (won(other)) return -1;
    if (!b.contains('')) return 0;
    var best = -2;
    for (var i = 0; i < 9; i++) {
      if (b[i] != '') continue;
      b[i] = p;
      best = max(best, -score(other, p));
      b[i] = '';
    }
    return best;
  }

  void aiMove() {
    final r = Random();
    if (r.nextDouble() < mistakes[difficulty.value]) {
      final empty = [
        for (var i = 0; i < 9; i++)
          if (b[i] == '') i
      ];
      b[empty[r.nextInt(empty.length)]] = ai;
      return;
    }
    var best = -2, move = 0;
    for (var i = 0; i < 9; i++) {
      if (b[i] != '') continue;
      b[i] = ai;
      final s = -score(me, ai);
      b[i] = '';
      if (s > best) {
        best = s;
        move = i;
      }
    }
    b[move] = ai;
  }

  void tap(int i) {
    if (b[i] != '' || over) return;
    setState(() {
      b[i] = me;
      if (over) return;
      if (widget.friend) {
        me = ai; // передаём ход другу
      } else {
        aiMove();
      }
    });
    if (!over) return;
    if (widget.friend) {
      record(won('X') ? 'x' : won('O') ? 'o' : 'draw2');
    } else {
      record(won(me) ? 'win' : won(ai) ? 'loss' : 'draw');
    }
  }

  @override
  Widget build(BuildContext context) => Screen(
        scene: 1,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
              widget.friend
                  ? won('X')
                      ? 'Победил X!'
                      : won('O')
                          ? 'Победил O!'
                          : over
                              ? 'Ничья'
                              : 'Ходит $me'
                  : won(me)
                      ? 'Победа!'
                      : won(ai)
                          ? 'Победил ИИ'
                          : over
                              ? 'Ничья'
                              : 'Ты играешь за $me',
              style: title),
          const SizedBox(height: 16),
          SizedBox(
            width: 320,
            height: 320,
            child: GridView.count(
              crossAxisCount: 3,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (var i = 0; i < 9; i++)
                  GestureDetector(
                    onTap: () => tap(i),
                    child: Card(
                      margin: EdgeInsets.zero,
                      color: Colors.white,
                      child: Center(
                        child: icons[b[i]] != null
                            ? Padding(
                                padding: const EdgeInsets.all(8),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: Image.memory(icons[b[i]]!,
                                      width: 90,
                                      height: 90,
                                      fit: BoxFit.cover),
                                ),
                              )
                            : Text(b[i],
                            style: TextStyle(
                                fontSize: 56,
                                fontWeight: FontWeight.bold,
                                color: b[i] == 'X' ? blue : Colors.pink)),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          button('Заново', () => setState(restart)),
          button('В меню', () => Navigator.pop(context)),
        ]),
      );
}

String myNick = '';

Uri dbUri(String path) => Uri.parse('$dbUrl/$path.json');

Future<dynamic> dbGet(String path) async {
  final r = await http.get(dbUri(path)).timeout(const Duration(seconds: 8));
  if (r.statusCode != 200) throw Exception('Ошибка базы ${r.statusCode}');
  return jsonDecode(utf8.decode(r.bodyBytes));
}

Future<void> dbSend(String method, String path, [Object? data]) async {
  final request = http.Request(method, dbUri(path));
  if (data != null) request.body = jsonEncode(data);
  final r = await request.send().timeout(const Duration(seconds: 8));
  if (r.statusCode != 200) throw Exception('Ошибка базы ${r.statusCode}');
}

Widget input(TextEditingController c, String hint, VoidCallback onDone) =>
    TextField(
      controller: c,
      onSubmitted: (_) => onDone(),
      decoration: InputDecoration(
        hintText: hint,
        filled: true,
        fillColor: Colors.white,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(20)),
      ),
    );

class Friends extends StatefulWidget {
  const Friends({super.key});
  @override
  State<Friends> createState() => _FriendsState();
}

class _FriendsState extends State<Friends> {
  final field = TextEditingController();
  Map friends = {}, requests = {}, users = {};
  String info = '';
  Timer? timer;
  bool busy = false, renaming = false;

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 3), (_) => load());
    load();
  }

  @override
  void dispose() {
    timer?.cancel();
    field.dispose();
    super.dispose();
  }

  void say(String text) {
    if (mounted) setState(() => info = text);
  }

  Future<void> load() async {
    if (dbUrl.isEmpty || myNick.isEmpty || busy) return;
    busy = true;
    try {
      await dbSend('PUT', 'users/$myNick/seen', {'.sv': 'timestamp'});
      final f = await dbGet('friends/$myNick');
      final r = await dbGet('requests/$myNick');
      final u = await dbGet('users');
      if (mounted) {
        setState(() {
          friends = f ?? {};
          requests = r ?? {};
          users = u ?? {};
          if (info.startsWith('Нет связи')) info = '';
        });
      }
    } catch (e) {
      say('Нет связи с базой: $e');
    }
    busy = false;
  }

  bool valid(String n) =>
      RegExp(r'^[A-Za-zА-Яа-яЁё_][A-Za-zА-Яа-яЁё0-9_]{1,15}$').hasMatch(n);

  Future<void> login() async {
    final nick = field.text.trim();
    if (!valid(nick)) return say('Ник: 2-16 знаков без пробелов, начинается с буквы');
    try {
      final old = await dbGet('users/$nick/seen');
      final now = DateTime.now().millisecondsSinceEpoch;
      if (old != null && now - (old as num) < 10000) {
        return say('Этот ник сейчас в сети, выбери другой');
      }
      myNick = nick;
      await syncStats();
      field.clear();
      say('');
      await load();
    } catch (e) {
      say('Нет связи с базой: $e');
    }
  }

  String chatPath(String a, String b) => 'chats/${([a, b]..sort()).join('~')}';

  /// Переносит друзей, заявки и переписку на новый ник.
  Future<void> rename() async {
    final nick = field.text.trim();
    final old = myNick;
    if (!valid(nick)) return say('Ник: 2-16 знаков без пробелов, с буквы');
    if (busy) return say('Подожди секунду и нажми ещё раз');
    busy = true; // пока переносим, не обновляем
    try {
      if (await dbGet('users/$nick') != null) {
        busy = false;
        return say('Этот ник уже занят');
      }
      await dbSend('PUT', 'users/$nick/seen', {'.sv': 'timestamp'});
      final saved = await dbGet('users/$old/stats');
      if (saved != null) await dbSend('PUT', 'users/$nick/stats', saved);
      final myFriends = await dbGet('friends/$old') as Map? ?? {};
      for (final f in myFriends.keys.cast<String>()) {
        await dbSend('PUT', 'friends/$nick/$f', true);
        await dbSend('PUT', 'friends/$f/$nick', true);
        final chat = await dbGet(chatPath(old, f)) as Map?;
        if (chat != null) {
          for (final m in chat.values) {
            if (m['from'] == old) m['from'] = nick;
          }
          await dbSend('PUT', chatPath(nick, f), chat);
          await dbSend('DELETE', chatPath(old, f));
        }
        await dbSend('DELETE', 'friends/$f/$old');
      }
      final all = await dbGet('requests') as Map? ?? {};
      for (final to in all.keys.cast<String>()) {
        if (to == old) {
          await dbSend('PUT', 'requests/$nick', all[to]);
          await dbSend('DELETE', 'requests/$old');
        } else if (all[to][old] != null) {
          await dbSend('PUT', 'requests/$to/$nick', true);
          await dbSend('DELETE', 'requests/$to/$old');
        }
      }
      await dbSend('DELETE', 'friends/$old');
      await dbSend('DELETE', 'users/$old');
      myNick = nick;
      renaming = false;
      field.clear();
      say('Ник изменён');
    } catch (e) {
      say('Не получилось: $e');
    }
    busy = false;
    await load();
  }

  Future<void> add() async {
    final nick = field.text.trim();
    if (!valid(nick) || nick == myNick) return say('Введи ник друга');
    try {
      if (await dbGet('users/$nick') == null) {
        return say('Такого игрока нет');
      }
      if (friends[nick] != null) return say('Вы уже друзья');
      if (requests[nick] != null) return await accept(nick);
      await dbSend('PUT', 'requests/$nick/$myNick', true);
      field.clear();
      say('Заявка отправлена');
    } catch (e) {
      say('Не получилось: $e');
    }
  }

  Future<void> accept(String nick) async {
    try {
      await dbSend('PUT', 'friends/$myNick/$nick', true);
      await dbSend('PUT', 'friends/$nick/$myNick', true);
      await dbSend('DELETE', 'requests/$myNick/$nick');
      say('$nick теперь твой друг');
      await load();
    } catch (e) {
      say('Не получилось: $e');
    }
  }

  bool online(String nick) {
    final seen = users[nick]?['seen'];
    return seen is num &&
        DateTime.now().millisecondsSinceEpoch - seen < 20000;
  }

  Widget row(String text, IconData icon, VoidCallback onTap) => Card(
        color: Colors.white,
        child: ListTile(title: Text(text), trailing: Icon(icon), onTap: onTap),
      );

  @override
  Widget build(BuildContext context) {
    final logged = myNick.isNotEmpty;
    return Screen(
      scene: 0,
      child: SizedBox(
        width: 340,
        child: ListView(shrinkWrap: true, children: [
          Text(logged ? 'Друзья: $myNick' : 'Твой ник',
              textAlign: TextAlign.center, style: title),
          const SizedBox(height: 12),
          if (dbUrl.isEmpty)
            const Card(
                child: Padding(
              padding: EdgeInsets.all(16),
              child: Text('Чтобы друзья и чат работали, вставь ссылку '
                  'Firebase в переменную dbUrl в начале кода.'),
            ))
          else ...[
            input(
                field,
                renaming
                    ? 'Новый ник'
                    : logged
                        ? 'Ник друга'
                        : 'Придумай ник',
                renaming
                    ? rename
                    : logged
                        ? add
                        : login),
            Center(
                child: button(
                    renaming
                        ? 'Сохранить ник'
                        : logged
                            ? 'Добавить'
                            : 'Войти',
                    renaming
                        ? rename
                        : logged
                            ? add
                            : login)),
            if (logged)
              Center(
                  child: button(
                      renaming ? 'Отмена' : 'Сменить ник',
                      () => setState(() {
                            renaming = !renaming;
                            field.clear();
                            info = '';
                          }))),
          ],
          Text(info, textAlign: TextAlign.center),
          for (final n in requests.keys.cast<String>())
            row('$n хочет дружить', Icons.check, () => accept(n)),
          for (final n in friends.keys.cast<String>())
            row(
                '$n - ${online(n) ? 'в сети' : 'не в сети'}\n'
                    'Побед: ${users[n]?['stats']?['win'] ?? 0}, '
                    'поражений: ${users[n]?['stats']?['loss'] ?? 0}',
                Icons.chat,
                () => open(context, Chat(friend: n))),
          Center(child: button('Назад', () => Navigator.pop(context))),
        ]),
      ),
    );
  }
}

class Chat extends StatefulWidget {
  final String friend;
  const Chat({super.key, required this.friend});
  @override
  State<Chat> createState() => _ChatState();
}

class _ChatState extends State<Chat> {
  final field = TextEditingController();
  List<Map> messages = [];
  String error = '';
  Timer? timer;

  String get path => 'chats/${([myNick, widget.friend]..sort()).join('~')}';

  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 2), (_) => load());
    load();
  }

  @override
  void dispose() {
    timer?.cancel();
    field.dispose();
    super.dispose();
  }

  Map? game;
  bool counting = false; // чтобы не засчитать партию дважды

  String get gamePath => 'games/${path.substring(6)}';
  String get board => game?['b'] ?? '---------';
  String get myMark => game?['x'] == myNick ? 'X' : 'O';
  String get turn =>
      'X'.allMatches(board).length > 'O'.allMatches(board).length ? 'O' : 'X';

  String? get winnerMark {
    for (final l in _GameState.lines) {
      final a = board[l[0]];
      if (a != '-' && a == board[l[1]] && a == board[l[2]]) return a;
    }
    return null;
  }

  bool get finished => winnerMark != null || !board.contains('-');

  Future<void> loadGame() async {
    if (counting) return;
    counting = true;
    try {
      await checkGame();
    } finally {
      counting = false;
    }
  }

  Future<void> checkGame() async {
    game = await dbGet(gamePath) as Map?;
    // засчитываем законченную партию в профиль один раз
    if (game != null && finished && game!['counted']?[myNick] == null) {
      await dbSend('PUT', '$gamePath/counted/$myNick', true);
      final w = winnerMark;
      await record(w == null ? 'draw' : (w == myMark ? 'win' : 'loss'));
    }
    if (mounted) setState(() {});
  }

  Future<void> play(Map data) async {
    try {
      await dbSend('PUT', gamePath, data);
      await loadGame();
    } catch (e) {
      if (mounted) setState(() => error = 'Ход не отправился');
    }
  }

  void newGame() => play({
        'b': '---------',
        'x': Random().nextBool() ? myNick : widget.friend
      });

  void move(int i) {
    if (game == null || finished || turn != myMark || board[i] != '-') return;
    final next = board.replaceRange(i, i + 1, myMark);
    play({'b': next, 'x': game!['x']});
  }

  Widget cell(int i) {
    final mark = board[i] == '-' ? '' : board[i];
    return GestureDetector(
      onTap: () => move(i),
      child: Card(
        margin: EdgeInsets.zero,
        color: Colors.white,
        child: Center(
          child: icons[mark] != null
              ? Image.memory(icons[mark]!,
                  width: 52, height: 52, fit: BoxFit.cover)
              : Text(mark,
                  style: TextStyle(
                      fontSize: 40,
                      fontWeight: FontWeight.bold,
                      color: mark == 'X' ? blue : Colors.pink)),
        ),
      ),
    );
  }

  String get status {
    if (game == null) return 'Нажми «Новая партия»';
    final w = winnerMark;
    if (w != null) return w == myMark ? 'Победа!' : 'Поражение';
    if (finished) return 'Ничья';
    return turn == myMark ? 'Твой ход ($myMark)' : 'Ходит ${widget.friend}';
  }

  Future<void> quick(String text) async {
    field.text = text;
    await send();
  }

  Future<void> load() async {
    try {
      await loadGame();
      await dbSend('PUT', 'users/$myNick/seen', {'.sv': 'timestamp'});
      final data = await dbGet(path) as Map?;
      final keys = (data?.keys.cast<String>().toList() ?? [])..sort();
      if (mounted) {
        setState(() {
          messages = [for (final k in keys) data![k] as Map];
          error = '';
        });
      }
    } catch (e) {
      if (mounted) setState(() => error = 'Нет связи с базой');
    }
  }

  Future<void> send() async {
    final text = field.text.trim();
    if (text.isEmpty) return;
    field.clear();
    try {
      await dbSend('POST', path, {'from': myNick, 'text': text});
      await load();
    } catch (e) {
      field.text = text;
      if (mounted) setState(() => error = 'Не отправилось');
    }
  }

  @override
  Widget build(BuildContext context) => Screen(
        scene: 2,
        child: SizedBox(
          width: 360,
          child: Column(children: [
            Row(children: [
              IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back)),
              Text(widget.friend, style: title),
            ]),
            Text(error.isEmpty ? status : error,
                style: const TextStyle(fontSize: 18)),
            SizedBox(
              width: 210,
              height: 210,
              child: GridView.count(
                crossAxisCount: 3,
                mainAxisSpacing: 6,
                crossAxisSpacing: 6,
                physics: const NeverScrollableScrollPhysics(),
                children: [for (var i = 0; i < 9; i++) cell(i)],
              ),
            ),
            if (game == null || finished)
              TextButton(onPressed: newGame, child: const Text('Новая партия')),
            Expanded(
              child: ListView(reverse: true, children: [
                for (final m in messages.reversed)
                  Align(
                    alignment: m['from'] == myNick
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Card(
                      color: Colors.white,
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Text('${m['text']}',
                            style: const TextStyle(fontSize: 18)),
                      ),
                    ),
                  ),
              ]),
            ),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final t in ['Удачи!', 'Хороший ход', 'Ой!', 'Ещё разок?'])
                  Padding(
                    padding: const EdgeInsets.all(3),
                    child:
                        ActionChip(label: Text(t), onPressed: () => quick(t)),
                  ),
              ]),
            ),
            Row(children: [
              Expanded(child: input(field, 'Сообщение', send)),
              IconButton.filled(onPressed: send, icon: const Icon(Icons.send)),
            ]),
          ]),
        ),
      );
}

/// win/loss/draw - против ИИ, x/o/draw2 - вдвоём на одном устройстве.
final stats = <String, int>{};

Future<void> record(String key) async {
  stats[key] = (stats[key] ?? 0) + 1;
  if (dbUrl.isEmpty || myNick.isEmpty) return;
  try {
    await dbSend('PUT', 'users/$myNick/stats/$key', {
      '.sv': {'increment': 1}
    });
  } catch (_) {} // нет связи: счёт останется только до закрытия игры
}

/// При входе добавляет сыгранное без ника и берёт общий счёт из базы.
Future<void> syncStats() async {
  for (final e in stats.entries) {
    await dbSend('PUT', 'users/$myNick/stats/${e.key}', {
      '.sv': {'increment': e.value}
    });
  }
  final saved = await dbGet('users/$myNick/stats') as Map? ?? {};
  stats.clear();
  for (final e in saved.entries) {
    stats['${e.key}'] = (e.value as num).toInt();
  }
}

class Profile extends StatelessWidget {
  const Profile({super.key});

  Widget line(String name, String key) => Card(
        color: Colors.white,
        child: ListTile(
          title: Text(name),
          trailing: Text('${stats[key] ?? 0}',
              style: const TextStyle(fontSize: 22)),
        ),
      );

  @override
  Widget build(BuildContext context) => Screen(
        scene: 1,
        child: SizedBox(
          width: 320,
          child: ListView(shrinkWrap: true, children: [
            Text(myNick.isEmpty ? 'Профиль' : myNick,
                textAlign: TextAlign.center, style: title),
            const Text('Против ИИ и друзей онлайн', textAlign: TextAlign.center),
            line('Победы', 'win'),
            line('Поражения', 'loss'),
            line('Ничьи', 'draw'),
            const Text('Вдвоём', textAlign: TextAlign.center),
            line('Победы X', 'x'),
            line('Победы O', 'o'),
            line('Ничьи', 'draw2'),
            const IconSettings(),
            Center(child: button('Назад', () => Navigator.pop(context))),
          ]),
        ),
      );
}

/// Свои картинки вместо X и O. Хранятся только на этом устройстве.
final icons = <String, Uint8List>{};

class IconSettings extends StatefulWidget {
  const IconSettings({super.key});
  @override
  State<IconSettings> createState() => _IconSettingsState();
}

class _IconSettingsState extends State<IconSettings> {
  String error = '';

  Future<void> pick(String mark) async {
    try {
      final file = await ImagePicker()
          .pickImage(
          source: ImageSource.gallery,
          maxWidth: 200,
          maxHeight: 200,
          imageQuality: 70);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      icons[mark] = bytes;
      if (mounted) setState(() => error = '');
    } catch (e) {
      if (mounted) setState(() => error = 'Не получилось открыть фото: $e');
    }
  }

  Widget circle(String mark) => Column(children: [
        GestureDetector(
          onTap: () => pick(mark),
          child: CircleAvatar(
            radius: 40,
            backgroundColor: Colors.white,
            backgroundImage:
                icons[mark] == null ? null : MemoryImage(icons[mark]!),
            child: icons[mark] == null
                ? const Icon(Icons.add, size: 44, color: blue)
                : null,
          ),
        ),
        Text('Для $mark', style: const TextStyle(fontSize: 18)),
        if (icons[mark] != null)
          TextButton(
              onPressed: () => setState(() => icons.remove(mark)),
              child: const Text('Убрать')),
      ]);

  @override
  Widget build(BuildContext context) => Column(children: [
        const Text('Мои значки', textAlign: TextAlign.center),
        const SizedBox(height: 8),
        Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [circle('X'), circle('O')]),
        Text(error),
      ]);
}
