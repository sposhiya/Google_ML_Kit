import 'dart:io';

import 'package:flutter/material.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../utils/text_parser.dart';

class ResultsScreen extends StatefulWidget {
  final String imagePath;

  const ResultsScreen({super.key, required this.imagePath});

  @override
  State<ResultsScreen> createState() => _ResultsScreenState();
}

class _ResultsScreenState extends State<ResultsScreen> {
  bool _isProcessing = true;
  String? _error;
  ExtractedData? _extractedData;

  final TextRecognizer _textRecognizer =
      TextRecognizer(script: TextRecognitionScript.latin);

  @override
  void initState() {
    super.initState();
    _processImage();
  }

  Future<void> _processImage() async {
    if (!File(widget.imagePath).existsSync()) {
      setState(() {
        _isProcessing = false;
        _error = 'Image file not found';
      });
      return;
    }

    try {
      final inputImage = InputImage.fromFilePath(widget.imagePath);
      final recognizedText = await _textRecognizer.processImage(inputImage);

      final lines = getLinesFromRecognizedText(recognizedText);
      final extracted = parseExtractedData(recognizedText.text, lines: lines);

      if (!mounted) return;
      setState(() {
        _extractedData = extracted;
        _isProcessing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Processing failed: $e';
        _isProcessing = false;
      });
    }
  }

  @override
  void dispose() {
    _textRecognizer.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      appBar: AppBar(
        title: const Text('Card Details'),
        backgroundColor: theme.colorScheme.inversePrimary,
        foregroundColor: theme.colorScheme.onInverseSurface,
      ),
      body: _isProcessing
          ? const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: 16),
                  Text('Reading business card...'),
                ],
              ),
            )
          : _error != null
              ? _buildError(theme)
              : SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildImagePreview(),
                      const SizedBox(height: 20),
                      _buildStructuredSection(theme),
                      const SizedBox(height: 20),
                      _buildFullTextSection(theme),
                    ],
                  ),
                ),
    );
  }

  Widget _buildError(ThemeData theme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.error_outline, size: 48, color: theme.colorScheme.error),
            const SizedBox(height: 16),
            Text(_error!, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }

  Widget _buildImagePreview() {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Image.file(
        File(widget.imagePath),
        fit: BoxFit.cover,
        height: 200,
        width: double.infinity,
      ),
    );
  }

  /// Section showing structured fields — only fields that have detected values.
  Widget _buildStructuredSection(ThemeData theme) {
    final data = _extractedData;
    final fields = data?.fields ?? {};

    // Collect detected fields in display order.
    final detectedFields = <MapEntry<String, String>>[];
    for (final key in structuredFieldOrder) {
      final value = fields[key];
      if (value != null && value.trim().isNotEmpty) {
        detectedFields.add(MapEntry(key, value));
      }
    }
    // Also include any extra fields not in the standard order.
    for (final entry in fields.entries) {
      if (!structuredFieldOrder.contains(entry.key) &&
          entry.value.trim().isNotEmpty) {
        detectedFields.add(entry);
      }
    }

    return _SectionCard(
      title: 'Business Card Details',
      icon: Icons.badge,
      child: detectedFields.isEmpty
          ? Text(
              'No structured data could be extracted from the card.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontStyle: FontStyle.italic,
              ),
            )
          : Column(
              children: [
                for (final entry in detectedFields)
                  _StructuredRow(
                    label: entry.key,
                    value: entry.value,
                    icon: _iconForField(entry.key),
                    theme: theme,
                  ),
              ],
            ),
    );
  }

  /// Section showing ALL extracted text (collapsible).
  Widget _buildFullTextSection(ThemeData theme) {
    final data = _extractedData;
    final hasText = data != null && data.hasAnyText;
    return _SectionCard(
      title: 'Raw OCR Text',
      icon: Icons.text_fields,
      child: hasText
          ? SelectableText(
              data.fullText,
              style: theme.textTheme.bodyMedium?.copyWith(
                height: 1.5,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            )
          : Text(
              'No text detected in the image.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
    );
  }

  IconData _iconForField(String key) {
    switch (key) {
      case 'Name':
        return Icons.person;
      case 'Designation':
        return Icons.work;
      case 'Company':
        return Icons.business;
      case 'Department':
        return Icons.account_tree;
      case 'Email':
        return Icons.email;
      case 'Phone':
      case 'Phone 2':
        return Icons.phone;
      case 'Fax':
        return Icons.fax;
      case 'Website':
        return Icons.language;
      case 'Address':
        return Icons.location_on;
      case 'City':
        return Icons.location_city;
      case 'State':
      case 'Country':
        return Icons.map;
      case 'Zip':
        return Icons.pin_drop;
      default:
        return Icons.info_outline;
    }
  }
}

/// Card wrapper for each section with title and icon.
class _SectionCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final Widget child;

  const _SectionCard({
    required this.title,
    required this.icon,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: theme.colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 22, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

/// One row showing an icon, label, and detected value.
class _StructuredRow extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final ThemeData theme;

  const _StructuredRow({
    required this.label,
    required this.value,
    required this.icon,
    required this.theme,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: 10),
          SizedBox(
            width: 90,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w500,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
