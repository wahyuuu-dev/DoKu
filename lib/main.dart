import 'dart:math' show max;

import 'package:flutter/foundation.dart' show kIsWeb;

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

// ============================================================
// KONSTANTA: warna, kategori, format
// ============================================================
const kPrimary = Color(0xFF38BDF8);
const kDark = Color(0xFF0284C7);
const kBg = Color(0xFFF8FAFC);
const kText = Color(0xFF0F172A);
const kSub = Color(0xFF64748B);
const kIncome = Color(0xFF15803D);
const kExpense = Color(0xFFDC2626);
const sub = TextStyle(color: kSub, fontSize: 13);

// Sistem tipografi bersama untuk menjaga konsistensi semua halaman.
TextStyle pageTitleStyle() => GoogleFonts.manrope(
      color: kText,
      fontSize: 25,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.55,
      height: 1.15,
    );

TextStyle sectionTitleStyle() => GoogleFonts.manrope(
      color: kText,
      fontSize: 16,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.2,
    );

TextStyle amountStyle({double fontSize = 18, Color color = kText}) =>
    GoogleFonts.manrope(
      color: color,
      fontSize: fontSize,
      fontWeight: FontWeight.w700,
      letterSpacing: -0.25,
      height: 1.15,
    );

const kBorder = Color(0xFFE8EEF4);
const kSoftBlue = Color(0xFFEAF6FD);
const kSoftBlueBorder = Color(0xFFB7E4F8);

const incomeCats = [
  'Uang Saku',
  'Gaji',
  'Hadiah',
  'Hasil Penjualan',
  'Lainnya'
];
const expenseCats = [
  'Makanan',
  'Transportasi',
  'Pendidikan',
  'Belanja',
  'Hiburan',
  'Kesehatan',
  'Tagihan',
  'Lainnya'
];
const catIcons = <String, IconData>{
  'Uang Saku': Icons.savings_outlined,
  'Gaji': Icons.payments_outlined,
  'Hadiah': Icons.card_giftcard,
  'Hasil Penjualan': Icons.storefront_outlined,
  'Makanan': Icons.restaurant,
  'Transportasi': Icons.directions_bus_outlined,
  'Pendidikan': Icons.school_outlined,
  'Belanja': Icons.shopping_bag_outlined,
  'Hiburan': Icons.movie_outlined,
  'Kesehatan': Icons.favorite_border,
  'Tagihan': Icons.receipt_long_outlined,
};
const palette = [
  Color(0xFF0284C7),
  Color(0xFF7CC9EA),
  Color(0xFFF2B84B),
  Color(0xFF8FA8C7),
  Color(0xFFE47777),
  Color(0xFF69B8A6),
  Color(0xFFB5A1D8),
  Color(0xFF94A3B8)
];
final rp =
    NumberFormat.currency(locale: 'id_ID', symbol: 'Rp ', decimalDigits: 0);

// Format nominal dengan pemisah ribuan (contoh: 1500000 -> 1.500.000).
String formatNominalInput(String raw) {
  final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
  if (digits.isEmpty) return '';
  final value = int.tryParse(digits);
  return value == null
      ? digits
      : NumberFormat.decimalPattern('id_ID').format(value);
}

class NominalInputFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = newValue.text.replaceAll(RegExp(r'[^0-9]'), '');
    final formatted = formatNominalInput(digits);
    // Pertahankan posisi kursor berdasarkan jumlah digit di sebelah kiri.
    final rawCursor = newValue.selection.end;
    final safeCursor = rawCursor < 0
        ? 0
        : (rawCursor > newValue.text.length ? newValue.text.length : rawCursor);
    final digitsBeforeCursor = newValue.text
        .substring(0, safeCursor)
        .replaceAll(RegExp(r'[^0-9]'), '')
        .length;
    var cursor = 0;
    var seen = 0;
    while (cursor < formatted.length && seen < digitsBeforeCursor) {
      if (RegExp(r'[0-9]').hasMatch(formatted[cursor])) seen++;
      cursor++;
    }
    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: cursor),
    );
  }
}

// ============================================================
// MODEL
// ============================================================
class Tx {
  final int? id;
  final bool isIncome;
  final int amount;
  final String category, custom, note;
  final DateTime at;

  Tx(
      {this.id,
      required this.isIncome,
      required this.amount,
      required this.category,
      this.custom = '',
      this.note = '',
      required this.at});

  String get label => category == 'Lainnya' && custom.trim().isNotEmpty
      ? custom.trim()
      : category;

  Map<String, Object?> toMap() => {
        'id': id,
        'type': isIncome ? 'income' : 'expense',
        'amount': amount,
        'category': category,
        'custom_category': custom,
        'date': DateFormat('yyyy-MM-dd').format(at),
        'time': DateFormat('HH:mm').format(at),
        'note': note,
      };

  factory Tx.fromMap(Map<String, Object?> m) => Tx(
        id: m['id'] as int,
        isIncome: m['type'] == 'income',
        amount: m['amount'] as int,
        category: m['category'] as String,
        custom: (m['custom_category'] as String?) ?? '',
        note: (m['note'] as String?) ?? '',
        at: DateTime.parse('${m['date']} ${m['time']}'),
      );
}

// ============================================================
// DATABASE (SQLite)
// ============================================================
class Db {
  static Database? _db;
  static final List<Tx> _mem =
      []; // dipakai hanya saat berjalan di web (Chrome)
  static int _nextId = 1;

  static Future<Database> get db async => _db ??= await openDatabase(
        '${await getDatabasesPath()}/mywallet.db',
        version: 1,
        onCreate: (d, _) => d.execute('CREATE TABLE transactions('
            'id INTEGER PRIMARY KEY AUTOINCREMENT, type TEXT NOT NULL, amount INTEGER NOT NULL, '
            'category TEXT NOT NULL, custom_category TEXT, date TEXT NOT NULL, time TEXT NOT NULL, note TEXT)'),
      );

  static Future<List<Tx>> all() async {
    if (kIsWeb) {
      final l = List<Tx>.from(_mem);
      l.sort((a, b) => b.at.compareTo(a.at));
      return l;
    }
    final rows = await (await db)
        .query('transactions', orderBy: 'date DESC, time DESC, id DESC');
    return rows.map(Tx.fromMap).toList();
  }

  static Future<void> insert(Tx t) async {
    if (kIsWeb) {
      _mem.add(Tx(
          id: _nextId++,
          isIncome: t.isIncome,
          amount: t.amount,
          category: t.category,
          custom: t.custom,
          note: t.note,
          at: t.at));
      return;
    }
    await (await db).insert('transactions', t.toMap()..remove('id'));
  }

  static Future<void> update(Tx t) async {
    if (kIsWeb) {
      final i = _mem.indexWhere((x) => x.id == t.id);
      if (i >= 0) _mem[i] = t;
      return;
    }
    await (await db)
        .update('transactions', t.toMap(), where: 'id = ?', whereArgs: [t.id]);
  }

  static Future<void> delete(int id) async {
    if (kIsWeb) {
      _mem.removeWhere((x) => x.id == id);
      return;
    }
    await (await db).delete('transactions', where: 'id = ?', whereArgs: [id]);
  }
}

// ============================================================
// HELPER PERHITUNGAN (satu sumber data untuk semua halaman)
// ============================================================
DateTime dOnly(DateTime d) => DateTime(d.year, d.month, d.day);
bool sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;
int sum(Iterable<Tx> l) => l.fold(0, (s, t) => s + t.amount);
List<Tx> expOnly(Iterable<Tx> l) => l.where((t) => !t.isIncome).toList();
List<Tx> incOnly(Iterable<Tx> l) => l.where((t) => t.isIncome).toList();
List<Tx> rangeExp(List<Tx> l, DateTime from, DateTime to) => l
    .where((t) => !t.isIncome && !t.at.isBefore(from) && t.at.isBefore(to))
    .toList();
Map<String, int> byCat(Iterable<Tx> l) {
  final m = <String, int>{};
  for (final t in l) {
    m[t.label] = (m[t.label] ?? 0) + t.amount;
  }
  return m;
}

// ============================================================
// WIDGET UMUM
// ============================================================
Widget cardBox(
  Widget child, {
  EdgeInsets padding = const EdgeInsets.all(18),
  Color background = Colors.white,
  Color borderColor = kBorder,
}) =>
    Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: borderColor),
        boxShadow: const [
          BoxShadow(
              color: Color(0x080F172A), blurRadius: 14, offset: Offset(0, 3)),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Padding(padding: padding, child: child),
      ),
    );

Widget miniStat(String label, int v, Color c, IconData i) => cardBox(
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
                color: c.withAlpha(18),
                borderRadius: BorderRadius.circular(11)),
            child: Icon(i, size: 18, color: c),
          ),
          const SizedBox(width: 9),
          Expanded(
              child: Text(label,
                  style: const TextStyle(color: kSub, fontSize: 13))),
        ]),
        const SizedBox(height: 14),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(rp.format(v), style: amountStyle(fontSize: 17)),
        ),
      ]),
      padding: const EdgeInsets.all(15),
    );

Widget statRow(String label, String value, {Color color = kText}) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(children: [
        Expanded(child: Text(label, style: sub)),
        Text(value,
            style: TextStyle(fontWeight: FontWeight.w700, color: color)),
      ]),
    );

Widget compare(int cur, int prev, String label) {
  if (prev == 0) {
    return Text('Belum ada data pengeluaran $label sebelumnya', style: sub);
  }
  final d = cur - prev;
  if (d == 0) {
    return Text('Sama dengan $label sebelumnya', style: sub);
  }
  final up = d > 0;
  final p = (d.abs() * 100 / prev).toStringAsFixed(0);
  return Row(children: [
    Icon(up ? Icons.trending_up : Icons.trending_down,
        color: up ? kExpense : kIncome, size: 18),
    const SizedBox(width: 6),
    Expanded(
        child: Text(
            '${up ? 'Naik' : 'Turun'} $p% (${rp.format(d.abs())}) dari $label sebelumnya',
            style: const TextStyle(fontSize: 13))),
  ]);
}

class EmptyState extends StatelessWidget {
  final String text;
  final IconData icon;
  const EmptyState(this.text, {super.key, this.icon = Icons.inbox_outlined});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Center(
          child: Column(children: [
            Icon(icon, size: 44, color: kPrimary),
            const SizedBox(height: 10),
            Text(text, textAlign: TextAlign.center, style: sub),
          ]),
        ),
      );
}

class TxTile extends StatelessWidget {
  final Tx t;
  final VoidCallback onTap;
  const TxTile(this.t, this.onTap, {super.key});
  @override
  Widget build(BuildContext context) {
    final amountColor = t.isIncome ? kIncome : kExpense;
    final time = DateFormat('HH:mm').format(t.at);
    return ListTile(
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
      minLeadingWidth: 42,
      leading: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: const Color(0xFFEAF6FD),
          borderRadius: BorderRadius.circular(13),
        ),
        child: Icon(catIcons[t.category] ?? Icons.category_outlined,
            color: kDark, size: 21),
      ),
      title: Text(t.label,
          style: const TextStyle(
              fontWeight: FontWeight.w600, fontSize: 14, color: kText)),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(t.note.isEmpty ? time : '$time • ${t.note}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: kSub, fontSize: 12)),
      ),
      trailing: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text('${t.isIncome ? '+' : '−'}${rp.format(t.amount)}',
            style: amountStyle(fontSize: 13, color: amountColor)),
      ),
    );
  }
}

class PeriodNav extends StatelessWidget {
  final String label;
  final VoidCallback onPrev, onNext;
  const PeriodNav(this.label, this.onPrev, this.onNext, {super.key});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: kBorder),
          borderRadius: BorderRadius.circular(15),
        ),
        child: Row(children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: onPrev,
            icon: const Icon(Icons.chevron_left_rounded),
            color: kSub,
          ),
          Expanded(
              child: Text(label,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14,
                      color: kText))),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: onNext,
            icon: const Icon(Icons.chevron_right_rounded),
            color: kSub,
          ),
        ]),
      );
}

class SpendChart extends StatelessWidget {
  final List<int> values;
  final List<String> labels;
  const SpendChart(this.values, this.labels, {super.key});
  @override
  Widget build(BuildContext context) {
    final maxV = values.fold<int>(0, max);
    if (maxV == 0) {
      return const EmptyState('Belum ada pengeluaran pada periode ini',
          icon: Icons.bar_chart);
    }
    return SizedBox(
      height: 180,
      child: BarChart(BarChartData(
        maxY: maxV * 1.2,
        gridData: const FlGridData(show: false),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          leftTitles: const AxisTitles(),
          rightTitles: const AxisTitles(),
          topTitles: const AxisTitles(),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              getTitlesWidget: (v, _) {
                final i = v.toInt();
                return Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(i < labels.length ? labels[i] : '',
                        style: sub.copyWith(fontSize: 11)));
              },
            ),
          ),
        ),
        barTouchData: BarTouchData(
          touchTooltipData: BarTouchTooltipData(
            getTooltipItem: (g, gi, r, ri) => BarTooltipItem(rp.format(r.toY),
                const TextStyle(color: Colors.white, fontSize: 11)),
          ),
        ),
        barGroups: [
          for (var i = 0; i < values.length; i++)
            BarChartGroupData(x: i, barRods: [
              BarChartRodData(
                  toY: values[i].toDouble(),
                  color: const Color(0xFF55BCEB),
                  width: values.length > 10 ? 6 : 18,
                  borderRadius: BorderRadius.circular(5)),
            ]),
        ],
      )),
    );
  }
}

class CategoryBreakdown extends StatelessWidget {
  final List<Tx> expenses;
  const CategoryBreakdown(this.expenses, {super.key});
  @override
  Widget build(BuildContext context) {
    if (expenses.isEmpty) {
      return const EmptyState('Belum ada pengeluaran pada periode ini',
          icon: Icons.pie_chart_outline);
    }
    final e = byCat(expenses).entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final total = sum(expenses);
    return Column(children: [
      SizedBox(
        height: 160,
        child: PieChart(
            PieChartData(sectionsSpace: 2, centerSpaceRadius: 36, sections: [
          for (var i = 0; i < e.length; i++)
            PieChartSectionData(
                value: e[i].value.toDouble(),
                color: palette[i % palette.length],
                radius: 34,
                showTitle: false),
        ])),
      ),
      const SizedBox(height: 12),
      for (var i = 0; i < e.length; i++)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                    color: palette[i % palette.length],
                    shape: BoxShape.circle)),
            const SizedBox(width: 8),
            Expanded(child: Text(e[i].key)),
            Text(
                '${rp.format(e[i].value)}  ${(e[i].value * 100 / total).toStringAsFixed(0)}%',
                style: sub),
          ]),
        ),
    ]);
  }
}

// ============================================================
// APP + SPLASH + WELCOME
// ============================================================
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormatting('id_ID');
  Intl.defaultLocale = 'id_ID';
  runApp(const DoKuApp());
}

class DoKuApp extends StatelessWidget {
  const DoKuApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'DoKu',
        debugShowCheckedModeBanner: false,
        locale: const Locale('id', 'ID'),
        supportedLocales: const [Locale('id', 'ID')],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: kPrimary)
              .copyWith(primary: kDark, surface: Colors.white),
          scaffoldBackgroundColor: kBg,
          fontFamily: GoogleFonts.inter().fontFamily,
          appBarTheme: AppBarTheme(
            backgroundColor: kBg,
            foregroundColor: kText,
            elevation: 0,
            scrolledUnderElevation: 0,
            titleTextStyle: GoogleFonts.manrope(
              color: kText,
              fontSize: 20,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.25,
            ),
            toolbarTextStyle: GoogleFonts.inter(color: kText),
          ),
          navigationBarTheme: NavigationBarThemeData(
            backgroundColor: Colors.white,
            indicatorColor: kSoftBlue,
            elevation: 0,
            labelTextStyle:
                WidgetStateProperty.resolveWith<TextStyle>((states) {
              final selected = states.contains(WidgetState.selected);
              return GoogleFonts.inter(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? kDark : kSub,
              );
            }),
            iconTheme:
                WidgetStateProperty.resolveWith<IconThemeData?>((states) {
              final selected = states.contains(WidgetState.selected);
              return IconThemeData(color: selected ? kDark : kSub, size: 22);
            }),
          ),
          chipTheme: ChipThemeData(
            backgroundColor: Colors.white,
            selectedColor: kSoftBlue,
            secondarySelectedColor: kSoftBlue,
            side: const BorderSide(color: kBorder),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            labelStyle: GoogleFonts.inter(
              color: kSub,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
            secondaryLabelStyle: GoogleFonts.inter(
              color: kDark,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          ),
          floatingActionButtonTheme: FloatingActionButtonThemeData(
            backgroundColor: kDark,
            foregroundColor: Colors.white,
            elevation: 1,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 48),
              backgroundColor: kDark,
              foregroundColor: Colors.white,
              textStyle:
                  GoogleFonts.inter(fontSize: 15, fontWeight: FontWeight.w700),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14)),
            ),
          ),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 46),
              foregroundColor: kDark,
              side: const BorderSide(color: kSoftBlueBorder),
              textStyle:
                  GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w600),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13)),
            ),
          ),
          segmentedButtonTheme: SegmentedButtonThemeData(
            style: SegmentedButton.styleFrom(
              foregroundColor: kSub,
              selectedForegroundColor: kDark,
              backgroundColor: Colors.white,
              selectedBackgroundColor: kSoftBlue,
              side: const BorderSide(color: kBorder),
              textStyle:
                  GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(13)),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            ),
          ),
        ),
        home: const SplashPage(),
      );
}

class SplashPage extends StatefulWidget {
  const SplashPage({super.key});
  @override
  State<SplashPage> createState() => _SplashPageState();
}

class _SplashPageState extends State<SplashPage> {
  @override
  void initState() {
    super.initState();
    _go();
  }

  Future<void> _go() async {
    final p = await SharedPreferences.getInstance();
    await Future.delayed(const Duration(seconds: 2));
    if (!mounted) return;
    final userName = (p.getString('user_name') ?? '').trim();
    final hasProfile = userName.isNotEmpty;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
          builder: (_) => hasProfile ? const Shell() : const WelcomePage()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF0B315B),
              Color(0xFF087DB8),
              Color(0xFF27B8E8),
            ],
          ),
        ),
        child: SafeArea(
          child: Stack(
            children: [
              // Dekorasi latar
              Positioned(
                top: -90,
                right: -70,
                child: Container(
                  width: 240,
                  height: 240,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.07),
                  ),
                ),
              ),
              Positioned(
                bottom: 100,
                left: -90,
                child: Container(
                  width: 230,
                  height: 230,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.06),
                  ),
                ),
              ),

              // Konten utama
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Logo
                      Container(
                        width: 94,
                        height: 94,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(28),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.16),
                              blurRadius: 28,
                              offset: const Offset(0, 12),
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.account_balance_wallet_rounded,
                          size: 48,
                          color: Color(0xFF087DB8),
                        ),
                      ),

                      const SizedBox(height: 22),

                      const Text(
                        'DoKu',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 38,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1,
                        ),
                      ),

                      const SizedBox(height: 7),

                      const Text(
                        'Atur uangmu, pahami keuanganmu.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Color(0xFFD8F2FF),
                          fontSize: 14,
                          letterSpacing: 0.3,
                        ),
                      ),

                      const SizedBox(height: 38),

                      // Kartu informasi
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.13),
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.2),
                          ),
                        ),
                        child: const Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.trending_up_rounded,
                                  color: Colors.white,
                                  size: 22,
                                ),
                                SizedBox(width: 9),
                                Text(
                                  'Keuangan lebih terarah',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(height: 10),
                            Text(
                              'Catat pemasukan dan pengeluaran, '
                              'serta pantau perkembangan keuanganmu '
                              'dalam satu aplikasi.',
                              style: TextStyle(
                                color: Color(0xFFD8F2FF),
                                fontSize: 12,
                                height: 1.6,
                              ),
                            ),
                          ],
                        ),
                      ),

                      const SizedBox(height: 42),

                      const SizedBox(
                        width: 23,
                        height: 23,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            Colors.white,
                          ),
                        ),
                      ),

                      const SizedBox(height: 13),

                      const Text(
                        'Memuat DoKu...',
                        style: TextStyle(
                          color: Color(0xFFD8F2FF),
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key});
  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  final _nameController = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Nama harus diisi terlebih dahulu.');
      return;
    }
    final p = await SharedPreferences.getInstance();
    await p.setString('user_name', name);
    await p.setBool('seen', true);
    if (!mounted) return;
    Navigator.pushReplacement(
        context, MaterialPageRoute(builder: (_) => const Shell()));
  }

  Widget _benefit(IconData i, String t) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(children: [
          CircleAvatar(
              backgroundColor: const Color(0xFFE0F2FE),
              child: Icon(i, color: kDark)),
          const SizedBox(width: 14),
          Expanded(child: Text(t, style: const TextStyle(fontSize: 15))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF5F9FD),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final horizontalPadding = constraints.maxWidth > 600 ? 40.0 : 22.0;

            return SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: horizontalPadding,
                      vertical: 30,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Header
                        Row(
                          children: [
                            Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                gradient: const LinearGradient(
                                  colors: [kPrimary, kDark],
                                ),
                                borderRadius: BorderRadius.circular(13),
                              ),
                              child: const Icon(
                                Icons.account_balance_wallet_rounded,
                                color: Colors.white,
                                size: 23,
                              ),
                            ),
                            const SizedBox(width: 11),
                            const Text(
                              'DoKu',
                              style: TextStyle(
                                color: kText,
                                fontSize: 21,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.5,
                              ),
                            ),
                          ],
                        ),

                        const SizedBox(height: 42),

                        // Heading
                        const Text(
                          'Kelola uangmu,',
                          style: TextStyle(
                            color: kText,
                            fontSize: 31,
                            fontWeight: FontWeight.w800,
                            height: 1.2,
                            letterSpacing: -0.8,
                          ),
                        ),
                        const Text(
                          'mulai dari sini.',
                          style: TextStyle(
                            color: kPrimary,
                            fontSize: 31,
                            fontWeight: FontWeight.w800,
                            height: 1.2,
                            letterSpacing: -0.8,
                          ),
                        ),

                        const SizedBox(height: 13),

                        const Text(
                          'Catat dan pahami keuangan pribadimu '
                          'dengan lebih mudah bersama DoKu.',
                          style: TextStyle(
                            color: kSub,
                            fontSize: 14,
                            height: 1.7,
                          ),
                        ),

                        const SizedBox(height: 32),

                        // Form card
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: kBorder,
                              width: 1,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF123454)
                                    .withValues(alpha: 0.045),
                                blurRadius: 20,
                                offset: const Offset(0, 7),
                              ),
                            ],
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Kenalan dulu, yuk!',
                                style: TextStyle(
                                  color: kText,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 7),
                              const Text(
                                'Siapa nama kamu?',
                                style: TextStyle(
                                  color: kSub,
                                  fontSize: 13,
                                ),
                              ),
                              const SizedBox(height: 13),
                              TextField(
                                controller: _nameController,
                                textCapitalization: TextCapitalization.words,
                                textInputAction: TextInputAction.done,
                                onSubmitted: (_) => _start(),
                                onChanged: (_) {
                                  if (_error != null) {
                                    setState(() => _error = null);
                                  }
                                },
                                decoration: InputDecoration(
                                  hintText: 'Masukkan nama kamu',
                                  errorText: _error,
                                  prefixIcon: const Icon(
                                    Icons.person_outline_rounded,
                                    color: kSub,
                                  ),
                                  filled: true,
                                  fillColor: const Color(0xFFF7FAFD),
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 15,
                                    vertical: 16,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(13),
                                    borderSide:
                                        const BorderSide(color: kBorder),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(13),
                                    borderSide:
                                        const BorderSide(color: kBorder),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(13),
                                    borderSide: const BorderSide(
                                      color: kPrimary,
                                      width: 1.5,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 20),
                              SizedBox(
                                width: double.infinity,
                                height: 53,
                                child: FilledButton(
                                  onPressed: _start,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: kPrimary,
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(13),
                                    ),
                                  ),
                                  child: const Text(
                                    'Mulai Sekarang',
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 28),

                        // Benefits
                        const Text(
                          'Yang bisa kamu lakukan',
                          style: TextStyle(
                            color: kText,
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),

                        const SizedBox(height: 10),

                        _benefit(
                          Icons.edit_note_rounded,
                          'Catat pemasukan dan pengeluaran',
                        ),
                        _benefit(
                          Icons.account_balance_wallet_outlined,
                          'Pantau saldo secara otomatis',
                        ),
                        _benefit(
                          Icons.bar_chart_rounded,
                          'Lihat rekap dan grafik keuangan',
                        ),

                        const SizedBox(height: 18),

                        const Center(
                          child: Text(
                            'Kelola keuangan dengan lebih terarah.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: kSub,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

// ============================================================
// SHELL: navigasi bawah + pemuatan data + detail/hapus
// ============================================================
class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _i = 0;
  List<Tx> _txs = [];
  bool _loading = true;
  String _userName = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final transactions = await Db.all();
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() {
        _txs = transactions;
        _userName = (prefs.getString('user_name') ?? '').trim();
        _loading = false;
      });
    }
  }

  void _snack(String m) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(m), behavior: SnackBarBehavior.floating));
    }
  }

  Future<void> _open([Tx? t]) async {
    final ok = await Navigator.push<bool>(
        context, MaterialPageRoute(builder: (_) => TxForm(existing: t)));
    if (ok == true) {
      await _load();
      _snack(t == null
          ? 'Transaksi berhasil disimpan'
          : 'Perubahan berhasil disimpan');
    }
  }

  Future<void> _openSettings() async {
    final updatedName = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => SettingsPage(initialName: _userName)),
    );
    if (updatedName != null && mounted) {
      setState(() => _userName = updatedName);
      _snack('Nama pengguna berhasil diperbarui');
    }
  }

  Future<void> _delete(Tx t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Hapus transaksi?'),
        content:
            Text('${t.label} • ${rp.format(t.amount)} akan dihapus permanen.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d, false),
              child: const Text('Batal')),
          TextButton(
              onPressed: () => Navigator.pop(d, true),
              child: const Text('Hapus', style: TextStyle(color: kExpense))),
        ],
      ),
    );
    if (ok != true) return;
    await Db.delete(t.id!);
    await _load();
    _snack('Transaksi dihapus');
  }

  Widget _row(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 90, child: Text(k, style: sub)),
          Expanded(
              child:
                  Text(v, style: const TextStyle(fontWeight: FontWeight.w600))),
        ]),
      );

  void _detail(Tx t) {
    final c = t.isIncome ? kIncome : kExpense;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      builder: (sc) => Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(t.isIncome ? 'Pemasukan' : 'Pengeluaran',
                  style: TextStyle(color: c, fontWeight: FontWeight.w600)),
              Text(rp.format(t.amount), style: amountStyle(fontSize: 30)),
              const SizedBox(height: 14),
              _row('Kategori', t.label),
              _row('Tanggal', DateFormat('EEEE, d MMMM y').format(t.at)),
              _row('Waktu', DateFormat('HH:mm').format(t.at)),
              _row('Catatan', t.note.isEmpty ? '-' : t.note),
              const SizedBox(height: 18),
              Row(children: [
                Expanded(
                    child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(sc);
                          _open(t);
                        },
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('Edit'))),
                const SizedBox(width: 12),
                Expanded(
                    child: FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: kExpense),
                  onPressed: () {
                    Navigator.pop(sc);
                    _delete(t);
                  },
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Hapus'),
                )),
              ]),
            ]),
      ),
    );
  }

  Widget _navItem(
      {required int index,
      required IconData icon,
      required IconData selectedIcon,
      required String label}) {
    final selected = _i == index;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _i = index),
        borderRadius: BorderRadius.circular(16),
        child: SizedBox(
          height: 68,
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(selected ? selectedIcon : icon,
                color: selected ? kDark : kSub, size: 22),
            const SizedBox(height: 4),
            Text(label,
                style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? kDark : kSub)),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      Dashboard(
          txs: _txs,
          userName: _userName,
          onSeeAll: () => setState(() => _i = 1),
          onTap: _detail,
          onSettings: _openSettings),
      TransactionsPage(txs: _txs, onTap: _detail),
      RecapPage(txs: _txs),
    ];
    return Scaffold(
      body: SafeArea(
          child: _loading
              ? const Center(child: CircularProgressIndicator())
              : pages[_i]),
      bottomNavigationBar: BottomAppBar(
        color: Colors.white,
        elevation: 8,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            Expanded(
              child: _navItem(
                index: 0,
                icon: Icons.home_outlined,
                selectedIcon: Icons.home_rounded,
                label: 'Beranda',
              ),
            ),
            Expanded(
              child: _navItem(
                index: 1,
                icon: Icons.receipt_long_outlined,
                selectedIcon: Icons.receipt_long,
                label: 'Transaksi',
              ),
            ),
            Expanded(
              child: InkWell(
                onTap: _open,
                borderRadius: BorderRadius.circular(16),
                child: SizedBox(
                  height: 64,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Container(
                        width: 38,
                        height: 38,
                        decoration: BoxDecoration(
                          color: kDark,
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: const Icon(
                          Icons.add_rounded,
                          color: Colors.white,
                          size: 26,
                        ),
                      ),
                      const SizedBox(height: 2),
                      const Text(
                        'Tambah',
                        style: TextStyle(
                          fontSize: 10,
                          color: kDark,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: _navItem(
                index: 2,
                icon: Icons.bar_chart_outlined,
                selectedIcon: Icons.bar_chart_rounded,
                label: 'Rekap',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SettingsPage extends StatefulWidget {
  final String initialName;
  const SettingsPage({super.key, required this.initialName});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final TextEditingController _nameController;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Nama tidak boleh kosong.');
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('user_name', name);
    if (mounted) Navigator.pop(context, name);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Pengaturan')),
        body: ListView(padding: const EdgeInsets.all(20), children: [
          cardBox(
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Profil pengguna', style: sectionTitleStyle()),
            const SizedBox(height: 8),
            const Text('Ubah nama yang ditampilkan pada halaman Beranda.',
                style: sub),
            const SizedBox(height: 18),
            TextField(
              controller: _nameController,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _save(),
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              decoration: InputDecoration(
                labelText: 'Nama pengguna',
                errorText: _error,
                prefixIcon: const Icon(Icons.person_outline_rounded),
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
              ),
            ),
            const SizedBox(height: 16),
            SizedBox(
                width: double.infinity,
                child: FilledButton(
                    onPressed: _save, child: const Text('Simpan perubahan'))),
          ])),
          const SizedBox(height: 18),
          cardBox(const Row(children: [
            Icon(Icons.account_balance_wallet_outlined, color: kDark),
            SizedBox(width: 12),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  Text('DoKu', style: TextStyle(fontWeight: FontWeight.w700)),
                  Text('Dompetku', style: sub),
                ])),
          ])),
        ]),
      );
}

// ============================================================
// BERANDA
// ============================================================
class Dashboard extends StatelessWidget {
  final List<Tx> txs;
  final VoidCallback onSeeAll;
  final void Function(Tx) onTap;
  final String userName;
  final VoidCallback onSettings;
  const Dashboard({
    super.key,
    required this.txs,
    required this.onSeeAll,
    required this.onTap,
    required this.userName,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    final inc = sum(incOnly(txs));
    final ex = sum(expOnly(txs));
    final today = sum(expOnly(txs).where((t) => sameDay(t.at, DateTime.now())));
    final balance = inc - ex;

    return ListView(
      padding: const EdgeInsets.fromLTRB(22, 22, 22, 112),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Selamat Datang',
                    style: TextStyle(
                      color: kSub,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      letterSpacing: 0.1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    userName.isEmpty ? 'DoKu' : userName,
                    style: GoogleFonts.manrope(
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      color: kText,
                      height: 1.08,
                      letterSpacing: -0.9,
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'Kelola keuanganmu dengan lebih mudah.',
                    style: TextStyle(color: kSub, fontSize: 13, height: 1.45),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: IconButton(
                tooltip: 'Pengaturan',
                onPressed: onSettings,
                style: IconButton.styleFrom(
                    backgroundColor: kSoftBlue, foregroundColor: kDark),
                icon: const Icon(Icons.settings_outlined),
              ),
            ),
          ],
        ),
        const SizedBox(height: 24),

        // Saldo menjadi fokus utama dengan permukaan biru yang sangat lembut.
        cardBox(
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text(
              'Total saldo',
              style: TextStyle(
                color: kSub,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.1,
              ),
            ),
            const SizedBox(height: 12),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                rp.format(balance),
                style: GoogleFonts.manrope(
                  color: kText,
                  fontSize: 32,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.9,
                  height: 1.1,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Container(height: 1, color: const Color(0xFFDCEAF3)),
            const SizedBox(height: 12),
            const Row(children: [
              Icon(Icons.account_balance_wallet_outlined,
                  size: 15, color: kSub),
              SizedBox(width: 7),
              Expanded(
                child: Text(
                  'Saldo dari seluruh transaksi yang tercatat',
                  style: TextStyle(color: kSub, fontSize: 11, height: 1.35),
                ),
              ),
            ]),
          ]),
          padding: const EdgeInsets.all(20),
          background: const Color(0xFFF2F9FE),
          borderColor: const Color(0xFFDCEFFA),
        ),

        const SizedBox(height: 14),
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
              child: miniStat(
                  'Pemasukan', inc, kIncome, Icons.south_west_rounded)),
          const SizedBox(width: 12),
          Expanded(
              child: miniStat(
                  'Pengeluaran', ex, kExpense, Icons.north_east_rounded)),
        ]),
        const SizedBox(height: 14),

        cardBox(
          Row(children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: const Color(0xFFEAF6FD),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.calendar_today_outlined,
                  color: kDark, size: 18),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Text(
                'Pengeluaran hari ini',
                style: TextStyle(
                    fontSize: 13, color: kSub, fontWeight: FontWeight.w500),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                rp.format(today),
                textAlign: TextAlign.end,
                style: GoogleFonts.manrope(
                  fontWeight: FontWeight.w800,
                  color: kText,
                  fontSize: 14,
                ),
              ),
            ),
          ]),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        ),

        const SizedBox(height: 26),
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Expanded(
            child: Text(
              'Transaksi terbaru',
              style: GoogleFonts.manrope(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: kText,
                letterSpacing: -0.35,
              ),
            ),
          ),
          TextButton(
            onPressed: onSeeAll,
            style: TextButton.styleFrom(
              foregroundColor: kDark,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: const Text(
              'Lihat semua',
              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        if (txs.isEmpty)
          cardBox(const EmptyState(
            'Belum ada transaksi.\nTekan tombol + untuk mencatat transaksi pertama Anda.',
          ))
        else
          cardBox(
            Column(children: [
              for (var i = 0; i < txs.take(5).length; i++) ...[
                TxTile(txs[i], () => onTap(txs[i])),
                if (i != txs.take(5).length - 1)
                  const Divider(
                      height: 1, indent: 54, color: Color(0xFFEEF2F6)),
              ],
            ]),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          ),
      ],
    );
  }
}

// ============================================================
// TRANSAKSI (riwayat + catatan harian + filter)
// ============================================================
class TransactionsPage extends StatefulWidget {
  final List<Tx> txs;
  final void Function(Tx) onTap;
  const TransactionsPage({
    super.key,
    required this.txs,
    required this.onTap,
  });
  @override
  State<TransactionsPage> createState() => _TransactionsPageState();
}

class _TransactionsPageState extends State<TransactionsPage> {
  int _f = 0; // 0 semua, 1 pemasukan, 2 pengeluaran

  @override
  Widget build(BuildContext context) {
    final list =
        widget.txs.where((t) => _f == 0 || (_f == 1) == t.isIncome).toList();
    final days = <DateTime, List<Tx>>{};
    for (final t in list) {
      days.putIfAbsent(dOnly(t.at), () => []).add(t);
    }
    const names = ['Semua', 'Pemasukan', 'Pengeluaran'];
    final filteredIncome = sum(incOnly(list));
    final filteredExpense = sum(expOnly(list));
    return ListView(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 108),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: Text('Transaksi', style: pageTitleStyle())),
            ],
          ),
          const SizedBox(height: 5),
          const Text('Catatan keuangan Anda', style: sub),
          const SizedBox(height: 16),
          cardBox(
              Row(children: [
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      const Text('Jumlah catatan', style: sub),
                      const SizedBox(height: 4),
                      Text('${list.length} transaksi',
                          style: amountStyle(fontSize: 17)),
                    ])),
                Container(width: 1, height: 38, color: const Color(0xFFE8EEF4)),
                const SizedBox(width: 14),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(
                          _f == 1
                              ? 'Total masuk'
                              : _f == 2
                                  ? 'Total keluar'
                                  : 'Arus bersih',
                          style: sub),
                      const SizedBox(height: 4),
                      FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(
                            rp.format(_f == 1
                                ? filteredIncome
                                : _f == 2
                                    ? filteredExpense
                                    : filteredIncome - filteredExpense),
                            style: amountStyle(
                              fontSize: 16,
                              color: _f == 2
                                  ? kExpense
                                  : _f == 1
                                      ? kIncome
                                      : kText,
                            ),
                          )),
                    ])),
              ]),
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 15)),
          const SizedBox(height: 15),
          SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (var i = 0; i < 3; i++) ...[
                  ChoiceChip(
                    label: Text(names[i]),
                    selected: _f == i,
                    onSelected: (_) => setState(() => _f = i),
                    showCheckmark: false,
                    selectedColor: kSoftBlue,
                    backgroundColor: Colors.white,
                    side:
                        BorderSide(color: _f == i ? kSoftBlueBorder : kBorder),
                    labelStyle: TextStyle(
                        fontSize: 13,
                        fontWeight: _f == i ? FontWeight.w700 : FontWeight.w500,
                        color: _f == i ? kDark : kSub),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  if (i < 2) const SizedBox(width: 8),
                ],
              ])),
          const SizedBox(height: 7),
          if (list.isEmpty)
            const EmptyState(
                'Belum ada transaksi di sini.\nTekan tombol + untuk mulai mencatat.'),
          for (final e in days.entries) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 8),
              child: Row(children: [
                Expanded(
                    child: Text(DateFormat('EEEE, d MMM y').format(e.key),
                        style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            color: kText,
                            fontSize: 13))),
                if (sum(expOnly(e.value)) > 0)
                  Text('− ${rp.format(sum(expOnly(e.value)))}',
                      style: const TextStyle(
                          color: kExpense,
                          fontSize: 12,
                          fontWeight: FontWeight.w600)),
              ]),
            ),
            cardBox(
                Column(children: [
                  for (final t in e.value) TxTile(t, () => widget.onTap(t))
                ]),
                padding: const EdgeInsets.symmetric(vertical: 6)),
          ],
        ]);
  }
}

// ============================================================
// REKAP (mingguan & bulanan)
// ============================================================
class RecapPage extends StatelessWidget {
  final List<Tx> txs;
  const RecapPage({super.key, required this.txs});
  @override
  Widget build(BuildContext context) => DefaultTabController(
        length: 2,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
            child: Align(
                alignment: Alignment.centerLeft,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Rekap', style: pageTitleStyle()),
                      const SizedBox(height: 4),
                      const Text('Pahami pola pengeluaran Anda', style: sub),
                    ])),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                  color: const Color(0xFFF0F5F9),
                  borderRadius: BorderRadius.circular(14)),
              child: TabBar(
                tabs: const [Tab(text: 'Mingguan'), Tab(text: 'Bulanan')],
                indicator: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(11),
                    boxShadow: const [
                      BoxShadow(
                          color: Color(0x0A0F172A),
                          blurRadius: 5,
                          offset: Offset(0, 1))
                    ]),
                indicatorSize: TabBarIndicatorSize.tab,
                dividerColor: Colors.transparent,
                labelColor: kDark,
                unselectedLabelColor: kSub,
                labelStyle:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                unselectedLabelStyle:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
              ),
            ),
          ),
          Expanded(
              child:
                  TabBarView(children: [WeeklyRecap(txs), MonthlyRecap(txs)])),
        ]),
      );
}

class WeeklyRecap extends StatefulWidget {
  final List<Tx> txs;
  const WeeklyRecap(this.txs, {super.key});
  @override
  State<WeeklyRecap> createState() => _WeeklyRecapState();
}

class _WeeklyRecapState extends State<WeeklyRecap> {
  DateTime _start = _monday(DateTime.now());
  static DateTime _monday(DateTime d) =>
      DateTime(d.year, d.month, d.day - (d.weekday - 1)); // Senin–Minggu

  void _shift(int w) => setState(
      () => _start = DateTime(_start.year, _start.month, _start.day + 7 * w));

  @override
  Widget build(BuildContext context) {
    final end = DateTime(_start.year, _start.month, _start.day + 7);
    final prevStart = DateTime(_start.year, _start.month, _start.day - 7);
    final week = rangeExp(widget.txs, _start, end);
    final prev = rangeExp(widget.txs, prevStart, _start);
    final per = List.generate(7, (i) {
      final d = DateTime(_start.year, _start.month, _start.day + i);
      return sum(week.where((t) => sameDay(t.at, d)));
    });
    final total = sum(week);
    final cats = byCat(week).entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final label =
        '${DateFormat('d MMM').format(_start)} – ${DateFormat('d MMM y').format(DateTime(_start.year, _start.month, _start.day + 6))}';
    return ListView(padding: const EdgeInsets.all(20), children: [
      PeriodNav(label, () => _shift(-1), () => _shift(1)),
      const SizedBox(height: 8),
      cardBox(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Total pengeluaran minggu ini', style: sub),
        const SizedBox(height: 4),
        Text(rp.format(total),
            style: amountStyle(fontSize: 28, color: kExpense)),
        const SizedBox(height: 8),
        compare(total, sum(prev), 'minggu'),
      ])),
      const SizedBox(height: 14),
      cardBox(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Pengeluaran per hari', style: sectionTitleStyle()),
        const SizedBox(height: 12),
        SpendChart(
            per, const ['Sen', 'Sel', 'Rab', 'Kam', 'Jum', 'Sab', 'Min']),
        const Divider(height: 24),
        statRow('Rata-rata harian', rp.format((total / 7).round())),
        statRow(
            'Kategori terbesar',
            cats.isEmpty
                ? '-'
                : '${cats.first.key} (${rp.format(cats.first.value)})'),
      ])),
      const SizedBox(height: 14),
      cardBox(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Berdasarkan kategori', style: sectionTitleStyle()),
        const SizedBox(height: 12),
        CategoryBreakdown(week),
      ])),
    ]);
  }
}

class MonthlyRecap extends StatefulWidget {
  final List<Tx> txs;
  const MonthlyRecap(this.txs, {super.key});
  @override
  State<MonthlyRecap> createState() => _MonthlyRecapState();
}

class _MonthlyRecapState extends State<MonthlyRecap> {
  DateTime _m = DateTime(DateTime.now().year, DateTime.now().month);

  void _shift(int n) => setState(() => _m = DateTime(_m.year, _m.month + n));

  @override
  Widget build(BuildContext context) {
    final next = DateTime(_m.year, _m.month + 1);
    final prevM = DateTime(_m.year, _m.month - 1);
    final inMonth = widget.txs
        .where((t) => !t.at.isBefore(_m) && t.at.isBefore(next))
        .toList();
    final inc = sum(incOnly(inMonth));
    final exps = expOnly(inMonth);
    final ex = sum(exps);
    final diff = inc - ex;
    final days = DateTime(_m.year, _m.month + 1, 0).day;
    final per =
        List.generate(days, (i) => sum(exps.where((t) => t.at.day == i + 1)));
    final labels = List.generate(
        days, (i) => (i == 0 || (i + 1) % 5 == 0) ? '${i + 1}' : '');
    return ListView(padding: const EdgeInsets.all(20), children: [
      PeriodNav(
          DateFormat('MMMM y').format(_m), () => _shift(-1), () => _shift(1)),
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
            child: miniStat('Pemasukan', inc, kIncome, Icons.arrow_downward)),
        const SizedBox(width: 12),
        Expanded(
            child: miniStat('Pengeluaran', ex, kExpense, Icons.arrow_upward)),
      ]),
      const SizedBox(height: 14),
      cardBox(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        statRow('Selisih (pemasukan − pengeluaran)', rp.format(diff),
            color: diff >= 0 ? kIncome : kExpense),
        const SizedBox(height: 6),
        compare(ex, sum(rangeExp(widget.txs, prevM, _m)), 'bulan'),
      ])),
      const SizedBox(height: 14),
      cardBox(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Pengeluaran per hari', style: sectionTitleStyle()),
        const SizedBox(height: 12),
        SpendChart(per, labels),
      ])),
      const SizedBox(height: 14),
      cardBox(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Berdasarkan kategori', style: sectionTitleStyle()),
        const SizedBox(height: 12),
        CategoryBreakdown(exps),
      ])),
    ]);
  }
}

// ============================================================
// FORMULIR TRANSAKSI (tambah & edit)
// ============================================================
class TxForm extends StatefulWidget {
  final Tx? existing;
  const TxForm({super.key, this.existing});
  @override
  State<TxForm> createState() => _TxFormState();
}

class _TxFormState extends State<TxForm> {
  final _key = GlobalKey<FormState>();
  late bool _income;
  late String _cat;
  late DateTime _date;
  late TimeOfDay _time;
  late final TextEditingController _amount, _custom, _note;

  List<String> get _cats => _income ? incomeCats : expenseCats;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _income = e?.isIncome ?? false;
    _cat = e?.category ?? expenseCats.first;
    _date = e == null ? dOnly(DateTime.now()) : dOnly(e.at);
    _time = e == null ? TimeOfDay.now() : TimeOfDay.fromDateTime(e.at);
    _amount = TextEditingController(
        text: e == null ? '' : formatNominalInput(e.amount.toString()));
    _custom = TextEditingController(text: e?.custom ?? '');
    _note = TextEditingController(text: e?.note ?? '');
  }

  @override
  void dispose() {
    _amount.dispose();
    _custom.dispose();
    _note.dispose();
    super.dispose();
  }

  InputDecoration _deco(String label,
          {String? prefix, bool showLabel = true}) =>
      InputDecoration(
        labelText: showLabel ? label : null,
        prefixText: prefix,
        filled: true,
        fillColor: Colors.white,
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: kBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: kBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: kPrimary, width: 1.4),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: kExpense),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: kExpense, width: 1.4),
        ),
        labelStyle: const TextStyle(color: kSub, fontSize: 14),
        hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 14),
        prefixStyle: const TextStyle(color: kText, fontWeight: FontWeight.w600),
      );

  InputDecoration _amountDecoration() => InputDecoration(
        prefixText: 'Rp ',
        hintText: 'Contoh: 150.000',
        filled: true,
        fillColor: const Color(0xFFF2F9FE),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 18, vertical: 21),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: kSoftBlueBorder, width: 1.2),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: kSoftBlueBorder, width: 1.2),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: kDark, width: 1.7),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: kExpense, width: 1.1),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: kExpense, width: 1.5),
        ),
        hintStyle:
            GoogleFonts.inter(color: const Color(0xFF94A3B8), fontSize: 15),
        prefixStyle: GoogleFonts.inter(
            color: kSub, fontSize: 16, fontWeight: FontWeight.w700),
        errorStyle: GoogleFonts.inter(fontSize: 12),
      );

  Future<void> _pickDate() async {
    final d = await showDatePicker(
        context: context,
        initialDate: _date,
        firstDate: DateTime(2000),
        lastDate: DateTime(2100));
    if (d != null) setState(() => _date = d);
  }

  Future<void> _pickTime() async {
    final t = await showTimePicker(context: context, initialTime: _time);
    if (t != null) setState(() => _time = t);
  }

  Future<void> _save() async {
    if (!_key.currentState!.validate()) return;
    final t = Tx(
      id: widget.existing?.id,
      isIncome: _income,
      amount: int.parse(_amount.text.replaceAll('.', '')),
      category: _cat,
      custom: _cat == 'Lainnya' ? _custom.text.trim() : '',
      note: _note.text.trim(),
      at: DateTime(
          _date.year, _date.month, _date.day, _time.hour, _time.minute),
    );
    if (widget.existing == null) {
      await Db.insert(t);
    } else {
      await Db.update(t);
    }
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: Text(
              widget.existing == null ? 'Tambah Transaksi' : 'Edit Transaksi')),
      body: Form(
        key: _key,
        child: ListView(padding: const EdgeInsets.all(20), children: [
          SegmentedButton<bool>(
            style: ButtonStyle(
              foregroundColor: WidgetStateProperty.resolveWith<Color>(
                (states) =>
                    states.contains(WidgetState.selected) ? kDark : kSub,
              ),
              backgroundColor: WidgetStateProperty.resolveWith<Color>(
                (states) => states.contains(WidgetState.selected)
                    ? kSoftBlue
                    : Colors.white,
              ),
              side: WidgetStateProperty.all(
                  const BorderSide(color: kBorder, width: 1)),
              textStyle: WidgetStateProperty.all(
                GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              shape: WidgetStateProperty.all(
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              padding: WidgetStateProperty.all(
                const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
              ),
            ),
            segments: const [
              ButtonSegment(
                  value: false,
                  label: Text('Pengeluaran'),
                  icon: Icon(Icons.arrow_upward)),
              ButtonSegment(
                  value: true,
                  label: Text('Pemasukan'),
                  icon: Icon(Icons.arrow_downward)),
            ],
            selected: {_income},
            onSelectionChanged: (s) => setState(() {
              _income = s.first;
              _cat = _cats.first;
            }),
          ),
          const SizedBox(height: 22),
          Row(
            children: [
              Text('Nominal', style: sectionTitleStyle()),
              const Spacer(),
              Text(
                'Wajib diisi',
                style: GoogleFonts.inter(
                    fontSize: 11, color: kSub, fontWeight: FontWeight.w500),
              ),
            ],
          ),
          const SizedBox(height: 9),
          TextFormField(
            controller: _amount,
            keyboardType: TextInputType.number,
            inputFormatters: [NominalInputFormatter()],
            style: GoogleFonts.manrope(
                fontSize: 24, fontWeight: FontWeight.w800, color: kText),
            decoration: _amountDecoration(),
            validator: (v) {
              final n = int.tryParse((v ?? '').replaceAll('.', ''));
              return (n == null || n <= 0)
                  ? 'Nominal harus lebih dari 0'
                  : null;
            },
          ),
          const SizedBox(height: 22),
          Text('Kategori', style: sectionTitleStyle()),
          const SizedBox(height: 9),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final c in _cats)
              ChoiceChip(
                label: Text(c),
                selected: _cat == c,
                showCheckmark: false,
                selectedColor: kSoftBlue,
                backgroundColor: const Color(0xFFFCFDFE),
                side: BorderSide(
                  color: _cat == c ? kSoftBlueBorder : const Color(0xFFE7EDF3),
                  width: 1,
                ),
                labelStyle: GoogleFonts.inter(
                  color: _cat == c ? kDark : kSub,
                  fontSize: 13,
                  fontWeight: _cat == c ? FontWeight.w700 : FontWeight.w500,
                ),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12)),
                onSelected: (_) => setState(() => _cat = c),
              ),
          ]),
          if (_cat == 'Lainnya') ...[
            const SizedBox(height: 14),
            TextFormField(
              controller: _custom,
              textCapitalization: TextCapitalization.sentences,
              decoration: _deco('Nama kategori'),
              validator: (v) =>
                  (v == null || v.trim().isEmpty) ? 'Isi nama kategori' : null,
            ),
          ],
          const SizedBox(height: 22),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: kDark,
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: kBorder),
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  textStyle: GoogleFonts.inter(
                      fontSize: 13, fontWeight: FontWeight.w600),
                ),
                onPressed: _pickDate,
                icon: const Icon(Icons.calendar_today, size: 18),
                label: Text(DateFormat('d MMM y').format(_date)),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: kDark,
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: kBorder),
                  minimumSize: const Size(0, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  textStyle: GoogleFonts.inter(
                      fontSize: 13, fontWeight: FontWeight.w600),
                ),
                onPressed: _pickTime,
                icon: const Icon(Icons.access_time, size: 18),
                label: Text(_time.format(context)),
              ),
            ),
          ]),
          const SizedBox(height: 22),
          Row(
            children: [
              Text('Catatan', style: sectionTitleStyle()),
              const SizedBox(width: 6),
              Text(
                '(opsional)',
                style: GoogleFonts.inter(
                    fontSize: 12, color: kSub, fontWeight: FontWeight.w400),
              ),
            ],
          ),
          const SizedBox(height: 9),
          TextFormField(
            controller: _note,
            minLines: 3,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
            decoration: _deco('', showLabel: false).copyWith(
              hintText: 'Tambahkan catatan jika diperlukan...',
              fillColor: const Color(0xFFF7FAFD),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide:
                    const BorderSide(color: Color(0xFFD7E2EA), width: 1.1),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide:
                    const BorderSide(color: Color(0xFFD7E2EA), width: 1.1),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(14),
                borderSide: const BorderSide(color: kDark, width: 1.5),
              ),
            ),
          ),
          const SizedBox(height: 28),
          SizedBox(
            height: 54,
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: kDark,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
              ),
              onPressed: _save,
              child: Text('Simpan',
                  style: GoogleFonts.inter(
                      fontSize: 15, fontWeight: FontWeight.w700)),
            ),
          ),
          const SizedBox(height: 12),
        ]),
      ),
    );
  }
}
