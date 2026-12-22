String _p(int n) => n.toString().padLeft(2, '0');
String isoDate(DateTime d) => '${d.year}-${_p(d.month)}-${_p(d.day)}';

/// Data e sotme (±ditë) në orën e pajisjes, si «2026-01-31».
String today([int offset = 0]) {
  final n = DateTime.now();
  return isoDate(DateTime(n.year, n.month, n.day + offset));
}

String fmtDate(String? s) {
  if (s == null || s.isEmpty) return '—';
  final d = s.length == 10 ? DateTime.parse(s) : DateTime.parse(s).toLocal();
  return '${_p(d.day)}.${_p(d.month)}.${d.year}';
}

String fmtClock(String s) {
  final d = DateTime.parse(s).toLocal();
  return '${_p(d.hour)}:${_p(d.minute)}';
}

String fmtTime(String? s) => s == null || s.isEmpty ? '—' : '${fmtDate(s)} ${fmtClock(s)}';

typedef Period = ({String from, String to});
