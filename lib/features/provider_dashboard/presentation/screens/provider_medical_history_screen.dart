import 'dart:async';

import 'package:dio/dio.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:med_super/core/di/core_providers.dart';
import 'package:med_super/core/theme/app_colors.dart';
import 'package:med_super/features/auth/presentation/controllers/session_provider.dart';

import '../../data/medical_history_remote.dart';
import '../../domain/entities/patient.dart';

const _labels = 'provider_dashboard.medical_history';

/// Keeps the request, cards and editor tied to the doctor that opened them.
/// No sensitive form fields live in separately mounted modal routes.
class ProviderMedicalHistoryScreen extends ConsumerWidget {
  const ProviderMedicalHistoryScreen({
    super.key,
    required this.patient,
    required this.doctorAccountId,
  });

  final Patient patient;
  final String doctorAccountId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final user = ref.watch(sessionControllerProvider).asData?.value?.user;
    final allowed = user?.isDoctor == true && user?.id == doctorAccountId;
    return Scaffold(
      appBar: AppBar(title: Text('$_labels.title'.tr())),
      backgroundColor: AppColors.surfaceApp,
      body: allowed
          ? _HistoryView(
              key: ValueKey((doctorAccountId, patient.patientId)),
              remote: MedicalHistoryRemote(
                ref.watch(dioProvider),
                patient.patientId,
              ),
              patientName: patient.patientName,
            )
          : Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  '$_labels.unavailable'.tr(),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
    );
  }
}

class _HistoryView extends StatefulWidget {
  const _HistoryView({
    super.key,
    required this.remote,
    required this.patientName,
  });

  final MedicalHistoryRemote remote;
  final String patientName;

  @override
  State<_HistoryView> createState() => _HistoryViewState();
}

class _HistoryViewState extends State<_HistoryView> {
  final _cancel = CancelToken();
  final _scroll = ScrollController();
  final _form = GlobalKey<FormState>();
  final _title = TextEditingController();
  final _notes = TextEditingController();
  List<MedicalHistoryRecord> _records = const [];
  String? _cursor;
  String? _listError;
  String? _actionError;
  bool _loading = true;
  bool _busy = false;
  bool _blocked = false;
  bool _editing = false;
  MedicalHistoryRecord? _entry;
  MedicalHistoryRecord? _pendingDelete;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _cancel.cancel();
    _scroll.dispose();
    _title.dispose();
    _notes.dispose();
    super.dispose();
  }

  int? _status(Object e) => e is DioException ? e.response?.statusCode : null;

  bool _unavailable(Object e) =>
      const {401, 403, 404, 503}.contains(_status(e));

  Future<void> _load({bool more = false}) async {
    final cursor = more ? _cursor : null;
    if (more && cursor == null) return;
    setState(() {
      _loading = true;
      _listError = null;
      if (!more) {
        _records = const [];
        _cursor = null;
      }
    });
    try {
      final page = await widget.remote.list(_cancel, cursor: cursor);
      if (!mounted) return;
      setState(() {
        final unique = {
          ...{for (final record in _records) record.id: record},
          ...{for (final record in page.records) record.id: record},
        };
        _records = unique.values.toList(growable: false);
        _cursor = page.nextCursor == cursor ? null : page.nextCursor;
        _blocked = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _blocked = _unavailable(error);
        if (_blocked) {
          _records = const [];
          _cursor = null;
          _resetEditor();
        }
        _listError = _blocked ? 'unavailable' : 'load_error';
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _resetEditor() {
    _editing = false;
    _entry = null;
    _pendingDelete = null;
    _title.clear();
    _notes.clear();
  }

  void _startEditing([MedicalHistoryRecord? record]) {
    setState(() {
      _editing = true;
      _entry = record;
      _pendingDelete = null;
      _actionError = null;
      _title.text = record?.title ?? '';
      _notes.text = record?.notes ?? '';
    });
    _goToTop();
  }

  void _goToTop() {
    if (_scroll.hasClients) {
      unawaited(
        _scroll.animateTo(
          0,
          duration: MediaQuery.disableAnimationsOf(context)
              ? const Duration(milliseconds: 1)
              : const Duration(milliseconds: 180),
          curve: Curves.easeOut,
        ),
      );
    }
  }

  Future<void> _mutate(Future<void> Function() write, String success) async {
    if (_busy || _loading || _blocked) return;
    setState(() {
      _busy = true;
      _actionError = null;
    });
    FocusScope.of(context).unfocus();
    try {
      await write();
      if (!mounted) return;
      setState(_resetEditor);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('$_labels.$success'.tr())));
    } catch (error) {
      if (!mounted) return;
      if (_status(error) == 409 || _status(error) == 404) {
        setState(_resetEditor);
        await _load();
        if (mounted && !_blocked) {
          setState(() => _actionError = 'conflict');
        }
      } else if (_unavailable(error)) {
        setState(() {
          _resetEditor();
          _records = const [];
          _cursor = null;
          _blocked = true;
          _listError = 'unavailable';
        });
      } else {
        setState(() => _actionError = 'write_error');
      }
      if (mounted) _goToTop();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    unawaited(
      _mutate(
        () => widget.remote.save(
          title: _title.text.trim(),
          notes: _notes.text.trim(),
          cancel: _cancel,
          previous: _entry,
        ),
        _entry == null ? 'added' : 'updated',
      ),
    );
  }

  Widget _editor() => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Form(
        key: _form,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              '$_labels.${_entry == null ? 'new_entry' : 'edit_entry'}'.tr(),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 14),
            TextFormField(
              key: const Key('medical-history-title'),
              controller: _title,
              enabled: !_busy,
              enableIMEPersonalizedLearning: false,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 120,
              decoration: InputDecoration(
                labelText: '$_labels.entry_title'.tr(),
                border: const OutlineInputBorder(),
              ),
              textInputAction: TextInputAction.next,
              validator: (value) => _validate(value, 120),
            ),
            const SizedBox(height: 8),
            TextFormField(
              key: const Key('medical-history-notes'),
              controller: _notes,
              enabled: !_busy,
              enableIMEPersonalizedLearning: false,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 4000,
              minLines: 3,
              maxLines: 8,
              decoration: InputDecoration(
                labelText: '$_labels.notes'.tr(),
                border: const OutlineInputBorder(),
                alignLabelWithHint: true,
              ),
              keyboardType: TextInputType.multiline,
              validator: (value) => _validate(value, 4000),
            ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 4,
              children: [
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                          _resetEditor();
                        }),
                  child: Text('$_labels.cancel'.tr()),
                ),
                FilledButton(
                  onPressed: _busy || _actionError == 'write_error'
                      ? null
                      : _save,
                  child: Text('$_labels.save'.tr()),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );

  String? _validate(String? value, int max) {
    final length = (value ?? '').trim().length;
    if (length == 0) return '$_labels.required_field'.tr();
    if (length > max) return '$_labels.too_long'.tr(args: ['$max']);
    return null;
  }

  Widget _confirmDelete(MedicalHistoryRecord record) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('$_labels.delete_prompt'.tr()),
          const SizedBox(height: 4),
          Text(record.title, style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton(
                onPressed: _busy
                    ? null
                    : () => setState(() {
                        _resetEditor();
                      }),
                child: Text('$_labels.cancel'.tr()),
              ),
              FilledButton(
                onPressed: _busy || _actionError == 'write_error'
                    ? null
                    : () => unawaited(
                        _mutate(
                          () => widget.remote.delete(record, _cancel),
                          'deleted',
                        ),
                      ),
                style: FilledButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.error,
                  foregroundColor: Theme.of(context).colorScheme.onError,
                ),
                child: Text('$_labels.confirm_delete'.tr()),
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _recordCard(MedicalHistoryRecord record) {
    final enabled =
        !_busy &&
        !_loading &&
        !_editing &&
        _pendingDelete == null &&
        _actionError != 'write_error';
    final date = MaterialLocalizations.of(context)
        .formatMediumDate(record.updatedAt.toLocal());
    return Card(
      margin: EdgeInsets.zero,
      child: ExpansionTile(
        key: ValueKey((record.id, record.version)),
        leading: const Icon(Icons.assignment_outlined),
        title: Text(record.title),
        subtitle: Text('$_labels.updated_on'.tr(args: [date])),
        childrenPadding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(record.notes),
          const SizedBox(height: 8),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 4,
            children: [
              TextButton.icon(
                onPressed: enabled ? () => _startEditing(record) : null,
                icon: const Icon(Icons.edit_outlined),
                label: Text('$_labels.edit'.tr()),
              ),
              TextButton.icon(
                onPressed: enabled
                    ? () {
                        setState(() {
                          _pendingDelete = record;
                          _actionError = null;
                        });
                        _goToTop();
                      }
                    : null,
                icon: const Icon(Icons.delete_outline),
                label: Text('$_labels.delete'.tr()),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pending = _pendingDelete;
    final error = _listError;
    final actionError = _actionError;
    return SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView(
            controller: _scroll,
            padding: const EdgeInsets.all(16),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primaryContainer,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      widget.patientName,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: theme.colorScheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.lock_outline,
                          size: 18,
                          color: theme.colorScheme.onPrimaryContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '$_labels.privacy'.tr(),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              if (_loading || _busy)
                LinearProgressIndicator(
                  semanticsLabel: '$_labels.loading'.tr(),
                ),
              if (actionError != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      '$_labels.$actionError'.tr(),
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                ),
              if (actionError == 'write_error')
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton.icon(
                    onPressed: _busy || _loading
                        ? null
                        : () {
                            setState(() {
                              _resetEditor();
                              _actionError = null;
                            });
                            unawaited(_load());
                          },
                    icon: const Icon(Icons.refresh),
                    label: Text('$_labels.review'.tr()),
                  ),
                ),
              if (_editing)
                _editor()
              else if (pending != null)
                _confirmDelete(pending)
              else if (!_loading &&
                  !_blocked &&
                  error == null &&
                  actionError != 'write_error')
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FilledButton.icon(
                    onPressed: _busy ? null : () => _startEditing(),
                    icon: const Icon(Icons.add),
                    label: Text('$_labels.new_entry'.tr()),
                  ),
                ),
              const SizedBox(height: 12),
              if (error != null) ...[
                Semantics(
                  liveRegion: true,
                  child: Text('$_labels.$error'.tr()),
                ),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: OutlinedButton.icon(
                    onPressed: _busy || _loading || _editing || pending != null
                        ? null
                        : () => unawaited(_load(more: _records.isNotEmpty)),
                    icon: const Icon(Icons.refresh),
                    label: Text('$_labels.retry'.tr()),
                  ),
                ),
              ],
              if (!_loading && error == null && _records.isEmpty && !_editing)
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      children: [
                        Icon(
                          Icons.note_add_outlined,
                          size: 32,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '$_labels.empty'.tr(),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              for (final record in _records) ...[
                _recordCard(record),
                const SizedBox(height: 8),
              ],
              if (_cursor != null && error == null)
                OutlinedButton(
                  onPressed: _loading || _busy || _editing || pending != null
                      ? null
                      : () => unawaited(_load(more: true)),
                  child: Text('$_labels.more'.tr()),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
