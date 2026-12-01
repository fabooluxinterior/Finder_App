import 'package:flutter/material.dart';

// Colours that read well on BOTH the dark and the light look. Surfaces and text come from the theme (see [adminTheme]).
const accent = Color(0xFFFF5A3D);
const okGreen = Color(0xFF2EBD7E);
const warnAmber = Color(0xFFE5A53A);
const dangerRed = Color(0xFFFF5468);
const infoBlue = Color(0xFF5AA2FF);
const muted = Color(0xFF8A8A93);
const hair = Color(0x338A8A93);

// Dark values, kept for the few places that still name them directly.
const bg = Color(0xFF0B0B0C);
const surface = Color(0xFF171719);

/// Light / dark / follow the phone. Changed from the menu.
final themeMode = ValueNotifier<ThemeMode>(ThemeMode.system);

class _Palette {
  const _Palette({
    required this.bg,
    required this.panel,
    required this.card,
    required this.card2,
    required this.line,
    required this.fg,
    required this.mut,
    required this.acc,
  });
  final Color bg, panel, card, card2, line, fg, mut, acc;
}

const _darkP = _Palette(
  bg: Color(0xFF0B0B0C),
  panel: Color(0xFF131315),
  card: Color(0xFF171719),
  card2: Color(0xFF1D1D20),
  line: Color(0xFF26262A),
  fg: Color(0xFFF3F3F4),
  mut: Color(0xFF8F8F98),
  acc: Color(0xFFFF5A3D),
);
const _lightP = _Palette(
  bg: Color(0xFFF6F6F4),
  panel: Color(0xFFFFFFFF),
  card: Color(0xFFFFFFFF),
  card2: Color(0xFFF1F1EF),
  line: Color(0xFFE4E4E0),
  fg: Color(0xFF111113),
  mut: Color(0xFF62626B),
  acc: Color(0xFFF24122),
);

/// Surfaces for the current look (use these instead of fixed colours in new code).
extension AdminColors on BuildContext {
  bool get isDark => Theme.of(this).brightness == Brightness.dark;
  Color get panelColor => isDark ? _darkP.panel : _lightP.panel;
  Color get cardColor => isDark ? _darkP.card : _lightP.card;
  Color get card2Color => isDark ? _darkP.card2 : _lightP.card2;
  Color get lineColor => isDark ? _darkP.line : _lightP.line;
  Color get inkColor => isDark ? _darkP.fg : _lightP.fg;
  Color get mutedColor => isDark ? _darkP.mut : _lightP.mut;
  Color get pageColor => isDark ? _darkP.bg : _lightP.bg;
}

ThemeData adminTheme([Brightness brightness = Brightness.dark]) {
  final p = brightness == Brightness.dark ? _darkP : _lightP;
  final scheme = ColorScheme.fromSeed(
    seedColor: p.acc,
    brightness: brightness,
    surface: p.card,
    primary: p.acc,
    onSurface: p.fg,
  ).copyWith(surfaceContainerHighest: p.card2, outline: p.line, outlineVariant: p.line);
  final radius10 = BorderRadius.circular(10);
  final btnShape = RoundedRectangleBorder(borderRadius: radius10);
  OutlineInputBorder border(Color c, [double w = 1]) => OutlineInputBorder(
    borderRadius: radius10,
    borderSide: BorderSide(color: c, width: w),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    fontFamily: 'Geist',
    colorScheme: scheme,
    scaffoldBackgroundColor: p.bg,
    canvasColor: p.panel,
    dividerColor: p.line,
    cardTheme: CardThemeData(
      color: p.card,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: p.line),
      ),
    ),
    dividerTheme: DividerThemeData(color: p.line, space: 1, thickness: 1),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: p.card2,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      border: border(p.line),
      enabledBorder: border(p.line),
      focusedBorder: border(p.acc, 1.5),
      hintStyle: TextStyle(color: p.mut),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.acc,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 40),
        shape: btnShape,
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.fg,
        minimumSize: const Size(0, 40),
        side: BorderSide(color: p.line),
        shape: btnShape,
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: p.fg,
        minimumSize: const Size(0, 40),
        shape: btnShape,
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.panel,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: p.line),
      ),
    ),
    drawerTheme: DrawerThemeData(backgroundColor: p.panel, surfaceTintColor: Colors.transparent),
    popupMenuTheme: PopupMenuThemeData(
      color: p.panel,
      shape: RoundedRectangleBorder(borderRadius: radius10),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.fg,
      contentTextStyle: TextStyle(color: p.bg),
      shape: RoundedRectangleBorder(borderRadius: radius10),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: p.mut,
      selectedColor: p.acc,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: p.card2,
      side: BorderSide(color: p.line),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(99)),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: p.acc,
        selectedForegroundColor: Colors.white,
        side: BorderSide(color: p.line),
        textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.all(Colors.white),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? p.acc : p.line),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    appBarTheme: AppBarTheme(backgroundColor: p.panel, surfaceTintColor: Colors.transparent, elevation: 0),
  );
}

String fmtDate(DateTime? d) {
  if (d == null) return '—';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

/// Page scaffold: title, optional actions, scrollable body, max width. Spacing and header follow the redesign.
class PageFrame extends StatelessWidget {
  const PageFrame({super.key, required this.title, this.subtitle, this.actions = const [], required this.children});
  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return ListView(
      padding: EdgeInsets.fromLTRB(narrow ? 14 : 22, narrow ? 16 : 22, narrow ? 14 : 22, 56),
      children: [
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  runSpacing: 10,
                  spacing: 10,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.3)),
                          if (subtitle != null) ...[
                            const SizedBox(height: 3),
                            Text(subtitle!, style: TextStyle(color: context.mutedColor, fontSize: 13.5, height: 1.4)),
                          ],
                        ],
                      ),
                    ),
                    if (actions.isNotEmpty) Wrap(spacing: 8, runSpacing: 8, children: actions),
                  ],
                ),
                const SizedBox(height: 16),
                ...children,
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class SectionCard extends StatelessWidget {
  const SectionCard({super.key, required this.title, this.trailing, this.subtitle, required this.child});
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 14),
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(subtitle!, style: TextStyle(color: context.mutedColor, fontSize: 12.5, height: 1.4)),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) Flexible(child: trailing!),
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    ),
  );
}

/// A number with its label (a counter). Tappable when [onTap] is given.
class StatTile extends StatelessWidget {
  const StatTile({super.key, required this.label, required this.value, this.color, this.hint, this.onTap, this.icon});
  final String label;
  final String value;
  final String? hint;
  final Color? color;
  final VoidCallback? onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final box = Container(
      constraints: const BoxConstraints(minWidth: 130),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: context.cardColor,
        border: Border.all(color: context.lineColor),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[Icon(icon, size: 15, color: context.mutedColor), const SizedBox(width: 6)],
              Flexible(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: context.mutedColor, fontSize: 12.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
          if (hint != null) Text(hint!, style: TextStyle(color: context.mutedColor, fontSize: 11.5)),
        ],
      ),
    );
    return onTap == null ? box : InkWell(onTap: onTap, borderRadius: BorderRadius.circular(14), child: box);
  }
}

/// Counters laid out in equal columns: 2 on phones, 3 on tablets, 4 or more on desktop.
class TileGrid extends StatelessWidget {
  const TileGrid({super.key, required this.children, this.maxColumns = 4});
  final List<Widget> children;
  final int maxColumns;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final w = box.maxWidth;
      final cols = (w < 560 ? 2 : (w < 900 ? 3 : maxColumns)).clamp(1, maxColumns);
      const gap = 10.0;
      final each = (w - gap * (cols - 1)) / cols;
      return Wrap(
        spacing: gap,
        runSpacing: gap,
        children: [for (final c in children) SizedBox(width: each, child: c)],
      );
    },
  );
}

/// Cards in equal columns: as many as fit with [minWidth] each (1 on a phone, 2 on a tablet, 3 on desktop).
class CardGrid extends StatelessWidget {
  const CardGrid({super.key, required this.children, this.minWidth = 330});
  final List<Widget> children;
  final double minWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      const gap = 14.0;
      final cols = ((box.maxWidth + gap) / (minWidth + gap)).floor().clamp(1, 4);
      final each = (box.maxWidth - gap * (cols - 1)) / cols;
      return Wrap(
        spacing: gap,
        children: [for (final c in children) SizedBox(width: each, child: c)],
      );
    },
  );
}

class StatusChip extends StatelessWidget {
  const StatusChip(this.text, {super.key, required this.color, this.icon});
  final String text;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
    decoration: BoxDecoration(color: color.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(99)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 14, color: color), const SizedBox(width: 5)],
        Flexible(
          child: Text(
            text,
            overflow: TextOverflow.ellipsis,
            softWrap: false,
            style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
      ],
    ),
  );
}

/// Daily bars with a faint grid, the newest day highlighted and a total in the corner. Tap or hover a bar for its value.
class BarChartCard extends StatelessWidget {
  const BarChartCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.days,
    required this.values,
    this.color = accent,
  });
  final String title, subtitle;
  final List<DateTime> days;
  final List<int> values;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final total = values.fold<int>(0, (a, b) => a + b);
    final peak = values.isEmpty ? 0 : values.reduce((a, b) => a > b ? a : b);
    String d(DateTime x) =>
        '${x.day} ${const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][x.month - 1]}';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                      Text(subtitle, style: TextStyle(color: context.mutedColor, fontSize: 12.5)),
                    ],
                  ),
                ),
                Text(
                  '$total',
                  style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700, color: color),
                ),
              ],
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 110,
              child: LayoutBuilder(
                builder: (context, box) {
                  final n = values.length;
                  final gap = 4.0;
                  final w = n == 0 ? 0.0 : (box.maxWidth - gap * (n - 1)) / n;
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var i = 0; i < n; i++) ...[
                        if (i > 0) SizedBox(width: gap),
                        Tooltip(
                          message: '${d(days[i])}: ${values[i]}',
                          child: Container(
                            width: w,
                            height: peak == 0 ? 3 : (3 + (104 * values[i] / peak)),
                            decoration: BoxDecoration(
                              color: color.withValues(alpha: i == n - 1 ? 1 : 0.55),
                              borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                            ),
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 12,
              children: [
                Text(
                  days.isEmpty ? '' : '${d(days.first)} to today',
                  style: TextStyle(color: context.mutedColor, fontSize: 11.5),
                ),
                Text('Highest day: $peak', style: TextStyle(color: context.mutedColor, fontSize: 11.5)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A compact dropdown for filter bars (fits narrow screens).
class FilterDrop extends StatelessWidget {
  const FilterDrop({super.key, required this.value, required this.items, required this.onChanged});
  final String value;
  final Map<String, String> items;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 230),
    child: DropdownButtonHideUnderline(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          border: Border.all(color: hair),
          borderRadius: BorderRadius.circular(8),
        ),
        child: DropdownButton<String>(
          isExpanded: true,
          value: value,
          borderRadius: BorderRadius.circular(12),
          items: [
            for (final e in items.entries)
              DropdownMenuItem(
                value: e.key,
                child: Text(e.value, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    ),
  );
}

/// One column of an [AdminTable].
class Col {
  const Col(this.label, {this.flex = 1, this.tablet = true});
  final String label;
  final int flex;

  /// Shown on tablets too (columns marked false only appear on wide desktop screens).
  final bool tablet;
}

/// A list shown as a table on wide screens and as stacked cards on phones. Every cell is a widget, so rows can hold avatars,
/// chips and buttons. The first cell is the row's title on narrow screens.
class AdminTable extends StatelessWidget {
  const AdminTable({
    super.key,
    required this.columns,
    required this.rows,
    this.footer,
    this.onTapRow,
    this.empty = 'Nothing here yet.',
  });
  final List<Col> columns;
  final List<List<Widget>> rows;
  final Widget? footer;
  final void Function(int index)? onTapRow;
  final String empty;

  @override
  Widget build(BuildContext context) {
    final line = context.lineColor;
    final muted2 = context.mutedColor;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= 760;
          final desktop = box.maxWidth >= 980;
          final shown = [
            for (var i = 0; i < columns.length; i++)
              if (desktop || columns[i].tablet || i == 0 || i == columns.length - 1) i,
          ];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (rows.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: Text(empty, style: TextStyle(color: muted2)),
                ),
              if (wide && rows.isNotEmpty)
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 11, 16, 9),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: line)),
                  ),
                  child: Row(
                    children: [
                      for (final i in shown)
                        Expanded(
                          flex: columns[i].flex,
                          child: Text(
                            columns[i].label.toUpperCase(),
                            style: TextStyle(color: muted2, fontSize: 11, letterSpacing: 0.8, fontWeight: FontWeight.w600),
                          ),
                        ),
                    ],
                  ),
                ),
              for (final (r, cells) in rows.indexed) ...[
                if (r > 0 || (!wide && false)) Divider(height: 1, color: line),
                InkWell(
                  onTap: onTapRow == null ? null : () => onTapRow!(r),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16, vertical: wide ? 11 : 13),
                    child: wide
                        ? Row(
                            children: [
                              for (final i in shown)
                                Expanded(
                                  flex: columns[i].flex,
                                  child: Align(alignment: Alignment.centerLeft, child: cells[i]),
                                ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              cells.first,
                              if (cells.length > 2) ...[
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 18,
                                  runSpacing: 8,
                                  children: [
                                    for (var i = 1; i < cells.length - 1; i++)
                                      Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            columns[i].label.toUpperCase(),
                                            style: TextStyle(
                                              color: muted2,
                                              fontSize: 10.5,
                                              letterSpacing: 0.6,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          cells[i],
                                        ],
                                      ),
                                  ],
                                ),
                              ],
                              if (cells.length > 1) ...[
                                const SizedBox(height: 10),
                                Align(alignment: Alignment.centerLeft, child: cells.last),
                              ],
                            ],
                          ),
                  ),
                ),
              ],
              if (footer != null) ...[
                Divider(height: 1, color: line),
                Padding(padding: const EdgeInsets.all(12), child: footer!),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// A person: round initials badge, name and a small second line.
class PersonCell extends StatelessWidget {
  const PersonCell({super.key, required this.name, this.sub, this.trailing});
  final String name;
  final String? sub;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      CircleAvatar(
        radius: 17,
        backgroundColor: accent.withValues(alpha: 0.18),
        child: Text(
          name.isEmpty ? '?' : name.trim().split(' ').map((w) => w.isEmpty ? '' : w[0]).take(2).join().toUpperCase(),
          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: accent),
        ),
      ),
      const SizedBox(width: 10),
      Flexible(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              name,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            if (sub != null)
              Text(
                sub!,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: context.mutedColor, fontSize: 12),
              ),
          ],
        ),
      ),
      ?trailing,
    ],
  );
}

/// Loads data with a spinner / error + retry.
class Loader<T> extends StatefulWidget {
  const Loader({super.key, required this.load, required this.builder});
  final Future<T> Function() load;
  final Widget Function(BuildContext context, T data, VoidCallback reload) builder;

  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  late Future<T> _f = widget.load();
  void _reload() => setState(() {
    _f = widget.load();
  });

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
    future: _f,
    builder: (context, s) {
      if (s.hasError) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            children: [
              const Icon(Icons.error_outline, color: accent, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text('${s.error}', style: const TextStyle(color: muted)),
              ),
              TextButton(onPressed: _reload, child: const Text('Retry')),
            ],
          ),
        );
      }
      if (!s.hasData) {
        return const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        );
      }
      return widget.builder(context, s.data as T, _reload);
    },
  );
}

class MessagePage extends StatelessWidget {
  const MessagePage({super.key, required this.title, required this.body, this.action, this.onAction});
  final String title;
  final String body;
  final String? action;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                body,
                textAlign: TextAlign.center,
                style: const TextStyle(color: muted, height: 1.4),
              ),
              if (action != null) ...[const SizedBox(height: 20), FilledButton(onPressed: onAction, child: Text(action!))],
            ],
          ),
        ),
      ),
    ),
  );
}

void toast(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));
