// ignore_for_file: non_constant_identifier_names

import 'dart:async';
import 'dart:math';

import 'package:capstone_app/screens/dayung_map_page.dart';
import 'package:capstone_app/shared/dayung_map_error_snackbar.dart';
import 'package:capstone_app/shared/dayung_map_attribution.dart';
import 'package:capstone_app/Providers/role_router.dart';
import 'package:capstone_app/utils/dayung_service_tags.dart';
import 'package:capstone_app/utils/dayung_similarity.dart';
import 'package:capstone_app/ui/loading/page_skeleton.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' as ll;
import 'package:maplibre_gl/maplibre_gl.dart' as ml;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/foundation.dart' show Factory, kDebugMode, kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';

const Color kPrimary = Color(0xFF3B82F6);
const Color kPrimaryDark = Color(0xFF1E40AF);
const Color kAccent = Color(0xFF10B981);
const Color kWarn = Color(0xFFF59E0B);
const Color kDanger = Color(0xFFEF4444);
const Color kBg = Color(0xFFF8FAFC);
const Color kCardBg = Color(0xFFFFFFFF);
const Color kSubText = Color(0xFF6B7280);
const Color kText = Color(0xFF111827);
const Color kBorderColor = Color(0xFFE5E7EB);

class QuestionnaireScreen extends StatefulWidget {
  final String userId;
  final String role;
  final bool showPreferences;
  final bool returnToCaller;

  const QuestionnaireScreen({
    super.key,
    required this.userId,
    required this.role,
    this.showPreferences = true,
    this.returnToCaller = false,
  });

  @override
  State<QuestionnaireScreen> createState() => _QuestionnaireScreenState();
}

class _QuestionnaireScreenState extends State<QuestionnaireScreen> {
  final _formKey = GlobalKey<FormState>();

  String? contribution_amount;
  String? membership_payment;
  String? penalty_payment;
  String? payment_method;
  String? meeting_frequency;
  String? penalty_policy;
  List<dynamic> suggestedUnits = [];
  bool isLoading = false;
  bool isSubmitting = false;
  final Map<String, bool> selectedServiceTags = {};
  Timer? _preferenceSaveTimer;
  Future<void> _preferenceSaveQueue = Future<void>.value();

  double? userLat; // <-- Set this to the user's latitude
  double? userLng; // <-- Set this to the user's longitude

  double? selectedDistanceKm; // <-- Add this for distance filter

  Future<void> applyToDayungUnit(String userId, int dayungUnitId) async {
    await Supabase.instance.client.from('applications').insert({
      'user_id': userId,
      'dayung_unit_id': dayungUnitId,
      'status': 'pending',
    });
  }

  // Helper to get the correct dayung_unit_id from a unit map
  int? getDayungUnitId(Map<String, dynamic> unit) {
    final raw = unit['dayung_unit_id'] ?? unit['id'];
    if (raw is int) return raw;
    return int.tryParse('$raw');
  }

  // Ang mosunod nga function nag-encode sa user preferences ngadto sa binary vector.
  // Gigamit kini para sa cosine similarity matching sa Dayung units.
  /* 3 for meeting frequency
3 for payment method
7 for registration fee
7 for membership payment
7 for penalty payment
9 service tag positions*/

  List<double> _generatePreferenceVector() {
    return generateDayungPreferenceVector({
      'meeting_frequency': meeting_frequency,
      'payment_method': payment_method,
      'contribution_amount': contribution_amount,
      'membership_payment': membership_payment,
      'penalty_payment': penalty_payment,
      for (final label in dayungServiceTagLabels)
        dayungServiceTagColumns[label]!: selectedServiceTags[label] ?? false,
    });
  }

  /// Nag-compute sa cosine similarity tali sa user preference vector `u`
  /// ug sa Dayung unit vector `d`.
  ///
  /// Formula:
  /// cosine_similarity(U, D) = (U ⋅ D) / (||U|| * ||D||)
  ///
  /// Asa:
  /// - U ⋅ D mao ang dot product sa duha ka vectors
  /// - ||U|| ug ||D|| mao ang magnitudes (gitas-on) sa vectors
  ///
  /// Ang resulta kay gikan -1 hangtod 1:
  /// - 1 → parehas kaayo (dako og similarity)
  /// - 0 → walay kalabotan
  /// - -1 → supak kaayo (opposite)
  ///
  /// Gigamit kini para i-ranggo ang Dayung units base sa kaparehas sa user preferences.
  double cosineSimilarity(List<double> u, List<double> d) {
    if (u.length != d.length || u.isEmpty) return 0.0;
    double dot = 0, magU = 0, magD = 0;
    for (int i = 0; i < u.length; i++) {
      dot += u[i] * d[i];
      magU += u[i] * u[i];
      magD += d[i] * d[i];
    }
    const eps = 1e-10;
    if (magU < eps || magD < eps) return 0.0;
    return dot / (sqrt(magU) * sqrt(magD));
  }

  // Helper function para maghimo og vector gikan sa dayung_rules row.
  // Gigamit kini para sa local similarity matching.
  List<double> _buildRuleVector(Map<String, dynamic> rule) =>
      buildDayungRuleVector(rule);

  // Kini nga function mopangita og Dayung units, maghimo sa ilang vectors,
  // ug mosort base sa cosine similarity sa user preference vector.
  // Dinhi gyud mahitabo ang matching ug ranking.
  Future<void> _fetchSuggestionsLocal() async {
    setState(() => isLoading = true);
    try {
      final userVector = _generatePreferenceVector();

      // Fetch rules joined with unit info for location
      final resp = await Supabase.instance.client
          .from('dayung_rules')
          .select(
            'id,dayung_unit_id,dayung_unit_name,meeting_frequency,collection_fee_range,exactamountforcollection,membership_payment,exactamountformembership,penalty_payment,exactpenaltypayment,payment_method,${dayungServiceTagLabels.map((label) => dayungServiceTagColumns[label]!).join(',')},'
            'dayung_units(latitude,longitude,barangay,city,province)',
          );

      final rules = <Map<String, dynamic>>[];
      for (final raw in resp) {
        final m = Map<String, dynamic>.from(raw as Map);

        // Merge unit info for location
        final unit = m['dayung_units'];
        if (unit is Map) {
          m['latitude'] = unit['latitude'];
          m['longitude'] = unit['longitude'];
          m['barangay'] = unit['barangay'];
          m['city'] = unit['city'];
          m['province'] = unit['province'];
        }

        // Build vector from rule columns
        m['__parsedVector'] = _buildRuleVector(m);

        rules.add(m);
      }

      // Sort by similarity * attribute match boost
      // Dinhi gigamit ang cosine similarity ug ang attributeMatchBoost para i-ranggo ang Dayung units.
      // Ang resulta kay mas taas ang score sa units nga daghan og exact match sa gipili sa user.
      rules.sort((a, b) {
        final va = (a['__parsedVector'] as List<double>? ?? const []);
        final vb = (b['__parsedVector'] as List<double>? ?? const []);
        final hybridA = computeHybridScore(userVector, va);
        final hybridB = computeHybridScore(userVector, vb);
        return hybridB.finalScore.compareTo(hybridA.finalScore);
      });

      setState(() => suggestedUnits = rules);
      if (kDebugMode) {
        _rankPassingUnits(rules, userVector, logDebug: true);
      }
    } catch (e) {
      debugPrint('DEBUG: Local fetch error: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Local similarity error: $e')));
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  Future<void> _fetchSuggestions() async {
    await _fetchSuggestionsLocal();
  }

  Future<void> _savePreferences({
    int? selectedUnitId,
    bool showSubmitting = false,
  }) async {
    _preferenceSaveTimer?.cancel();
    final previousSave = _preferenceSaveQueue;
    final currentSave = Completer<void>();
    _preferenceSaveQueue = currentSave.future;
    final payload = {
      'user_id': widget.userId,
      'meeting_frequency': meeting_frequency,
      'penalty_policy': penalty_policy,
      'contribution_amount': contribution_amount,
      'membership_payment': membership_payment,
      'penalty_payment': penalty_payment,
      'payment_method': payment_method,
      if (selectedUnitId != null) 'selected_unit_id': selectedUnitId,
      for (final label in dayungServiceTagLabels)
        dayungServiceTagColumns[label]!: selectedServiceTags[label] ?? false,
    };

    if (showSubmitting && mounted) setState(() => isSubmitting = true);
    try {
      await previousSave;
      await Supabase.instance.client
          .from('user_preferences')
          .upsert(payload, onConflict: 'user_id')
          .timeout(const Duration(seconds: 10));
    } catch (e, st) {
      debugPrint('Save preferences failed: $e\n$st');
      rethrow;
    } finally {
      currentSave.complete();
      if (showSubmitting && mounted) setState(() => isSubmitting = false);
    }
  }

  void _schedulePreferenceSave() {
    _preferenceSaveTimer?.cancel();
    _preferenceSaveTimer = Timer(const Duration(milliseconds: 400), () async {
      try {
        await _savePreferences();
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save preferences: $e')),
        );
      }
    });
  }

  @override
  void initState() {
    super.initState();
    selectedDistanceKm = 5;
    _loadSavedPreferences();
    _fetchUserAddress();
  }

  @override
  void dispose() {
    _preferenceSaveTimer?.cancel();
    super.dispose();
  }

  String? userBarangay, userCity, userProvince;

  Future<void> _loadSavedPreferences() async {
    try {
      final resp = await Supabase.instance.client
          .from('user_preferences')
          .select(
            'meeting_frequency, contribution_amount, membership_payment, '
            'penalty_payment, payment_method, penalty_policy, '
            '${dayungServiceTagLabels.map((label) => dayungServiceTagColumns[label]!).join(',')}',
          )
          .eq('user_id', widget.userId)
          .maybeSingle();

      if (resp != null && mounted) {
        setState(() {
          meeting_frequency = resp['meeting_frequency'] as String?;
          contribution_amount = normalizeDayungFeeRange(
            resp['contribution_amount'],
          );
          membership_payment = normalizeDayungFeeRange(
            resp['membership_payment'],
          );
          penalty_payment = normalizeDayungFeeRange(resp['penalty_payment']);
          payment_method = resp['payment_method'] as String?;
          penalty_policy = resp['penalty_policy'] as String?;

          for (final label in dayungServiceTagLabels) {
            final column = dayungServiceTagColumns[label]!;
            selectedServiceTags[label] = resp[column] == true;
          }
        });
      }
    } catch (e) {
      debugPrint('Failed to load saved preferences: $e');
    } finally {
      if (mounted) await _fetchSuggestions();
    }
  }

  Future<void> _fetchUserAddress() async {
    try {
      final resp = await Supabase.instance.client
          .from('users')
          .select('barangay,city,province,latitude,longitude')
          .eq('id', widget.userId)
          .single();
      if (!mounted) return;
      setState(() {
        userBarangay = resp['barangay'];
        userCity = resp['city'];
        userProvince = resp['province'];
        userLat = resp['latitude'] != null
            ? double.tryParse('${resp['latitude']}')
            : null;
        userLng = resp['longitude'] != null
            ? double.tryParse('${resp['longitude']}')
            : null;
      });
      if (userLat == null || userLng == null) {
        await geocodeAndSaveUserLocation();
      }
      debugPrint(
        'DEBUG: User Address for ID ${widget.userId}: '
        'Barangay: $userBarangay, City: $userCity, Province: $userProvince, '
        'Latitude: $userLat, Longitude: $userLng',
      );
    } catch (e) {
      debugPrint('Failed to fetch user address: $e');
    }
  }

  Future<void> geocodeAndSaveUserLocation() async {
    if (userBarangay == null || userCity == null || userProvince == null) {
      return;
    }
    final address =
        '${userBarangay!}, ${userCity!}, ${userProvince!}, Philippines';
    final url =
        'https://nominatim.openstreetmap.org/search?q=${Uri.encodeComponent(address)}&format=json&limit=1';
    try {
      final response = await http.get(
        Uri.parse(url),
        headers: {'User-Agent': 'capstone-app/1.0 (your@email.com)'},
      );
      if (response.statusCode == 200) {
        final results = json.decode(response.body);
        if (results is List && results.isNotEmpty) {
          final lat = double.tryParse(results[0]['lat']);
          final lon = double.tryParse(results[0]['lon']);
          if (lat != null && lon != null) {
            // Save to users table
            await Supabase.instance.client
                .from('users')
                .update({'latitude': lat, 'longitude': lon})
                .eq('id', widget.userId);
            if (!mounted) return;
            setState(() {
              userLat = lat;
              userLng = lon;
            });
            debugPrint('Geocoded: $address → $lat, $lon');
          }
        }
      }
    } catch (e) {
      debugPrint('Geocoding failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.showPreferences) {
      return Scaffold(
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        body: SizedBox.shrink(),
      );
    }

    final width = MediaQuery.of(context).size.width;
    final isWide = width > 700;

    return Scaffold(
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      body: SafeArea(
        child: Column(
          children: [
            // Modern Curved Header
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 36),
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [kPrimaryDark, kPrimary],
                ),
                borderRadius: BorderRadius.vertical(
                  bottom: Radius.circular(32),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Dayung Preferences',
                    style: TextStyle(
                      fontSize: isWide ? 28 : 22,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      fontFamily: 'Montserrat',
                      letterSpacing: 0.3,
                      shadows: const [
                        Shadow(
                          color: Colors.black26,
                          offset: Offset(0, 1),
                          blurRadius: 2,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Set your preferences to get the best Dayung unit suggestions.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontSize: 15,
                      fontFamily: 'OpenSans',
                    ),
                  ),
                ],
              ),
            ),
            // Main Content
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: const BoxDecoration(
                  color: kBg,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
                ),
                child: _buildBody(context, isWide),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Helper function para sa attribute match boost
  // Kini nga function nag-compute og "boost" score base sa pila ka user-selected features (1s sa user vector)
  // nga nag-match pud sa Dayung unit vector. Gigamit ang formula:
  // AttributeMatch(U, D) = 1 + λ * (#matched_selected / #selected)
  // Asa:
  // - #matched_selected = pila ka features nga 1 sa user vector ug 1 pud sa unit vector (nagmatch)
  // - #selected = total nga 1s sa user vector (user-selected features)
  // - λ = boost factor (default 0.25)
  // Ang resulta kay gamultiply sa cosine similarity score para mahatagan og extra weight ang units nga daghan og exact match sa gipili sa user.
  double attributeMatchBoost(
    List<double> user,
    List<double> unit, {
    double lambda = 0.25,
  }) {
    int selected = 0;
    int matched = 0;
    for (int i = 0; i < user.length; i++) {
      if (user[i] == 1.0) {
        selected++;
        if (unit[i] == 1.0) matched++;
      }
    }
    if (selected == 0) return 1.0;
    return 1.0 + lambda * (matched / selected);
  }

  int _countSelectedPreferences() {
    return countDayungPreferences({
      'meeting_frequency': meeting_frequency,
      'payment_method': payment_method,
      'contribution_amount': contribution_amount,
      'membership_payment': membership_payment,
      'penalty_payment': penalty_payment,
      for (final label in dayungServiceTagLabels)
        dayungServiceTagColumns[label]!: selectedServiceTags[label] ?? false,
    });
  }

  List<dynamic> _rankPassingUnits(
    List<dynamic> units,
    List<double> userVector, {
    bool logDebug = false,
  }) {
    const double similarityThreshold = 0.300;
    final selectedPreferenceCount = _countSelectedPreferences();
    final hasEnoughPreferences = hasEnoughRecommendationPreferences(
      selectedPreferenceCount,
    );
    final eligible = <Map<String, dynamic>>[];
    final rejected = <Map<String, dynamic>>[];
    final scoredUnits = <Map<String, dynamic>>[];

    for (final unit in units) {
      final unitVector =
          (unit['__parsedVector'] as List<double>? ?? const <double>[]);
      final hybrid = computeHybridScore(userVector, unitVector);
      final lat = double.tryParse('${unit['latitude']}');
      final lng = double.tryParse('${unit['longitude']}');
      double? distanceKm;
      if (userLat != null && userLng != null && lat != null && lng != null) {
        distanceKm = dayungDistanceKm(userLat!, userLng!, lat, lng);
      }
      final matchPercentage = hybridScoreAsPercentage(
        hybrid.finalScore,
        distanceKm: distanceKm,
      );

      final scoredUnit = {
        ...Map<String, dynamic>.from(unit as Map),
        '__unitVector': unitVector,
        '__cosineSimilarity': hybrid.cosineSimilarity,
        '__dotProduct': hybrid.dotProduct,
        '__userMagnitude': hybrid.userMagnitude,
        '__unitMagnitude': hybrid.unitMagnitude,
        '__attributeMatchBoost': hybrid.attributeMatchBoost,
        '__hybridScore': hybrid.finalScore,
        '__matchPercentage': matchPercentage,
        '__combinedMatchScore': matchPercentage,
        '__distanceKm': distanceKm,
        '__matchedSelectedCount': hybrid.matchedSelectedCount,
        '__selectedCount': hybrid.selectedCount,
      };
      scoredUnits.add(scoredUnit);
      if (!hasEnoughPreferences || hybrid.finalScore < similarityThreshold) {
        rejected.add(scoredUnit);
      } else {
        eligible.add(scoredUnit);
      }
    }

    int compareByDistanceThenScore(
      Map<String, dynamic> a,
      Map<String, dynamic> b,
    ) {
      final distanceA = (a['__distanceKm'] as num?)?.toDouble();
      final distanceB = (b['__distanceKm'] as num?)?.toDouble();

      if (distanceA != null && distanceB != null) {
        final distanceCmp = distanceA.compareTo(distanceB);
        if (distanceCmp != 0) return distanceCmp;
      } else if (distanceA != null && distanceB == null) {
        return -1;
      } else if (distanceA == null && distanceB != null) {
        return 1;
      }

      final scoreCmp = ((b['__combinedMatchScore'] as num?) ?? 0).compareTo(
        (a['__combinedMatchScore'] as num?) ?? 0,
      );
      if (scoreCmp != 0) return scoreCmp;

      return (a['dayung_unit_name'] ?? a['id'] ?? '').toString().compareTo(
        (b['dayung_unit_name'] ?? b['id'] ?? '').toString(),
      );
    }

    eligible.sort(compareByDistanceThenScore);
    final nearEligible = selectedDistanceKm != null && selectedDistanceKm! > 0
        ? eligible.where((unit) {
            final distance = unit['__distanceKm'] as double?;
            return distance != null && distance <= selectedDistanceKm!;
          }).toList()
        : <Map<String, dynamic>>[];

    final rankedSource = nearEligible.isNotEmpty ? nearEligible : eligible;
    final recommendations = rankedSource.take(3).toList();
    if (logDebug) {
      _logRecommendationDebug(
        userVector: userVector,
        scoredUnits: scoredUnits,
        rankedRecommendations: recommendations,
        threshold: similarityThreshold,
        selectedPreferenceCount: selectedPreferenceCount,
      );
    }
    return recommendations;
  }

  void _updatePreference(VoidCallback update) {
    setState(update);
    _schedulePreferenceSave();
    if (kDebugMode) {
      final userVector = _generatePreferenceVector();
      _rankPassingUnits(suggestedUnits, userVector, logDebug: true);
    }
  }

  void _logRecommendationDebug({
    required List<double> userVector,
    required List<Map<String, dynamic>> scoredUnits,
    required List<Map<String, dynamic>> rankedRecommendations,
    required double threshold,
    required int selectedPreferenceCount,
  }) {
    if (!kDebugMode) return;

    String unitName(Map<String, dynamic> unit) =>
        (unit['dayung_unit_name'] ?? 'Unnamed Unit').toString();
    String unitId(Map<String, dynamic> unit) =>
        '${unit['dayung_unit_id'] ?? unit['id'] ?? 'unknown'}';
    int compareUnitIds(Map<String, dynamic> a, Map<String, dynamic> b) {
      final idA = int.tryParse(unitId(a));
      final idB = int.tryParse(unitId(b));
      if (idA != null && idB != null) return idA.compareTo(idB);
      return unitId(a).compareTo(unitId(b));
    }

    String distanceText(Map<String, dynamic> unit) {
      final distance = (unit['__distanceKm'] as num?)?.toDouble();
      return distance == null
          ? 'Distance unavailable'
          : '${distance.toStringAsFixed(2)} km';
    }

    debugPrint('=== DAYUNG MATCH DEBUG ===');
    debugPrint('User ID: ${widget.userId}');
    debugPrint(
      'Latitude and Longitude (of the user): '
      '${userLat?.toStringAsFixed(6) ?? 'Not set'}, '
      '${userLng?.toStringAsFixed(6) ?? 'Not set'}',
    );
    debugPrint(
      'DEBUG: User Preference Vector len=${userVector.length}\n'
      '${formatDayungPreferenceVector(userVector)}',
    );
    debugPrint(
      'Selected preferences: $selectedPreferenceCount/'
      '$minimumRecommendationPreferenceCount required',
    );

    final unitsForDebug = [...scoredUnits]..sort(compareUnitIds);
    for (final unit in unitsForDebug) {
      final unitVector =
          unit['__unitVector'] as List<double>? ?? const <double>[];
      final cosine = (unit['__cosineSimilarity'] as num?)?.toDouble() ?? 0.0;
      final dotProduct = (unit['__dotProduct'] as num?)?.toDouble() ?? 0.0;
      final userMagnitude =
          (unit['__userMagnitude'] as num?)?.toDouble() ?? 0.0;
      final unitMagnitude =
          (unit['__unitMagnitude'] as num?)?.toDouble() ?? 0.0;
      final cosineTerms = userVector.length == unitVector.length
          ? List.generate(
              userVector.length,
              (index) =>
                  '(${userVector[index].toStringAsFixed(0)}x'
                  '${unitVector[index].toStringAsFixed(0)})',
            ).join(' + ')
          : 'Unavailable (vector lengths differ)';
      final matched = unit['__matchedSelectedCount'] ?? 0;
      final selected = unit['__selectedCount'] ?? 0;
      final attribute =
          (unit['__attributeMatchBoost'] as num?)?.toDouble() ?? 1.0;
      final score = (unit['__hybridScore'] as num?)?.toDouble() ?? 0.0;
      debugPrint(
        '\n DEBUG: Unit ID:${unitId(unit)} Vector:\n'
        '${formatDayungPreferenceVector(unitVector)}',
      );
      debugPrint(
        'Cosine calculation: $cosineTerms = '
        '${dotProduct.toStringAsFixed(3)}; '
        'Cosine = ${dotProduct.toStringAsFixed(3)} / '
        '(${userMagnitude.toStringAsFixed(3)} x '
        '${unitMagnitude.toStringAsFixed(3)}) = '
        '${cosine.toStringAsFixed(3)}',
      );
      debugPrint(
        'Cosine=${cosine.toStringAsFixed(3)}, '
        'Matched=$matched/$selected, '
        'Attribute=${attribute.toStringAsFixed(3)}, '
        'Final=${score.toStringAsFixed(3)}, '
        'Threshold=${threshold.toStringAsFixed(3)}, '
        'Distance=${distanceText(unit)}, '
        'Status=${!hasEnoughRecommendationPreferences(selectedPreferenceCount)
            ? 'REJECT (select 5+ preferences)'
            : score >= threshold
            ? 'PASS'
            : 'REJECT'}',
      );
      final preferencePercentage = hybridScoreAsPercentage(score);
      final distanceKm = (unit['__distanceKm'] as num?)?.toDouble();
      if (distanceKm == null) {
        debugPrint(
          'Match breakdown — ${unitName(unit)}: '
          'Preferences=${preferencePercentage.toStringAsFixed(1)}% + '
          'Location=N/A = ${preferencePercentage.toStringAsFixed(1)}% '
          '(preferences only)',
        );
      } else {
        final locationPercentage =
            (1 - distanceKm / dayungLocationRadiusKm).clamp(0, 1) * 100;
        final weightedPreferences =
            preferencePercentage * (1 - dayungLocationMatchWeight);
        final weightedLocation = locationPercentage * dayungLocationMatchWeight;
        final combinedPercentage =
            (unit['__matchPercentage'] as num?)?.toDouble() ??
            weightedPreferences + weightedLocation;
        debugPrint(
          'Match breakdown — ${unitName(unit)}: '
          'Preferences (${(1 - dayungLocationMatchWeight) * 100}%): '
          '${weightedPreferences.toStringAsFixed(1)}% + '
          'Location (${(dayungLocationMatchWeight * 100)}%): '
          '${weightedLocation.toStringAsFixed(1)}% '
          '(${locationPercentage.toStringAsFixed(1)}% at '
          '${distanceKm.toStringAsFixed(2)} km) = '
          '${combinedPercentage.toStringAsFixed(1)}%',
        );
      }
      debugPrint('');
    }

    debugPrint('TOP RECOMMENDATIONS (${rankedRecommendations.length}):');
    if (rankedRecommendations.isEmpty) {
      debugPrint('None');
    }
    for (var index = 0; index < rankedRecommendations.length; index++) {
      final unit = rankedRecommendations[index];
      debugPrint(
        '${index + 1}. ${unitName(unit)} (ID: ${unitId(unit)}) | '
        'Final=${(unit['__hybridScore'] as num).toStringAsFixed(3)} | '
        'Distance=${distanceText(unit)}',
      );
    }
  }

  Widget _buildBody(BuildContext context, bool isWide) {
    if (isLoading) {
      return const DayungPageSkeleton(
        layout: DayungSkeletonLayout.detail,
        padding: EdgeInsets.all(20),
      );
    }

    final userVector = _generatePreferenceVector();
    final selectedPreferenceCount = _countSelectedPreferences();
    final filteredUnits = _rankPassingUnits(suggestedUnits, userVector);

    return RefreshIndicator(
      onRefresh: () async => _fetchSuggestions(),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 24),
        children: [
          // Preferences Form Card
          Card(
            elevation: 4,
            color: kCardBg,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
              child: Form(
                key: _formKey,
                child: Column(
                  children: [
                    _buildDropdown(
                      label: 'Meeting Schedule',
                      description:
                          'The schedule for regular meetings of Dayung members',
                      items: ['Weekly', 'Monthly', 'Needed'],
                      value: meeting_frequency,
                      onChanged: (v) =>
                          _updatePreference(() => meeting_frequency = v),
                    ),
                    _buildDropdown(
                      label: 'Available Payment Method',
                      description:
                          'The accepted payment methods for contributions and fees.',
                      items: ['Cash', 'GCash', 'Both'],
                      value: payment_method,
                      onChanged: (v) =>
                          _updatePreference(() => payment_method = v),
                    ),
                    _buildDropdown(
                      label: 'Death Contribution',
                      description:
                          'The amount collected from members to provide financial assistance to the family of a deceased member.',
                      items: [
                        '50-99',
                        '100-149',
                        '150-199',
                        '200-249',
                        '250-299',
                        '300-399',
                        '400 plus',
                      ],
                      value: contribution_amount,
                      onChanged: (v) =>
                          _updatePreference(() => contribution_amount = v),
                    ),
                    _buildDropdown(
                      label: 'Membership Fee',
                      description:
                          'The payment required for new applicants to become members of the Dayung',
                      items: [
                        '50-99',
                        '100-149',
                        '150-199',
                        '200-249',
                        '250-299',
                        '300-399',
                        '400 plus',
                      ],
                      value: membership_payment,
                      onChanged: (v) =>
                          _updatePreference(() => membership_payment = v),
                    ),
                    _buildDropdown(
                      label: 'Penalty Payment',
                      description:
                          'The additional amount a member must pay for late contributions or delayed payments.',
                      items: [
                        '50-99',
                        '100-149',
                        '150-199',
                        '200-249',
                        '250-299',
                        '300-399',
                        '400 plus',
                      ],
                      value: penalty_payment,
                      onChanged: (v) =>
                          _updatePreference(() => penalty_payment = v),
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Preferred Support Services',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: kPrimaryDark,
                          fontFamily: 'Montserrat',
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Select the support services you want.',
                        style: TextStyle(
                          fontSize: 13,
                          color: kSubText,
                          fontFamily: 'OpenSans',
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: dayungServiceTagLabels.map((label) {
                        return FilterChip(
                          label: Text(label),
                          selected: selectedServiceTags[label] ?? false,
                          onSelected: (value) {
                            _updatePreference(() {
                              selectedServiceTags[label] = value;
                            });
                          },
                          side: const BorderSide(color: kBorderColor),
                          selectedColor: kPrimary.withValues(alpha: 0.16),
                          checkmarkColor: kPrimary,
                        );
                      }).toList(),
                    ),
                    // const SizedBox(height: 18),
                    // Distance Filter Slider
                    // Row(
                    //   children: [
                    //     const Icon(Icons.location_on, color: kPrimaryDark),
                    //     const SizedBox(width: 8),
                    //     Expanded(
                    //       child: Slider(
                    //         value: selectedDistanceKm ?? 5,
                    //         min: 1,
                    //         max: 20,
                    //         divisions: 19,
                    //         label:
                    //             '${selectedDistanceKm?.toStringAsFixed(0) ?? 5} km',
                    //         activeColor: kPrimary,
                    //         onChanged: (v) =>
                    //             setState(() => selectedDistanceKm = v),
                    //       ),
                    //     ),
                    //     Text(
                    //       '${selectedDistanceKm?.toStringAsFixed(0) ?? 5} km',
                    //       style: const TextStyle(
                    //         color: kPrimaryDark,
                    //         fontWeight: FontWeight.bold,
                    //       ),
                    //     ),
                    //   ],
                    // ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          // Suggestions List
          if (filteredUnits.isNotEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'Suggested Dayung Units',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: kPrimaryDark,
                  fontSize: 17,
                  fontFamily: 'Montserrat',
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                userLat == null || userLng == null
                    ? 'Location is unavailable; percentages use preferences only.'
                    : 'Match score: preferences 70% + distance 30% (within 20 km).',
                style: const TextStyle(
                  color: kSubText,
                  fontSize: 13,
                  fontFamily: 'OpenSans',
                ),
              ),
            ),
            ...filteredUnits.map((unit) {
              final matchPercentage = (unit['__matchPercentage'] as num?)
                  ?.toDouble();
              return Container(
                margin: const EdgeInsets.only(bottom: 16),
                child: Card(
                  elevation: 4,
                  color: kCardBg,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 16,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        CircleAvatar(
                          radius: 28,
                          backgroundColor: kAccent.withValues(alpha: 0.10),
                          child: const Icon(
                            Icons.home,
                            color: kAccent,
                            size: 28,
                          ),
                        ),
                        const SizedBox(width: 18),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                unit['dayung_unit_name'] ?? 'Unnamed Unit',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: kText,
                                  fontFamily: 'Montserrat',
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                [
                                      if (unit['barangay'] != null)
                                        unit['barangay'],
                                      if (unit['city'] != null) unit['city'],
                                      if (unit['province'] != null)
                                        unit['province'],
                                    ]
                                    .where(
                                      (e) =>
                                          e != null && e.toString().isNotEmpty,
                                    )
                                    .join(', '),
                                style: const TextStyle(
                                  color: kSubText,
                                  fontSize: 14,
                                  fontFamily: 'OpenSans',
                                ),
                              ),
                              if (matchPercentage != null) ...[
                                const SizedBox(height: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 11,
                                    vertical: 7,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEAF7F1),
                                    borderRadius: BorderRadius.circular(24),
                                  ),
                                  child: Text(
                                    '${matchPercentage.toStringAsFixed(0)}% match',
                                    style: const TextStyle(
                                      color: kAccent,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w800,
                                      fontFamily: 'OpenSans',
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          icon: const Icon(Icons.map, color: Colors.white),
                          label: const Text(
                            'Map',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: kPrimary,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          onPressed: () async {
                            final lat = unit['latitude'] as double?;
                            final lng = unit['longitude'] as double?;
                            if (lat == null || lng == null) {
                              if (!mounted) return;
                              showDayungMapErrorSnackBar(
                                context,
                                title: 'Location unavailable',
                                message: 'No location set for this Dayung.',
                                icon: Icons.location_off_rounded,
                              );
                              return;
                            }
                            await Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (_) => DayungMapPage(
                                  dayung: {
                                    ...unit,
                                    // Always ensure dayung_unit_id is present and used
                                    'dayung_unit_id': getDayungUnitId(unit),
                                  },
                                  isApplied: false,
                                  isMember: false,
                                ),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ] else if (!hasEnoughRecommendationPreferences(
            selectedPreferenceCount,
          )) ...[
            const SizedBox(height: 32),
            Center(
              child: Column(
                children: [
                  Icon(
                    Icons.tune,
                    size: 56,
                    color: kSubText.withValues(alpha: 0.45),
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'Choose at least 5 preferences to see recommendations.',
                    style: TextStyle(
                      color: kSubText,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Selected: $selectedPreferenceCount/'
                    '$minimumRecommendationPreferenceCount',
                    style: TextStyle(
                      color: kSubText.withValues(alpha: 0.7),
                      fontSize: 14,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ] else ...[
            const SizedBox(height: 32),
            Center(
              child: Column(
                children: [
                  Icon(
                    Icons.search_off,
                    size: 64,
                    color: kSubText.withValues(alpha: 0.25),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    'No suggestions found with the given preferences.',
                    style: TextStyle(
                      color: kSubText,
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 16),
          // Modern Skip Button
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: ElevatedButton.icon(
              icon: Icon(
                widget.returnToCaller ? Icons.arrow_back : Icons.arrow_forward,
                color: Colors.white,
              ),
              label: Text(
                widget.returnToCaller ? 'Save & Return' : 'Skip & Continue',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  fontFamily: 'Montserrat',
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: kAccent,
                foregroundColor: Colors.white,
                minimumSize: const Size.fromHeight(52),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
                elevation: 2,
              ),
              onPressed: isSubmitting
                  ? null
                  : () async {
                      _preferenceSaveTimer?.cancel();
                      final navigator = Navigator.of(context);
                      try {
                        await _savePreferences(showSubmitting: true);
                      } catch (e) {
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Could not save preferences: $e'),
                          ),
                        );
                        return;
                      }
                      if (!context.mounted) return;
                      if (widget.returnToCaller) {
                        navigator.pop();
                      } else {
                        navigator.pushReplacement(
                          MaterialPageRoute(builder: (_) => const RoleRouter()),
                        );
                      }
                    },
            ),
          ),
        ],
      ),
    );
  }
}

Widget _buildDropdown({
  required String label,
  String? description,
  required List<String> items,
  required String? value,
  required Function(String?) onChanged,
}) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: DropdownButtonFormField<String>(
      initialValue: items.contains(value) ? value : null,
      hint: Text('Select $label'),
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 12,
        ),
        suffixIcon: description == null
            ? null
            : Builder(
                builder: (context) => IconButton(
                  icon: const Icon(Icons.info_outline),
                  tooltip: 'About $label',
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (context) => AlertDialog(
                      title: Text(label),
                      content: Text(description),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: const Text('OK'),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
      items: items
          .map((item) => DropdownMenuItem(value: item, child: Text(item)))
          .toList(),
      onChanged: onChanged,
      validator: (_) => null,
    ),
  );
}

class DayungMapPreview extends StatelessWidget {
  final double latitude;
  final double longitude;

  const DayungMapPreview({
    super.key,
    required this.latitude,
    required this.longitude,
  });

  @override
  Widget build(BuildContext context) {
    if (kIsWeb) {
      return SizedBox(
        height: 120,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(20),
          child: FlutterMap(
            options: MapOptions(
              initialCenter: ll.LatLng(latitude, longitude),
              initialZoom: 14,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
              ),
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
              CircleLayer(
                circles: [
                  CircleMarker(
                    point: ll.LatLng(latitude, longitude),
                    radius: 26,
                    color: kAccent.withValues(alpha: 0.20),
                    borderColor: kAccent,
                    borderStrokeWidth: 2,
                  ),
                ],
              ),
              MarkerLayer(
                markers: [
                  Marker(
                    point: ll.LatLng(latitude, longitude),
                    width: 48,
                    height: 48,
                    child: Container(
                      decoration: BoxDecoration(
                        color: kAccent,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 3),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.22),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.apartment_rounded,
                        color: Colors.white,
                        size: 24,
                      ),
                    ),
                  ),
                ],
              ),
              const DayungMapAttribution(alignment: Alignment.bottomLeft),
            ],
          ),
        ),
      );
    }

    return SizedBox(
      height: 120,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: ml.MapLibreMap(
          styleString:
              'https://api.maptiler.com/maps/streets/style.json?key=ZgS5pYNNGTrRGUAnlS71',
          initialCameraPosition: ml.CameraPosition(
            target: ml.LatLng(latitude, longitude),
            zoom: 14,
          ),
          onMapCreated: (ml.MapLibreMapController? controller) async {
            if (controller == null) return;
            await controller.addCircle(
              ml.CircleOptions(
                geometry: ml.LatLng(latitude, longitude),
                circleRadius: 26,
                circleColor: '#10B981',
                circleOpacity: 0.20,
                circleStrokeColor: '#10B981',
                circleStrokeWidth: 2,
              ),
            );
            await controller.addSymbol(
              ml.SymbolOptions(
                geometry: ml.LatLng(latitude, longitude),
                iconImage: 'building-15',
                iconSize: 1.25,
                iconColor: '#2E7D32',
                iconHaloColor: '#FFFFFF',
                iconHaloWidth: 2,
                zIndex: 5,
              ),
            );
          },
          gestureRecognizers: <Factory<OneSequenceGestureRecognizer>>{
            Factory<EagerGestureRecognizer>(() => EagerGestureRecognizer()),
          },
          myLocationEnabled: false,
          compassEnabled: false,
          dragEnabled: true,
          scrollGesturesEnabled: true,
          rotateGesturesEnabled: false,
          tiltGesturesEnabled: false,
          zoomGesturesEnabled: true,
          attributionButtonMargins: const Point(8, 8),
          logoViewMargins: const Point(8, 8),
        ),
      ),
    );
  }
}

/*
  EXPLANATION SA DEBUG OUTPUT:

  Pananglitan:
  DEBUG: User Preference Vector len=28: [0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
  DEBUG: Unit ID:1 Similarity=0.632 Boost=1.250 Combined=0.791

  - Ang "User Preference Vector" nagpakita sa mga gipili sa user nga features (1 = gipili, 0 = wala).
  - Ang "Similarity" (0.632) mao ang cosine similarity score tali sa user vector ug sa unit vector, nagbase kung pila ka features ang nagmatch.
    > Gikuha ang dot product sa user vector ug unit vector (pila ka positions nga pareho og 1).
    > Gidivide sa product sa ilang magnitudes (gitas-on sa vector).
    > Pananglitan, kung ang unit vector kay [0, 1, 0, 0, 0, 0, 1, ...] pud:
    > Dot product = 1 (sa pos 1) + 1 (sa pos 6) = 2
    > Magnitude sa user vector = √(1² + 1²) = √2 ≈ 1.414
    > Magnitude sa unit vector = depende sa pila ka 1s, pananglitan √5 ≈ 2.236
    > Cosine similarity = 2 / (1.414 × 2.236) ≈ 0.632
  - Ang "Boost" (1.250) kay extra factor nga nagdepende kung pila ka gipili sa user nga na-match gyud sa unit (formula: 1 + λ * 
  (#matched_selected / #selected), default λ=0.25).
  - Ang "Combined" (0.791) mao ang final score nga gigamit para i-ranggo ug i-filter ang units: Similarity × Boost.
  - Mas taas ang combined score, mas dako ang posibilidad nga ang unit mo-fit sa user preferences.
*/

/* SIMILARITY EXPLANATION:
pila ang unit na tugma sa user \ (number of 1s sa user then squarerooted) * (number of 1s sa unit then squarerted)
example: 3 / (2.236 * 2.236) = 0.600

BOOST EXPLANATION:
1 + 0.25 x (pila ang unit na tugma sa user / number of 1s sa user)

COMBINE EXPLANATION::
similarity x boost = combined score
*/

/*GET THE KM

EXAMPLE:

lat2 − lat1 = 7.103253 − 7.058006 = 0.045247°
Distance ≈ 0.045247 × 111 ≈ 5.022 km   
lon2 − lon1 = 125.607820 − 125.608528 = -0.000708°
Distance ≈ 0.000708 × (111 × cos(7°)) ≈ 0.078 km   

Comparison:
Latitude difference → ~5.02 km
Longitude difference → ~0.08 km  

Conclusion:
The distance is almost entirely determined by the latitude difference. 
The longitude difference has a very small effect.*/
