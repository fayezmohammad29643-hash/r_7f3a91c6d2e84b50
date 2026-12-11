#!/usr/bin/env bash
set -euo pipefail

# Repository-wide Phase 9 inventory. The two database files below retain only
# one-time cleanup code for users upgrading pre-Markdown development databases.
# Test hits are migration fixtures or negative assertions, not live body storage.
legacy_pattern='NoteBlock|NoteDocument|note_blocks|blocks_json|(^|[^[:alnum:]_])block_id([^[:alnum:]_]|$)|QuillController|Quill[[:space:]]+Delta|NoteQuillDocumentCodec|flutter_quill|dart_quill_delta|replaceBlocks|getBlockById|updateBlock|deleteBlock|addBlock|data_json|orderIndex|NoteTableModel|removeIncomingReferencesForDeletedBlock'

mapfile -t hits < <(
  git grep -n -I -E "$legacy_pattern" -- . \
    ':(exclude)tool/audit_markdown_legacy_references.sh' || true
)

printf 'Phase 9 legacy-reference inventory: %s matching lines\n' "\${#hits[@]}"
migration_count=0
test_count=0
historical_count=0
spec_count=0
unclassified_count=0

for hit in "\${hits[@]}"; do
  path="\${hit%%:*}"
  case "$path" in
    lib/core/database/notes_schema.dart|lib/core/database/local_user_db.dart)
      classification='MIGRATION_CLEANUP'
      migration_count=$((migration_count + 1))
      ;;
    test/*)
      classification='MIGRATION_FIXTURE_OR_NEGATIVE_ASSERTION'
      test_count=$((test_count + 1))
      ;;
    docs/notes-phase-*.md|docs/phase-7-qa-matrix.md)
      classification='HISTORICAL_PHASE_DOCUMENT'
      historical_count=$((historical_count + 1))
      ;;
    docs/architecture/*|docs/notes-markdown-specification.md)
      classification='CURRENT_ARCHITECTURE_OR_AUDIT'
      spec_count=$((spec_count + 1))
      ;;
    docs/*|README.md|CHANGELOG.md)
      classification='DOCUMENTATION_REVIEW_REQUIRED'
      unclassified_count=$((unclassified_count + 1))
      ;;
    *)
      classification='UNCLASSIFIED_RUNTIME_OR_SOURCE'
      unclassified_count=$((unclassified_count + 1))
      ;;
  esac
  printf '[%s] %s\n' "$classification" "$hit"
done

printf 'Totals: migration=%s tests=%s historical_docs=%s architecture_docs=%s unclassified=%s\n' \
  "$migration_count" "$test_count" "$historical_count" "$spec_count" "$unclassified_count"

if [ "$unclassified_count" -ne 0 ]; then
  echo 'Unclassified legacy references remain; classify or remove them before Phase 9 can pass.'
  exit 1
fi

if grep -Eq '^[[:space:]]*(flutter_quill|dart_quill_delta):' pubspec.yaml; then
  echo 'pubspec.yaml still declares a retired Quill dependency.'
  exit 1
fi

echo 'No unclassified runtime references or direct Quill dependencies remain.'
