#!/usr/bin/env python3
"""Safely apply a small project patch using only the Python standard library."""
from __future__ import annotations
import argparse
import datetime as dt
import json
import os
from pathlib import Path, PurePosixPath
import shutil
import sys
import tempfile


def fail(message: str) -> None:
    raise RuntimeError(message)


def parse_scalar(value: str):
    value = value.strip()
    if value.startswith('"'):
        return json.loads(value)
    if value.startswith("'") and value.endswith("'"):
        return value[1:-1].replace("''", "'")
    if value.lower() in ('true', 'false'):
        return value.lower() == 'true'
    if value.isdigit():
        return int(value)
    return value


def load_manifest(path: Path) -> dict:
    text = path.read_text(encoding='utf-8')
    # JSON is valid YAML 1.2; accept it directly for straightforward interoperability.
    try:
        data = json.loads(text)
        if isinstance(data, dict):
            return data
    except json.JSONDecodeError:
        pass
    # Small dependency-free parser for this workflow's documented YAML subset.
    data = {'operations': []}
    current = None
    in_operations = False
    for raw in text.splitlines():
        line = raw.rstrip()
        if not line.strip() or line.lstrip().startswith('#'):
            continue
        if line == 'operations:':
            in_operations = True
            continue
        if not in_operations:
            if ':' not in line:
                fail(f'صياغة غير مفهومة في البيان: {line}')
            key, value = line.split(':', 1)
            data[key.strip()] = parse_scalar(value)
            continue
        stripped = line.strip()
        if stripped.startswith('- '):
            if current is not None:
                data['operations'].append(current)
            current = {}
            stripped = stripped[2:]
        if current is None or ':' not in stripped:
            fail(f'صياغة عملية غير مفهومة في البيان: {line}')
        key, value = stripped.split(':', 1)
        current[key.strip()] = parse_scalar(value)
    if current is not None:
        data['operations'].append(current)
    return data


def safe_relative(value: str, label: str) -> Path:
    if not isinstance(value, str) or not value:
        fail(f'{label}: يجب أن يكون مساراً نصياً غير فارغ.')
    if '\\' in value:
        fail(f'{label}: استخدم / في المسارات، ولا تستخدم الشرطة العكسية.')
    p = PurePosixPath(value)
    if p.is_absolute() or value.startswith('/') or any(part in ('', '.', '..') for part in p.parts):
        fail(f'{label}: مسار مطلق أو غير آمن: {value}')
    if p.parts and ':' in p.parts[0]:
        fail(f'{label}: مسار غير آمن: {value}')
    return Path(*p.parts)


def resolve_without_symlinks(base: Path, rel: Path, label: str) -> Path:
    base = base.resolve()
    candidate = base
    for part in rel.parts:
        candidate = candidate / part
        if candidate.is_symlink():
            fail(f'{label}: الروابط الرمزية غير مسموحة: {candidate}')
    try:
        candidate.resolve(strict=False).relative_to(base)
    except ValueError:
        fail(f'{label}: المسار يخرج من المجلد المسموح: {rel.as_posix()}')
    return candidate


def ensure_not_sensitive(rel: Path) -> None:
    parts = [part.lower() for part in rel.parts]
    name = parts[-1] if parts else ''
    if any(part == '.git' for part in parts):
        fail(f'رفض تعديل ملفات Git: {rel.as_posix()}')
    if any(part in ('.patch_backups', '.dart_tool', 'build') for part in parts):
        fail(f'رفض تعديل مجلد محمي أو ناتج بناء: {rel.as_posix()}')
    if name == '.env' or name.startswith('.env.') or name in ('key.properties', 'local.properties'):
        fail(f'رفض تعديل ملف إعدادات حساس: {rel.as_posix()}')
    if name.endswith(('.jks', '.keystore', '.p12', '.pfx')):
        fail(f'رفض تعديل ملف توقيع حساس: {rel.as_posix()}')
    if rel.as_posix().lower() == 'android/local.properties':
        fail(f'رفض تعديل ملف محلي حساس: {rel.as_posix()}')
    protected = {
        '.github/workflows/apply-project-patch.yml',
        '.github/scripts/apply_project_patch.py',
    }
    if rel.as_posix().lower() in protected:
        fail(f'رفض تعديل أداة تطبيق التحديثات أو سير العمل نفسه: {rel.as_posix()}')


def preflight(bundle_dir: Path, root: Path, manifest: dict):
    if manifest.get('schema_version') != 1:
        fail('إصدار PATCH_MANIFEST.yml غير مدعوم؛ المتوقع schema_version: 1.')
    ops = manifest.get('operations')
    if not isinstance(ops, list) or not ops:
        fail('لا توجد عمليات صالحة في PATCH_MANIFEST.yml.')
    validated = []
    seen = set()
    for i, raw in enumerate(ops, 1):
        if not isinstance(raw, dict):
            fail(f'العملية رقم {i} ليست كائناً صالحاً.')
        action = raw.get('action')
        if action not in ('add', 'replace', 'delete'):
            fail(f'العملية رقم {i}: الإجراء غير مدعوم: {action!r}')
        target_rel = safe_relative(raw.get('path'), f'مسار العملية {i}')
        ensure_not_sensitive(target_rel)
        key = target_rel.as_posix()
        if key in seen:
            fail(f'مسار مكرر في البيان: {key}')
        seen.add(key)
        # Prevent file/directory collisions between operations.
        for previous in seen - {key}:
            if previous.startswith(key + '/') or key.startswith(previous + '/'):
                fail(f'تعارض بين مسارات العمليات: {previous} و{key}')
        target = resolve_without_symlinks(root, target_rel, f'الهدف {key}')
        if target.exists() and not target.is_file():
            fail(f'الهدف ليس ملفاً عادياً: {key}')
        if action == 'add' and target.exists():
            fail(f'لا يمكن إضافة ملف موجود مسبقاً: {key}')
        if action in ('replace', 'delete') and not target.is_file():
            fail(f'الملف المطلوب {action} غير موجود: {key}')
        payload = None
        if action in ('add', 'replace'):
            payload_rel = safe_relative(raw.get('payload'), f'مسار payload للعملية {i}')
            payload = resolve_without_symlinks(bundle_dir, payload_rel, f'payload للعملية {i}')
            if not payload.is_file():
                fail(f'ملف payload المطلوب غير موجود: {payload_rel.as_posix()}')
        elif raw.get('payload') is not None:
            fail(f'عملية الحذف لا تحتاج payload: {key}')
        validated.append({
            'action': action,
            'path': key,
            'target_rel': target_rel,
            'target': target,
            'payload': payload,
            'reason': str(raw.get('reason', '')).strip(),
        })
    return validated


def print_plan(ops):
    names = {'replace': 'استبدال', 'add': 'إضافة', 'delete': 'حذف'}
    print('\nخطة التعديلات:')
    for op in ops:
        suffix = f" — {op['reason']}" if op['reason'] else ''
        print(f"  [{names[op['action']]}] {op['path']}{suffix}")
    print(f'\nإجمالي الملفات: {len(ops)}')


def atomic_copy(source: Path, target: Path, preserve_mode_from: Path | None = None):
    target.parent.mkdir(parents=True, exist_ok=True)
    fd, temp_name = tempfile.mkstemp(prefix=f'.{target.name}.patchtmp-', dir=str(target.parent))
    os.close(fd)
    temp = Path(temp_name)
    try:
        shutil.copyfile(source, temp)
        if preserve_mode_from is not None and preserve_mode_from.exists():
            shutil.copystat(preserve_mode_from, temp, follow_symlinks=False)
        os.replace(temp, target)
    finally:
        try:
            temp.unlink(missing_ok=True)
        except OSError:
            pass


def backup_before_changes(root: Path, bundle_dir: Path, manifest_path: Path, ops):
    stamp = dt.datetime.now().strftime('%Y%m%d-%H%M%S-%f')
    backup_root = root / '.patch_backups' / stamp
    files_root = backup_root / 'files'
    files_root.mkdir(parents=True, exist_ok=False)
    log = {
        'created_at': dt.datetime.now().astimezone().isoformat(),
        'package': 'observant-patch-20261018',
        'operations': [],
    }
    try:
        for op in ops:
            log['operations'].append({
                'action': op['action'], 'path': op['path'], 'reason': op['reason']
            })
            if op['action'] in ('replace', 'delete'):
                dest = files_root / op['target_rel']
                dest.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy2(op['target'], dest)
        shutil.copy2(manifest_path, backup_root / 'PATCH_MANIFEST.yml')
        (backup_root / 'backup-log.json').write_text(
            json.dumps(log, ensure_ascii=False, indent=2) + '\n', encoding='utf-8'
        )
    except Exception:
        # No project file has been changed yet; retain the partial backup for diagnosis.
        raise RuntimeError(f'فشل إنشاء النسخة الاحتياطية كاملة. لم تُعدّل ملفات المشروع. راجع: {backup_root}')
    return backup_root, files_root


def rollback(root: Path, ops_done, files_root: Path):
    errors = []
    for op in reversed(ops_done):
        target = op['target']
        try:
            if op['action'] == 'add':
                if target.exists():
                    target.unlink()
            else:
                backup = files_root / op['target_rel']
                if not backup.is_file():
                    raise FileNotFoundError(f'النسخة الاحتياطية غير موجودة: {backup}')
                atomic_copy(backup, target, target if target.exists() else None)
        except Exception as exc:
            errors.append(f"{op['path']}: {exc}")
    return errors


def apply_ops(ops, files_root):
    completed = []
    try:
        # Add/replace first, then delete; this avoids deleting sources needed by other operations.
        ordered = [op for op in ops if op['action'] in ('add', 'replace')] + [op for op in ops if op['action'] == 'delete']
        for op in ordered:
            target = op['target']
            if op['action'] == 'delete':
                target.unlink()
            else:
                mode_from = target if op['action'] == 'replace' else None
                atomic_copy(op['payload'], target, mode_from)
            completed.append(op)
        return completed
    except Exception as exc:
        rollback_errors = rollback(Path('.'), completed, files_root)
        detail = f'توقف التطبيق بسبب: {exc}'
        if rollback_errors:
            detail += '\nتعذر إكمال التراجع عن بعض الملفات:\n' + '\n'.join(rollback_errors)
        else:
            detail += '\nتمت محاولة التراجع وإعادة الملفات التي عولجت إلى حالتها السابقة.'
        raise RuntimeError(detail) from exc


def main():
    parser = argparse.ArgumentParser(description='تطبيق حزمة تغييرات للمشروع مع نسخة احتياطية وتراجع عند الفشل.')
    parser.add_argument('--root', default='.', help='جذر المشروع (الافتراضي: المجلد الحالي)')
    parser.add_argument('--bundle', default=str(Path(__file__).resolve().parent), help='مجلد حزمة التحديث المستخرجة')
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--dry-run', action='store_true', help='معاينة فقط دون تغيير الملفات')
    mode.add_argument('--apply', action='store_true', help='تطبيق التغييرات بعد تأكيد صريح')
    mode.add_argument('--list-paths', action='store_true', help='طباعة المسارات المستهدفة فقط، دون تعديل الملفات')
    parser.add_argument('--yes', action='store_true', help='تأكيد غير تفاعلي؛ يستخدم فقط مع --apply')
    args = parser.parse_args()
    if args.yes and not args.apply:
        fail('--yes صالح فقط مع --apply.')

    bundle_dir = Path(args.bundle).resolve()
    manifest_path = bundle_dir / 'PATCH_MANIFEST.yml'
    root = Path(args.root).resolve()
    if not root.is_dir():
        fail(f'جذر المشروع غير موجود أو ليس مجلداً: {root}')
    if not (root / 'pubspec.yaml').is_file():
        fail(f'لم أجد pubspec.yaml في جذر المشروع: {root}\nشغّل الأداة من مشروع Flutter الصحيح باستخدام --root.')
    if not manifest_path.is_file():
        fail(f'ملف البيان غير موجود بجانب الأداة: {manifest_path}')

    manifest = load_manifest(manifest_path)
    if args.list_paths:
        ops_list = manifest.get('operations')
        if not isinstance(ops_list, list) or not ops_list:
            fail('لا توجد عمليات صالحة في PATCH_MANIFEST.yml.')
        seen_paths = set()
        for item in ops_list:
            if not isinstance(item, dict):
                fail('توجد عملية غير صالحة في PATCH_MANIFEST.yml.')
            rel = safe_relative(item.get('path'), 'مسار البيان')
            ensure_not_sensitive(rel)
            key = rel.as_posix()
            if key in seen_paths:
                fail(f'مسار مكرر في البيان: {key}')
            seen_paths.add(key)
            print(key)
        return 0

    ops = preflight(bundle_dir, root, manifest)
    print_plan(ops)
    if args.dry_run:
        print('\nنجح الفحص المسبق. لم يتم تغيير أي ملف.')
        return 0

    if not args.yes:
        print('\nسيتم إنشاء نسخة احتياطية قبل تغيير الملفات. اكتب APPLY حرفياً للموافقة: ', end='', flush=True)
        if sys.stdin.readline().strip() != 'APPLY':
            print('أُلغي التطبيق؛ لم يتم تغيير ملفات المشروع.')
            return 2

    backup_root, files_root = backup_before_changes(root, bundle_dir, manifest_path, ops)
    try:
        completed = []
        ordered = [op for op in ops if op['action'] in ('add', 'replace')] + [op for op in ops if op['action'] == 'delete']
        for op in ordered:
            target = op['target']
            if op['action'] == 'delete':
                target.unlink()
            else:
                atomic_copy(op['payload'], target, target if op['action'] == 'replace' else None)
            completed.append(op)
    except Exception as exc:
        rollback_errors = rollback(root, completed, files_root)
        print(f'فشل التطبيق: {exc}', file=sys.stderr)
        if rollback_errors:
            print('تعذر استعادة بعض الملفات؛ راجع النسخة الاحتياطية:', file=sys.stderr)
            for error in rollback_errors:
                print('  ' + error, file=sys.stderr)
        else:
            print('تم التراجع عن التغييرات التي نُفذت واستعادة الحالة السابقة.', file=sys.stderr)
        print(f'النسخة الاحتياطية: {backup_root}', file=sys.stderr)
        return 1

    print('\nتم تطبيق الحزمة بنجاح.')
    print(f'النسخة الاحتياطية: {backup_root}')
    print('لم تُحذف النسخة الاحتياطية تلقائياً.')
    return 0


if __name__ == '__main__':
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(f'خطأ: {exc}', file=sys.stderr)
        raise SystemExit(1)
