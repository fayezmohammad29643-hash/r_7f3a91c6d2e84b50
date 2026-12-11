#!/usr/bin/env bash
set -euo pipefail

# Repository-wide Phase 9 inventory. Local SQLite migration artifacts and the
# historical Supabase create/remove migration pair are preserved deliberately.
legacy_pattern='NoteBlock|NoteDocument|note_blocks|blocks_json|(^|[^[:alnum:]_])block_id([^[:alnum:]_]|$)|QuillController|Quill[[:space:]]+Delta|NoteQuillDocumentCodec|flutter_quill|dart_quill_delta|replaceBlocks|getBlockById|updateBlock|deleteBlock|addBlock|(^|[^[:alnum:]_])data_json([^[:alnum:]_]|$)|orderIndex|NoteTableModel|removeIncomingReferencesForDeletedBlock'

mapfile -t hits < <(
  git grep -n -I -E "$legacy_pattern" -- . \
    ':(exclude)tool/audit_markdown_legacy_references.sh' || true
)

printf 'Phase 9 legacy-reference inventory: %s matching lines\n' "${#hits[@]}"
migration_count=0
supabase_history_count=0
test_count=0
historical_count=0
spec_count=0
ci_guard_count=0
unclassified_count=0

for hit in "${hits[@]}"; do
  path="${hit%%:*}"
  case "$path" in
    lib/core/database/notes_schema.dart|lib/core/database/local_user_db.dart)
      classification='LOCAL_DATABASE_MIGRATION_CLEANUP'
      migration_count=$((migration_count + 1))
      ;;
    supabase/migrations/20261108162000_notes_cloud_sync.sql|supabase/migrations/20261127142000_remove_notes_cloud_sync.sql)
      classification='HISTORICAL_SUPABASE_CREATE_REMOVE_MIGRATIONS'
      supabase_history_count=$((supabase_history_count + 1))
      ;;
    test/*)
      classification='MIGRATION_FIXTURE_OR_NEGATIVE_ARCHITECTURE_ASSERTION'
      test_count=$((test_count + 1))
      ;;
    docs/notes-phase-*.md|docs/phase-7-qa-matrix.md)
      classification='HISTORICAL_PHASE_DOCUMENT'
      historical_count=$((historical_count + 1))
      ;;
    docs/phase-10-final-validation.md)
      classification='PHASE_10_VALIDATION_REPORT'
      ;;
    docs/architecture/*|docs/notes-markdown-specification.md)
      classification='CURRENT_ARCHITECTURE_OR_AUDIT_DOCUMENT'
      spec_count=$((spec_count + 1))
      ;;
    .github/workflows/notes-validation.yml)
      classification='CI_GUARD_CHECKING_FOR_FORBIDDEN_DEPENDENCIES'
      ci_guard_count=$((ci_guard_count + 1))
      ;;
    *)
      classification='UNCLASSIFIED_RUNTIME_OR_SOURCE'
      unclassified_count=$((unclassified_count + 1))
      ;;
  esac
  printf '[%s] %s\n' "$classification" "$hit"
done

printf 'Totals: local_migration=%s supabase_history=%s tests=%s historical_docs=%s architecture_docs=%s ci_guard=%s unclassified=%s\n' \
  "$migration_count" "$supabase_history_count" "$test_count" "$historical_count" "$spec_count" "$ci_guard_count" "$unclassified_count"

if [ "$unclassified_count" -ne 0 ]; then
  echo 'Unclassified legacy references remain; classify or remove them before the Markdown-first architecture audit can pass.'
  exit 1
fi

if grep -Eq '^[[:space:]]*(flutter_quill|dart_quill_delta):' pubspec.yaml; then
  echo 'pubspec.yaml still declares a retired Quill dependency.'
  exit 1
fi

echo 'No unclassified runtime references or direct Quill dependencies remain.'