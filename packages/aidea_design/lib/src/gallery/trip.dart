part of 'gallery.dart';

// Static fixture coordinates in the prototype's 520 × 330 illustration.
const _station = Offset(318, 268);
const _airport = Offset(300, 352);

class _TripDay {
  const _TripDay(
    this.date,
    this.weekday,
    this.title,
    this.steps,
    this.color,
    this.route,
    this.items, {
    this.labels = const [],
  });
  final String date, weekday, title;
  final int steps;
  final Color color;
  final List<Offset> route;
  final List<(String, Offset)> labels;
  final List<(String, String)> items;
  String get when => '$date $weekday';
}

const _arashiyama = _TripDay(
  '11/22',
  '周日',
  '岚山 · 天龙寺',
  5900,
  Color(0xff3e8e6e),
  [_station, Offset(78, 132)],
  [('09:00', '嵯峨野线到嵯峨岚山 · 16 分钟'), ('09:40', '竹林小径 · 天龙寺'), ('12:00', '渡月桥午餐'), ('15:30', '返回京都站')],
  labels: [('岚山 · 天龙寺', Offset(90, 124))],
);
const _nishiki = _TripDay(
  '11/22',
  '周日',
  '锦市场 · 高台寺',
  4100,
  Color(0xff3e8e6e),
  [_station, Offset(300, 168), Offset(402, 180)],
  [
    ('09:30', '出租车到锦市场 · 10 分钟'),
    ('09:45', '锦市场逛吃 · 平路 · 约 1,200 步'),
    ('14:00', '出租车到高台寺山门 · 免上坡'),
    ('17:30', '高台寺夜间点灯'),
  ],
  labels: [('锦市场', Offset(247, 160)), ('高台寺', Offset(413, 173))],
);
const _originalDays = [
  _TripDay(
    '11/20',
    '周五',
    '抵达 · 京都站',
    3800,
    Color(0xffd4572c),
    [_airport, _station],
    [('13:40', '抵达关西机场'), ('14:30', 'HARUKA 特急到京都站 · 75 分钟'), ('16:00', '入住京都站八条口酒店'), ('18:30', '京都站拉面小路')],
  ),
  _TripDay(
    '11/21',
    '周六',
    '东福寺 · 泉涌寺',
    5200,
    Color(0xffc9962b),
    [_station, Offset(364, 300), Offset(400, 288)],
    [('07:50', '出租车到东福寺 · 12 分钟'), ('08:00', '通天桥红叶 · 开门即入，避开人流'), ('11:30', '泉涌寺旁午餐'), ('14:00', '回酒店休息')],
    labels: [('东福寺', Offset(356, 309)), ('泉涌寺', Offset(411, 282))],
  ),
  _arashiyama,
  _TripDay(
    '11/23',
    '周一',
    '永观堂 · 南禅寺',
    5600,
    Color(0xff4c7bb5),
    [_station, Offset(440, 106), Offset(428, 128)],
    [('09:00', '出租车到永观堂 · 18 分钟'), ('09:20', '永观堂 · 放生池'), ('11:40', '南禅寺水路阁'), ('12:30', '南禅寺汤豆腐')],
    labels: [('永观堂', Offset(451, 96)), ('南禅寺', Offset(439, 127))],
  ),
  _TripDay(
    '11/24',
    '周二',
    '伴手礼 · 返程',
    2900,
    Color(0xff8a64b0),
    [_station, _airport],
    [('09:30', '京都站伊势丹伴手礼'), ('13:20', 'HARUKA 特急到关西机场'), ('17:15', '返程起飞')],
  ),
];

final _adjustedDays = List<_TripDay>.unmodifiable([
  for (final day in _originalDays) day == _arashiyama ? _nishiki : day,
]);

String _number(int value) =>
    value.toString().replaceFirstMapped(RegExp(r'(\d+)(\d{3})$'), (m) => '${m[1]},${m[2]}');

enum _Trip {
  v1(17640),
  v2(18120);

  const _Trip(this.budget);
  final int budget;
  List<_TripDay> get days => this == v1 ? _originalDays : _adjustedDays;
  String get average => _number((days.fold(0, (sum, d) => sum + d.steps) / days.length).round());
  String get maximum => _number(days.map((d) => d.steps).reduce((a, b) => a > b ? a : b));
  String get subtitle => '${days.length} 天 · 平均 $average 步 · 预算 ¥${_number(budget)}';
  String get markdown => [
    '# 京都 5 日行程 · $name',
    subtitle,
    for (final d in days) ...[
      '## ${d.when} · ${d.title} · ${_number(d.steps)} 步',
      for (final (time, item) in d.items) '- $time $item',
    ],
  ].join('\n');
}
