// **Bearings**: every on-board bearing for a tag across the copied
// sessions, grouped by session folder, ticked into the active bearing set;
// the saved sets; and the estimate from the ticked bearings alone.
// Laid out as TriTrack's list screens: a title bar, ListTiles, one main
// action at the bottom.
import 'package:flutter/material.dart';

import '../logs/bearing_layers.dart' show BearingEstimate;
import 'bearing_sets.dart';

/// What the Bearings screen hands back: the sets as edited, and whether to
/// show the active set on the map.
typedef BearingsResult = ({BearingSetState state, bool showOnMap});

class BearingsScreen extends StatefulWidget {
  const BearingsScreen({
    super.key,
    required this.catalog,
    required this.state,
    this.initialTag,
  });

  final List<CatalogBearing> catalog;
  final BearingSetState state;
  final int? initialTag;

  @override
  State<BearingsScreen> createState() => _BearingsScreenState();
}

class _BearingsScreenState extends State<BearingsScreen> {
  late final BearingSetState _s = widget.state;
  late int? _tag = _s.active?.tag ?? widget.initialTag ?? _tags.firstOrNull;

  List<int> get _tags => ({for (final b in widget.catalog) b.tag}.toList()..sort());

  BearingSet? get _set {
    final a = _s.active;
    return a != null && a.tag == _tag ? a : null;
  }

  void _done({bool show = false}) =>
      Navigator.of(context).pop<BearingsResult>((state: _s, showOnMap: show));

  String _stamp() {
    final t = DateTime.now();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[t.month - 1]} ${t.day}';
  }

  BearingSet _newSet(String name, List<String> keys) {
    final s = BearingSet(id: _s.newId(), name: name, tag: _tag!, keys: keys);
    _s.sets.add(s);
    _s.activeId = s.id;
    return s;
  }

  void _toggle(CatalogBearing b, bool on) {
    setState(() {
      final set = _set ?? _newSet('Tag ${b.tag}, ${_stamp()}', []);
      if (on) {
        if (!set.keys.contains(b.key.id)) set.keys.add(b.key.id);
      } else {
        set.keys.remove(b.key.id);
      }
      _s.seen.add(b.key.id);
    });
  }

  Future<String?> _askName(String title, String initial) {
    final c = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: TextField(
          key: const ValueKey('bearing-set-name'),
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Name'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
          FilledButton(
            key: const ValueKey('bearing-set-name-ok'),
            onPressed: () => Navigator.of(context).pop(c.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  Future<void> _saveAsNew() async {
    final keys = [...?_set?.keys];
    final name = await _askName('Save as new set', 'Tag $_tag, ${_stamp()}');
    if (name == null || name.isEmpty) return;
    setState(() => _newSet(name, keys));
  }

  Future<void> _rename(BearingSet s) async {
    final name = await _askName('Rename set', s.name);
    if (name == null || name.isEmpty) return;
    setState(() => s.name = name);
  }

  Future<void> _newEmpty() async {
    final name = await _askName('New set for tag $_tag', 'Tag $_tag, ${_stamp()}');
    if (name == null || name.isEmpty) return;
    setState(() => _newSet(name, []));
  }

  void _activate(BearingSet s) => setState(() {
        _s.activeId = s.id;
        _tag = s.tag;
      });

  Widget _setsColumn(BuildContext context, {required bool wide}) {
    final theme = Theme.of(context);
    final tiles = [
      for (final s in _s.sets)
        ListTile(
          key: ValueKey('bearing-set-${s.id}'),
          dense: true,
          selected: s.id == _s.activeId,
          selectedTileColor: theme.colorScheme.primary.withValues(alpha: 0.10),
          leading: Icon(s.id == _s.activeId ? Icons.radio_button_checked : Icons.radio_button_off),
          title: Text(s.name, overflow: TextOverflow.ellipsis),
          subtitle: Text('Tag ${s.tag} · ${s.keys.length} bearing${s.keys.length == 1 ? '' : 's'}'
              ' · ${s.sessions} session${s.sessions == 1 ? '' : 's'}'),
          trailing: s.id == _s.activeId
              ? IconButton(
                  key: const ValueKey('bearing-set-rename'),
                  tooltip: 'Rename',
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  onPressed: () => _rename(s),
                )
              : null,
          onTap: () => _activate(s),
        ),
      ListTile(
        key: const ValueKey('bearing-set-new'),
        dense: true,
        leading: const Icon(Icons.add),
        title: const Text('New set'),
        onTap: _tag == null ? null : _newEmpty,
      ),
    ];
    if (wide) {
      return SizedBox(
        width: 280,
        child: ListView(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text('Bearing sets', style: theme.textTheme.titleSmall),
          ),
          ...tiles,
        ]),
      );
    }
    return ExpansionTile(
      key: const ValueKey('bearing-sets-narrow'),
      title: Text(_s.active == null ? 'Bearing sets' : 'Set: ${_s.active!.name}'),
      children: tiles,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = TextStyle(color: theme.colorScheme.onSurfaceVariant);
    final mine = [for (final b in widget.catalog) if (b.tag == _tag) b];
    final groups = BearingCatalog.byFolder(mine);
    final set = _set;
    final ticked = set == null ? <String>{} : set.keys.toSet();
    final missing = set?.resolve(widget.catalog).missing ?? const <String>[];
    final usable = [
      for (final b in mine)
        if (ticked.contains(b.key.id) && b.bearing.hasBearing) b.bearing,
    ];
    final est = usable.length >= 2 && _tag != null ? BearingEstimate.of(_tag!, usable) : null;
    final wide = MediaQuery.sizeOf(context).width >= 820;

    final list = ListView(
      key: const ValueKey('bearings-list'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Row(children: [
            const Text('Tag'),
            const SizedBox(width: 12),
            DropdownButton<int>(
              key: const ValueKey('bearings-tag'),
              value: _tag,
              items: [
                for (final t in _tags)
                  DropdownMenuItem(
                    value: t,
                    child: Text('Tag $t · '
                        '${widget.catalog.where((b) => b.tag == t).length} bearings'),
                  ),
              ],
              onChanged: (t) => setState(() => _tag = t),
            ),
          ]),
        ),
        if (!wide) _setsColumn(context, wide: false),
        if (mine.isEmpty)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text('No on-board bearings in the copied sessions\' telemetry logs.'),
          ),
        if (missing.isNotEmpty)
          ListTile(
            key: const ValueKey('bearings-missing'),
            leading: Icon(Icons.warning_amber_outlined, color: theme.colorScheme.error),
            title: Text('${missing.length} bearing${missing.length == 1 ? '' : 's'} in this set '
                'not found'),
            subtitle: Text('Their session is no longer in the app: '
                '${missing.map((k) => BearingKey.parse(k)?.folder ?? k).toSet().join(', ')}. '
                'They stay in the set until you remove them.'),
          ),
        for (final e in groups.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 2),
            child: Text(e.key, style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w700)),
          ),
          for (final b in e.value)
            CheckboxListTile(
              key: ValueKey('bearing-row-${b.key.id}'),
              dense: true,
              value: ticked.contains(b.key.id),
              onChanged: b.bearing.hasBearing ? (v) => _toggle(b, v ?? false) : null,
              title: Text(b.bearing.bearingDeg.isFinite
                  ? '${b.bearing.bearingDeg.toStringAsFixed(1)}°  ·  ${_clock(b.bearing.utc)}'
                  : 'Heard, no bearing  ·  ${_clock(b.bearing.utc)}'),
              subtitle: Text(
                [
                  if (b.bearing.position != null)
                    '${b.bearing.position!.lat.toStringAsFixed(5)}, ${b.bearing.position!.lon.toStringAsFixed(5)}',
                  b.rotationFile ?? 'no rotation file',
                  'Tag ${b.tag}',
                  'R² ${b.bearing.rSquared.toStringAsFixed(2)}',
                ].join(' · '),
                style: muted,
              ),
            ),
        ],
        const SizedBox(height: 12),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Bearings'),
        leading: BackButton(onPressed: _done),
      ),
      body: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _done();
        },
        child: wide
            ? Row(children: [
                _setsColumn(context, wide: true),
                const VerticalDivider(width: 1),
                Expanded(child: list),
              ])
            : list,
      ),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.fromLTRB(16, 6, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              key: const ValueKey('bearings-footer'),
              [
                '${ticked.length} bearing${ticked.length == 1 ? '' : 's'} in '
                    '${set == null ? 'no set' : '"${set.name}"'}',
                if (est?.position != null)
                  'estimate ${est!.position!.latitude.toStringAsFixed(6)}, '
                      '${est.position!.longitude.toStringAsFixed(6)}'
                      '${est.hasEllipse ? ', 95% ellipse ${est.result.ellipseSemiMajorMeters!.round()} × ${est.result.ellipseSemiMinorMeters!.round()} m' : ''}',
                if (est != null && est.position == null) 'no estimate: the bearings do not cross',
                if (usable.length == 1) 'one bearing: tick another for an estimate',
              ].join(' · '),
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 6),
            Row(children: [
              Expanded(
                child: SizedBox(
                  height: 46,
                  child: OutlinedButton(
                    key: const ValueKey('bearings-save-new'),
                    onPressed: _tag == null ? null : _saveAsNew,
                    child: const Text('Save as new set…'),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: SizedBox(
                  height: 46,
                  child: FilledButton(
                    key: const ValueKey('bearings-show'),
                    onPressed: () => _done(show: true),
                    child: const Text('Show on map'),
                  ),
                ),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

String _two(int v) => v.toString().padLeft(2, '0');

String _clock(DateTime utc) {
  final t = utc.toLocal();
  return '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';
}

/// A short line for the map's set strip.
String setSummary(BearingSet s, List<CatalogBearing> catalog) {
  final r = s.resolve(catalog);
  final n = s.keys.length;
  return '${s.name} · $n bearing${n == 1 ? '' : 's'} · ${s.sessions} session${s.sessions == 1 ? '' : 's'}'
      '${r.missing.isEmpty ? '' : ' · ${r.missing.length} missing'}';
}
