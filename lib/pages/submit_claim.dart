import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:file_picker/file_picker.dart';
import 'package:geolocator/geolocator.dart';
import 'package:geocoding/geocoding.dart';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:capstone_app/shared/dayung_map_attribution.dart';
import 'package:capstone_app/utils/input_safety.dart';
import 'package:capstone_app/utils/supabase_storage.dart';

const Color kPrimary = Color(0xFF0D47A1);
const Color kPrimaryDark = Color(0xFF083366);
const Color kNeutralText = Color(0xFF1F2937);
const double kRadius = 18;

class SubmitClaimForm extends StatefulWidget {
  final int? dayungUnitId;
  final bool requireMembership;
  const SubmitClaimForm({
    super.key,
    this.dayungUnitId,
    this.requireMembership = false,
  });
  @override
  State<SubmitClaimForm> createState() => _SubmitClaimFormState();
}

class _SubmitClaimFormState extends State<SubmitClaimForm> {
  final _formKey = GlobalKey<FormState>();
  final _desc = TextEditingController();
  final _claimantName = TextEditingController();
  String? _vigilAddress;
  String? _vigilBarangay;
  bool _submitting = false;
  bool _locating = false;
  File? _deathCertFile;
  Uint8List? _deathCertBytes;
  String? _deathCertOrigName;
  double? _vigilLat;
  double? _vigilLng;
  // ADD: valid ID state
  File? _validIdFile;
  Uint8List? _validIdBytes;
  String? _validIdOrigName;
  String? _selectedDeceasedType; // 'member' or 'beneficiary'
  int? _selectedBeneficiaryId;
  int? _selectedClaimantBeneficiaryId;
  DateTime? _dateOfDeath;
  String? _memberFullName;
  List<Map<String, dynamic>> _beneficiaries = [];
  List<Map<String, dynamic>> get _eligibleClaimants => _beneficiaries
      .where((beneficiary) => beneficiary['eligible_to_claim'] == true)
      .toList();

  String? _firstNonEmpty(List values) {
    for (final v in values) {
      if (v != null) {
        final s = v.toString().trim();
        if (s.isNotEmpty) return s;
      }
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    _fetchBeneficiaries();
  }

  @override
  void dispose() {
    _desc.dispose();
    _claimantName.dispose();
    super.dispose();
  }

  Future<_ClaimAddressPickResult?> _reverseViaNominatim(
    double lat,
    double lng,
  ) async {
    try {
      final url =
          'https://nominatim.openstreetmap.org/reverse?format=jsonv2&lat=$lat&lon=$lng&zoom=18&addressdetails=1';
      final response = await http.get(
        Uri.parse(url),
        headers: {'User-Agent': 'capstone-app/1.0'},
      );
      if (response.statusCode != 200) return null;
      final data = json.decode(response.body);
      if (data is! Map) return null;
      final address = data['address'];
      if (address is! Map) return null;
      final street = _firstNonEmpty([
        address['road'],
        address['residential'],
        address['pedestrian'],
        address['path'],
      ]);
      final barangay = _firstNonEmpty([
        address['suburb'],
        address['quarter'],
        address['neighbourhood'],
        address['barangay'],
      ]);
      final city = _firstNonEmpty([
        address['city'],
        address['municipality'],
        address['town'],
        address['village'],
      ]);
      final province = _firstNonEmpty([
        address['province'],
        address['state_district'],
      ]);
      final region = _firstNonEmpty([address['state'], address['region']]);

      final parts = [
        if (street != null) street,
        if (barangay != null) barangay,
        if (city != null) city,
        if (province != null) province,
        if (region != null) region,
      ].toSet();
      final rawText = parts.join(', ').trim().isEmpty
          ? (data['display_name'] ?? '').toString().trim()
          : parts.join(', ');
      if (rawText.isEmpty) return null;
      return _ClaimAddressPickResult(
        rawText: rawText,
        latitude: lat,
        longitude: lng,
        region: region,
        province: province,
        city: city,
        barangay: barangay,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _fetchBeneficiaries() async {
    final sb = Supabase.instance.client;
    final user = sb.auth.currentUser;
    if (user == null) return;
    final res = await sb
        .from('beneficiaries')
        .select('id, full_name, eligible_to_claim')
        .eq('user_id', user.id);
    final userRow = await sb
        .from('users')
        .select('full_name')
        .eq('id', user.id)
        .maybeSingle();
    if (!mounted) return;
    setState(() {
      _beneficiaries = List<Map<String, dynamic>>.from(res);
      _memberFullName = userRow?['full_name']?.toString().trim();
      _claimantName.text = _memberFullName ?? '';
    });
  }

  Future<void> _pickDeathCert() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
      withData: true, // ensure bytes on web
    );
    if (result == null) return;
    final picked = result.files.single;
    setState(() {
      _deathCertOrigName = picked.name;
      if (kIsWeb) {
        _deathCertBytes = picked.bytes;
        _deathCertFile = null;
      } else {
        if (picked.path != null) {
          _deathCertFile = File(picked.path!);
          _deathCertBytes = _deathCertFile!.readAsBytesSync();
        }
      }
    });
  }

  // ADD: pick valid ID (same allowed extensions)
  Future<void> _pickValidId() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
      withData: true,
    );
    if (result == null) return;
    final picked = result.files.single;
    setState(() {
      _validIdOrigName = picked.name;
      if (kIsWeb) {
        _validIdBytes = picked.bytes;
        _validIdFile = null;
      } else {
        if (picked.path != null) {
          _validIdFile = File(picked.path!);
          _validIdBytes = _validIdFile!.readAsBytesSync();
        }
      }
    });
  }

  Future<_ClaimAddressPickResult> _resolveVigilLocation(ll.LatLng point) async {
    if (!kIsWeb) {
      try {
        final placemarks = await placemarkFromCoordinates(
          point.latitude,
          point.longitude,
        );
        if (placemarks.isNotEmpty) {
          final placemark = placemarks.first;
          final street = (placemark.street ?? '').trim();
          final barangay = (placemark.subLocality ?? '').trim();
          final city = (placemark.locality ?? '').trim();
          final province = (placemark.subAdministrativeArea ?? '').trim();
          final region = (placemark.administrativeArea ?? '').trim();
          final parts = [
            street,
            barangay,
            city,
            province,
            region,
          ].where((part) => part.isNotEmpty).toSet();
          if (parts.isNotEmpty) {
            return _ClaimAddressPickResult(
              rawText: parts.join(', '),
              latitude: point.latitude,
              longitude: point.longitude,
              region: region.isEmpty ? null : region,
              province: province.isEmpty ? null : province,
              city: city.isEmpty ? null : city,
              barangay: barangay.isEmpty ? null : barangay,
            );
          }
        }
      } catch (_) {}
    }

    final result = await _reverseViaNominatim(point.latitude, point.longitude);
    if (result != null) return result;

    return _ClaimAddressPickResult(
      rawText:
          '${point.latitude.toStringAsFixed(6)}, ${point.longitude.toStringAsFixed(6)}',
      latitude: point.latitude,
      longitude: point.longitude,
      addressResolved: false,
    );
  }

  Future<void> _openVigilLocationPicker() async {
    final initialPosition = _vigilLat == null || _vigilLng == null
        ? null
        : ll.LatLng(_vigilLat!, _vigilLng!);
    final result = await Navigator.of(context).push<_ClaimAddressPickResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _ClaimAddressPickerScreen(
          initialPosition: initialPosition,
          initialAddress: _vigilAddress,
          onUseMyLocation: _pickVigilLocation,
          onResolveLocation: _resolveVigilLocation,
        ),
      ),
    );

    if (!mounted || result == null) return;

    setState(() {
      _vigilAddress = result.rawText;
      _vigilBarangay = result.barangay ?? result.city;
      _vigilLat = result.latitude;
      _vigilLng = result.longitude;
    });

    if (!result.addressResolved) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Location saved by coordinates; address lookup was unavailable.',
          ),
        ),
      );
    }
  }

  Future<ll.LatLng?> _pickVigilLocation() async {
    if (_locating) return null;
    setState(() => _locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw StateError('Location services are turned off.');
      }

      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        if (!mounted) return null;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Location permission denied.')),
        );
        return null;
      }

      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
        ),
      );
      return ll.LatLng(pos.latitude, pos.longitude);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Failed to get location: $e')));
      }
      return null;
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<String?> _uploadDeathCert(String claimId) async {
    // Use bytes (web safe)
    final bytes = _deathCertBytes;
    if (bytes == null) return null;

    final storage = Supabase.instance.client.storage;
    const bucket = 'death_certificates';

    final nameSource =
        _deathCertOrigName ??
        (_deathCertFile != null
            ? _deathCertFile!.path.split('/').last
            : 'file');
    final ext = nameSource.split('.').last.toLowerCase();
    final mime =
        {
          'jpg': 'image/jpeg',
          'jpeg': 'image/jpeg',
          'png': 'image/png',
          'pdf': 'application/pdf',
        }[ext] ??
        'application/octet-stream';

    final fileName =
        'claims/$claimId/death_cert_${DateTime.now().millisecondsSinceEpoch}.$ext';

    try {
      final storedPath = await storage
          .from(bucket)
          .uploadBinary(
            fileName,
            bytes,
            fileOptions: FileOptions(contentType: mime, upsert: false),
          );

      return buildStorageRef(bucket, fileName);
    } on StorageException {
      rethrow;
    } catch (e) {
      rethrow;
    }
  }

  // ADD: upload valid ID

  Future<String?> _uploadValidId(String claimId) async {
    final bytes = _validIdBytes;
    if (bytes == null) return null;

    final storage = Supabase.instance.client.storage;
    const bucket = 'valid_ids';

    final nameSource =
        _validIdOrigName ??
        (_validIdFile != null ? _validIdFile!.path.split('/').last : 'file');
    final ext = nameSource.split('.').last.toLowerCase();
    final mime =
        {
          'jpg': 'image/jpeg',
          'jpeg': 'image/jpeg',
          'png': 'image/png',
          'pdf': 'application/pdf',
        }[ext] ??
        'application/octet-stream';

    final fileName =
        'claims/$claimId/valid_id_${DateTime.now().millisecondsSinceEpoch}.$ext';

    try {
      // ignore: unused_local_variable
      final storedPath = await storage
          .from(bucket)
          .uploadBinary(
            fileName,
            bytes,
            fileOptions: FileOptions(contentType: mime, upsert: false),
          );
      return buildStorageRef(bucket, fileName);
    } on StorageException {
      rethrow;
    } catch (e) {
      rethrow;
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    final messenger = ScaffoldMessenger.of(context);
    final sb = Supabase.instance.client;
    final user = sb.auth.currentUser;
    if (user == null) {
      messenger.showSnackBar(const SnackBar(content: Text('Not logged in.')));
      return;
    }
    if (_selectedDeceasedType == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Please select who passed away.')),
      );
      return;
    }
    if (_dateOfDeath == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Please select date of death.')),
      );
      return;
    }

    // Always re-read the currently selected unit from SharedPreferences
    int? unitFromPrefs;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('selectedDayungUnit');
      if (raw != null) {
        final map = Map<String, dynamic>.from(jsonDecode(raw));
        unitFromPrefs = map['id'] is int
            ? map['id'] as int
            : int.tryParse('${map['id']}');
      }
    } catch (_) {}

    // Prefer the latest from prefs, fallback to the passed-in value
    final int? effectiveUnitId = unitFromPrefs ?? widget.dayungUnitId;

    if (effectiveUnitId == null) {
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('No Dayung selected.')),
      );
      return;
    }

    final apps = await sb
        .from('applications')
        .select('id')
        .eq('user_id', user.id)
        .eq('dayung_unit_id', effectiveUnitId)
        .eq('status', 'approved')
        .limit(1);
    if (!mounted) return;
    if ((apps as List).isEmpty) {
      messenger.showSnackBar(
        const SnackBar(content: Text('You are not a member of this Dayung.')),
      );
      return;
    }

    if (widget.requireMembership) {
      final apps = await sb
          .from('applications')
          .select('id')
          .eq('user_id', user.id)
          .eq('dayung_unit_id', effectiveUnitId)
          .eq('status', 'approved')
          .limit(1);
      if (!mounted) return;
      if ((apps as List).isEmpty) {
        messenger.showSnackBar(
          const SnackBar(content: Text('You are not a member of this Dayung.')),
        );
        return;
      }
    }

    String fmtDate(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    // --- Fetch deceased dob and age ---
    String? deceasedDob;
    int? deceasedAge;
    String deceasedName = 'Member';
    try {
      if (_selectedDeceasedType == 'member') {
        // Fetch member's dob from users table
        final userRow = await sb
            .from('users')
            .select('full_name, dob')
            .eq('id', user.id)
            .maybeSingle();
        if (userRow != null && userRow['dob'] != null) {
          deceasedDob = userRow['dob'];
        }
        final memberName = userRow?['full_name']?.toString().trim();
        if (memberName != null && memberName.isNotEmpty) {
          deceasedName = memberName;
        }
      } else if (_selectedDeceasedType == 'beneficiary') {
        // Fetch beneficiary's dob
        if (_selectedBeneficiaryId != null) {
          final ben = await sb
              .from('beneficiaries')
              .select('full_name, dob')
              .eq('id', _selectedBeneficiaryId as Object)
              .maybeSingle();
          if (ben != null && ben['dob'] != null) {
            deceasedDob = ben['dob'];
          }
          final beneficiaryName = ben?['full_name']?.toString().trim();
          if (beneficiaryName != null && beneficiaryName.isNotEmpty) {
            deceasedName = beneficiaryName;
          }
        }
      }
      // Calculate age if dob and date of death are available
      if (deceasedDob != null && _dateOfDeath != null) {
        final dobDate = DateTime.tryParse(deceasedDob);
        if (dobDate != null) {
          deceasedAge =
              _dateOfDeath!.year -
              dobDate.year -
              ((_dateOfDeath!.month < dobDate.month ||
                      (_dateOfDeath!.month == dobDate.month &&
                          _dateOfDeath!.day < dobDate.day))
                  ? 1
                  : 0);
        }
      }
    } catch (e) {}

    setState(() => _submitting = true);
    try {
      final claimData = {
        'user_id': user.id,
        'claimant_name': AppInputSecurity.sanitizePlainText(
          _selectedDeceasedType == 'member'
              ? _eligibleClaimants
                        .firstWhere(
                          (beneficiary) =>
                              beneficiary['id'] ==
                              _selectedClaimantBeneficiaryId,
                          orElse: () => <String, dynamic>{},
                        )['full_name']
                        ?.toString() ??
                    ''
              : _memberFullName ?? '',
          maxLength: 120,
        ),
        'title': 'Death Claim - $deceasedName',
        'description': AppInputSecurity.sanitizePlainText(
          _desc.text,
          allowNewLines: true,
          maxLength: 500,
        ),
        'status': 'Pending',
        if (_selectedBeneficiaryId != null)
          'beneficiary_id': _selectedBeneficiaryId,
        'deceased_type': _selectedDeceasedType,
        'date_of_death': fmtDate(_dateOfDeath!),
        'dayung_unit_id': effectiveUnitId,
        'vigil_latitude': _vigilLat,
        'vigil_longitude': _vigilLng,
        'vigil_address': _vigilAddress == null
            ? null
            : AppInputSecurity.sanitizePlainText(
                _vigilAddress!,
                maxLength: 200,
              ),
        'vigil_barangay': _vigilBarangay == null
            ? null
            : AppInputSecurity.sanitizePlainText(
                _vigilBarangay!,
                maxLength: 120,
              ),
        if (deceasedDob != null) 'dob': deceasedDob,
        if (deceasedAge != null) 'deceased_age': deceasedAge,
      };

      final insertRes = await sb
          .from('claims')
          .insert(claimData)
          .select()
          .maybeSingle();
      final claimId = insertRes!['id'].toString();

      Map<String, dynamic> updateFields = {};

      if (_deathCertBytes != null) {
        try {
          final fileUrl = await _uploadDeathCert(claimId);
          if (fileUrl != null) {
            updateFields['death_certificate_url'] = fileUrl;
          }
        } catch (e) {
          if (!mounted) return;
          messenger.showSnackBar(
            SnackBar(content: Text('Certificate upload failed: $e')),
          );
        }
      }

      // ADD: valid ID upload
      if (_validIdBytes != null) {
        try {
          final validUrl = await _uploadValidId(claimId);
          if (validUrl != null) {
            updateFields['valid_ids_url'] = validUrl;
          }
        } catch (e) {
          if (!mounted) return;
          messenger.showSnackBar(
            SnackBar(content: Text('Valid ID upload failed: $e')),
          );
        }
      }

      if (updateFields.isNotEmpty) {
        await sb.from('claims').update(updateFields).eq('id', claimId);
      }

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Submit failed: $e')));
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Widget _buildModernField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    String? Function(String?)? validator,
    List<TextInputFormatter>? inputFormatters,
    int maxLines = 1,
    int minLines = 1,
    bool readOnly = false,
  }) {
    return TextFormField(
      controller: controller,
      inputFormatters: inputFormatters,
      maxLines: maxLines,
      minLines: minLines,
      textInputAction: TextInputAction.next,
      readOnly: readOnly,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: Icon(icon, size: 20),
      ),
      validator: validator,
    );
  }

  Widget _buildModernDropdown() {
    return DropdownButtonFormField<String>(
      initialValue: _selectedDeceasedType,
      items: const [
        DropdownMenuItem(value: 'member', child: Text('This Member')),
        DropdownMenuItem(value: 'beneficiary', child: Text('Beneficiary')),
      ],
      onChanged: (v) {
        setState(() {
          _selectedDeceasedType = v;
          if (v != 'beneficiary') {
            _selectedBeneficiaryId = null;
          }
        });
      },
      decoration: const InputDecoration(
        labelText: 'Who passed away?',
        prefixIcon: Icon(Icons.people_outline_rounded),
      ),
      validator: (v) {
        if (v == null || v.isEmpty) {
          return 'Please select who passed away';
        }
        return null;
      },
    );
  }

  Widget _buildBeneficiaryDropdown() {
    return DropdownButtonFormField<int>(
      initialValue: _selectedBeneficiaryId,
      items: _beneficiaries
          .map(
            (beneficiary) => DropdownMenuItem<int>(
              value: beneficiary['id'] as int,
              child: Text(beneficiary['full_name']?.toString() ?? ''),
            ),
          )
          .toList(),
      onChanged: (id) => setState(() => _selectedBeneficiaryId = id),
      decoration: const InputDecoration(
        labelText: 'Beneficiary name',
        prefixIcon: Icon(Icons.person_outline_rounded),
      ),
      validator: (id) {
        if (_selectedDeceasedType == 'beneficiary' && id == null) {
          return 'Please select a beneficiary';
        }
        return null;
      },
    );
  }

  Widget _buildClaimantBeneficiaryDropdown() {
    final eligibleClaimants = _eligibleClaimants;
    final selectedClaimantId =
        eligibleClaimants.any(
          (beneficiary) => beneficiary['id'] == _selectedClaimantBeneficiaryId,
        )
        ? _selectedClaimantBeneficiaryId
        : null;

    return DropdownButtonFormField<int>(
      initialValue: selectedClaimantId,
      items: eligibleClaimants
          .map(
            (beneficiary) => DropdownMenuItem<int>(
              value: beneficiary['id'] as int,
              child: Text(beneficiary['full_name']?.toString() ?? ''),
            ),
          )
          .toList(),
      onChanged: (id) => setState(() => _selectedClaimantBeneficiaryId = id),
      decoration: InputDecoration(
        labelText: 'Name for claimant',
        hintText: eligibleClaimants.isEmpty
            ? 'No eligible beneficiaries'
            : null,
        prefixIcon: const Icon(Icons.person_outline_rounded),
      ),
      validator: (id) {
        if (id == null) {
          return eligibleClaimants.isEmpty
              ? 'No eligible beneficiary is available to act as claimant'
              : 'Please select a claimant';
        }
        return null;
      },
    );
  }

  Widget _buildModernDateField() {
    final colors = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: InkWell(
        onTap: _submitting
            ? null
            : () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: DateTime.now(),
                  firstDate: DateTime(1900),
                  lastDate: DateTime.now(),
                );
                if (!mounted) return;
                if (picked != null) {
                  setState(() => _dateOfDeath = picked);
                }
              },
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
          child: Row(
            children: [
              Icon(
                Icons.calendar_today_rounded,
                color: colors.primary,
                size: 20,
              ),
              const SizedBox(width: 12),
              Text(
                _dateOfDeath == null
                    ? 'Select date of death'
                    : '${_dateOfDeath!.year}-${_dateOfDeath!.month.toString().padLeft(2, '0')}-${_dateOfDeath!.day.toString().padLeft(2, '0')}',
                style: TextStyle(
                  fontSize: 14,
                  color: _dateOfDeath == null
                      ? colors.onSurfaceVariant
                      : colors.onSurface,
                ),
              ),
              const Spacer(),
              Icon(Icons.arrow_drop_down, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildModernFileUpload() {
    final colors = Theme.of(context).colorScheme;
    Widget? previewWidget;
    if (_deathCertBytes != null && _deathCertOrigName != null) {
      final ext = _deathCertOrigName!.split('.').last.toLowerCase();
      if (["jpg", "jpeg", "png"].contains(ext)) {
        previewWidget = GestureDetector(
          onTap: () {
            showDialog(
              context: context,
              builder: (_) => Dialog(
                child: InteractiveViewer(child: Image.memory(_deathCertBytes!)),
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.only(top: 8.0),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.memory(
                _deathCertBytes!,
                height: 80,
                width: 80,
                fit: BoxFit.cover,
              ),
            ),
          ),
        );
      } else if (ext == "pdf") {
        previewWidget = GestureDetector(
          onTap: () async {
            // Optionally, implement PDF viewing using a package like flutter_pdfview
            showDialog(
              context: context,
              builder: (_) => AlertDialog(
                title: const Text('PDF Preview'),
                content: const Text(
                  'PDF preview not supported in this dialog. Please ensure you selected the correct file.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                ],
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.only(top: 8.0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.picture_as_pdf, color: Colors.red, size: 32),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    _deathCertOrigName!,
                    style: const TextStyle(fontSize: 13),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        );
      }
    }
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: _submitting ? null : _pickDeathCert,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
              child: Row(
                children: [
                  Icon(
                    Icons.attach_file_rounded,
                    color: colors.primary,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _deathCertOrigName == null
                          ? 'Attach death certificate'
                          : _deathCertOrigName!,
                      style: TextStyle(
                        fontSize: 14,
                        color: _deathCertOrigName == null
                            ? colors.onSurfaceVariant
                            : colors.onSurface,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (_deathCertOrigName != null)
                    IconButton(
                      onPressed: () => setState(() {
                        _deathCertFile = null;
                        _deathCertBytes = null;
                        _deathCertOrigName = null;
                      }),
                      icon: Icon(
                        Icons.close,
                        color: colors.onSurfaceVariant,
                        size: 18,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 24,
                        minHeight: 24,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (previewWidget != null)
            Padding(
              padding: const EdgeInsets.only(left: 16, right: 16, bottom: 12),
              child: previewWidget,
            ),
        ],
      ),
    );
  }

  // ADD: valid ID upload widget
  Widget _buildValidIdUpload() {
    final colors = Theme.of(context).colorScheme;
    Widget? previewWidget;
    if (_validIdBytes != null && _validIdOrigName != null) {
      final ext = _validIdOrigName!.split('.').last.toLowerCase();
      if (["jpg", "jpeg", "png"].contains(ext)) {
        previewWidget = GestureDetector(
          onTap: () {
            showDialog(
              context: context,
              builder: (_) => Dialog(
                child: InteractiveViewer(child: Image.memory(_validIdBytes!)),
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.only(top: 8.0),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.memory(
                _validIdBytes!,
                height: 80,
                width: 80,
                fit: BoxFit.cover,
              ),
            ),
          ),
        );
      } else if (ext == "pdf") {
        previewWidget = GestureDetector(
          onTap: () async {
            showDialog(
              context: context,
              builder: (_) => AlertDialog(
                title: const Text('PDF Preview'),
                content: const Text(
                  'PDF preview not supported in this dialog. Please ensure you selected the correct file.',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                ],
              ),
            );
          },
          child: Padding(
            padding: const EdgeInsets.only(top: 8.0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.picture_as_pdf, color: Colors.red, size: 32),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    _validIdOrigName!,
                    style: const TextStyle(fontSize: 13),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        );
      }
    }
    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: _submitting ? null : _pickValidId,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
              child: Row(
                children: [
                  Icon(Icons.perm_identity, color: colors.primary, size: 20),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _validIdOrigName == null
                          ? 'Attach Valid ID of the claimant'
                          : _validIdOrigName!,
                      style: TextStyle(
                        fontSize: 14,
                        color: _validIdOrigName == null
                            ? colors.onSurfaceVariant
                            : colors.onSurface,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (_validIdOrigName != null)
                    IconButton(
                      onPressed: () => setState(() {
                        _validIdFile = null;
                        _validIdBytes = null;
                        _validIdOrigName = null;
                      }),
                      icon: Icon(
                        Icons.close,
                        color: colors.onSurfaceVariant,
                        size: 18,
                      ),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 24,
                        minHeight: 24,
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (previewWidget != null)
            Padding(
              padding: const EdgeInsets.only(left: 16, right: 16, bottom: 12),
              child: previewWidget,
            ),
        ],
      ),
    );
  }

  Widget _buildModernVigilLocation() {
    final disabled = _submitting || _locating;
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(
            'Vigil location',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: colors.onSurfaceVariant,
            ),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: InkWell(
            onTap: disabled ? null : _openVigilLocationPicker,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
              child: Row(
                children: [
                  Icon(
                    Icons.location_on_outlined,
                    color: _locating ? Colors.orange : colors.primary,
                    size: 20,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _locating
                          ? 'Setting location...'
                          : (_vigilAddress == null
                                ? 'Set Vigil Location'
                                : 'Barangay: ${_vigilBarangay ?? '-'}\n$_vigilAddress'),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontStyle: _locating
                            ? FontStyle.italic
                            : FontStyle.normal,
                        color: _locating
                            ? Colors.orange
                            : (_vigilAddress == null
                                  ? colors.onSurfaceVariant
                                  : colors.onSurface),
                      ),
                    ),
                  ),
                  if (_locating)
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          Colors.orange,
                        ),
                      ),
                    )
                  else
                    Icon(
                      Icons.arrow_forward_ios_rounded,
                      color: colors.onSurfaceVariant,
                      size: 16,
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildModernSubmitButton() {
    return Container(
      width: double.infinity,
      height: 48,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF1E40AF), Color(0xFF3B82F6)],
        ),
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: kPrimaryDark.withValues(alpha: 0.3),
            blurRadius: 8,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ElevatedButton(
        onPressed: _submitting ? null : _submit,
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.transparent,
          shadowColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
        child: _submitting
            ? const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              )
            : const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.send_rounded, color: Colors.white, size: 18),
                  SizedBox(width: 8),
                  Text(
                    'Submit Claim',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      fontFamily: 'Montserrat',
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: Container(
        color: colors.surface,
        child: Column(
          children: [
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                    child: Form(
                      key: _formKey,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildModernField(
                            controller: _desc,
                            label: 'Description (optional)',
                            icon: Icons.notes_rounded,
                            inputFormatters:
                                AppInputSecurity.multiLineFormatters(
                                  maxLength: 500,
                                ),
                            validator: (v) => AppInputSecurity.validateSafeText(
                              v,
                              fieldName: 'Description',
                              required: false,
                              maxLength: 500,
                              allowNewLines: true,
                            ),
                            maxLines: 3,
                            minLines: 2,
                          ),
                          const SizedBox(height: 16),
                          _buildModernDropdown(),
                          const SizedBox(height: 16),
                          if (_selectedDeceasedType == 'beneficiary') ...[
                            _buildBeneficiaryDropdown(),
                            const SizedBox(height: 16),
                          ],
                          _buildModernDateField(),
                          const SizedBox(height: 16),
                          _buildModernFileUpload(),
                          const SizedBox(height: 16),
                          if (_selectedDeceasedType == 'member')
                            _buildClaimantBeneficiaryDropdown()
                          else
                            _buildModernField(
                              controller: _claimantName,
                              label: 'Name for Claimant',
                              icon: Icons.person_outline,
                              readOnly: true,
                              validator: (value) =>
                                  AppInputSecurity.validateSafeText(
                                    value,
                                    fieldName: 'Claimant name',
                                    required: true,
                                    maxLength: 120,
                                  ),
                            ),
                          const SizedBox(height: 16),
                          _buildValidIdUpload(),
                          const SizedBox(height: 16),
                          _buildModernVigilLocation(),
                          const SizedBox(height: 20),
                          _buildModernSubmitButton(),
                          const SizedBox(height: 8),
                          TextButton.icon(
                            onPressed: _submitting
                                ? null
                                : () => Navigator.pop(context),
                            icon: const Icon(Icons.close),
                            label: const Text(
                              'Cancel',
                              style: TextStyle(
                                fontFamily: 'OpenSans',
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ClaimAddressPickResult {
  final String rawText;
  final double latitude;
  final double longitude;
  final String? region;
  final String? province;
  final String? city;
  final String? barangay;
  final bool addressResolved;

  const _ClaimAddressPickResult({
    required this.rawText,
    required this.latitude,
    required this.longitude,
    this.region,
    this.province,
    this.city,
    this.barangay,
    this.addressResolved = true,
  });
}

class _VigilLocationSearchResult {
  final String label;
  final ll.LatLng position;

  const _VigilLocationSearchResult({
    required this.label,
    required this.position,
  });
}

class _ClaimAddressPickerScreen extends StatefulWidget {
  final ll.LatLng? initialPosition;
  final String? initialAddress;
  final Future<ll.LatLng?> Function() onUseMyLocation;
  final Future<_ClaimAddressPickResult> Function(ll.LatLng point)
  onResolveLocation;

  const _ClaimAddressPickerScreen({
    required this.initialPosition,
    required this.initialAddress,
    required this.onUseMyLocation,
    required this.onResolveLocation,
  });

  @override
  State<_ClaimAddressPickerScreen> createState() =>
      _ClaimAddressPickerScreenState();
}

class _ClaimAddressPickerScreenState extends State<_ClaimAddressPickerScreen> {
  static const _defaultPosition = ll.LatLng(7.0731, 125.6128);
  final _mapController = MapController();
  final _searchController = TextEditingController();
  late final ValueNotifier<ll.LatLng> _selected;
  List<_VigilLocationSearchResult> _searchResults = [];
  String? _searchError;
  String? _selectedPlaceLabel;
  bool _locating = false;
  bool _searching = false;
  bool _resolving = false;

  @override
  void initState() {
    super.initState();
    _selected = ValueNotifier(widget.initialPosition ?? _defaultPosition);
    final initialAddress = widget.initialAddress?.trim();
    _selectedPlaceLabel = initialAddress?.isNotEmpty == true
        ? initialAddress
        : null;
  }

  @override
  void dispose() {
    _searchController.dispose();
    _selected.dispose();
    super.dispose();
  }

  Future<void> _searchPlaces(String query) async {
    final trimmedQuery = query.trim();
    if (trimmedQuery.isEmpty || _searching) return;

    FocusScope.of(context).unfocus();
    setState(() {
      _searching = true;
      _searchError = null;
      _searchResults = [];
    });

    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/search', {
        'format': 'jsonv2',
        'q': trimmedQuery,
        'countrycodes': 'ph',
        'limit': '5',
      });
      final response = await http.get(
        uri,
        headers: {'User-Agent': 'capstone-app/1.0'},
      );
      if (response.statusCode != 200) {
        throw StateError('Place search returned ${response.statusCode}.');
      }

      final decoded = json.decode(response.body);
      if (decoded is! List) {
        throw const FormatException('Unexpected place search response.');
      }

      final results = <_VigilLocationSearchResult>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final latitude = double.tryParse(item['lat']?.toString() ?? '');
        final longitude = double.tryParse(item['lon']?.toString() ?? '');
        final label = item['display_name']?.toString().trim() ?? '';
        if (latitude == null ||
            longitude == null ||
            label.isEmpty ||
            latitude < -90 ||
            latitude > 90 ||
            longitude < -180 ||
            longitude > 180) {
          continue;
        }
        results.add(
          _VigilLocationSearchResult(
            label: label,
            position: ll.LatLng(latitude, longitude),
          ),
        );
      }

      if (!mounted) return;
      setState(() {
        _searchResults = results;
        if (results.isEmpty) _searchError = 'No matching places found.';
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _searchError = 'Could not search places right now. Try moving the pin.';
      });
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _selectSearchResult(_VigilLocationSearchResult result) {
    FocusScope.of(context).unfocus();
    _selected.value = result.position;
    _mapController.move(result.position, 17);
    setState(() {
      _selectedPlaceLabel = result.label;
      _searchResults = [];
      _searchError = null;
      _searchController.clear();
    });
  }

  Future<void> _useMyLocation() async {
    if (_locating) return;
    setState(() => _locating = true);
    try {
      final position = await widget.onUseMyLocation();
      if (!mounted || position == null) return;
      _selected.value = position;
      _mapController.move(position, 17);
      setState(() => _selectedPlaceLabel = 'Current location');
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Failed to get location: $error')));
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  Future<void> _confirmLocation() async {
    if (_resolving) return;
    setState(() => _resolving = true);
    try {
      final result = await widget.onResolveLocation(_selected.value);
      if (!mounted) return;
      Navigator.of(context).pop(result);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not resolve this location: $error')),
      );
    } finally {
      if (mounted) setState(() => _resolving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);

    return Scaffold(
      backgroundColor: colors.surface,
      body: Stack(
        children: [
          FlutterMap(
            mapController: _mapController,
            options: MapOptions(
              initialCenter: _selected.value,
              initialZoom: widget.initialPosition == null ? 12 : 16,
              minZoom: 5,
              maxZoom: 20,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
              onPositionChanged: (camera, hasGesture) {
                if (!hasGesture) return;
                _selected.value = camera.center;
                if (_selectedPlaceLabel != null) {
                  setState(() => _selectedPlaceLabel = null);
                }
              },
            ),
            children: [
              TileLayer(
                urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                userAgentPackageName: 'capstone_app',
                panBuffer: 0,
                keepBuffer: 1,
                tileUpdateTransformer: TileUpdateTransformers.debounce(
                  const Duration(milliseconds: 150),
                ),
              ),
            ],
          ),
          IgnorePointer(
            child: Center(
              child: Transform.translate(
                offset: const Offset(0, -22),
                child: Icon(
                  Icons.location_on_rounded,
                  color: colors.primary,
                  size: 50,
                  shadows: [
                    Shadow(
                      color: Colors.black.withValues(alpha: 0.3),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Material(
                              color: colors.surface,
                              shape: const CircleBorder(),
                              elevation: 3,
                              child: IconButton(
                                tooltip: 'Back',
                                onPressed: () => Navigator.pop(context),
                                icon: const Icon(Icons.arrow_back_rounded),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Material(
                                color: colors.surface,
                                borderRadius: BorderRadius.circular(18),
                                elevation: 3,
                                child: TextField(
                                  controller: _searchController,
                                  textInputAction: TextInputAction.search,
                                  onSubmitted: _searchPlaces,
                                  decoration: InputDecoration(
                                    hintText: 'Search a place or address',
                                    prefixIcon: const Icon(
                                      Icons.search_rounded,
                                    ),
                                    suffixIcon: _searching
                                        ? const Padding(
                                            padding: EdgeInsets.all(14),
                                            child: SizedBox(
                                              width: 18,
                                              height: 18,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                              ),
                                            ),
                                          )
                                        : IconButton(
                                            tooltip: 'Search places',
                                            onPressed: () => _searchPlaces(
                                              _searchController.text,
                                            ),
                                            icon: const Icon(
                                              Icons.arrow_forward_rounded,
                                            ),
                                          ),
                                    border: InputBorder.none,
                                    contentPadding: const EdgeInsets.symmetric(
                                      vertical: 15,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        if (_searchResults.isNotEmpty || _searchError != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 10, left: 52),
                            child: Material(
                              color: colors.surface,
                              borderRadius: BorderRadius.circular(16),
                              elevation: 4,
                              clipBehavior: Clip.antiAlias,
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: size.height * 0.34,
                                ),
                                child: _searchResults.isEmpty
                                    ? Padding(
                                        padding: const EdgeInsets.all(16),
                                        child: Text(
                                          _searchError!,
                                          style: TextStyle(
                                            color: colors.onSurfaceVariant,
                                          ),
                                        ),
                                      )
                                    : ListView.separated(
                                        shrinkWrap: true,
                                        padding: EdgeInsets.zero,
                                        itemCount: _searchResults.length,
                                        separatorBuilder: (_, _) => Divider(
                                          height: 1,
                                          color: colors.outlineVariant,
                                        ),
                                        itemBuilder: (context, index) {
                                          final result = _searchResults[index];
                                          return ListTile(
                                            leading: Icon(
                                              Icons.location_on_outlined,
                                              color: colors.primary,
                                            ),
                                            title: Text(
                                              result.label,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            onTap: () =>
                                                _selectSearchResult(result),
                                          );
                                        },
                                      ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            right: 20,
            bottom: 218,
            child: SafeArea(
              child: FloatingActionButton.small(
                heroTag: 'claimLocationMyLocation',
                tooltip: 'Use my current location',
                onPressed: _locating ? null : _useMyLocation,
                child: _locating
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.my_location_rounded),
              ),
            ),
          ),
          Positioned(
            left: 16,
            right: 16,
            bottom: 0,
            child: SafeArea(
              top: false,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(18, 18, 18, 12),
                    decoration: BoxDecoration(
                      color: colors.surface,
                      borderRadius: BorderRadius.circular(24),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.16),
                          blurRadius: 20,
                          offset: const Offset(0, -4),
                        ),
                      ],
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                color: colors.primaryContainer,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Icon(
                                Icons.location_on_rounded,
                                color: colors.primary,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Vigil location',
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleSmall
                                        ?.copyWith(fontWeight: FontWeight.w800),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    _selectedPlaceLabel ??
                                        'Move the map until the pin marks the exact place',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: Theme.of(context).textTheme.bodySmall
                                        ?.copyWith(
                                          color: colors.onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          onPressed: _resolving ? null : _confirmLocation,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(52),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          icon: _resolving
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.check_rounded),
                          label: Text(
                            _resolving
                                ? 'Getting address...'
                                : 'Confirm location',
                          ),
                        ),
                        const SizedBox(height: 6),
                        const SizedBox(
                          height: 14,
                          child: DayungMapAttribution(
                            alignment: Alignment.centerLeft,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
