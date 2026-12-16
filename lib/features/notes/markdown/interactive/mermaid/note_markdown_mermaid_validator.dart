import 'package:mermaid_core/mermaid_core.dart'
    show ApproximateTextMeasurer, Mermaid;

import '../../note_markdown_ast.dart';
import 'note_markdown_mermaid_diagnostic.dart';
import 'note_markdown_mermaid_model.dart';
import 'note_markdown_mermaid_security.dart';

/// Synchronous adapter to the parser shipped with the active Mermaid
/// dependency. Implementations may build an in-memory scene to validate syntax,
/// but must not paint, execute, fetch resources, or mutate the document.
typedef NoteMarkdownMermaidSyntaxValidator = bool Function(String source);

enum NoteMarkdownMermaidValidationStatus {
  valid,
  invalid,
  unsafe,
  unsupported,
  empty,
}

class NoteMarkdownMermaidValidationResult {
  const NoteMarkdownMermaidValidationResult({
    required this.status,
    this.diagramType,
    this.diagnostic,
  });

  final NoteMarkdownMermaidValidationStatus status;
  final String? diagramType;
  final NoteMarkdownMermaidDiagnostic? diagnostic;

  bool get isValid => status == NoteMarkdownMermaidValidationStatus.valid;
  bool get mayRender => isValid;
}

/// Performs a fail-closed preflight using the same parser family as the
/// renderer, plus the application's existing Mermaid security policy.
///
/// The supported type set must be supplied by the adapter for the resolved
/// mermaid_flutter/mermaid_core version. This avoids silently assuming that
/// every Mermaid dialect or beta diagram is supported by the installed build.
class NoteMarkdownMermaidValidator {
  NoteMarkdownMermaidValidator({
    required Set<String> supportedDiagramTypes,
    required NoteMarkdownMermaidSyntaxValidator syntaxValidator,
  }) : supportedDiagramTypes = Set<String>.unmodifiable(
         supportedDiagramTypes.map(_normalizeDiagramType),
       ),
       _syntaxValidator = syntaxValidator;

  final Set<String> supportedDiagramTypes;
  final NoteMarkdownMermaidSyntaxValidator _syntaxValidator;

  /// Diagram types implemented by the resolved mermaid_core 0.5.x parser.
  /// Keep this set aligned with the dependency, not with Mermaid.js upstream.
  static const Set<String> installedSupportedDiagramTypes = {
    'flowchart',
    'sequence',
    'class',
    'state',
    'er',
    'pie',
    'gantt',
    'quadrant',
    'journey',
    'timeline',
    'xychart',
    'mindmap',
    'requirement',
    'c4',
    'gitgraph',
    'sankey',
    'packet',
    'block',
    'radar',
    'treemap',
    'kanban',
    'architecture',
    'cynefin',
    'venn',
    'ishikawa',
    'wardley',
    'eventmodeling',
    'railroad',
  };

  static const Set<String> knownDiagramTypes = installedSupportedDiagramTypes;

  /// Creates a validator backed by the same mermaid_core version used by
  /// mermaid_flutter. The core renderer builds a local scene and throws for
  /// parse errors; no widget, WebView, SVG, or external resource is involved.
  factory NoteMarkdownMermaidValidator.forInstalledRenderer() {
    return NoteMarkdownMermaidValidator(
      supportedDiagramTypes: installedSupportedDiagramTypes,
      syntaxValidator: _validateWithInstalledRenderer,
    );
  }

  static bool _validateWithInstalledRenderer(String source) {
    const parser = Mermaid(measurer: ApproximateTextMeasurer());
    parser.render(source);
    return true;
  }

  NoteMarkdownMermaidValidationResult validate(
    NoteMarkdownMermaidModel model,
  ) => validateSource(model.mermaidSource, range: model.sourceRange);

  /// Validates a transient editor draft through the same fail-closed pipeline.
  NoteMarkdownMermaidValidationResult validateSource(
    String source, {
    required NoteMarkdownSourceRange range,
  }) {
    if (source.trim().isEmpty) {
      return _result(
        NoteMarkdownMermaidValidationStatus.empty,
        range,
        kind: NoteMarkdownMermaidDiagnosticKind.empty,
        severity: NoteMarkdownMermaidDiagnosticSeverity.info,
        code: 'mermaid-empty',
        message: 'Add Mermaid source to preview this diagram.',
      );
    }

    if (!NoteMarkdownMermaidSecurity.isSafeSource(source)) {
      return _result(
        NoteMarkdownMermaidValidationStatus.unsafe,
        range,
        kind: NoteMarkdownMermaidDiagnosticKind.unsafeSource,
        severity: NoteMarkdownMermaidDiagnosticSeverity.error,
        code: 'mermaid-unsafe-source',
        message:
            'This diagram contains syntax disabled by the safe-preview policy.',
      );
    }

    final diagramType = detectDiagramType(source);
    if (diagramType == null) {
      return _result(
        NoteMarkdownMermaidValidationStatus.invalid,
        range,
        kind: NoteMarkdownMermaidDiagnosticKind.invalidSyntax,
        severity: NoteMarkdownMermaidDiagnosticSeverity.error,
        code: 'mermaid-missing-diagram-declaration',
        message: 'A Mermaid diagram declaration could not be identified.',
      );
    }

    if (!knownDiagramTypes.contains(diagramType) ||
        !supportedDiagramTypes.contains(diagramType)) {
      return _result(
        NoteMarkdownMermaidValidationStatus.unsupported,
        range,
        diagramType: diagramType,
        kind: NoteMarkdownMermaidDiagnosticKind.unsupportedDiagramType,
        severity: NoteMarkdownMermaidDiagnosticSeverity.warning,
        code: 'mermaid-unsupported-diagram-type',
        message: 'This diagram type is not supported by the active Mermaid renderer.',
      );
    }

    try {
      final accepted = _syntaxValidator(source);
      if (!accepted) {
        return _result(
          NoteMarkdownMermaidValidationStatus.invalid,
          range,
          diagramType: diagramType,
          kind: NoteMarkdownMermaidDiagnosticKind.invalidSyntax,
          severity: NoteMarkdownMermaidDiagnosticSeverity.error,
          code: 'mermaid-invalid-syntax',
          message: 'The Mermaid parser rejected this diagram source.',
        );
      }
    } on UnsupportedError {
      return _result(
        NoteMarkdownMermaidValidationStatus.unsupported,
        range,
        diagramType: diagramType,
        kind: NoteMarkdownMermaidDiagnosticKind.unsupportedDiagramType,
        severity: NoteMarkdownMermaidDiagnosticSeverity.warning,
        code: 'mermaid-renderer-unsupported-type',
        message: 'The installed Mermaid renderer does not support this diagram type.',
      );
    } catch (_) {
      // Do not surface exception text: it may contain user-authored source.
      return _result(
        NoteMarkdownMermaidValidationStatus.invalid,
        range,
        diagramType: diagramType,
        kind: NoteMarkdownMermaidDiagnosticKind.invalidSyntax,
        severity: NoteMarkdownMermaidDiagnosticSeverity.error,
        code: 'mermaid-parser-failure',
        message: 'The Mermaid parser could not validate this diagram.',
      );
    }

    return NoteMarkdownMermaidValidationResult(
      status: NoteMarkdownMermaidValidationStatus.valid,
      diagramType: diagramType,
    );
  }

  /// Detects the declaration without attempting to parse the full grammar.
  ///
  /// Mermaid comments and an optional YAML frontmatter block are skipped.
  /// The parser adapter remains authoritative for syntax validity.
  static String? detectDiagramType(String source) {
    final lines = source.replaceFirst('\uFEFF', '').split(RegExp(r'\r?\n'));
    var index = 0;

    while (index < lines.length && lines[index].trim().isEmpty) {
      index++;
    }

    if (index < lines.length && lines[index].trim() == '---') {
      index++;
      while (index < lines.length && lines[index].trim() != '---') {
        index++;
      }
      if (index >= lines.length) return null;
      index++;
    }

    for (; index < lines.length; index++) {
      final line = lines[index].trim();
      if (line.isEmpty || line.startsWith('%%')) continue;
      final match = RegExp(r'^([A-Za-z][A-Za-z0-9_-]*)\b').firstMatch(line);
      if (match == null) return null;
      final declaration = match.group(1)!;
      if (declaration.length == 1) return null;
      return _normalizeDiagramType(declaration);
    }
    return null;
  }

  static String _normalizeDiagramType(String value) {
    final type = value.trim().toLowerCase();
    return switch (type) {
      'graph' || 'flowchart' => 'flowchart',
      'sequencediagram' => 'sequence',
      'classdiagram' => 'class',
      'statediagram' || 'statediagram-v2' => 'state',
      'erdiagram' => 'er',
      'quadrantchart' => 'quadrant',
      'requirementdiagram' => 'requirement',
      'gitgraph' => 'gitgraph',
      'xychart' || 'xychart-beta' => 'xychart',
      'sankey' || 'sankey-beta' => 'sankey',
      'packet' || 'packet-beta' => 'packet',
      'block' || 'block-beta' => 'block',
      'radar' || 'radar-beta' => 'radar',
      'treemap' || 'treemap-beta' => 'treemap',
      'architecture' || 'architecture-beta' => 'architecture',
      'venn' || 'venn-beta' => 'venn',
      'eventmodeling' => 'eventmodeling',
      'c4context' ||
      'c4container' ||
      'c4component' ||
      'c4deployment' ||
      'c4dynamic' ||
      'c4' => 'c4',
      _ => type,
    };
  }

  NoteMarkdownMermaidValidationResult _result(
    NoteMarkdownMermaidValidationStatus status,
    NoteMarkdownSourceRange range, {
    String? diagramType,
    required NoteMarkdownMermaidDiagnosticKind kind,
    required NoteMarkdownMermaidDiagnosticSeverity severity,
    required String code,
    required String message,
  }) {
    return NoteMarkdownMermaidValidationResult(
      status: status,
      diagramType: diagramType,
      diagnostic: NoteMarkdownMermaidDiagnostic(
        kind: kind,
        severity: severity,
        code: code,
        message: message,
        range: range,
      ),
    );
  }
}
