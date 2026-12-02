import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:capstone_app/utils/input_safety.dart';
import 'package:capstone_app/utils/dayung_service_tags.dart';
import 'package:intl/intl.dart';

class AddServiceDialog extends StatefulWidget {
  final Map<String, dynamic> deathNotice;
  final int dayungUnitId;
  final VoidCallback onServiceAdded;

  const AddServiceDialog({
    super.key,
    required this.deathNotice,
    required this.dayungUnitId,
    required this.onServiceAdded,
  });

  @override
  State<AddServiceDialog> createState() => _AddServiceDialogState();
}

class _AddServiceDialogState extends State<AddServiceDialog> {
  final _formKey = GlobalKey<FormState>();
  String _serviceName = '';
  DateTime? _startTimeService;
  DateTime? _endTimeService;
  String _notes = '';
  int _required = 1;
  bool _obligated = true;
  bool _saving = false;
  bool _loadingServiceOptions = true;
  String? _serviceOptionsError;
  List<String> _serviceOptions = [];

  @override
  void initState() {
    super.initState();
    _loadServiceOptions();
  }

  Future<void> _loadServiceOptions() async {
    setState(() {
      _loadingServiceOptions = true;
      _serviceOptionsError = null;
    });

    try {
      final columns = dayungServiceTagLabels
          .map((label) => dayungServiceTagColumns[label]!)
          .join(', ');
      final rules = await Supabase.instance.client
          .from('dayung_rules')
          .select(columns)
          .eq('dayung_unit_id', widget.dayungUnitId)
          .maybeSingle();
      final options = dayungServiceTagLabels
          .where((label) => rules?[dayungServiceTagColumns[label]] == true)
          .toList();

      if (!mounted) return;
      setState(() {
        _serviceOptions = options;
        if (!_serviceOptions.contains(_serviceName)) {
          _serviceName = '';
        }
        _loadingServiceOptions = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _serviceOptionsError = 'Could not load service choices: $error';
        _loadingServiceOptions = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Material(
      color: Colors.transparent,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, bottomInset + 16),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(28),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.14),
                  blurRadius: 28,
                  offset: const Offset(0, 14),
                ),
              ],
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Center(
                      child: Container(
                        width: 52,
                        height: 5,
                        decoration: BoxDecoration(
                          color: const Color(0xFFD1D5DB),
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: const Icon(
                            Icons.playlist_add_check_circle_rounded,
                            color: Color(0xFF1E40AF),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Add Service',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  color: Color(0xFF111827),
                                  fontFamily: 'Montserrat',
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                (widget.deathNotice['deceased_full_name']
                                            ?.toString()
                                            .isNotEmpty ??
                                        false)
                                    ? widget.deathNotice['deceased_full_name']!
                                          .toString()
                                    : (widget.deathNotice['name']
                                              ?.toString()
                                              .isNotEmpty ??
                                          false)
                                    ? widget.deathNotice['name']!.toString()
                                    : 'Service schedule',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 13,
                                  color: Color(0xFF6B7280),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    DropdownButtonFormField<String>(
                      initialValue: _serviceOptions.contains(_serviceName)
                          ? _serviceName
                          : null,
                      items: _serviceOptions
                          .map(
                            (service) => DropdownMenuItem(
                              value: service,
                              child: Text(service),
                            ),
                          )
                          .toList(),
                      onChanged: _saving || _loadingServiceOptions
                          ? null
                          : (value) {
                              setState(() => _serviceName = value ?? '');
                            },
                      decoration: InputDecoration(
                        labelText: 'Type of Service',
                        hintText: 'Select a service',
                        helperText: _loadingServiceOptions
                            ? 'Loading available services...'
                            : _serviceOptionsError ??
                                  (_serviceOptions.isEmpty
                                      ? 'No services are enabled for this Dayung unit.'
                                      : null),
                        suffixIcon: _loadingServiceOptions
                            ? const Padding(
                                padding: EdgeInsets.all(12),
                                child: SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                              )
                            : _serviceOptionsError != null
                            ? IconButton(
                                tooltip: 'Retry loading services',
                                onPressed: _loadServiceOptions,
                                icon: const Icon(Icons.refresh_rounded),
                              )
                            : null,
                        prefixIcon: const Icon(Icons.design_services_rounded),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      validator: (value) => value == null || value.isEmpty
                          ? 'Select a service type.'
                          : null,
                    ),
                    const SizedBox(height: 14),
                    // Start Schedule Picker
                    InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: _saving
                          ? null
                          : () async {
                              final date = await showDatePicker(
                                context: context,
                                initialDate:
                                    _startTimeService ?? DateTime.now(),
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2100),
                              );
                              if (date == null || !context.mounted) return;
                              final time = await showTimePicker(
                                context: context,
                                initialTime: _startTimeService == null
                                    ? TimeOfDay.now()
                                    : TimeOfDay.fromDateTime(
                                        _startTimeService!,
                                      ),
                              );
                              if (time == null || !context.mounted) return;
                              setState(() {
                                _startTimeService = DateTime(
                                  date.year,
                                  date.month,
                                  date.day,
                                  time.hour,
                                  time.minute,
                                );
                              });
                            },
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          border: Border.all(color: const Color(0xFFD1D5DB)),
                          borderRadius: BorderRadius.circular(16),
                          color: const Color(0xFFF8FAFC),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: const Color(0xFFDBEAFE),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Icon(
                                Icons.schedule_rounded,
                                color: Color(0xFF1D4ED8),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Start Schedule',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF374151),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _startTimeService == null
                                        ? 'Choose start date and time'
                                        : DateFormat(
                                            'MMM d, yyyy • h:mm a',
                                          ).format(_startTimeService!),
                                    style: TextStyle(
                                      fontSize: 15,
                                      color: _startTimeService == null
                                          ? const Color(0xFF6B7280)
                                          : const Color(0xFF111827),
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.chevron_right_rounded),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    // End Schedule Picker
                    InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: _saving
                          ? null
                          : () async {
                              final date = await showDatePicker(
                                context: context,
                                initialDate:
                                    _endTimeService ??
                                    (_startTimeService ?? DateTime.now()),
                                firstDate: DateTime(2020),
                                lastDate: DateTime(2100),
                              );
                              if (date == null || !context.mounted) return;
                              final time = await showTimePicker(
                                context: context,
                                initialTime: _endTimeService == null
                                    ? TimeOfDay.now()
                                    : TimeOfDay.fromDateTime(_endTimeService!),
                              );
                              if (time == null || !context.mounted) return;
                              setState(() {
                                _endTimeService = DateTime(
                                  date.year,
                                  date.month,
                                  date.day,
                                  time.hour,
                                  time.minute,
                                );
                              });
                            },
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          border: Border.all(color: const Color(0xFFD1D5DB)),
                          borderRadius: BorderRadius.circular(16),
                          color: const Color(0xFFF8FAFC),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: const Color(0xFFDBEAFE),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Icon(
                                Icons.schedule_rounded,
                                color: Color(0xFFEF4444),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'End Schedule',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF374151),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    _endTimeService == null
                                        ? 'Choose end date and time'
                                        : DateFormat(
                                            'MMM d, yyyy • h:mm a',
                                          ).format(_endTimeService!),
                                    style: TextStyle(
                                      fontSize: 15,
                                      color: _endTimeService == null
                                          ? const Color(0xFF6B7280)
                                          : const Color(0xFF111827),
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(Icons.chevron_right_rounded),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextFormField(
                      inputFormatters: AppInputSecurity.multiLineFormatters(
                        maxLength: 300,
                      ),
                      maxLines: 3,
                      decoration: InputDecoration(
                        labelText: 'Notes',
                        hintText:
                            'Add setup details, reminders, or service notes',
                        prefixIcon: const Padding(
                          padding: EdgeInsets.only(bottom: 48),
                          child: Icon(Icons.note_alt_rounded),
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onChanged: (v) =>
                          _notes = AppInputSecurity.sanitizePlainText(
                            v,
                            allowNewLines: true,
                            maxLength: 300,
                          ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: const Color(0xFFE5E7EB)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Participation',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF111827),
                            ),
                          ),
                          const SizedBox(height: 10),
                          CheckboxListTile(
                            value: _obligated,
                            contentPadding: EdgeInsets.zero,
                            controlAffinity: ListTileControlAffinity.leading,
                            title: const Text('Obligated for all members'),
                            subtitle: const Text(
                              'Leave this on when everyone is expected to join.',
                            ),
                            onChanged: _saving
                                ? null
                                : (v) {
                                    setState(() {
                                      _obligated = v ?? true;
                                      if (_obligated) {
                                        _required = 1;
                                      }
                                    });
                                  },
                          ),
                          if (!_obligated) ...[
                            const SizedBox(height: 8),
                            TextFormField(
                              decoration: InputDecoration(
                                labelText: 'Persons Needed',
                                prefixIcon: const Icon(Icons.groups_2_rounded),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                              ),
                              keyboardType: TextInputType.number,
                              inputFormatters: AppInputSecurity.phoneFormatters(
                                maxLength: 3,
                              ),
                              onChanged: (v) =>
                                  _required = int.tryParse(v) ?? 1,
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _saving
                                ? null
                                : () => Navigator.pop(context),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(52),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            child: const Text('Cancel'),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ElevatedButton(
                            onPressed: _saving
                                ? null
                                : () async {
                                    final messenger = ScaffoldMessenger.of(
                                      context,
                                    );
                                    final navigator = Navigator.of(context);
                                    if (_formKey.currentState?.validate() !=
                                            true ||
                                        _startTimeService == null ||
                                        _endTimeService == null) {
                                      if (_startTimeService == null ||
                                          _endTimeService == null) {
                                        messenger.showSnackBar(
                                          const SnackBar(
                                            content: Text(
                                              'Please select both start and end schedule.',
                                            ),
                                          ),
                                        );
                                      }
                                      return;
                                    }

                                    final confirm = await showDialog<bool>(
                                      context: context,
                                      builder: (context) => AlertDialog(
                                        title: const Text('Confirm Save'),
                                        content: const Text(
                                          'Are you sure you want to save this service?',
                                        ),
                                        actions: [
                                          TextButton(
                                            onPressed: () => Navigator.of(
                                              context,
                                            ).pop(false),
                                            child: const Text('Cancel'),
                                          ),
                                          ElevatedButton(
                                            onPressed: () =>
                                                Navigator.of(context).pop(true),
                                            child: const Text('Confirm'),
                                          ),
                                        ],
                                      ),
                                    );
                                    if (confirm != true) return;

                                    setState(() => _saving = true);
                                    try {
                                      final sb = Supabase.instance.client;
                                      await sb.from('service_checklist').insert({
                                        'service_name':
                                            AppInputSecurity.sanitizePlainText(
                                              _serviceName,
                                              maxLength: 120,
                                            ),
                                        'start_time_service': _startTimeService!
                                            .toIso8601String(),
                                        'end_time_service': _endTimeService!
                                            .toIso8601String(),
                                        'notes':
                                            AppInputSecurity.sanitizePlainText(
                                              _notes,
                                              allowNewLines: true,
                                              maxLength: 300,
                                            ),
                                        'required': _obligated
                                            ? 'All'
                                            : _required,
                                        'userdeceased':
                                            widget.deathNotice['user_id'],
                                        'dayung_unit_id': widget.dayungUnitId,
                                        'created_at': DateTime.now()
                                            .toUtc()
                                            .toIso8601String(),
                                        'claim_id': widget.deathNotice['id'],
                                        'is_removed': false,
                                      });
                                      widget.onServiceAdded();
                                      if (!mounted) return;
                                      navigator.pop();
                                    } on PostgrestException catch (e) {
                                      messenger.showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Error: [${e.message}',
                                          ),
                                        ),
                                      );
                                    } catch (e) {
                                      messenger.showSnackBar(
                                        SnackBar(content: Text('Error: $e')),
                                      );
                                    } finally {
                                      if (mounted) {
                                        setState(() => _saving = false);
                                      }
                                    }
                                  },
                            style: ElevatedButton.styleFrom(
                              minimumSize: const Size.fromHeight(52),
                              backgroundColor: const Color(0xFF1E40AF),
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            child: _saving
                                ? const SizedBox(
                                    height: 20,
                                    width: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : const Text('Save Service'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
