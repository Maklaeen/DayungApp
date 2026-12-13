import 'dart:convert';

import 'package:capstone_app/President/post_announcement.dart';
import 'package:capstone_app/SuperAdmin/superadmin_support.dart'
    show kSuperAdminBackendBaseUrl, superAdminGetJson;
import 'package:capstone_app/utils/theme_surface.dart';
import 'package:capstone_app/utils/input_safety.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

class SmsAnnouncementPage extends StatefulWidget {
  const SmsAnnouncementPage({super.key});

  @override
  State<SmsAnnouncementPage> createState() => _SmsAnnouncementPageState();
}

class _SmsAnnouncementPageState extends State<SmsAnnouncementPage> {
  final _formKey = GlobalKey<FormState>();
  final _titleController = TextEditingController();
  final _bodyController = TextEditingController();
  final _recipientSearchController = TextEditingController();
  final _manualPhoneController = TextEditingController();
  final _supabase = Supabase.instance.client;

  List<Map<String, dynamic>> _units = [];
  List<Map<String, dynamic>> _recipients = [];
  final Set<String> _selectedRecipientIds = {};
  final Set<String> _selectedPhoneNumbers = {};
  int? _unitId;
  bool _loadingUnits = true;
  bool _loadingRecipients = false;
  bool _sending = false;
  bool _loadingSmsStatus = true;
  bool _smsAllowed = false;
  bool _semaphoreConfigured = false;
  String? _smsStatusError;
  String? _sendError;
  String? _unitLoadError;
  String? _recipientLoadError;

  @override
  void initState() {
    super.initState();
    _loadUnits();
    _loadSmsStatus();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _bodyController.dispose();
    _recipientSearchController.dispose();
    _manualPhoneController.dispose();
    super.dispose();
  }

  Future<void> _loadUnits() async {
    if (mounted) {
      setState(() {
        _loadingUnits = true;
        _unitLoadError = null;
      });
    }
    try {
      final userId = _supabase.auth.currentUser?.id;
      if (userId == null) throw StateError('Please sign in again.');

      final response = await _supabase
          .from('dayung_units')
          .select('id, name')
          .eq('president_id', userId)
          .order('name');
      if (!mounted) return;
      setState(() {
        _units = List<Map<String, dynamic>>.from(response);
        _unitId = null;
        if (_units.length == 1) {
          _unitId = int.tryParse('${_units.first['id']}');
        }
      });
      if (_unitId != null) await _loadRecipients(_unitId!);
    } catch (error) {
      if (mounted) {
        setState(() => _unitLoadError = error.toString());
      }
    } finally {
      if (mounted) setState(() => _loadingUnits = false);
    }
  }

  Future<void> _loadRecipients(int unitId) async {
    if (mounted) {
      setState(() {
        _loadingRecipients = true;
        _recipients = [];
        _selectedRecipientIds.clear();
        _selectedPhoneNumbers.clear();
        _manualPhoneController.clear();
        _recipientSearchController.clear();
        _recipientLoadError = null;
      });
    }

    try {
      final response = await _supabase
          .from('applications')
          .select('user_id, user:users(id, full_name, mobile_number)')
          .eq('dayung_unit_id', unitId)
          .eq('status', 'approved')
          .order('name', ascending: true);

      final recipientsById = <String, Map<String, dynamic>>{};
      for (final application in List<Map<String, dynamic>>.from(response)) {
        final userId = (application['user_id'] ?? '').toString().trim();
        final user = application['user'];
        if (userId.isEmpty || user is! Map) continue;

        recipientsById[userId] = {
          'id': userId,
          'full_name': (user['full_name'] ?? '').toString().trim(),
          'mobile_number': (user['mobile_number'] ?? '').toString().trim(),
        };
      }

      if (!mounted || _unitId != unitId) return;
      setState(() {
        _recipients = recipientsById.values.toList();
      });
    } catch (error) {
      debugPrint('Failed to load SMS announcement recipients: $error');
      if (mounted && _unitId == unitId) {
        setState(
          () => _recipientLoadError = 'Could not load approved members.',
        );
      }
    } finally {
      if (mounted && _unitId == unitId) {
        setState(() => _loadingRecipients = false);
      }
    }
  }

  String? _normalizeMobileNumber(String value) {
    var digits = value.replaceAll(RegExp(r'\D'), '');
    if (digits.startsWith('63')) {
      digits = digits.substring(2);
    } else if (digits.startsWith('0')) {
      digits = digits.substring(1);
    }
    return RegExp(r'^9\d{9}$').hasMatch(digits) ? '63$digits' : null;
  }

  bool _hasUsableMobileNumber(String value) =>
      _normalizeMobileNumber(value) != null;

  void _addManualRecipientNumber() {
    final number = _normalizeMobileNumber(_manualPhoneController.text);
    if (number == null) {
      _showMessage('Enter a valid Philippine mobile number.');
      return;
    }

    final alreadySelectedAsMember = _recipients.any(
      (recipient) =>
          _selectedRecipientIds.contains(recipient['id']) &&
          _normalizeMobileNumber('${recipient['mobile_number'] ?? ''}') ==
              number,
    );
    if (alreadySelectedAsMember || _selectedPhoneNumbers.contains(number)) {
      _showMessage('That number is already selected.');
      return;
    }

    setState(() {
      _selectedPhoneNumbers.add(number);
      _manualPhoneController.clear();
    });
  }

  Future<void> _loadSmsStatus() async {
    if (mounted) {
      setState(() {
        _loadingSmsStatus = true;
        _smsStatusError = null;
      });
    }

    try {
      final backendUrl = kSuperAdminBackendBaseUrl.trim().replaceFirst(
        RegExp(r'/$'),
        '',
      );
      bool smsAllowed;
      bool semaphoreConfigured;

      if (backendUrl.isEmpty) {
        final result = await superAdminGetJson('/superadmin/settings');
        final settings = result['settings'];
        if (settings is! Map) {
          throw const FormatException(
            'SMS settings were missing from response.',
          );
        }
        smsAllowed = settings['allow_sms_broadcast'] == true;
        semaphoreConfigured = result['semaphore_configured'] == true;
      } else {
        final token = _supabase.auth.currentSession?.accessToken;
        if (token == null || token.isEmpty) {
          throw StateError('Please sign in again.');
        }
        final response = await http
            .get(
              Uri.parse('$backendUrl/system/sms-status'),
              headers: {'Authorization': 'Bearer $token'},
            )
            .timeout(const Duration(seconds: 20));
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw Exception(
            'SMS status request failed (${response.statusCode}).',
          );
        }
        final result = jsonDecode(response.body);
        if (result is! Map) {
          throw const FormatException('SMS status response was invalid.');
        }
        smsAllowed = result['sms_allowed'] == true;
        semaphoreConfigured = result['semaphore_configured'] == true;
      }

      if (!mounted) return;
      setState(() {
        _smsAllowed = smsAllowed;
        _semaphoreConfigured = semaphoreConfigured;
      });
    } catch (error) {
      debugPrint('Failed to load SMS announcement settings: $error');
      if (mounted) {
        setState(() {
          _smsAllowed = false;
          _semaphoreConfigured = false;
          _smsStatusError =
              'Unable to check SMS availability. Check your connection and try again.';
        });
      }
    } finally {
      if (mounted) setState(() => _loadingSmsStatus = false);
    }
  }

  Future<void> _sendSms() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedRecipientIds.isEmpty && _selectedPhoneNumbers.isEmpty) {
      _showMessage('Select or add at least one recipient.');
      return;
    }
    if (_loadingSmsStatus) {
      _showMessage('Checking SMS availability. Please wait.');
      return;
    }
    if (_smsStatusError != null) {
      _showMessage(_smsStatusError!);
      return;
    }
    final saveOnly = !_smsAllowed;
    if (!saveOnly && !_semaphoreConfigured) {
      _showMessage('SMS service is not configured on the server.');
      return;
    }

    final backendUrl = kSuperAdminBackendBaseUrl.trim().replaceFirst(
      RegExp(r'/$'),
      '',
    );
    if (!saveOnly && backendUrl.isEmpty) {
      _showMessage(
        'SMS server is not configured. Build the app with SUPERADMIN_BACKEND_URL.',
      );
      return;
    }

    final token = _supabase.auth.currentSession?.accessToken;
    if ((!saveOnly || backendUrl.isNotEmpty) &&
        (token == null || token.isEmpty)) {
      _showMessage('Your session expired. Please sign in again.');
      return;
    }

    setState(() {
      _sending = true;
      _sendError = null;
    });
    try {
      late final Map<String, dynamic> resultMap;
      if (saveOnly && backendUrl.isEmpty) {
        final userId = _supabase.auth.currentUser?.id;
        if (userId == null) {
          throw StateError('Your session expired. Please sign in again.');
        }

        final recipients = <String>{..._selectedPhoneNumbers};
        for (final recipientId in _selectedRecipientIds) {
          final recipient = _recipients.where(
            (item) => item['id'] == recipientId,
          );
          if (recipient.isEmpty) {
            throw StateError('A selected member could not be found.');
          }
          final number = _normalizeMobileNumber(
            '${recipient.first['mobile_number'] ?? ''}',
          );
          if (number == null) {
            throw StateError(
              'One or more selected members do not have a valid mobile number.',
            );
          }
          recipients.add(number);
        }

        final message =
            '[Dayung] ${_titleController.text.trim()}\n${_bodyController.text.trim()}';
        await _supabase
            .from('sms_announcements')
            .insert(
              recipients
                  .map(
                    (recipient) => {
                      'recipient': recipient,
                      'message': message,
                      'message_length': message.runes.length,
                      'source': 'dayung_app',
                      'type': 'announcement',
                      'status': 'not_sent',
                      'dayung_unit_id': _unitId,
                      'sent_by': userId,
                    },
                  )
                  .toList(),
            );
        resultMap = {'saved_only': true};
      } else {
        final requestBody = <String, dynamic>{
          'dayung_unit_id': _unitId,
          'recipient_user_ids': _selectedRecipientIds.toList(),
          'recipient_numbers': _selectedPhoneNumbers.toList(),
          'title': _titleController.text.trim(),
          'body': _bodyController.text.trim(),
          'save_only': saveOnly,
        };
        final recipientCount =
            _selectedRecipientIds.length + _selectedPhoneNumbers.length;
        if (recipientCount == 1) {
          String? legacyRecipientNumber;
          if (_selectedPhoneNumbers.isNotEmpty) {
            legacyRecipientNumber = '+${_selectedPhoneNumbers.single}';
          } else {
            for (final recipient in _recipients) {
              if (recipient['id'] == _selectedRecipientIds.single) {
                final normalizedNumber = _normalizeMobileNumber(
                  '${recipient['mobile_number'] ?? ''}',
                );
                if (normalizedNumber != null) {
                  legacyRecipientNumber = '+$normalizedNumber';
                }
                break;
              }
            }
          }
          if (legacyRecipientNumber != null) {
            requestBody['recipient_number'] = legacyRecipientNumber;
          }
        }

        final response = await http
            .post(
              Uri.parse('$backendUrl/send-announcement-sms'),
              headers: {
                'Authorization': 'Bearer $token',
                'Content-Type': 'application/json',
              },
              body: jsonEncode(requestBody),
            )
            .timeout(const Duration(seconds: 90));
        final result = jsonDecode(response.body);
        resultMap = result is Map<String, dynamic>
            ? result
            : <String, dynamic>{};

        if (response.statusCode < 200 || response.statusCode >= 300) {
          final errorMessage =
              resultMap['error']?.toString() ?? 'SMS delivery failed.';
          final details = resultMap['details']?.toString().trim();
          throw Exception(
            details == null || details.isEmpty
                ? errorMessage
                : '$errorMessage\n$details',
          );
        }
      }

      if (!mounted) return;
      _titleController.clear();
      _bodyController.clear();
      _manualPhoneController.clear();
      _recipientSearchController.clear();
      setState(() {
        _selectedRecipientIds.clear();
        _selectedPhoneNumbers.clear();
      });
      if (resultMap['saved_only'] == true) {
        _showMessage('Announcement saved to SMS history. No SMS was sent.');
      } else {
        _showMessage('SMS queued for ${resultMap['sent'] ?? 0} recipients.');
      }
    } catch (error) {
      if (mounted) {
        final message = error.toString().replaceFirst('Exception: ', '');
        setState(() => _sendError = message);
        _showMessage(message, duration: const Duration(seconds: 10));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _showMessage(
    String message, {
    Duration duration = const Duration(seconds: 4),
  }) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message), duration: duration));
  }

  Widget _buildAudienceField(ColorScheme colorScheme) {
    if (_loadingUnits) {
      return const LinearProgressIndicator(minHeight: 2);
    }

    if (_unitLoadError != null) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colorScheme.errorContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(Icons.error_outline_rounded, color: colorScheme.error),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Could not load Dayung units.',
                style: TextStyle(color: colorScheme.onErrorContainer),
              ),
            ),
            TextButton(onPressed: _loadUnits, child: const Text('Retry')),
          ],
        ),
      );
    }

    if (_units.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: colorScheme.errorContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(Icons.info_outline_rounded, color: colorScheme.error),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'No Dayung unit is assigned to your account.',
                style: TextStyle(color: colorScheme.onErrorContainer),
              ),
            ),
          ],
        ),
      );
    }

    if (_units.length == 1) {
      return InputDecorator(
        decoration: const InputDecoration(
          labelText: 'Dayung unit',
          border: OutlineInputBorder(),
        ),
        child: Row(
          children: [
            const Icon(Icons.location_on_outlined, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _units.first['name']?.toString() ?? 'Dayung Unit',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      );
    }

    return DropdownButtonFormField<int>(
      initialValue: _unitId,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Dayung unit',
        border: OutlineInputBorder(),
      ),
      items: _units
          .map(
            (unit) => DropdownMenuItem<int>(
              value: int.tryParse('${unit['id']}'),
              child: Text(
                unit['name']?.toString() ?? 'Unit',
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
          .toList(),
      onChanged: _sending
          ? null
          : (value) {
              setState(() {
                _unitId = value;
                _unitLoadError = null;
              });
              if (value != null) _loadRecipients(value);
            },
      validator: (value) => value == null ? 'Select a unit.' : null,
    );
  }

  Widget _buildRecipientsField(ColorScheme colorScheme) {
    if (_unitId == null) {
      return const InputDecorator(
        decoration: InputDecoration(
          labelText: 'Recipients',
          border: OutlineInputBorder(),
        ),
        child: Text('Select a Dayung unit first.'),
      );
    }

    final searchQuery = _recipientSearchController.text.trim().toLowerCase();
    final visibleRecipients = _recipients.where((recipient) {
      final name = '${recipient['full_name'] ?? ''}'.toLowerCase();
      final number = '${recipient['mobile_number'] ?? ''}'.toLowerCase();
      return name.contains(searchQuery) || number.contains(searchQuery);
    }).toList();
    final visibleSelectableRecipients = visibleRecipients
        .where(
          (recipient) =>
              _hasUsableMobileNumber('${recipient['mobile_number'] ?? ''}'),
        )
        .toList();

    final allVisibleSelected =
        visibleSelectableRecipients.isNotEmpty &&
        visibleSelectableRecipients.every(
          (recipient) =>
              _selectedRecipientIds.contains(recipient['id'] as String),
        );

    return FormField<Set<String>>(
      validator: (_) =>
          _selectedRecipientIds.isEmpty && _selectedPhoneNumbers.isEmpty
          ? 'Select or add at least one recipient.'
          : null,
      builder: (field) => InputDecorator(
        decoration: InputDecoration(
          labelText: 'Recipients',
          border: const OutlineInputBorder(),
          errorText: field.errorText,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${_selectedRecipientIds.length + _selectedPhoneNumbers.length} selected',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                TextButton(
                  onPressed: _sending || visibleSelectableRecipients.isEmpty
                      ? null
                      : () {
                          setState(() {
                            if (allVisibleSelected) {
                              _selectedRecipientIds.removeAll(
                                visibleSelectableRecipients.map(
                                  (recipient) => recipient['id'] as String,
                                ),
                              );
                            } else {
                              _selectedRecipientIds.addAll(
                                visibleSelectableRecipients.map(
                                  (recipient) => recipient['id'] as String,
                                ),
                              );
                            }
                          });
                          field.didChange(_selectedRecipientIds);
                        },
                  child: Text(
                    allVisibleSelected ? 'Clear matching' : 'Select all',
                  ),
                ),
              ],
            ),
            if (_loadingRecipients) const LinearProgressIndicator(minHeight: 2),
            if (_recipientLoadError != null)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _recipientLoadError!,
                      style: TextStyle(color: colorScheme.error),
                    ),
                  ),
                  TextButton(
                    onPressed: _unitId == null
                        ? null
                        : () => _loadRecipients(_unitId!),
                    child: const Text('Retry'),
                  ),
                ],
              )
            else if (_recipients.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('No approved members found for this Dayung unit.'),
              )
            else ...[
              const SizedBox(height: 8),
              TextField(
                controller: _recipientSearchController,
                enabled: !_sending,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  labelText: 'Search members',
                  hintText: 'Search by name or mobile number',
                  prefixIcon: Icon(Icons.search_rounded),
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: visibleRecipients.isEmpty
                    ? const Padding(
                        padding: EdgeInsets.all(12),
                        child: Text('No members match your search.'),
                      )
                    : ListView(
                        shrinkWrap: true,
                        children: visibleRecipients.map((recipient) {
                          final id = recipient['id'] as String;
                          final mobileNumber =
                              '${recipient['mobile_number'] ?? ''}';
                          final hasNumber = _hasUsableMobileNumber(
                            mobileNumber,
                          );
                          return CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            value: _selectedRecipientIds.contains(id),
                            onChanged: _sending || !hasNumber
                                ? null
                                : (selected) {
                                    setState(() {
                                      if (selected == true) {
                                        _selectedRecipientIds.add(id);
                                        final normalizedNumber =
                                            _normalizeMobileNumber(
                                              mobileNumber,
                                            );
                                        if (normalizedNumber != null) {
                                          _selectedPhoneNumbers.remove(
                                            normalizedNumber,
                                          );
                                        }
                                      } else {
                                        _selectedRecipientIds.remove(id);
                                      }
                                    });
                                    field.didChange(_selectedRecipientIds);
                                  },
                            title: Text(
                              (recipient['full_name'] as String).isEmpty
                                  ? 'Member'
                                  : recipient['full_name'] as String,
                            ),
                            subtitle: Text(
                              hasNumber
                                  ? mobileNumber
                                  : 'No valid mobile number',
                            ),
                            controlAffinity: ListTileControlAffinity.leading,
                          );
                        }).toList(),
                      ),
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _manualPhoneController,
              enabled: !_sending,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.done,
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) {
                if (_manualPhoneController.text.trim().isNotEmpty) {
                  _addManualRecipientNumber();
                }
              },
              inputFormatters: AppInputSecurity.phoneFormatters(maxLength: 13),
              decoration: InputDecoration(
                labelText: 'Add a number not in the list',
                hintText: 'e.g. 09171234567 or +639171234567',
                prefixIcon: const Icon(Icons.phone_outlined),
                border: const OutlineInputBorder(),
                isDense: true,
                suffixIcon: IconButton(
                  tooltip: 'Add number',
                  onPressed:
                      _sending || _manualPhoneController.text.trim().isEmpty
                      ? null
                      : _addManualRecipientNumber,
                  icon: const Icon(Icons.add_circle_outline),
                ),
              ),
            ),
            if (_selectedPhoneNumbers.isNotEmpty) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: _selectedPhoneNumbers.map((number) {
                  return InputChip(
                    label: Text('+$number'),
                    onDeleted: _sending
                        ? null
                        : () {
                            setState(
                              () => _selectedPhoneNumbers.remove(number),
                            );
                            field.didChange(_selectedRecipientIds);
                          },
                  );
                }).toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: dayungSurface(context),
      body: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 20, 14),
              decoration: BoxDecoration(
                color: colorScheme.primary,
                borderRadius: const BorderRadius.only(
                  bottomLeft: Radius.circular(24),
                  bottomRight: Radius.circular(24),
                ),
                boxShadow: [
                  BoxShadow(
                    color: colorScheme.primary.withValues(alpha: 0.18),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.28),
                      ),
                    ),
                    child: IconButton(
                      tooltip: 'Back',
                      padding: EdgeInsets.zero,
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(
                        Icons.arrow_back_rounded,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'Announcement for SMS',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        fontFamily: 'Montserrat',
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 700;
                  return ListView(
                    padding: EdgeInsets.symmetric(
                      horizontal: wide ? 24 : 16,
                      vertical: 20,
                    ),
                    children: [
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 900),
                          child: Container(
                            padding: const EdgeInsets.all(20),
                            decoration: dayungSectionCardDecoration(context),
                            child: Form(
                              key: _formKey,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(
                                        width: 44,
                                        height: 44,
                                        decoration: BoxDecoration(
                                          color: colorScheme.primaryContainer,
                                          borderRadius: BorderRadius.circular(
                                            13,
                                          ),
                                        ),
                                        child: Icon(
                                          Icons.sms_outlined,
                                          color: colorScheme.primary,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Send an SMS',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .titleLarge
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              'Choose approved members of this Dayung unit.',
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .bodySmall
                                                  ?.copyWith(
                                                    color: colorScheme
                                                        .onSurfaceVariant,
                                                  ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 20),
                                  if (_loadingSmsStatus)
                                    const Padding(
                                      padding: EdgeInsets.only(bottom: 14),
                                      child: LinearProgressIndicator(
                                        minHeight: 2,
                                      ),
                                    )
                                  else if (_smsStatusError != null)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 14,
                                      ),
                                      child: Container(
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(
                                          color: colorScheme.errorContainer,
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.cloud_off_outlined,
                                              color: colorScheme.error,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                _smsStatusError!,
                                                style: TextStyle(
                                                  color: colorScheme
                                                      .onErrorContainer,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                            TextButton(
                                              onPressed: _loadSmsStatus,
                                              child: const Text('Retry'),
                                            ),
                                          ],
                                        ),
                                      ),
                                    )
                                  else if (!_smsAllowed)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 14,
                                      ),
                                      child: Container(
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(
                                          color: colorScheme.errorContainer,
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.sms_failed_outlined,
                                              color: colorScheme.error,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                'SMS sending is disabled in system settings. You can still save this announcement to history without sending it.',
                                                style: TextStyle(
                                                  color: colorScheme
                                                      .onErrorContainer,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    )
                                  else if (!_semaphoreConfigured)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 14,
                                      ),
                                      child: Container(
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(
                                          color: colorScheme.errorContainer,
                                          borderRadius: BorderRadius.circular(
                                            12,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(
                                              Icons.cloud_off_outlined,
                                              color: colorScheme.error,
                                            ),
                                            const SizedBox(width: 8),
                                            Expanded(
                                              child: Text(
                                                'SMS service is not configured on the server.',
                                                style: TextStyle(
                                                  color: colorScheme
                                                      .onErrorContainer,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  _buildAudienceField(colorScheme),
                                  const SizedBox(height: 14),
                                  _buildRecipientsField(colorScheme),
                                  const SizedBox(height: 14),
                                  TextFormField(
                                    controller: _titleController,
                                    enabled: !_sending,
                                    maxLength: 120,
                                    textCapitalization:
                                        TextCapitalization.sentences,
                                    decoration: const InputDecoration(
                                      labelText: 'Announcement title',
                                      hintText: 'e.g. Monthly meeting',
                                      prefixIcon: Icon(Icons.title_rounded),
                                      border: OutlineInputBorder(),
                                    ),
                                    validator: (value) =>
                                        (value ?? '').trim().length < 3
                                        ? 'Enter a title with at least 3 characters.'
                                        : null,
                                  ),
                                  const SizedBox(height: 8),
                                  TextFormField(
                                    controller: _bodyController,
                                    enabled: !_sending,
                                    minLines: 4,
                                    maxLines: 7,
                                    maxLength: 800,
                                    textCapitalization:
                                        TextCapitalization.sentences,
                                    decoration: const InputDecoration(
                                      labelText: 'Message',
                                      hintText:
                                          'Write a short message for recipients',
                                      alignLabelWithHint: true,
                                      prefixIcon: Icon(Icons.notes_rounded),
                                      border: OutlineInputBorder(),
                                    ),
                                    validator: (value) =>
                                        (value ?? '').trim().length < 3
                                        ? 'Enter a message with at least 3 characters.'
                                        : null,
                                  ),
                                  if (_sendError != null) ...[
                                    const SizedBox(height: 12),
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: colorScheme.errorContainer,
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Icon(
                                            Icons.error_outline_rounded,
                                            color: colorScheme.error,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: SelectableText(
                                              _sendError!,
                                              style: TextStyle(
                                                color: colorScheme
                                                    .onErrorContainer,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 12),
                                  LayoutBuilder(
                                    builder: (context, actionConstraints) {
                                      final stackButtons =
                                          actionConstraints.maxWidth < 560;
                                      final saveOnly = !_smsAllowed;
                                      final sendButton = FilledButton.icon(
                                        onPressed:
                                            _sending ||
                                                _loadingUnits ||
                                                _loadingSmsStatus ||
                                                _smsStatusError != null ||
                                                (!saveOnly &&
                                                    !_semaphoreConfigured) ||
                                                _units.isEmpty ||
                                                _unitId == null
                                            ? null
                                            : _sendSms,
                                        icon: _sending
                                            ? const SizedBox(
                                                width: 18,
                                                height: 18,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                    ),
                                              )
                                            : const Icon(Icons.send_rounded),
                                        label: Text(
                                          _sending
                                              ? (saveOnly
                                                    ? 'Saving...'
                                                    : 'Sending SMS...')
                                              : (saveOnly
                                                    ? 'Save only'
                                                    : 'Send SMS'),
                                        ),
                                      );
                                      final inAppButton = OutlinedButton.icon(
                                        onPressed: _sending
                                            ? null
                                            : () => Navigator.push(
                                                context,
                                                MaterialPageRoute(
                                                  builder: (_) =>
                                                      const PostAnnouncementPage(),
                                                ),
                                              ),
                                        icon: const Icon(
                                          Icons.campaign_outlined,
                                        ),
                                        label: const Text(
                                          'Post in-app instead',
                                        ),
                                      );

                                      if (stackButtons) {
                                        return Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            sendButton,
                                            const SizedBox(height: 8),
                                            inAppButton,
                                          ],
                                        );
                                      }

                                      return Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.end,
                                        children: [
                                          inAppButton,
                                          const SizedBox(width: 12),
                                          sendButton,
                                        ],
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
