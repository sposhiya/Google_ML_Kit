/// Result of parsing OCR text: full text, line-by-line list, and structured fields.
class ExtractedData {
  /// Complete raw text from the image.
  final String fullText;

  /// All lines (from blocks) for display.
  final List<String> lines;

  /// Structured key-value pairs. Keys like "Name", "Email", "Phone", "Address", etc.
  /// Use display order list for consistent UI.
  final Map<String, String> fields;

  const ExtractedData({
    required this.fullText,
    required this.lines,
    required this.fields,
  });

  bool get hasAnyText => fullText.trim().isNotEmpty;

  bool get hasAnyStructuredField =>
      fields.values.any((v) => v.trim().isNotEmpty);
}

// ── Regex patterns ──────────────────────────────────────────────────────────

final RegExp _emailRegex = RegExp(
  r'[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}',
  caseSensitive: false,
);

/// Matches phone numbers: optional +, optional country code, digits with
/// separators. Requires at least 7 digits total to avoid matching zip codes.
final RegExp _phoneRegex = RegExp(
  r'[\+]?[(]?\d{1,4}[)]?[-\s\./]?\d{1,5}[-\s\./]?\d{1,5}[-\s\./]?\d{0,5}',
);

/// Matches URLs with http(s) or www prefix.
final RegExp _urlRegex = RegExp(
  r'(?:https?://|www\.)[^\s,]+',
  caseSensitive: false,
);

/// Pattern "Label: value" or "Label - value"
final RegExp _labelValueRegex = RegExp(
  r'^([a-zA-Z][a-zA-Z\s\-]*?)\s*[:\-]\s*(.+)$',
  caseSensitive: false,
);

/// Common job title / designation keywords (case-insensitive match).
final RegExp _designationRegex = RegExp(
  r'\b(?:CEO|CTO|CFO|COO|CMO|CIO|VP|SVP|EVP|AVP|'
  r'President|Director|Manager|Founder|Co[\-\s]?Founder|Partner|'
  r'Head|Lead|Chief|Senior|Junior|Sr\.?|Jr\.?|'
  r'Engineer|Developer|Designer|Architect|Analyst|Consultant|Advisor|'
  r'Executive|Officer|Administrator|Coordinator|Specialist|'
  r'Professor|Doctor|Dr\.?|Advocate|Attorney|Lawyer|'
  r'Accountant|Auditor|Editor|Writer|'
  r'Sales|Marketing|Business\s+Development|'
  r'Chairman|Chairperson|Secretary|Treasurer|'
  r'General\s+Manager|Managing\s+Director|'
  r'Assistant|Associate|Principal|Supervisor)\b',
  caseSensitive: false,
);

/// Company suffixes that strongly indicate a company name.
final RegExp _companySuffixRegex = RegExp(
  r'\b(?:Ltd\.?|Limited|Inc\.?|Incorporated|Corp\.?|Corporation|'
  r'LLC|LLP|PLC|Pvt\.?\s*Ltd\.?|Private\s+Limited|'
  r'Co\.?|Company|Group|Holdings|Enterprises?|'
  r'Solutions|Technologies|Tech|Services|Industries|'
  r'Associates|Consultants|Consulting|Partners|'
  r'International|Global|Ventures|Labs?|Studio|Agency|'
  r'Foundation|Institute|Academy|University)\b',
  caseSensitive: false,
);

/// Words commonly found in addresses.
final RegExp _addressKeywordRegex = RegExp(
  r'\b(?:Street|St\.?|Road|Rd\.?|Avenue|Ave\.?|Boulevard|Blvd\.?|'
  r'Lane|Ln\.?|Drive|Dr\.?|Court|Ct\.?|Place|Pl\.?|'
  r'Suite|Ste\.?|Floor|Fl\.?|Block|Sector|'
  r'Building|Tower|Plaza|Mall|'
  r'Nagar|Colony|Vihar|Marg|Path|Chowk|'
  r'City|Town|Village|District|'
  r'North|South|East|West|'
  r'P\.?\s*O\.?\s*Box|Pin\s*code|Zip)\b',
  caseSensitive: false,
);

/// Indian PIN code pattern (6 digits, optionally preceded by dash/space).
final RegExp _pinCodeRegex = RegExp(r'\b\d{6}\b');

/// US/Canada ZIP code pattern.
final RegExp _zipCodeRegex = RegExp(r'\b\d{5}(?:[-\s]\d{4})?\b');

// ── Helper: count digits in a string ────────────────────────────────────────

int _countDigits(String s) => s.runes.where((c) => c >= 48 && c <= 57).length;

/// Returns true if the string looks like a valid phone number (7+ digits).
bool _isLikelyPhone(String s) {
  final digits = _countDigits(s);
  return digits >= 7 && digits <= 15;
}

// ── Public API ──────────────────────────────────────────────────────────────

/// Builds list of lines from RecognizedText blocks.
List<String> getLinesFromRecognizedText(dynamic recognizedText) {
  final List<String> result = [];
  try {
    for (final block in recognizedText.blocks) {
      for (final line in block.lines) {
        final text = line.text?.trim() ?? '';
        if (text.isNotEmpty) result.add(text);
      }
    }
  } catch (_) {}
  if (result.isEmpty && recognizedText.text.trim().isNotEmpty) {
    result.addAll(recognizedText.text
        .split(RegExp(r'\n'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty));
  }
  return result;
}

/// Parses raw OCR text and optional line list into structured data.
ExtractedData parseExtractedData(String rawText, {List<String>? lines}) {
  final trimmed = rawText.trim();
  final lineList = lines ??
      trimmed
          .split(RegExp(r'\n'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();

  final Map<String, String> fields = {};
  // Track which lines have been consumed by a field to avoid double-assignment.
  final Set<int> usedIndices = {};

  // ── Pass 1: Extract explicit "Label: value" pairs ───────────────────────
  for (int i = 0; i < lineList.length; i++) {
    final line = lineList[i];
    final match = _labelValueRegex.firstMatch(line);
    if (match != null) {
      final label = match.group(1)!.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
      final value = match.group(2)!.trim();
      final normalizedLabel = _normalizeLabel(label);
      if (normalizedLabel != null && value.isNotEmpty) {
        // For Phone/Fax with explicit label, accept even if digit count is low.
        fields.putIfAbsent(normalizedLabel, () => value);
        usedIndices.add(i);
      }
    }
  }

  // ── Pass 2: Extract emails ──────────────────────────────────────────────
  final allEmails = <String>[];
  for (int i = 0; i < lineList.length; i++) {
    for (final m in _emailRegex.allMatches(lineList[i])) {
      allEmails.add(m.group(0)!);
      usedIndices.add(i);
    }
  }
  if (!fields.containsKey('Email') && allEmails.isNotEmpty) {
    fields['Email'] = allEmails.first;
  }

  // ── Pass 3: Extract websites ────────────────────────────────────────────
  final allUrls = <String>[];
  for (int i = 0; i < lineList.length; i++) {
    for (final m in _urlRegex.allMatches(lineList[i])) {
      final url = m.group(0)!;
      // Skip if this URL is part of an email address.
      if (!allEmails.any((e) => url.contains(e.split('@').last))) {
        allUrls.add(url);
        usedIndices.add(i);
      }
    }
  }
  if (!fields.containsKey('Website') && allUrls.isNotEmpty) {
    fields['Website'] = allUrls.first;
  }

  // ── Pass 4: Extract phone / fax numbers ─────────────────────────────────
  final allPhones = <String>[];
  String? faxNumber;

  for (int i = 0; i < lineList.length; i++) {
    final line = lineList[i];
    // Skip lines already identified as email or URL only.
    if (_emailRegex.hasMatch(line) && _countDigits(line) < 7) continue;

    final lowerLine = line.toLowerCase();
    final isFaxLine = lowerLine.contains('fax');

    for (final m in _phoneRegex.allMatches(line)) {
      final candidate = m.group(0)!.trim();
      if (!_isLikelyPhone(candidate)) continue;
      // Don't capture zip/pin codes as phones.
      if (_countDigits(candidate) == 5 || _countDigits(candidate) == 6) {
        // Might be zip/pin — skip if line looks like address.
        if (_addressKeywordRegex.hasMatch(line)) continue;
      }
      if (isFaxLine) {
        faxNumber ??= candidate;
      } else {
        allPhones.add(candidate);
      }
      usedIndices.add(i);
    }
  }

  if (!fields.containsKey('Phone') && allPhones.isNotEmpty) {
    fields['Phone'] = allPhones.first;
  }
  // If multiple phones, store the second as an alternate.
  if (allPhones.length > 1) {
    fields.putIfAbsent('Phone 2', () => allPhones[1]);
  }
  if (!fields.containsKey('Fax') && faxNumber != null) {
    fields['Fax'] = faxNumber;
  }

  // ── Pass 5: Detect NAME first (before company/designation) ─────────────
  // On business cards the person's name is almost always in the top few lines.
  // We scan only the first ~5 unused lines and pick the best candidate.
  if (!fields.containsKey('Name')) {
    final nameCandidates = <int, double>{};
    // Only consider lines in the top half of the card (or first 6 lines).
    final scanLimit = lineList.length < 10 ? lineList.length : 6;
    for (int i = 0; i < scanLimit; i++) {
      if (usedIndices.contains(i)) continue;
      final line = lineList[i];
      if (line.length > 40 || line.length < 2) continue;
      // Skip lines that contain email, URL, or phone-like content.
      if (_emailRegex.hasMatch(line)) continue;
      if (_urlRegex.hasMatch(line)) continue;
      if (_isLikelyPhone(line)) continue;
      // Must contain letters and be mostly alphabetic (allow dots, hyphens,
      // apostrophes, accented chars). Reject if >1 digit.
      if (_countDigits(line) > 1) continue;
      // Reject lines with company suffixes — those are company names.
      if (_companySuffixRegex.hasMatch(line)) continue;

      final words = line
          .split(RegExp(r'\s+'))
          .where((w) => w.isNotEmpty)
          .toList();
      if (words.isEmpty || words.length > 4) continue;

      // ── Scoring ──
      double score = 20.0;

      // Strong bonus for 2-3 words (typical "First Last" or "First M. Last").
      if (words.length >= 2 && words.length <= 3) score += 6;
      if (words.length == 1 && line.length >= 3) score += 1;

      // Title-case bonus: each word starts with uppercase.
      final titleCase = words.every(
          (w) => w.length >= 2 && w[0] == w[0].toUpperCase());
      if (titleCase) score += 4;

      // ALL-CAPS is common for names on cards too.
      final allCaps = line == line.toUpperCase() && line.length > 3;
      if (allCaps) score += 2;

      // Mild position bonus — earlier is slightly better, but not dominant.
      score -= i * 0.3;

      // Heavy penalty if it looks like a job title / designation.
      if (_designationRegex.hasMatch(line)) score -= 12;

      // Penalty for address keywords.
      if (_addressKeywordRegex.hasMatch(line)) score -= 10;

      // Only keep candidates with positive score.
      if (score > 0) nameCandidates[i] = score;
    }

    if (nameCandidates.isNotEmpty) {
      final bestIdx = nameCandidates.entries
          .reduce((a, b) => a.value >= b.value ? a : b)
          .key;
      fields['Name'] = lineList[bestIdx];
      usedIndices.add(bestIdx);
    }
  }

  // ── Pass 6: Detect company name ─────────────────────────────────────────
  if (!fields.containsKey('Company')) {
    for (int i = 0; i < lineList.length; i++) {
      if (usedIndices.contains(i)) continue;
      final line = lineList[i];
      if (_companySuffixRegex.hasMatch(line)) {
        fields['Company'] = line;
        usedIndices.add(i);
        break;
      }
    }
  }

  // ── Pass 7: Detect designation / title ──────────────────────────────────
  if (!fields.containsKey('Designation')) {
    for (int i = 0; i < lineList.length; i++) {
      if (usedIndices.contains(i)) continue;
      final line = lineList[i];
      if (line.length > 80) continue;
      if (_designationRegex.hasMatch(line) && !_companySuffixRegex.hasMatch(line)) {
        fields['Designation'] = line;
        usedIndices.add(i);
        break;
      }
    }
  }

  // ── Pass 8: Detect address lines ────────────────────────────────────────
  if (!fields.containsKey('Address')) {
    final addressParts = <String>[];
    for (int i = 0; i < lineList.length; i++) {
      if (usedIndices.contains(i)) continue;
      final line = lineList[i];
      final hasAddressKeyword = _addressKeywordRegex.hasMatch(line);
      final hasDigits = RegExp(r'\d').hasMatch(line);
      final hasPinOrZip =
          _pinCodeRegex.hasMatch(line) || _zipCodeRegex.hasMatch(line);

      if (hasAddressKeyword || hasPinOrZip || (hasDigits && line.length >= 10)) {
        // Make sure this isn't just a phone line.
        if (_isLikelyPhone(line) && !hasAddressKeyword && !hasPinOrZip) continue;
        addressParts.add(line);
        usedIndices.add(i);
      }
    }
    if (addressParts.isNotEmpty) {
      fields['Address'] = addressParts.join(', ');
    }
  }

  // ── Pass 9: If company not found, try unused ALL-CAPS or title-case line
  if (!fields.containsKey('Company')) {
    for (int i = 0; i < lineList.length; i++) {
      if (usedIndices.contains(i)) continue;
      final line = lineList[i];
      if (line.length > 80 || line.length < 3) continue;
      if (_emailRegex.hasMatch(line) || _urlRegex.hasMatch(line)) continue;
      if (RegExp(r'\d').hasMatch(line)) continue;
      if (_designationRegex.hasMatch(line)) continue;
      // ALL-CAPS or multi-word title-case → likely a company.
      final isAllCaps = line == line.toUpperCase() && line.length > 3;
      final words = line.split(RegExp(r'\s+'));
      final isTitleCase = words.length >= 2 &&
          words.every((w) => w.isNotEmpty && w[0] == w[0].toUpperCase());
      if (isAllCaps || isTitleCase) {
        fields['Company'] = line;
        usedIndices.add(i);
        break;
      }
    }
  }

  return ExtractedData(
    fullText: trimmed,
    lines: lineList,
    fields: fields,
  );
}

String? _normalizeLabel(String label) {
  final lower = label.toLowerCase();
  if (lower.contains('name')) return 'Name';
  if (lower.contains('email') || lower.contains('e-mail') || lower.contains('mail')) return 'Email';
  if (lower.contains('fax')) return 'Fax';
  if (lower.contains('phone') || lower.contains('mobile') || lower.contains('tel') || lower.contains('cell')) return 'Phone';
  if (lower.contains('address') || lower.contains('addr')) return 'Address';
  if (lower.contains('website') || lower.contains('web') || lower.contains('url')) return 'Website';
  if (lower.contains('company') || lower.contains('organization') || lower.contains('org') || lower.contains('firm')) return 'Company';
  if (lower.contains('designation') || lower.contains('title') || lower.contains('position') || lower.contains('role')) return 'Designation';
  if (lower.contains('department') || lower.contains('dept')) return 'Department';
  if (lower.contains('fax')) return 'Fax';
  if (lower.contains('city')) return 'City';
  if (lower.contains('state')) return 'State';
  if (lower.contains('country')) return 'Country';
  if (lower.contains('zip') || lower.contains('pincode') || lower.contains('pin code') || lower.contains('postal')) return 'Zip';
  return null;
}

/// Ordered list of field keys for consistent UI (always show these in this order).
const List<String> structuredFieldOrder = [
  'Name',
  'Designation',
  'Company',
  'Department',
  'Email',
  'Phone',
  'Phone 2',
  'Fax',
  'Website',
  'Address',
  'City',
  'State',
  'Country',
  'Zip',
];
